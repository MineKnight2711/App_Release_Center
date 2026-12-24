import 'dart:io';

import 'package:path/path.dart' as p;

import '../../shared/device_run_lock.dart';
import '../models/mobile_app_info.dart';
import '../models/mobile_device.dart';
import '../models/mobile_file_entry.dart';
import 'adb_shell.dart';
import 'android_bloatware_catalog.dart';
import 'android_shell_parsers.dart';
import 'mobile_cleaner_backend.dart';

/// Full Android storage & app management backend communicating with connected
/// phones over USB or Wireless ADB (no root required).
class AndroidAdbBackend implements MobileCleanerBackend {
  AndroidAdbBackend({AdbShell? shell}) : shell = shell ?? AdbShell();

  final AdbShell shell;

  @override
  MobilePlatform get platform => MobilePlatform.android;

  @override
  String? get resolvedToolchainPath => shell.resolveExecutable();

  @override
  Future<bool> isToolchainAvailable() async => resolvedToolchainPath != null;

  @override
  String get toolchainInstallHint => Platform.isWindows
      ? 'Chưa tìm thấy adb.exe. Hãy cài Android Studio (SDK Platform-Tools) '
            'hoặc tải Platform Tools và thêm vào biến môi trường PATH / '
            'ANDROID_HOME.'
      : 'Chưa tìm thấy adb. Cài nhanh trên macOS bằng lệnh:\n'
            'brew install --cask android-platform-tools\n'
            'hoặc cài Android Studio SDK Platform-Tools.';

  // -------------------------------------------------------------- devices

  @override
  Future<List<MobileDevice>> listDevices() async {
    final result = await shell.run(
      const ['devices', '-l'],
      timeout: const Duration(seconds: 15),
    );
    if (result.missingExecutable) {
      throw MobileCleanerException(toolchainInstallHint);
    }
    if (!result.ok) {
      throw MobileCleanerException(
        'Không lấy được danh sách thiết bị ADB: ${_tail(result.output)}',
      );
    }

    final parsed = parseAdbDevices(result.stdout);
    final enriched = <MobileDevice>[];
    for (final dev in parsed) {
      if (!dev.isReady) {
        enriched.add(dev);
        continue;
      }
      final propResult = await shell.shell(
        dev.id,
        'getprop',
        timeout: const Duration(seconds: 10),
      );
      if (!propResult.ok) {
        enriched.add(dev);
        continue;
      }
      final props = parseGetprop(propResult.stdout);
      final isEmu =
          dev.connectionType == MobileConnectionType.emulator ||
          props['ro.kernel.qemu'] == '1';
      enriched.add(
        dev.copyWith(
          connectionType: isEmu
              ? MobileConnectionType.emulator
              : dev.connectionType,
          model: (props['ro.product.model'] ?? '').trim().isNotEmpty
              ? props['ro.product.model']!.trim()
              : dev.model,
          manufacturer: (props['ro.product.manufacturer'] ?? '').trim(),
          brand: (props['ro.product.brand'] ?? '').trim(),
          osVersion: (props['ro.build.version.release'] ?? '').trim(),
          sdkInt: int.tryParse(props['ro.build.version.sdk'] ?? ''),
        ),
      );
    }
    return enriched;
  }

  @override
  Future<DeviceStorageUsage> storageUsage(String deviceId) async {
    final result = await shell.shell(
      deviceId,
      'df -k $androidStorageRoot /data 2>/dev/null || df -k /data',
      timeout: const Duration(seconds: 15),
    );
    if (result.missingExecutable) {
      throw MobileCleanerException(toolchainInstallHint);
    }
    final parsed = parseDfKilobytes(result.stdout);
    if (parsed.hasData) return parsed;
    final fallback = await shell.shell(
      deviceId,
      'df -k',
      timeout: const Duration(seconds: 15),
    );
    return parseDfKilobytes(fallback.stdout);
  }

  // --------------------------------------------------------- wireless ADB

