import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/mobile_app_info.dart';
import '../models/mobile_device.dart';
import '../models/mobile_file_entry.dart';
import 'android_bloatware_catalog.dart';
import 'android_shell_parsers.dart';
import 'mobile_cleaner_backend.dart';

/// Native permission & hardware snapshot reported by `AndroidLocalCleanerPlugin`.
class LocalCleanerPermissionStatus {
  const LocalCleanerPermissionStatus({
    this.hasAllFilesAccess = false,
    this.hasUsageStats = false,
    this.sdkInt = 0,
    this.manufacturer = '',
    this.brand = '',
    this.model = '',
    this.osVersion = '',
    this.storageRoot = androidStorageRoot,
    this.ownPackage = '',
  });

  factory LocalCleanerPermissionStatus.fromMap(Map<Object?, Object?> raw) {
    return LocalCleanerPermissionStatus(
      hasAllFilesAccess: raw['hasAllFilesAccess'] == true,
      hasUsageStats: raw['hasUsageStats'] == true,
      sdkInt: (raw['sdkInt'] as num?)?.toInt() ?? 0,
      manufacturer: raw['manufacturer']?.toString() ?? '',
      brand: raw['brand']?.toString() ?? '',
      model: raw['model']?.toString() ?? '',
      osVersion: raw['osVersion']?.toString() ?? '',
      storageRoot: (raw['storageRoot']?.toString().trim().isNotEmpty == true)
          ? raw['storageRoot'].toString().trim()
          : androidStorageRoot,
      ownPackage: raw['ownPackage']?.toString() ?? '',
    );
  }

  final bool hasAllFilesAccess;
  final bool hasUsageStats;
  final int sdkInt;
  final String manufacturer;
  final String brand;
  final String model;
  final String osVersion;
  final String storageRoot;
  final String ownPackage;
}

typedef LocalCleanerChannelInvoker =
    Future<dynamic> Function(String method, [Map<String, Object?>? arguments]);

/// On-device Android implementation of [MobileCleanerBackend].
///
/// Runs directly inside the AMC Android APK via `MethodChannel('amc/local_cleaner')`
/// without requiring ADB or a PC. Uses documented Android APIs (`StatFs`,
/// `MANAGE_EXTERNAL_STORAGE`, `PackageManager`, `StorageStatsManager`,
/// `MediaScannerConnection`, `MediaMetadataRetriever`).
class AndroidLocalCleanerBackend implements MobileCleanerBackend {
  AndroidLocalCleanerBackend({
    LocalCleanerChannelInvoker? invoker,
    bool? isAndroidOverride,
  }) : _invoker = invoker ?? _defaultInvoker,
       _isAndroidOverride = isAndroidOverride;

  static const channelName = 'amc/local_cleaner';
  static const localDeviceId = 'local-android-device';
  static const MethodChannel _channel = MethodChannel(channelName);

  static Future<dynamic> _defaultInvoker(
    String method, [
    Map<String, Object?>? arguments,
  ]) {
    return _channel.invokeMethod<dynamic>(method, arguments);
  }

  final LocalCleanerChannelInvoker _invoker;
  final bool? _isAndroidOverride;

  LocalCleanerPermissionStatus _lastStatus =
      const LocalCleanerPermissionStatus();

  LocalCleanerPermissionStatus get lastStatus => _lastStatus;

  bool get _isAndroid => _isAndroidOverride ?? Platform.isAndroid;

  @override
  MobilePlatform get platform => MobilePlatform.android;

  @override
  Future<bool> isToolchainAvailable() async => _isAndroid;

  @override
  String? get resolvedToolchainPath => _isAndroid ? 'Android Native' : null;

  @override
  String get toolchainInstallHint =>
      'Chế độ dọn trực tiếp trên máy chỉ hoạt động trên ứng dụng AMC Android (APK).';

  /// Reads live storage & usage-stats permissions and device hardware info.
  Future<LocalCleanerPermissionStatus> checkPermissions() async {
    if (!_isAndroid) return const LocalCleanerPermissionStatus();
    final raw = await _invokeMap('permissionStatus');
    _lastStatus = LocalCleanerPermissionStatus.fromMap(raw);
    return _lastStatus;
  }

  /// Opens Android's All Files Access settings (Android 11+) or requests legacy
  /// storage runtime permissions (Android 10 and lower).
  Future<bool> requestAllFilesAccess() async {
    if (!_isAndroid) return false;
    final granted = await _invoker('requestAllFilesAccess');
    await checkPermissions();
    return granted == true || _lastStatus.hasAllFilesAccess;
  }

