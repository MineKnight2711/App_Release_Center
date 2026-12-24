import 'package:path/path.dart' as p;

import '../../disk_cleaner/models/cleaner_item.dart';
import '../models/auto_clean_rule.dart';
import '../models/mobile_device.dart';
import '../models/mobile_file_entry.dart';

/// Standard Android folders under `/storage/emulated/0` that the cleaner may
/// scan inside, but must NEVER delete themselves (neither as files nor empty
/// dirs).
final Set<String> protectedAndroidDirs = {
  androidStorageRoot,
  for (final rel in const [
    'DCIM',
    'DCIM/Camera',
    'Pictures',
    'Movies',
    'Download',
    'Documents',
    'Music',
    'Android',
    'Android/data',
    'Android/obb',
    'Android/media',
    'Alarms',
    'Ringtones',
    'Notifications',
    'Podcasts',
    'Audiobooks',
    'Recordings',
  ])
    '$androidStorageRoot/$rel',
};

/// Canonicalizes `/sdcard/...` and normalizes POSIX slashes.
String canonicalizeAndroidPath(String rawPath) {
  var path = rawPath.trim().replaceAll('\\', '/');
  if (path == '/sdcard' || path == '/sdcard/') {
    return androidStorageRoot;
  }
  if (path.startsWith('/sdcard/')) {
    path = '$androidStorageRoot/${path.substring('/sdcard/'.length)}';
  }
  if (path == '/storage/self/primary' || path == '/storage/self/primary/') {
    return androidStorageRoot;
  }
  if (path.startsWith('/storage/self/primary/')) {
    path =
        '$androidStorageRoot/${path.substring('/storage/self/primary/'.length)}';
  }
  return p.posix.normalize(path);
}

/// Single security gate for every remote file/folder deletion on Android.
///
/// Rejects control characters, traversal outside `/storage/emulated/0`, and
/// any protected top-level Android directory itself.
bool isAndroidPathAllowed(String rawPath) {
  if (rawPath.isEmpty ||
      rawPath.contains('\x00') ||
      rawPath.contains('\n') ||
      rawPath.contains('\r')) {
    return false;
  }
  final normalized = canonicalizeAndroidPath(rawPath);
  if (!p.posix.isWithin(androidStorageRoot, normalized)) {
    return false;
  }
  return !protectedAndroidDirs.contains(normalized);
}

/// Safely single-quotes an argument for Android `/system/bin/sh`.
String quotePosixArg(String value) {
  if (value.contains('\x00') || value.contains('\n') || value.contains('\r')) {
    throw ArgumentError('Đường dẫn chứa ký tự điều khiển không hợp lệ.');
  }
  return "'${value.replaceAll("'", "'\\''")}'";
}

/// Validates an Android application package name before passing to `pm`.
bool isValidAndroidPackageName(String packageName) {
  return RegExp(r'^[a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+$').hasMatch(packageName) ||
      packageName == 'android';
}

/// Validates a host:port string for `adb pair` / `adb connect`.
bool isValidHostPort(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty ||
      trimmed.contains(RegExp(r'[\s\x00\n\r;|&`$()]'))) {
    return false;
  }
  final match = RegExp(r'^(\[?[a-zA-Z0-9._:-]+\]?):(\d{1,5})$').firstMatch(trimmed);
  if (match == null) return false;
  final port = int.tryParse(match.group(2)!);
  return port != null && port > 0 && port <= 65535;
}

/// Parses `adb devices -l` into [MobileDevice] records.
List<MobileDevice> parseAdbDevices(String output) {
  final devices = <MobileDevice>[];
  for (final rawLine in output.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty ||
        line.startsWith('List of devices') ||
        line.startsWith('* daemon')) {
      continue;
    }
    final tokens = line.split(RegExp(r'\s+'));
    if (tokens.length < 2) continue;
    final serial = tokens[0];
    final stateRaw = tokens[1];
    final state = switch (stateRaw) {
      'device' => MobileDeviceState.ready,
      'unauthorized' => MobileDeviceState.unauthorized,
      'offline' => MobileDeviceState.offline,
      _ => MobileDeviceState.unknown,
    };

    final attrs = <String, String>{};
    for (final token in tokens.skip(2)) {
      final idx = token.indexOf(':');
      if (idx > 0) {
        attrs[token.substring(0, idx)] = token.substring(idx + 1);
      }
    }

    final connectionType = _detectConnectionType(serial, attrs);
    devices.add(
      MobileDevice(
        id: serial,
        platform: MobilePlatform.android,
        state: state,
        connectionType: connectionType,
        model: attrs['model'] ?? '',
        product: attrs['product'] ?? '',
        transportId: attrs['transport_id'] ?? '',
      ),
    );
  }
  return devices;
}

