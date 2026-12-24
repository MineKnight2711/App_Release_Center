import '../../disk_cleaner/models/cleaner_item.dart';
import 'mobile_file_entry.dart';
import 'photo_triage.dart';

/// Safe rules bundled into the 1-click Auto Clean flow.
enum AutoCleanRuleKind {
  trimAppCaches(
    'Cắt giảm cache toàn bộ ứng dụng',
    'Yêu cầu Android thu hồi cache tạm của tất cả ứng dụng (pm trim-caches). '
        'Không làm mất đăng nhập hay dữ liệu cá nhân.',
  ),
  thumbnailCaches(
    'Cache ảnh thu nhỏ (.thumbnails)',
    'Ảnh thu nhỏ do hệ thống tạo trong DCIM / Pictures / Movies. Tự tạo lại '
        'khi mở thư viện.',
  ),
  trashFiles(
    'Thùng rác & file đã xoá tạm',
    'Các tệp .trashed-* hoặc nằm trong thùng rác tạm của thư viện ảnh.',
  ),
  tempAndLogs(
    'File tạm & nhật ký (.tmp, .log, .bak)',
    'File log lỗi, bản sao tạm còn sót lại trên bộ nhớ trong.',
  ),
  appExternalCaches(
    'Cache ngoài của ứng dụng (Android/data/*/cache)',
    'Thư mục cache nằm trên bộ nhớ chia sẻ do ứng dụng tạo ra.',
  ),
  leftoverApks(
    'Bộ cài APK / XAPK dư thừa',
    'Các file .apk, .apks, .xapk còn lưu trong Download hoặc bộ nhớ trong.',
  ),
  emptyDirs(
    'Thư mục rỗng',
    'Các thư mục con không còn chứa file (tự bảo vệ thư mục chuẩn của Android).',
  );

  const AutoCleanRuleKind(this.title, this.description);

  final String title;
  final String description;
}

/// Aggregated findings for one [AutoCleanRuleKind] after scanning a device.
class AutoCleanGroup {
  const AutoCleanGroup({
    required this.kind,
    this.files = const [],
    this.emptyDirs = const [],
    this.estimatedBytes = 0,
    this.enabled = true,
    this.safety = CleanerSafety.safe,
  });

  final AutoCleanRuleKind kind;
  final List<MobileFileEntry> files;
  final List<String> emptyDirs;
  final int estimatedBytes;
  final bool enabled;
  final CleanerSafety safety;

  int get itemCount => switch (kind) {
    AutoCleanRuleKind.trimAppCaches => 1,
    AutoCleanRuleKind.emptyDirs => emptyDirs.length,
    _ => files.length,
  };

  bool get hasItems => itemCount > 0;
}

/// Persisted preferences for the Mobile Cleaner tab.
class MobileCleanerSettings {
  const MobileCleanerSettings({
    this.enabledAutoRules = defaultAutoRules,
    this.largeFileMinBytes = defaultLargeFileMinBytes,
    this.lastBackupDir,
    this.recentWifiHosts = const [],
    this.customAdbPath,
    this.photoMarksByDevice = const {},
  });

  static const int defaultLargeFileMinBytes = 50 * 1000 * 1000;

  static const Set<AutoCleanRuleKind> defaultAutoRules = {
    AutoCleanRuleKind.trimAppCaches,
    AutoCleanRuleKind.thumbnailCaches,
    AutoCleanRuleKind.trashFiles,
    AutoCleanRuleKind.tempAndLogs,
    AutoCleanRuleKind.appExternalCaches,
    AutoCleanRuleKind.leftoverApks,
    AutoCleanRuleKind.emptyDirs,
  };