  @override
  Future<String> pairWireless(String hostPort, String pairingCode) async {
    final endpoint = hostPort.trim();
    final code = pairingCode.trim();
    if (!isValidHostPort(endpoint)) {
      throw const MobileCleanerException(
        'Địa chỉ ghép đôi không hợp lệ (ví dụ: 192.168.1.25:37123).',
      );
    }
    if (!RegExp(r'^\d{4,8}$').hasMatch(code)) {
      throw const MobileCleanerException(
        'Mã ghép đôi Wi-Fi phải gồm chữ số (thường 6 số trên màn hình Android).',
      );
    }
    final result = await shell.run(
      ['pair', endpoint, code],
      timeout: const Duration(seconds: 30),
    );
    if (result.missingExecutable) {
      throw MobileCleanerException(toolchainInstallHint);
    }
    final out = result.output;
    if (!result.ok || out.toLowerCase().contains('failed')) {
      throw MobileCleanerException(
        'Ghép đôi ADB Wi-Fi thất bại: ${_tail(out)}',
      );
    }
    return out.isEmpty ? 'Đã ghép đôi thành công với $endpoint.' : out;
  }

  @override
  Future<String> connectWireless(String hostPort) async {
    final endpoint = hostPort.trim();
    if (!isValidHostPort(endpoint)) {
      throw const MobileCleanerException(
        'Địa chỉ kết nối không hợp lệ (ví dụ: 192.168.1.25:5555).',
      );
    }
    final result = await shell.run(
      ['connect', endpoint],
      timeout: const Duration(seconds: 20),
    );
    if (result.missingExecutable) {
      throw MobileCleanerException(toolchainInstallHint);
    }
    final out = result.output;
    final lower = out.toLowerCase();
    if (!result.ok ||
        lower.contains('unable to connect') ||
        lower.contains('cannot connect') ||
        lower.contains('failed to connect') ||
        lower.contains('refused')) {
      throw MobileCleanerException(
        'Kết nối ADB Wi-Fi thất bại: ${_tail(out)}',
      );
    }
    return out.isEmpty ? 'Đã kết nối tới $endpoint.' : out;
  }

  @override
  Future<void> disconnectWireless(String hostPort) async {
    final endpoint = hostPort.trim();
    if (endpoint.isEmpty) return;
    await shell.run(['disconnect', endpoint], timeout: const Duration(seconds: 10));
  }

  @override
  Future<String> enableTcpIpAndConnect(
    String usbDeviceId, {
    int port = 5555,
  }) async {
    final ipRes = await shell.shell(
      usbDeviceId,
      'ip -f inet addr show wlan0 2>/dev/null; ip route 2>/dev/null',
      timeout: const Duration(seconds: 10),
    );
    final ip = parseWifiIpv4(ipRes.stdout);
    if (ip == null) {
      throw const MobileCleanerException(
        'Không tìm thấy địa chỉ IP Wi-Fi của điện thoại. Hãy đảm bảo điện '
        'thoại và máy tính đang cùng một mạng Wi-Fi.',
      );
    }
    final tcpip = await shell.runForDevice(
      usbDeviceId,
      ['tcpip', '$port'],
      timeout: const Duration(seconds: 15),
    );
    if (!tcpip.ok) {
      throw MobileCleanerException(
        'Không bật được chế độ ADB TCP/IP trên thiết bị: ${_tail(tcpip.output)}',
      );
    }
    // Brief pause while adbd restarts on the TCP port.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    final endpoint = '$ip:$port';
    await connectWireless(endpoint);
    return endpoint;
  }

  // ----------------------------------------------------------------- apps