MobileConnectionType _detectConnectionType(
  String serial,
  Map<String, String> attrs,
) {
  if (serial.startsWith('emulator-')) return MobileConnectionType.emulator;
  if (serial.contains('._adb-tls-connect._tcp') ||
      serial.contains('._adb._tcp') ||
      RegExp(r'^\d{1,3}(\.\d{1,3}){3}:\d+$').hasMatch(serial) ||
      RegExp(r'^\[[0-9a-fA-F:]+\]:\d+$').hasMatch(serial)) {
    return MobileConnectionType.wifi;
  }
  if (attrs.containsKey('usb')) return MobileConnectionType.usb;
  return MobileConnectionType.usb;
}

/// Parses `getprop` lines `[key]: [value]`.
Map<String, String> parseGetprop(String output) {
  final map = <String, String>{};
  for (final match in RegExp(
    r'^\[([^\]]+)\]:\s*\[(.*)\]\s*$',
    multiLine: true,
  ).allMatches(output)) {
    map[match.group(1)!] = match.group(2)!;
  }
  return map;
}

/// Parses `df -k` output on Android, handling wrapped two-line filesystem rows.
DeviceStorageUsage parseDfKilobytes(String output) {
  final rawLines = output
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (rawLines.isEmpty) return DeviceStorageUsage.empty;

  final rows = <List<String>>[];
  List<String>? pending;

  for (final line in rawLines) {
    if (line.startsWith('Filesystem') || line.startsWith('df:')) continue;
    final parts = line.split(RegExp(r'\s+'));
    if (pending != null) {
      rows.add([...pending, ...parts]);
      pending = null;
      continue;
    }
    if (parts.length == 1) {
      pending = parts;
      continue;
    }
    rows.add(parts);
  }

  DeviceStorageUsage? best;
  var bestScore = -1;

  for (final cols in rows) {
    if (cols.length < 6) continue;
    final totalKb = int.tryParse(cols[1]);
    final usedKb = int.tryParse(cols[2]);
    final availKb = int.tryParse(cols[3]);
    if (totalKb == null || usedKb == null || availKb == null || totalKb <= 0) {
      continue;
    }
    final mount = cols.last;
    final score = switch (mount) {
      '/storage/emulated/0' || '/storage/emulated' => 3,
      '/data' => 2,
      '/sdcard' => 2,
      _ => 1,
    };
    final candidate = DeviceStorageUsage(
      total: totalKb * 1024,
      used: usedKb * 1024,
      free: availKb * 1024,
    );
    if (score > bestScore ||
        (score == bestScore && candidate.total > (best?.total ?? 0))) {
      best = candidate;
      bestScore = score;
    }
  }

  return best ?? DeviceStorageUsage.empty;
}

/// Parses `pm list packages -f` output into `packageName -> apkPath`.
/// Splits on the LAST `=` so paths containing `=` are never truncated.
Map<String, String> parsePmPackagesWithPaths(String output) {
  final result = <String, String>{};
  for (final rawLine in output.split('\n')) {
    final line = rawLine.trim();
    if (!line.startsWith('package:')) continue;
    final body = line.substring('package:'.length);
    final eq = body.lastIndexOf('=');
    if (eq > 0 && eq < body.length - 1) {
      final apkPath = body.substring(0, eq).trim();
      final pkg = body.substring(eq + 1).trim();
      if (pkg.isNotEmpty) result[pkg] = apkPath;
    } else if (body.trim().isNotEmpty) {
      result[body.trim()] = '';
    }
  }
  return result;
}

