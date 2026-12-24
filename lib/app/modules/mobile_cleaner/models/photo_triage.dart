import 'mobile_file_entry.dart';

/// User triage mark persisted per photo path on a device.
enum PhotoMarkKind {
  /// Protected photo — skipped by bulk select-all and duplicate auto-mark.
  keep('Giữ lại'),

  /// Shortlisted to inspect again before deciding.
  review('Xem lại'),

  /// Queued for quick batch deletion.
  markedDelete('Đánh dấu xoá');

  const PhotoMarkKind(this.label);

  final String label;
}

/// Filter chips inside the Photos view for triaging marked photos.
enum PhotoSubFilter {
  all('Tất cả'),
  markedDelete('Đánh dấu xoá'),
  keep('Giữ lại'),
  review('Xem lại'),
  unmarked('Chưa đánh dấu');

  const PhotoSubFilter(this.label);

  final String label;
}

/// How a group of duplicate or near-duplicate photos was matched.
enum DuplicateMatchKind {
  /// Byte-for-byte identical hash (MD5/SHA-256 computed on the device).
  exact('Trùng 100%'),

  /// Same original filename stem across folders or copy suffix (`(1)`, `_copy`).
  sameNameCopy('Bản sao / Nén'),

  /// Consecutive camera/screenshot shots taken within a few seconds.
  burstShot('Chụp liên tiếp'),

  /// Visually similar image detected via 64-bit perceptual difference hash.
  visualSimilar('Tương tự thị giác');

  const DuplicateMatchKind(this.label);

  final String label;
}

/// Configurable strategies for scanning duplicate/similar photos.
class DuplicateScanOptions {
  const DuplicateScanOptions({
    this.includeExactHash = true,
    this.includeSameName = true,
    this.includeBurstShots = true,
    this.burstWindowSeconds = 4,
    this.includeVisualSimilar = false,
    this.visualHammingThreshold = 8,
    this.maxVisualScanCount = 120,
  });

  final bool includeExactHash;
  final bool includeSameName;
  final bool includeBurstShots;
  final int burstWindowSeconds;
  final bool includeVisualSimilar;
  final int visualHammingThreshold;
  final int maxVisualScanCount;

  DuplicateScanOptions copyWith({
    bool? includeExactHash,
    bool? includeSameName,
    bool? includeBurstShots,
    int? burstWindowSeconds,
    bool? includeVisualSimilar,
    int? visualHammingThreshold,
    int? maxVisualScanCount,
  }) {
    return DuplicateScanOptions(
      includeExactHash: includeExactHash ?? this.includeExactHash,
      includeSameName: includeSameName ?? this.includeSameName,
      includeBurstShots: includeBurstShots ?? this.includeBurstShots,
      burstWindowSeconds: burstWindowSeconds ?? this.burstWindowSeconds,
      includeVisualSimilar: includeVisualSimilar ?? this.includeVisualSimilar,
      visualHammingThreshold:
          visualHammingThreshold ?? this.visualHammingThreshold,
      maxVisualScanCount: maxVisualScanCount ?? this.maxVisualScanCount,
    );
  }
}

/// One cluster of duplicate or near-duplicate photos with a recommended best
/// copy to keep.
class DuplicatePhotoGroup {
  const DuplicatePhotoGroup({
    required this.id,
    required this.kind,
    required this.reason,
    required this.entries,
    required this.recommendedKeepPath,
  });

  final String id;
  final DuplicateMatchKind kind;
  final String reason;
  final List<MobileFileEntry> entries;
  final String recommendedKeepPath;

  /// All copies except [recommendedKeepPath].
  List<MobileFileEntry> get extraCopies =>
      entries.where((e) => e.path != recommendedKeepPath).toList();

  /// Total bytes reclaimable if only [recommendedKeepPath] is kept.
  int get reclaimableBytes =>
      extraCopies.fold<int>(0, (sum, e) => sum + e.sizeBytes);

  DuplicatePhotoGroup copyWith({
    List<MobileFileEntry>? entries,
    String? recommendedKeepPath,
  }) {
    return DuplicatePhotoGroup(
      id: id,
      kind: kind,
      reason: reason,
      entries: entries ?? this.entries,
      recommendedKeepPath: recommendedKeepPath ?? this.recommendedKeepPath,
    );
  }
}
