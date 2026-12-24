import '../../disk_cleaner/models/cleaner_item.dart';
import 'auto_clean_rule.dart';

/// Semantic file bucket used to organize mobile storage for easy triage.
enum MobileFileCategory {
  image('Hình ảnh'),
  video('Video'),
  audio('Âm thanh'),
  document('Tài liệu'),
  archive('Tệp nén'),
  apk('Bộ cài APK'),
  junk('Rác & Tạm'),
  other('Khác');

  const MobileFileCategory(this.label);

  final String label;
}

/// Top-level category pills shown in the Media, Large Files & Explorer tab.
enum MobileMediaViewTab {
  images('Hình ảnh'),
  duplicates('Ảnh trùng'),
  videos('Video'),
  largeFiles('File lớn'),
  apks('APK'),
  documents('Tài liệu'),
  audio('Âm thanh'),
  archives('Tệp nén'),
  browser('Duyệt thư mục');

  const MobileMediaViewTab(this.label);

  final String label;
}

/// Origin folder tag so users can quickly filter Camera vs Screenshots vs Chat.
enum MobileMediaSource {
  camera('Camera'),
  screenshots('Chụp màn hình'),
  screenRecordings('Quay màn hình'),
  messaging('Chat / MXH'),
  downloads('Tải xuống'),
  thumbnails('Ảnh thu nhỏ'),
  trash('Thùng rác'),
  appCache('Cache ứng dụng'),
  other('Thư mục khác');

  const MobileMediaSource(this.label);

  final String label;
}

/// Sort orders in the Media & Large Files tab.
enum MobileFileSort {
  sizeDesc('Dung lượng lớn nhất'),
  modifiedDesc('Mới nhất'),
  nameAsc('Tên A–Z');

  const MobileFileSort(this.label);

  final String label;
}

/// Canonical root of Android's primary shared external storage.
const androidStorageRoot = '/storage/emulated/0';

/// One scanned file on the mobile device's shared storage.
class MobileFileEntry {
  const MobileFileEntry({
    required this.path,
    required this.name,
    required this.parentDir,
    required this.extension,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.category,
    this.source = MobileMediaSource.other,
    this.isDirectory = false,
    this.safety = CleanerSafety.review,
    this.note = '',
    this.junkRuleKind,
  });

  /// Canonical POSIX path starting with `/storage/emulated/0/`.
  final String path;
  final String name;
  final String parentDir;

  /// Lowercase extension without leading dot (e.g. `jpg`, `mp4`, `apk`).
  final String extension;
  final int sizeBytes;
  final DateTime modifiedAt;
  final MobileFileCategory category;
  final MobileMediaSource source;
  final bool isDirectory;
  final CleanerSafety safety;
  final String note;

  /// Set when this file qualifies for one of the 1-click Auto Clean rules.
  final AutoCleanRuleKind? junkRuleKind;

  /// Path relative to `/storage/emulated/0/`, used for concise UI labels and
  /// preserving folder hierarchy during backup pulls.
  String get relativePath {
    if (path == androidStorageRoot) return '';
    const prefix = '$androidStorageRoot/';
    return path.startsWith(prefix) ? path.substring(prefix.length) : path;
  }

  String get relativeParent {
    if (parentDir == androidStorageRoot) return '/';
    const prefix = '$androidStorageRoot/';
    return parentDir.startsWith(prefix)
        ? parentDir.substring(prefix.length)
        : parentDir;
  }

  /// Directly decodable by Flutter's built-in image codec on desktop.
  bool get isNativePreviewImage => const {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'bmp',
  }.contains(extension);

  bool get isHeicImage => extension == 'heic' || extension == 'heif';

  bool get isPreviewableImage => isNativePreviewImage || isHeicImage;

  bool get isVideo => category == MobileFileCategory.video;
}

/// Pre-aggregated directory entry for instant manual folder browsing.
class MobileFolderSummary {
  const MobileFolderSummary({
    required this.path,
    required this.name,
    required this.fileCount,
    required this.totalBytes,
  });

  final String path;
  final String name;
  final int fileCount;
  final int totalBytes;
}

/// Full storage scan snapshot returned by [MobileCleanerBackend.scanStorage].
class MobileFilesScanResult {
  const MobileFilesScanResult({
    required this.files,
    required this.emptyDirs,
    required this.scannedAt,
  });

  static final empty = MobileFilesScanResult(
    files: const [],
    emptyDirs: const [],
    scannedAt: DateTime.fromMillisecondsSinceEpoch(0),
  );

  final List<MobileFileEntry> files;
  final List<String> emptyDirs;
  final DateTime scannedAt;
}