/// Parses `pm list packages` (without `-f`) into a set of package names.
Set<String> parsePmPackageNames(String output) {
  final result = <String>{};
  for (final rawLine in output.split('\n')) {
    final line = rawLine.trim();
    if (!line.startsWith('package:')) continue;
    final pkg = line.substring('package:'.length).trim();
    if (pkg.isNotEmpty) result.add(pkg);
  }
  return result;
}

/// Per-package storage breakdown parsed from `dumpsys diskstats`.
class PackageDiskStats {
  const PackageDiskStats({
    this.codeBytes = 0,
    this.dataBytes = 0,
    this.cacheBytes = 0,
  });

  final int codeBytes;
  final int dataBytes;
  final int cacheBytes;
}

/// Parses `dumpsys diskstats` arrays (`Package Names`, `App Sizes`,
/// `App Data Sizes`, `Cache Sizes`) in a single pass.
Map<String, PackageDiskStats> parseDumpsysDiskstats(String output) {
  List<String> extractStrings(String label) {
    final match = RegExp(
      '^\\s*$label:\\s*\\[(.*)\\]\\s*\$',
      multiLine: true,
    ).firstMatch(output);
    if (match == null) return const [];
    final inner = match.group(1)!.trim();
    if (inner.isEmpty) return const [];
    return inner
        .split(',')
        .map((s) => s.trim().replaceAll('"', '').replaceAll("'", ''))
        .toList(growable: false);
  }

  List<int> extractInts(String label) {
    final match = RegExp(
      '^\\s*$label:\\s*\\[(.*)\\]\\s*\$',
      multiLine: true,
    ).firstMatch(output);
    if (match == null) return const [];
    final inner = match.group(1)!.trim();
    if (inner.isEmpty) return const [];
    return inner
        .split(',')
        .map((s) => int.tryParse(s.trim()) ?? 0)
        .toList(growable: false);
  }

  final names = extractStrings('Package Names');
  if (names.isEmpty) return const {};
  final appSizes = extractInts('App Sizes');
  final dataSizes = extractInts('App Data Sizes');
  final cacheSizes = extractInts('Cache Sizes');

  final result = <String, PackageDiskStats>{};
  for (var i = 0; i < names.length; i++) {
    final pkg = names[i];
    if (pkg.isEmpty) continue;
    result[pkg] = PackageDiskStats(
      codeBytes: i < appSizes.length ? appSizes[i] : 0,
      dataBytes: i < dataSizes.length ? dataSizes[i] : 0,
      cacheBytes: i < cacheSizes.length ? cacheSizes[i] : 0,
    );
  }
  return result;
}

/// Lightweight per-package metadata extracted from `dumpsys package packages`.
class DumpsysPackageMeta {
  const DumpsysPackageMeta({
    this.versionName = '',
    this.installerPackage = '',
    this.nonLocalizedLabel = '',
    this.isSystem = false,
    this.isUpdatedSystemApp = false,
  });

  final String versionName;
  final String installerPackage;
  final String nonLocalizedLabel;
  final bool isSystem;
  final bool isUpdatedSystemApp;
}

/// Single-pass parser for `dumpsys package packages` output.
Map<String, DumpsysPackageMeta> parseDumpsysPackagesMetadata(String output) {
  final result = <String, DumpsysPackageMeta>{};
  String? currentPkg;
  var versionName = '';
  var installer = '';
  var label = '';
  var isSystem = false;
  var isUpdatedSystem = false;

  void flush() {
    final pkg = currentPkg;
    if (pkg == null) return;
    result[pkg] = DumpsysPackageMeta(
      versionName: versionName,
      installerPackage: installer,
      nonLocalizedLabel: label,
      isSystem: isSystem,
      isUpdatedSystemApp: isUpdatedSystem,
    );
  }

  for (final rawLine in output.split('\n')) {
    final line = rawLine.trim();
    if (line.startsWith('Package [') && line.contains(']')) {
      flush();
      final end = line.indexOf(']');
      currentPkg = line.substring('Package ['.length, end).trim();
      versionName = '';
      installer = '';
      label = '';
      isSystem = false;
      isUpdatedSystem = false;
      continue;
    }
    if (currentPkg == null) continue;
    if (line.startsWith('versionName=')) {
      versionName = line.substring('versionName='.length).trim();
    } else if (line.startsWith('installerPackageName=')) {
      final val = line.substring('installerPackageName='.length).trim();
      if (val != 'null') installer = val;
    } else if (line.startsWith('nonLocalizedLabel=')) {
      final val = line.substring('nonLocalizedLabel='.length).trim();
      if (val != 'null' && val.isNotEmpty) label = val;
    } else if (line.startsWith('pkgFlags=[') || line.startsWith('flags=[')) {
      if (line.contains(' SYSTEM ') || line.contains('[ SYSTEM')) {
        isSystem = true;
      }
      if (line.contains('UPDATED_SYSTEM_APP')) {
        isSystem = true;
        isUpdatedSystem = true;
      }
    }
  }
  flush();
  return result;
}