  /// Opens Usage Access settings so `StorageStatsManager` can inspect exact
  /// code/data/cache sizes per installed app.
  Future<void> openUsageAccessSettings() async {
    if (!_isAndroid) return;
    await _invoker('openUsageAccessSettings');
  }

  /// Opens Android's built-in Storage Manager screen.
  Future<void> openSystemStorageSettings() async {
    if (!_isAndroid) return;
    await _invoker('openStorageSettings');
  }

  /// Opens Android's App Info screen for [packageName] (clear cache/data/disable).
  Future<void> openAppDetailsSettings(String packageName) async {
    if (!_isAndroid || !isValidAndroidPackageName(packageName)) return;
    await _invoker('openAppSettings', {'packageName': packageName});
  }

  /// Extracts a video poster JPEG natively using `MediaMetadataRetriever`.
  Future<String?> generateVideoThumbnail(
    String remotePath,
    String localDestPath,
  ) async {
    if (!_isAndroid) return null;
    final res = await _invoker('videoThumbnail', {
      'videoPath': canonicalizeAndroidPath(remotePath),
      'destPath': localDestPath,
    });
    return res is String && res.isNotEmpty ? res : null;
  }

  /// Maps a canonical `/storage/emulated/0/...` path to this device's real
  /// filesystem path (usually identical on modern Android).
  String resolveLocalPath(String canonicalPath) {
    final normalized = canonicalizeAndroidPath(canonicalPath);
    final root = _lastStatus.storageRoot.trim().replaceAll(RegExp(r'/+$'), '');
    if (root.isEmpty || root == androidStorageRoot) return normalized;
    if (normalized == androidStorageRoot) return root;
    const prefix = '$androidStorageRoot/';
    if (normalized.startsWith(prefix)) {
      return '$root/${normalized.substring(prefix.length)}';
    }
    return normalized;
  }

  @override
  Future<List<MobileDevice>> listDevices() async {
    if (!_isAndroid) return const [];
    final status = await checkPermissions();
    return [
      MobileDevice(
        id: localDeviceId,
        platform: MobilePlatform.android,
        state: status.hasAllFilesAccess
            ? MobileDeviceState.ready
            : MobileDeviceState.unauthorized,
        connectionType: MobileConnectionType.local,
        model: status.model,
        manufacturer: status.manufacturer,
        brand: status.brand,
        osVersion: status.osVersion,
        sdkInt: status.sdkInt > 0 ? status.sdkInt : null,
      ),
    ];
  }

  @override
  Future<DeviceStorageUsage> storageUsage(String deviceId) async {
    if (!_isAndroid) return DeviceStorageUsage.empty;
    final raw = await _invokeMap('storageUsage');
    final total = (raw['total'] as num?)?.toInt() ?? 0;
    final used = (raw['used'] as num?)?.toInt() ?? 0;
    final free = (raw['free'] as num?)?.toInt() ?? 0;
    return DeviceStorageUsage(total: total, used: used, free: free);
  }

  @override
  Future<String> pairWireless(String hostPort, String pairingCode) async {
    throw const MobileCleanerException(
      'Không cần ghép ADB Wi-Fi khi dọn trực tiếp trên điện thoại.',
    );
  }

  @override
  Future<String> connectWireless(String hostPort) async {
    throw const MobileCleanerException(
      'Không cần kết nối ADB Wi-Fi khi dọn trực tiếp trên điện thoại.',
    );
  }

  @override
  Future<void> disconnectWireless(String hostPort) async {}

  @override
  Future<String> enableTcpIpAndConnect(
    String usbDeviceId, {
    int port = 5555,
  }) async {
    throw const MobileCleanerException(
      'Không áp dụng chế độ ADB TCP/IP khi dọn trực tiếp trên điện thoại.',
    );
  }