  factory MobileCleanerSettings.fromJson(Map<String, dynamic> json) {
    final rawRules = json['enabledAutoRules'];
    final Set<AutoCleanRuleKind> parsedRules;
    if (rawRules is List) {
      parsedRules = {
        for (final name in rawRules.whereType<String>())
          for (final kind in AutoCleanRuleKind.values)
            if (kind.name == name) kind,
      };
    } else {
      parsedRules = defaultAutoRules;
    }

    final rawHosts = json['recentWifiHosts'];
    final hosts = rawHosts is List
        ? rawHosts
              .whereType<String>()
              .map((h) => h.trim())
              .where((h) => h.isNotEmpty)
              .toList(growable: false)
        : const <String>[];

    final minBytes = json['largeFileMinBytes'];
    final backupDir = json['lastBackupDir'];
    final customAdb = json['customAdbPath'];

    final parsedMarks = <String, Map<String, PhotoMarkKind>>{};
    final rawMarks = json['photoMarksByDevice'];
    if (rawMarks is Map) {
      for (final devEntry in rawMarks.entries) {
        final devId = devEntry.key;
        final devVal = devEntry.value;
        if (devId is! String || devVal is! Map) continue;
        final deviceMarks = <String, PhotoMarkKind>{};
        for (final markEntry in devVal.entries) {
          final path = markEntry.key;
          final rawKind = markEntry.value;
          if (path is! String || rawKind is! String) continue;
          for (final kind in PhotoMarkKind.values) {
            if (kind.name == rawKind) {
              deviceMarks[path] = kind;
              break;
            }
          }
        }
        if (deviceMarks.isNotEmpty) {
          parsedMarks[devId] = deviceMarks;
        }
      }
    }

    return MobileCleanerSettings(
      enabledAutoRules: parsedRules,
      largeFileMinBytes: minBytes is int && minBytes > 0
          ? minBytes
          : defaultLargeFileMinBytes,
      lastBackupDir: backupDir is String && backupDir.trim().isNotEmpty
          ? backupDir.trim()
          : null,
      recentWifiHosts: hosts,
      customAdbPath: customAdb is String && customAdb.trim().isNotEmpty
          ? customAdb.trim()
          : null,
      photoMarksByDevice: parsedMarks,
    );
  }

  final Set<AutoCleanRuleKind> enabledAutoRules;
  final int largeFileMinBytes;
  final String? lastBackupDir;
  final List<String> recentWifiHosts;
  final String? customAdbPath;

  /// Persisted photo triage marks (`deviceId -> {remotePath: PhotoMarkKind}`).
  final Map<String, Map<String, PhotoMarkKind>> photoMarksByDevice;

  Map<String, Object?> toJson() => {
    'enabledAutoRules': enabledAutoRules.map((e) => e.name).toList(),
    'largeFileMinBytes': largeFileMinBytes,
    'lastBackupDir': lastBackupDir,
    'recentWifiHosts': recentWifiHosts,
    'customAdbPath': customAdbPath,
    'photoMarksByDevice': {
      for (final entry in photoMarksByDevice.entries)
        entry.key: {
          for (final mark in entry.value.entries) mark.key: mark.value.name,
        },
    },
  };

  MobileCleanerSettings copyWith({
    Set<AutoCleanRuleKind>? enabledAutoRules,
    int? largeFileMinBytes,
    String? lastBackupDir,
    List<String>? recentWifiHosts,
    String? customAdbPath,
    Map<String, Map<String, PhotoMarkKind>>? photoMarksByDevice,
  }) {
    return MobileCleanerSettings(
      enabledAutoRules: enabledAutoRules ?? this.enabledAutoRules,
      largeFileMinBytes: largeFileMinBytes ?? this.largeFileMinBytes,
      lastBackupDir: lastBackupDir ?? this.lastBackupDir,
      recentWifiHosts: recentWifiHosts ?? this.recentWifiHosts,
      customAdbPath: customAdbPath ?? this.customAdbPath,
      photoMarksByDevice: photoMarksByDevice ?? this.photoMarksByDevice,
    );
  }
}

/// Outcome of deleting or backing up a batch of remote paths.
class MobileBatchResult {
  const MobileBatchResult({
    this.succeeded = 0,
    this.failed = 0,
    this.skipped = 0,
    this.freedBytes = 0,
    this.errors = const [],
  });

  final int succeeded;
  final int failed;
  final int skipped;
  final int freedBytes;
  final List<String> errors;
}