/// Parses `stat -c '%s\t%Y\t%n'` lines into classified [MobileFileEntry] rows.
List<MobileFileEntry> parseStatFileLines(String output) {
  final files = <MobileFileEntry>[];
  for (final rawLine in output.split('\n')) {
    final line = rawLine.endsWith('\r')
        ? rawLine.substring(0, rawLine.length - 1)
        : rawLine;
    if (line.isEmpty) continue;
    final firstTab = line.indexOf('\t');
    if (firstTab <= 0) continue;
    final secondTab = line.indexOf('\t', firstTab + 1);
    if (secondTab <= firstTab + 1) continue;

    final size = int.tryParse(line.substring(0, firstTab).trim());
    final epochSec = int.tryParse(
      line.substring(firstTab + 1, secondTab).trim(),
    );
    final rawPath = line.substring(secondTab + 1);
    if (size == null || epochSec == null || rawPath.isEmpty) continue;

    final canonical = canonicalizeAndroidPath(rawPath);
    if (!p.posix.isWithin(androidStorageRoot, canonical)) continue;

    files.add(
      classifyAndroidFile(
        canonical,
        size,
        DateTime.fromMillisecondsSinceEpoch(epochSec * 1000),
      ),
    );
  }
  return files;
}

/// Parses `stat -c '%s\t%n'` output for APK file size fallback when `diskstats`
/// omits package arrays on certain ROMs.
Map<String, int> parseStatSizeMap(String output) {
  final sizes = <String, int>{};
  for (final rawLine in output.split('\n')) {
    final line = rawLine.trimRight();
    final tab = line.indexOf('\t');
    if (tab <= 0) continue;
    final size = int.tryParse(line.substring(0, tab).trim());
    final path = line.substring(tab + 1);
    if (size != null && path.isNotEmpty) {
      sizes[path] = size;
    }
  }
  return sizes;
}

/// Parses `md5sum` or `sha256sum` output (`<hex>  <path>` or `<hex> *<path>`)
/// into `canonicalRemotePath -> lowercaseHexDigest`.
Map<String, String> parseFileHashes(String output) {
  final hashes = <String, String>{};
  final linePattern = RegExp(r'^([0-9a-fA-F]{32,64})\s+\*?(.+)$');
  for (final rawLine in output.split('\n')) {
    final line = rawLine.endsWith('\r')
        ? rawLine.substring(0, rawLine.length - 1)
        : rawLine;
    if (line.isEmpty) continue;
    final match = linePattern.firstMatch(line);
    if (match == null) continue;
    final digest = match.group(1)!.toLowerCase();
    final rawPath = match.group(2)!;
    if (rawPath.isEmpty) continue;
    hashes[canonicalizeAndroidPath(rawPath)] = digest;
  }
  return hashes;
}

/// Parses `pm path <pkg>` output into APK file paths (base + splits).
List<String> parsePmPaths(String output) {
  final paths = <String>[];
  for (final rawLine in output.split('\n')) {
    final line = rawLine.trim();
    if (!line.startsWith('package:')) continue;
    final path = line.substring('package:'.length).trim();
    if (path.isNotEmpty) paths.add(path);
  }
  return paths;
}