  @override
  Future<List<MobileAppInfo>> listApps(
    String deviceId, {
    void Function(String phase)? onPhase,
  }) async {
    onPhase?.call('Đọc danh sách ứng dụng & ứng dụng hệ thống …');
    final results = await Future.wait([
      shell.shell(deviceId, 'pm list packages -3 -f'),
      shell.shell(deviceId, 'pm list packages -s -f'),
      shell.shell(deviceId, 'pm list packages -d'),
      shell.shell(deviceId, 'pm list packages -u -s'),
    ]);

    if (results.any((r) => r.missingExecutable)) {
      throw MobileCleanerException(toolchainInstallHint);
    }

    final userPkgs = parsePmPackagesWithPaths(results[0].stdout);
    final systemPkgs = parsePmPackagesWithPaths(results[1].stdout);
    final disabledPkgs = parsePmPackageNames(results[2].stdout);
    final allSystemIncludingUninstalled = parsePmPackageNames(results[3].stdout);

    final uninstalledSystemPkgs = allSystemIncludingUninstalled.difference(
      systemPkgs.keys.toSet(),
    );

    onPhase?.call('Đo dung lượng ứng dụng (App / Dữ liệu / Cache) …');
    final diskStatsFuture = shell.shell(
      deviceId,
      'dumpsys diskstats',
      timeout: const Duration(seconds: 45),
    );
    final pkgMetaFuture = shell.shell(
      deviceId,
      'dumpsys package packages',
      timeout: const Duration(seconds: 60),
    );

    final diskStatsRes = await diskStatsFuture;
    final diskStats = diskStatsRes.ok
        ? parseDumpsysDiskstats(diskStatsRes.stdout)
        : const <String, PackageDiskStats>{};

    final pkgMetaRes = await pkgMetaFuture;
    final pkgMeta = pkgMetaRes.ok
        ? parseDumpsysPackagesMetadata(pkgMetaRes.stdout)
        : const <String, DumpsysPackageMeta>{};

    // Fallback: if dumpsys diskstats had no per-package arrays, measure APK
    // sizes in batches so the user still gets meaningful size numbers.
    final apkSizes = <String, int>{};
    if (diskStats.isEmpty) {
      final allPaths = <String>[
        ...userPkgs.values.where((path) => path.isNotEmpty),
        ...systemPkgs.values.where((path) => path.isNotEmpty),
      ];
      for (var i = 0; i < allPaths.length; i += 60) {
        final chunk = allPaths.sublist(
          i,
          i + 60 > allPaths.length ? allPaths.length : i + 60,
        );
        final quoted = chunk.map(quotePosixArg).join(' ');
        final statRes = await shell.shell(
          deviceId,
          "stat -c '%s\t%n' $quoted 2>/dev/null",
          timeout: const Duration(seconds: 20),
        );
        apkSizes.addAll(parseStatSizeMap(statRes.stdout));
      }
    }

    final apps = <MobileAppInfo>[];

    void addPackage(
      String pkg, {
      required String apkPath,
      required bool isSystem,
      required bool isUninstalledForUser,
    }) {
      final meta = pkgMeta[pkg];
      final effectiveSystem = isSystem || (meta?.isSystem ?? false);
      final stats = diskStats[pkg];
      final classification = AndroidBloatwareCatalog.classify(
        packageName: pkg,
        isSystem: effectiveSystem,
        nonLocalizedLabel: meta?.nonLocalizedLabel,
      );
      final fallbackCode = apkPath.isNotEmpty ? (apkSizes[apkPath] ?? 0) : 0;

      apps.add(
        MobileAppInfo(
          packageName: pkg,
          displayName: classification.friendlyName ?? pkg,
          apkPath: apkPath,
          versionName: meta?.versionName ?? '',
          installerPackage: meta?.installerPackage ?? '',
          isSystem: effectiveSystem,
          isUpdatedSystemApp: meta?.isUpdatedSystemApp ?? false,
          isDisabled: disabledPkgs.contains(pkg),
          isUninstalledForUser: isUninstalledForUser,
          codeBytes: stats?.codeBytes ?? fallbackCode,
          dataBytes: stats?.dataBytes ?? 0,
          cacheBytes: stats?.cacheBytes ?? 0,
          safety: classification.safety,
          safetyNote: classification.note,
          vendorGroup: classification.vendorGroup,
        ),
      );
    }

    for (final entry in userPkgs.entries) {
      addPackage(
        entry.key,
        apkPath: entry.value,
        isSystem: false,
        isUninstalledForUser: false,
      );
    }
    for (final entry in systemPkgs.entries) {
      if (userPkgs.containsKey(entry.key)) continue;
      addPackage(
        entry.key,
        apkPath: entry.value,
        isSystem: true,
        isUninstalledForUser: false,
      );
    }
    for (final pkg in uninstalledSystemPkgs) {
      if (userPkgs.containsKey(pkg) || systemPkgs.containsKey(pkg)) continue;
      addPackage(
        pkg,
        apkPath: '',
        isSystem: true,
        isUninstalledForUser: true,
      );
    }

    apps.sort((a, b) => b.totalBytes.compareTo(a.totalBytes));
    return apps;
  }

  @override
  Future<void> uninstallApp(String deviceId, MobileAppInfo app) async {
    _assertSafePackage(app.packageName);
    if (app.isLocked) {
      throw MobileCleanerException(
        'Từ chối gỡ gói lõi hệ thống ${app.packageName} để tránh lỗi khởi '
        'động thiết bị.',
      );
    }
    await DeviceRunLock.run(() async {
      final AdbProcessResult result;
      if (app.isSystem) {
        result = await shell.shell(
          deviceId,
          'pm uninstall -k --user 0 ${quotePosixArg(app.packageName)}',
          timeout: const Duration(seconds: 60),
        );
      } else {
        result = await shell.runForDevice(
          deviceId,
          ['uninstall', app.packageName],
          timeout: const Duration(seconds: 60),
        );
      }
      final out = result.output;
      if (!result.ok || out.toLowerCase().contains('failure')) {
        throw MobileCleanerException(
          'Gỡ ${app.packageName} thất bại: ${_tail(out)}',
        );
      }
    });
  }