  @override
  Future<List<MobileAppInfo>> listApps(
    String deviceId, {
    void Function(String phase)? onPhase,
  }) async {
    if (!_isAndroid) return const [];
    onPhase?.call('Đang đọc danh sách ứng dụng trên máy …');
    final rawList = await _invoker('listInstalledApps');
    if (rawList is! List) return const [];

    final apps = <MobileAppInfo>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final pkg = item['packageName']?.toString().trim() ?? '';
      if (pkg.isEmpty) continue;
      final isSystem = item['isSystem'] == true;
      final isUpdatedSystem = item['isUpdatedSystemApp'] == true;
      final isDisabled = item['isDisabled'] == true;
      final rawLabel = item['displayName']?.toString().trim() ?? '';
      final classification = AndroidBloatwareCatalog.classify(
        packageName: pkg,
        isSystem: isSystem,
        nonLocalizedLabel: rawLabel.isEmpty ? null : rawLabel,
      );

      apps.add(
        MobileAppInfo(
          packageName: pkg,
          displayName: rawLabel.isNotEmpty
              ? rawLabel
              : (classification.friendlyName ?? pkg),
          apkPath: item['apkPath']?.toString() ?? '',
          versionName: item['versionName']?.toString() ?? '',
          isSystem: isSystem,
          isUpdatedSystemApp: isUpdatedSystem,
          isDisabled: isDisabled,
          codeBytes: (item['codeBytes'] as num?)?.toInt() ?? 0,
          dataBytes: (item['dataBytes'] as num?)?.toInt() ?? 0,
          cacheBytes: (item['cacheBytes'] as num?)?.toInt() ?? 0,
          safety: classification.safety,
          safetyNote: classification.note,
          vendorGroup: classification.vendorGroup,
        ),
      );
    }
    return apps;
  }

  @override
  Future<MobileFilesScanResult> scanStorage(
    String deviceId, {
    required bool Function() isCancelled,
    void Function(String phase)? onPhase,
  }) async {
    if (!_isAndroid || isCancelled()) return MobileFilesScanResult.empty;
    final status = await checkPermissions();
    if (!status.hasAllFilesAccess) {
      throw const MobileCleanerException(
        'Chưa có quyền truy cập bộ nhớ. Vui lòng cấp quyền "Truy cập tất cả tệp".',
      );
    }

    onPhase?.call('Đang quét bộ nhớ trong điện thoại …');
    final raw = await _invokeMap('scanStorage');
    if (isCancelled()) return MobileFilesScanResult.empty;

    onPhase?.call('Đang phân loại rác, ảnh, video và tệp lớn …');
    final rawFiles = raw['files'] is List ? raw['files'] as List : const [];
    final rawEmptyDirs = raw['emptyDirs'] is List
        ? raw['emptyDirs'] as List
        : const [];

    final files = <MobileFileEntry>[];
    for (final item in rawFiles) {
      if (isCancelled()) return MobileFilesScanResult.empty;
      if (item is! Map) continue;
      final rawPath = item['path']?.toString() ?? '';
      if (rawPath.isEmpty) continue;
      final canonical = canonicalizeAndroidPath(rawPath);
      if (!p.posix.isWithin(androidStorageRoot, canonical)) continue;
      final sizeBytes = (item['sizeBytes'] as num?)?.toInt() ?? 0;
      final modMs = (item['modifiedMs'] as num?)?.toInt() ?? 0;
      final modifiedAt = modMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(modMs)
          : DateTime.fromMillisecondsSinceEpoch(0);
      files.add(classifyAndroidFile(canonical, sizeBytes, modifiedAt));
    }

    final emptyDirs = <String>[
      for (final rawDir in rawEmptyDirs.whereType<String>())
        if (isAndroidPathAllowed(rawDir)) canonicalizeAndroidPath(rawDir),
    ];

    return MobileFilesScanResult(
      files: files,
      emptyDirs: emptyDirs,
      scannedAt: DateTime.now(),
    );
  }

  @override
  Future<void> uninstallApp(String deviceId, MobileAppInfo app) async {
    _assertSafeAppAction(app);
    if (app.packageName == _lastStatus.ownPackage) {
      throw const MobileCleanerException(
        'Không thể tự gỡ ứng dụng AMC khi đang chạy.',
      );
    }
    if (app.isSystem) {
      await openAppDetailsSettings(app.packageName);
      return;
    }
    await _invoker('requestUninstallApp', {'packageName': app.packageName});
  }

  @override
  Future<void> disableApp(String deviceId, MobileAppInfo app) async {
    _assertSafeAppAction(app);
    await openAppDetailsSettings(app.packageName);
  }

  @override
  Future<void> restoreApp(String deviceId, MobileAppInfo app) async {
    if (!isValidAndroidPackageName(app.packageName)) {
      throw MobileCleanerException('Package không hợp lệ: ${app.packageName}');
    }
    await openAppDetailsSettings(app.packageName);
  }

  @override
  Future<void> clearAppData(String deviceId, MobileAppInfo app) async {
    if (!isValidAndroidPackageName(app.packageName)) {
      throw MobileCleanerException('Package không hợp lệ: ${app.packageName}');
    }
    await openAppDetailsSettings(app.packageName);
  }

  @override
  Future<int> trimAllAppCaches(String deviceId) async {
    if (!_isAndroid) return 0;
    final res = await _invoker('trimAppCaches');
    return (res as num?)?.toInt() ?? 0;
  }

  @override
  Future<List<String>> backupAppApks(
    String deviceId,
    String packageName,
    String localDestDir,
  ) async {
    if (!isValidAndroidPackageName(packageName)) {
      throw MobileCleanerException('Package không hợp lệ: $packageName');
    }
    final res = await _invoker('backupAppApks', {
      'packageName': packageName,
      'destDir': localDestDir,
    });
    if (res is List) {
      return res.whereType<String>().toList(growable: false);
    }
    return const [];
  }

  @override
  Future<Map<String, String>> hashRemoteFiles(
    String deviceId,
    List<String> remotePaths,
  ) async {
    if (!_isAndroid || remotePaths.isEmpty) return const {};
    final canonicalPaths = [
      for (final path in remotePaths)
        if (isAndroidPathAllowed(path)) canonicalizeAndroidPath(path),
    ];
    if (canonicalPaths.isEmpty) return const {};
    final raw = await _invokeMap('hashFiles', {'paths': canonicalPaths});
    return {
      for (final entry in raw.entries)
        if (entry.key is String && entry.value is String)
          entry.key! as String: entry.value! as String,
    };
  }

  @override
  Future<String> pullFile(
    String deviceId,
    String remotePath,
    String localDestPath,
  ) async {
    final sourcePath = resolveLocalPath(remotePath);
    final src = File(sourcePath);
    if (!src.existsSync()) {
      throw MobileCleanerException('Không tìm thấy tệp trên máy: $remotePath');
    }
    if (p.normalize(sourcePath) == p.normalize(localDestPath)) {
      return sourcePath;
    }
    final dst = File(localDestPath);
    dst.parent.createSync(recursive: true);
    await src.copy(dst.path);
    return dst.path;
  }

  @override
  Future<({List<String> deleted, List<String> errors})> deleteRemotePaths(
    String deviceId,
    List<String> remotePaths, {
    bool notifyMediaStore = true,
  }) async {
    if (!_isAndroid || remotePaths.isEmpty) {
      return (deleted: const <String>[], errors: const <String>[]);
    }
    final allowed = <String>[];
    final errors = <String>[];
    for (final raw in remotePaths) {
      final canonical = canonicalizeAndroidPath(raw);
      if (!isAndroidPathAllowed(canonical)) {
        errors.add('Từ chối đường dẫn được bảo vệ: $raw');
      } else {
        allowed.add(canonical);
      }
    }
    if (allowed.isEmpty) {
      return (deleted: const <String>[], errors: errors);
    }

    final raw = await _invokeMap('deletePaths', {
      'paths': allowed,
      'notifyMediaStore': notifyMediaStore,
    });
    final deleted = (raw['deleted'] as List?)?.whereType<String>().toList() ??
        const <String>[];
    final nativeErrors =
        (raw['errors'] as List?)?.whereType<String>().toList() ??
        const <String>[];
    return (deleted: deleted, errors: [...errors, ...nativeErrors]);
  }

  @override
  Future<({List<String> deleted, List<String> errors})> deleteEmptyDirectories(
    String deviceId,
    List<String> dirPaths,
  ) async {
    if (!_isAndroid || dirPaths.isEmpty) {
      return (deleted: const <String>[], errors: const <String>[]);
    }
    final allowed = <String>[];
    final errors = <String>[];
    for (final raw in dirPaths) {
      final canonical = canonicalizeAndroidPath(raw);
      if (!isAndroidPathAllowed(canonical)) {
        errors.add('Từ chối thư mục được bảo vệ: $raw');
      } else {
        allowed.add(canonical);
      }
    }
    if (allowed.isEmpty) {
      return (deleted: const <String>[], errors: errors);
    }

    final raw = await _invokeMap('deleteEmptyDirs', {'paths': allowed});
    final deleted = (raw['deleted'] as List?)?.whereType<String>().toList() ??
        const <String>[];
    final nativeErrors =
        (raw['errors'] as List?)?.whereType<String>().toList() ??
        const <String>[];
    return (deleted: deleted, errors: [...errors, ...nativeErrors]);
  }

  void _assertSafeAppAction(MobileAppInfo app) {
    if (app.isLocked) {
      throw MobileCleanerException(
        'Gói lõi hệ thống ${app.packageName} bị khoá để bảo vệ thiết bị.',
      );
    }
    if (!isValidAndroidPackageName(app.packageName)) {
      throw MobileCleanerException('Package không hợp lệ: ${app.packageName}');
    }
  }

  Future<Map<Object?, Object?>> _invokeMap(
    String method, [
    Map<String, Object?>? args,
  ]) async {
    try {
      final res = await _invoker(method, args);
      if (res is Map) return res;
      return const {};
    } on PlatformException catch (e) {
      throw MobileCleanerException(e.message ?? e.code);
    }
  }
}