/// Extracts the device's LAN IPv4 address from `ip -f inet addr show wlan0` or
/// `ip route`.
String? parseWifiIpv4(String output) {
  // Prefer `inet <ip>/prefix` from `ip addr show wlan0`.
  for (final match in RegExp(
    r'\binet\s+(\d{1,3}(?:\.\d{1,3}){3})/\d+',
  ).allMatches(output)) {
    final ip = match.group(1)!;
    if (!ip.startsWith('127.') && ip != '0.0.0.0') return ip;
  }
  // Fallback to `src <ip>` from `ip route`.
  for (final match in RegExp(
    r'\bsrc\s+(\d{1,3}(?:\.\d{1,3}){3})\b',
  ).allMatches(output)) {
    final ip = match.group(1)!;
    if (!ip.startsWith('127.') && ip != '0.0.0.0') return ip;
  }
  return null;
}

const _imageExts = {
  'jpg',
  'jpeg',
  'png',
  'webp',
  'heic',
  'heif',
  'gif',
  'bmp',
  'dng',
  'raw',
  'avif',
};

const _videoExts = {
  'mp4',
  'mkv',
  'mov',
  'avi',
  'webm',
  '3gp',
  'm4v',
  'ts',
  'flv',
  'wmv',
};

const _audioExts = {
  'mp3',
  'm4a',
  'wav',
  'flac',
  'ogg',
  'aac',
  'opus',
  'amr',
  'wma',
};

const _docExts = {
  'pdf',
  'doc',
  'docx',
  'xls',
  'xlsx',
  'ppt',
  'pptx',
  'txt',
  'csv',
  'epub',
  'md',
  'rtf',
  'odt',
  'json',
  'xml',
};

const _archiveExts = {'zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz', 'tgz'};

const _apkExts = {'apk', 'apks', 'xapk'};

const _tempExts = {'tmp', 'temp', 'log', 'bak', 'chk', 'dmp', 'part', 'crdownload'};