  @override
  Future<void> disableApp(String deviceId, MobileAppInfo app) async {
    _assertSafePackage(app.packageName);
    if (app.isLocked) {
      throw MobileCleanerException(
        'Từ chối tắt gói lõi hệ thống ${app.packageName}.',
      );
    }
    await DeviceRunLock.run(() async {
      final result = await shell.shell(
        deviceId,
        'pm disable-user --user 0 ${quotePosixArg(app.packageName)}',
        timeout: const Duration(seconds: 30),
      );
      if (!result.ok || result.output.toLowerCase().contains('exception')) {
        throw MobileCleanerException(
          'Tắt ${app.packageName} thất bại: ${_tail(result.output)}',
        );
      }
    });
  }

  @override
  Future<void> restoreApp(String deviceId, MobileAppInfo app) async {
    _assertSafePackage(app.packageName);
    await DeviceRunLock.run(() async {
      final cmd = app.isUninstalledForUser
          ? 'cmd package install-existing ${quotePosixArg(app.packageName)}'
          : 'pm enable ${quotePosixArg(app.packageName)}';
      final result = await shell.shell(
        deviceId,
        cmd,
        timeout: const Duration(seconds: 30),
      );
      final out = result.output;
      if (!result.ok || out.toLowerCase().contains('failed')) {
        throw MobileCleanerException(
          'Khôi phục ${app.packageName} thất bại: ${_tail(out)}',
        );
      }
    });
  }

  @override
  Future<void> clearAppData(String deviceId, MobileAppInfo app) async {
    _assertSafePackage(app.packageName);
    if (app.isLocked) {
      throw MobileCleanerException(
        'Từ chối xoá dữ liệu gói lõi hệ thống ${app.packageName}.',
      );
    }
    await DeviceRunLock.run(() async {
      final result = await shell.shell(
        deviceId,
        'pm clear ${quotePosixArg(app.packageName)}',
        timeout: const Duration(seconds: 30),
      );
      if (!result.ok || result.output.toLowerCase().contains('failed')) {
        throw MobileCleanerException(
          'Xoá dữ liệu ${app.packageName} thất bại: ${_tail(result.output)}',
        );
      }
    });
  }

  @override
  Future<int> trimAllAppCaches(String deviceId) async {
    return DeviceRunLock.run(() async {
      final before = await storageUsage(deviceId);
      // Request Android's PackageManager to reclaim temporary caches across all
      // apps without logging the user out or deleting user data.
      final result = await shell.shell(
        deviceId,
        'pm trim-caches 999999999999 2>/dev/null || pm trim-caches 100G',
        timeout: const Duration(seconds: 60),
      );
      if (!result.ok && result.exitCode != 0) {
        throw MobileCleanerException(
          'Cắt giảm cache ứng dụng thất bại: ${_tail(result.output)}',
        );
      }
      final after = await storageUsage(deviceId);
      final gained = after.free - before.free;
      return gained > 0 ? gained : 0;
    });
  }

  @override
  Future<List<String>> backupAppApks(
    String deviceId,
    String packageName,
    String localDestDir,
  ) async {
    _assertSafePackage(packageName);
    final pathRes = await shell.shell(
      deviceId,
      'pm path ${quotePosixArg(packageName)}',
      timeout: const Duration(seconds: 20),
    );
    final remoteApks = parsePmPaths(pathRes.stdout);
    if (remoteApks.isEmpty) {
      throw MobileCleanerException(
        'Không tìm thấy đường dẫn APK của $packageName trên thiết bị.',
      );
    }
    final targetDir = Directory(p.join(localDestDir, packageName));
    await targetDir.create(recursive: true);

    final written = <String>[];
    for (final remoteApk in remoteApks) {
      final fileName = p.posix.basename(remoteApk);
      final localFile = p.join(targetDir.path, fileName);
      final pullRes = await shell.pull(
        deviceId,
        remoteApk,
        localFile,
        timeout: const Duration(minutes: 5),
      );
      if (!pullRes.ok || !File(localFile).existsSync()) {
        throw MobileCleanerException(
          'Sao lưu APK $packageName thất bại: ${_tail(pullRes.output)}',
        );
      }
      written.add(localFile);
    }
    return written;
  }

  // --------------------------------------------------------- storage scan