/// Classifies one file on `/storage/emulated/0` into category, media source,
/// safety tier, and optional 1-click auto-clean rule.
MobileFileEntry classifyAndroidFile(
  String canonicalPath,
  int sizeBytes,
  DateTime modifiedAt,
) {
  final name = p.posix.basename(canonicalPath);
  final parentDir = p.posix.dirname(canonicalPath);
  final rawExt = p.posix.extension(name);
  final ext = rawExt.startsWith('.') ? rawExt.substring(1).toLowerCase() : '';
  final lowerPath = canonicalPath.toLowerCase();
  final lowerName = name.toLowerCase();

  // 1. Thumbnail caches (safe junk)
  if (lowerPath.contains('/.thumbnails/') ||
      lowerName.startsWith('.thumbdata')) {
    return MobileFileEntry(
      path: canonicalPath,
      name: name,
      parentDir: parentDir,
      extension: ext,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      category: MobileFileCategory.junk,
      source: MobileMediaSource.thumbnails,
      safety: CleanerSafety.safe,
      note: 'Cache ảnh thu nhỏ — hệ thống tự tạo lại khi mở thư viện.',
      junkRuleKind: AutoCleanRuleKind.thumbnailCaches,
    );
  }

  // 2. Gallery / system trash files (safe junk)
  if (lowerName.startsWith('.trashed-') ||
      lowerPath.contains('/.trash/') ||
      lowerPath.contains('/.trashbin/') ||
      lowerPath.contains('/.recycle/')) {
    return MobileFileEntry(
      path: canonicalPath,
      name: name,
      parentDir: parentDir,
      extension: ext,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      category: MobileFileCategory.junk,
      source: MobileMediaSource.trash,
      safety: CleanerSafety.safe,
      note: 'Tệp nằm trong thùng rác tạm của điện thoại.',
      junkRuleKind: AutoCleanRuleKind.trashFiles,
    );
  }

  // 3. App external cache (`Android/data/<pkg>/cache/...`)
  if (lowerPath.contains('/android/data/') &&
      (lowerPath.contains('/cache/') || lowerPath.contains('/code_cache/'))) {
    return MobileFileEntry(
      path: canonicalPath,
      name: name,
      parentDir: parentDir,
      extension: ext,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      category: MobileFileCategory.junk,
      source: MobileMediaSource.appCache,
      safety: CleanerSafety.safe,
      note: 'Cache ngoài của ứng dụng trong Android/data.',
      junkRuleKind: AutoCleanRuleKind.appExternalCaches,
    );
  }

  // 4. Temp & log files (safe junk)
  if (_tempExts.contains(ext) ||
      lowerName.endsWith('.log.1') ||
      lowerName.endsWith('.log.gz')) {
    return MobileFileEntry(
      path: canonicalPath,
      name: name,
      parentDir: parentDir,
      extension: ext,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      category: MobileFileCategory.junk,
      source: _detectMediaSource(lowerPath),
      safety: CleanerSafety.safe,
      note: 'Tệp tạm / nhật ký còn sót lại.',
      junkRuleKind: AutoCleanRuleKind.tempAndLogs,
    );
  }

  final source = _detectMediaSource(lowerPath);

  // 5. APK / XAPK installers
  if (_apkExts.contains(ext)) {
    return MobileFileEntry(
      path: canonicalPath,
      name: name,
      parentDir: parentDir,
      extension: ext,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      category: MobileFileCategory.apk,
      source: source,
      safety: CleanerSafety.safe,
      note: 'Bộ cài ứng dụng — có thể xoá nếu đã cài xong.',
      junkRuleKind: AutoCleanRuleKind.leftoverApks,
    );
  }

  // 6. Media & general user files
  if (_imageExts.contains(ext)) {
    return MobileFileEntry(
      path: canonicalPath,
      name: name,
      parentDir: parentDir,
      extension: ext,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      category: MobileFileCategory.image,
      source: source,
      safety: CleanerSafety.review,
    );
  }

  if (_videoExts.contains(ext)) {
    return MobileFileEntry(
      path: canonicalPath,
      name: name,
      parentDir: parentDir,
      extension: ext,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      category: MobileFileCategory.video,
      source: source,
      safety: CleanerSafety.review,
    );
  }

  if (_audioExts.contains(ext)) {
    return MobileFileEntry(
      path: canonicalPath,
      name: name,
      parentDir: parentDir,
      extension: ext,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      category: MobileFileCategory.audio,
      source: source,
      safety: CleanerSafety.review,
    );
  }

  if (_docExts.contains(ext)) {
    return MobileFileEntry(
      path: canonicalPath,
      name: name,
      parentDir: parentDir,
      extension: ext,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      category: MobileFileCategory.document,
      source: source,
      safety: CleanerSafety.review,
    );
  }

  if (_archiveExts.contains(ext)) {
    return MobileFileEntry(
      path: canonicalPath,
      name: name,
      parentDir: parentDir,
      extension: ext,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      category: MobileFileCategory.archive,
      source: source,
      safety: CleanerSafety.caution,
    );
  }

  return MobileFileEntry(
    path: canonicalPath,
    name: name,
    parentDir: parentDir,
    extension: ext,
    sizeBytes: sizeBytes,
    modifiedAt: modifiedAt,
    category: MobileFileCategory.other,
    source: source,
    safety: CleanerSafety.review,
  );
}

MobileMediaSource _detectMediaSource(String lowerPath) {
  if (lowerPath.contains('/screenshots/') ||
      lowerPath.contains('/screenshot/')) {
    return MobileMediaSource.screenshots;
  }
  if (lowerPath.contains('/screenrecordings/') ||
      lowerPath.contains('/screenrecorder/') ||
      lowerPath.contains('/screen records/')) {
    return MobileMediaSource.screenRecordings;
  }
  if (lowerPath.contains('/dcim/camera/') || lowerPath.contains('/dcim/')) {
    return MobileMediaSource.camera;
  }
  if (lowerPath.contains('/zalo/') ||
      lowerPath.contains('/telegram/') ||
      lowerPath.contains('/whatsapp/') ||
      lowerPath.contains('/messenger/') ||
      lowerPath.contains('/facebook/') ||
      lowerPath.contains('/instagram/') ||
      lowerPath.contains('/tiktok/') ||
      lowerPath.contains('/viber/')) {
    return MobileMediaSource.messaging;
  }
  if (lowerPath.contains('/download/') || lowerPath.contains('/downloads/')) {
    return MobileMediaSource.downloads;
  }
  return MobileMediaSource.other;
}