  @override
  Future<MobileFilesScanResult> scanStorage(
    String deviceId, {
    required bool Function() isCancelled,
    void Function(String phase)? onPhase,
  }) async {
    onPhase?.call('Quét tệp tin, hình ảnh, video & file lớn …');
    // Fast single-command scan using Android toybox `find` + `stat -c`.
    final scanRes = await shell.shell(
      deviceId,
      "find $androidStorageRoot -maxdepth 8 -type f "
      "-exec stat -c '%s\t%Y\t%n' {} + 2>/dev/null",
      timeout: const Duration(minutes: 3),
    );
    if (scanRes.missingExecutable) {
      throw MobileCleanerException(toolchainInstallHint);
    }
    if (isCancelled()) return MobileFilesScanResult.empty;

    var files = parseStatFileLines(scanRes.stdout);

    // Fallback for older ROMs where `-exec ... +` or `stat -c` behaves
    // differently: try `toybox stat` with `\;`.
    if (files.isEmpty && scanRes.stdout.trim().isEmpty) {
      final fallbackRes = await shell.shell(
        deviceId,
        "find $androidStorageRoot -maxdepth 6 -type f "
        r"-exec toybox stat -c '%s	%Y	%n' {} \; 2>/dev/null",
        timeout: const Duration(minutes: 3),
      );
      if (isCancelled()) return MobileFilesScanResult.empty;
      files = parseStatFileLines(fallbackRes.stdout);
    }

    onPhase?.call('Tìm thư mục rỗng …');
    final emptyRes = await shell.shell(
      deviceId,
      'find $androidStorageRoot -maxdepth 6 -type d -empty 2>/dev/null',
      timeout: const Duration(seconds: 45),
    );
    if (isCancelled()) return MobileFilesScanResult.empty;

    final emptyDirs = <String>[];
    for (final raw in emptyRes.stdout.split('\n')) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final canonical = canonicalizeAndroidPath(trimmed);
      if (isAndroidPathAllowed(canonical)) {
        emptyDirs.add(canonical);
      }
    }
    // Sort deepest-first so nested empty folders can be removed cleanly.
    emptyDirs.sort(
      (a, b) => b.split('/').length.compareTo(a.split('/').length),
    );

    return MobileFilesScanResult(
      files: files,
      emptyDirs: emptyDirs,
      scannedAt: DateTime.now(),
    );
  }

  // ------------------------------------------------ hash, pull & delete

  @override
  Future<Map<String, String>> hashRemoteFiles(
    String deviceId,
    List<String> remotePaths,
  ) async {
    final valid = <String>[];
    for (final raw in remotePaths) {
      final canonical = canonicalizeAndroidPath(raw);
      if (p.posix.isWithin(androidStorageRoot, canonical) &&
          !canonical.contains('\x00') &&
          !canonical.contains('\n') &&
          !canonical.contains('\r')) {
        valid.add(canonical);
      }
    }
    if (valid.isEmpty) return const {};

    final hashes = <String, String>{};
    // Batch ~30 paths per shell invocation to compute hashes on the phone CPU
    // without transferring image bytes over USB/Wi-Fi.
    const batchSize = 30;
    for (var i = 0; i < valid.length; i += batchSize) {
      final chunk = valid.sublist(
        i,
        i + batchSize > valid.length ? valid.length : i + batchSize,
      );
      final quoted = chunk.map(quotePosixArg).join(' ');
      var res = await shell.shell(
        deviceId,
        'md5sum -- $quoted 2>/dev/null',
        timeout: const Duration(seconds: 90),
      );
      var parsed = parseFileHashes(res.stdout);
      if (parsed.isEmpty) {
        res = await shell.shell(
          deviceId,
          'sha256sum -- $quoted 2>/dev/null',
          timeout: const Duration(seconds: 90),
        );
        parsed = parseFileHashes(res.stdout);
      }
      hashes.addAll(parsed);
    }
    return hashes;
  }

  @override
  Future<String> pullFile(
    String deviceId,
    String remotePath,
    String localDestPath,
  ) async {
    final canonical = canonicalizeAndroidPath(remotePath);
    if (!p.posix.isWithin(androidStorageRoot, canonical)) {
      throw MobileCleanerException(
        'Đường dẫn sao lưu không hợp lệ: $remotePath',
      );
    }
    final parent = Directory(p.dirname(localDestPath));
    if (!parent.existsSync()) {
      await parent.create(recursive: true);
    }
    final result = await shell.pull(
      deviceId,
      canonical,
      localDestPath,
      timeout: const Duration(minutes: 10),
    );
    final file = File(localDestPath);
    if (!result.ok || !file.existsSync()) {
      throw MobileCleanerException(
        'Sao lưu thất bại (${p.posix.basename(canonical)}): '
        '${_tail(result.output)}',
      );
    }
    return localDestPath;
  }

  @override
  Future<({List<String> deleted, List<String> errors})> deleteRemotePaths(
    String deviceId,
    List<String> remotePaths, {
    bool notifyMediaStore = true,
  }) async {
    final allowed = <String>[];
    final errors = <String>[];

    for (final raw in remotePaths) {
      final canonical = canonicalizeAndroidPath(raw);
      if (!isAndroidPathAllowed(canonical)) {
        errors.add('Từ chối xoá đường dẫn được bảo vệ: $raw');
        continue;
      }
      allowed.add(canonical);
    }
    if (allowed.isEmpty) return (deleted: const <String>[], errors: errors);

    final deleted = <String>[];
    await DeviceRunLock.run(() async {
      // Batch deletions (~35 paths per shell call) to stay fast while well
      // under Android's ARG_MAX command length limit.
      const batchSize = 35;
      for (var i = 0; i < allowed.length; i += batchSize) {
        final chunk = allowed.sublist(
          i,
          i + batchSize > allowed.length ? allowed.length : i + batchSize,
        );
        final quoted = chunk.map(quotePosixArg).join(' ');
        final res = await shell.shell(
          deviceId,
          'rm -f -- $quoted',
          timeout: const Duration(seconds: 60),
        );
        if (res.ok) {
          deleted.addAll(chunk);
        } else {
          // Retry one-by-one so one locked file never blocks the rest.
          for (final single in chunk) {
            final one = await shell.shell(
              deviceId,
              'rm -f -- ${quotePosixArg(single)}',
              timeout: const Duration(seconds: 15),
            );
            if (one.ok) {
              deleted.add(single);
            } else {
              errors.add(
                'Không xoá được ${p.posix.basename(single)}: '
                '${_tail(one.output)}',
              );
            }
          }
        }
      }

      if (notifyMediaStore && deleted.isNotEmpty) {
        // Trigger a best-effort MediaStore refresh on the affected parent
        // folders so removed photos/videos disappear cleanly from Gallery.
        final parentDirs = {for (final path in deleted) p.posix.dirname(path)};
        for (final dir in parentDirs.take(12)) {
          await shell.shell(
            deviceId,
            'content call --uri content://media/external/file '
            '--method scan_file --arg ${quotePosixArg(dir)} >/dev/null 2>&1 || true',
            timeout: const Duration(seconds: 10),
          );
        }
      }
    });

    return (deleted: deleted, errors: errors);
  }

  @override
  Future<({List<String> deleted, List<String> errors})> deleteEmptyDirectories(
    String deviceId,
    List<String> dirPaths,
  ) async {
    final allowed = <String>[];
    final errors = <String>[];
    for (final raw in dirPaths) {
      final canonical = canonicalizeAndroidPath(raw);
      if (!isAndroidPathAllowed(canonical)) {
        errors.add('Từ chối xoá thư mục được bảo vệ: $raw');
        continue;
      }
      allowed.add(canonical);
    }
    if (allowed.isEmpty) return (deleted: const <String>[], errors: errors);

    // Deepest first so removing a leaf unlocks its empty parent safely.
    allowed.sort(
      (a, b) => b.split('/').length.compareTo(a.split('/').length),
    );

    final deleted = <String>[];
    await DeviceRunLock.run(() async {
      // `rmdir` is intentionally non-recursive: if any file was created inside
      // between scan and clean, Android refuses to remove it.
      for (final dir in allowed) {
        final res = await shell.shell(
          deviceId,
          'rmdir -- ${quotePosixArg(dir)} 2>/dev/null',
          timeout: const Duration(seconds: 10),
        );
        if (res.ok) {
          deleted.add(dir);
        }
      }
    });

    return (deleted: deleted, errors: errors);
  }

  // -------------------------------------------------------------- helpers

  void _assertSafePackage(String packageName) {
    if (!isValidAndroidPackageName(packageName)) {
      throw MobileCleanerException('Tên gói ứng dụng không hợp lệ: $packageName');
    }
  }

  static String _tail(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 'lỗi không xác định';
    return trimmed.length > 300
        ? trimmed.substring(trimmed.length - 300)
        : trimmed;
  }
}
