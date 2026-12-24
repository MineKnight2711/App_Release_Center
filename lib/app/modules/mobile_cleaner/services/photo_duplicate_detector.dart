import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;

import '../models/mobile_file_entry.dart';
import '../models/photo_triage.dart';
import 'media_preview_service.dart';
import 'mobile_cleaner_backend.dart';

/// Function that decodes a local image file into a 9x8 RGBA buffer for dHash.
typedef DHashRgbaDecoder = Future<Uint8List?> Function(String localFilePath);

/// Detects exact duplicate, compressed/renamed copy, burst-shot, and visually
/// similar photos on a connected mobile device.
class PhotoDuplicateDetector {
  PhotoDuplicateDetector({
    required this.backend,
    this.previewService,
    DHashRgbaDecoder? rgbaDecoder,
  }) : _rgbaDecoder = rgbaDecoder ?? decodeImageTo9x8Rgba;

  final MobileCleanerBackend backend;
  final MediaPreviewService? previewService;
  final DHashRgbaDecoder _rgbaDecoder;

  /// Runs the enabled duplicate detection strategies over [images] and returns
  /// groups sorted by reclaimable bytes descending.
  Future<List<DuplicatePhotoGroup>> detect({
    required String deviceId,
    required List<MobileFileEntry> images,
    required Map<String, PhotoMarkKind> marks,
    DuplicateScanOptions options = const DuplicateScanOptions(),
    bool Function()? isCancelled,
    void Function(String phase)? onPhase,
  }) async {
    if (images.length < 2) return const [];
    final cancelled = isCancelled ?? () => false;

    final groups = <DuplicatePhotoGroup>[];
    final claimedPaths = <String>{};
    var nextId = 0;

    // ------------------------------------------------------------------
    // 1. Exact byte-identical duplicates via on-device MD5/SHA-256 hash
    // ------------------------------------------------------------------
    if (options.includeExactHash && !cancelled()) {
      final bySize = <int, List<MobileFileEntry>>{};
      for (final img in images) {
        if (img.sizeBytes <= 0) continue;
        (bySize[img.sizeBytes] ??= []).add(img);
      }
      final candidates = <MobileFileEntry>[
        for (final bucket in bySize.values)
          if (bucket.length >= 2) ...bucket,
      ];

      if (candidates.isNotEmpty) {
        onPhase?.call(
          'Kiểm tra mã băm cho ${candidates.length} ảnh cùng dung lượng …',
        );
        final hashes = await backend.hashRemoteFiles(
          deviceId,
          candidates.map((c) => c.path).toList(),
        );
        if (cancelled()) return const [];

        final byHash = <String, List<MobileFileEntry>>{};
        for (final img in candidates) {
          final digest = hashes[img.path];
          if (digest == null || digest.isEmpty) continue;
          (byHash[digest] ??= []).add(img);
        }

        for (final entry in byHash.entries) {
          if (entry.value.length < 2) continue;
          final sorted = _sortGroupEntries(entry.value, marks);
          final keep = pickRecommendedKeep(sorted, marks);
          claimedPaths.addAll(sorted.map((e) => e.path));
          groups.add(
            DuplicatePhotoGroup(
              id: 'dup_exact_${nextId++}',
              kind: DuplicateMatchKind.exact,
              reason:
                  'Nội dung giống hệt 100% (cùng mã hash ${entry.key.substring(0, 8)}…)',
              entries: sorted,
              recommendedKeepPath: keep,
            ),
          );
        }
      }
    }

    // ------------------------------------------------------------------
    // 2. Cross-folder / copy-suffix duplicates (e.g. Zalo compressed copy)
    // ------------------------------------------------------------------
    if (options.includeSameName && !cancelled()) {
      onPhase?.call('Tìm bản sao trùng tên giữa các thư mục …');
      final byStem = <String, List<MobileFileEntry>>{};
      for (final img in images) {
        if (claimedPaths.contains(img.path)) continue;
        final stem = normalizePhotoStem(img.name);
        if (stem.length < 4) continue;
        (byStem[stem] ??= []).add(img);
      }

      for (final entry in byStem.entries) {
        if (entry.value.length < 2) continue;
        final sorted = _sortGroupEntries(entry.value, marks);
        final keep = pickRecommendedKeep(sorted, marks);
        claimedPaths.addAll(sorted.map((e) => e.path));
        final folders = sorted.map((e) => e.source.label).toSet().join(', ');
        groups.add(
          DuplicatePhotoGroup(
            id: 'dup_name_${nextId++}',
            kind: DuplicateMatchKind.sameNameCopy,
            reason: 'Cùng tên gốc "${entry.key}" ($folders)',
            entries: sorted,
            recommendedKeepPath: keep,
          ),
        );
      }
    }

    // ------------------------------------------------------------------
    // 3. Burst shots (consecutive shots within burstWindowSeconds)
    // ------------------------------------------------------------------
    if (options.includeBurstShots && !cancelled()) {
      onPhase?.call('Tìm ảnh chụp liên tiếp (Burst) …');
      final byFolder = <String, List<MobileFileEntry>>{};
      for (final img in images) {
        if (claimedPaths.contains(img.path)) continue;
        (byFolder[img.parentDir] ??= []).add(img);
      }

      for (final folderEntries in byFolder.values) {
        if (folderEntries.length < 2) continue;
        final timed = [
          for (final img in folderEntries)
            (img, extractPhotoTimestamp(img.name) ?? img.modifiedAt),
        ]..sort((a, b) => a.$2.compareTo(b.$2));

        var cluster = <MobileFileEntry>[timed.first.$1];
        var lastTime = timed.first.$2;
        var anchorSize = timed.first.$1.sizeBytes;

        void flushCluster() {
          if (cluster.length < 2) return;
          final sorted = _sortGroupEntries(cluster, marks);
          final keep = pickRecommendedKeep(sorted, marks);
          claimedPaths.addAll(sorted.map((e) => e.path));
          groups.add(
            DuplicatePhotoGroup(
              id: 'dup_burst_${nextId++}',
              kind: DuplicateMatchKind.burstShot,
              reason:
                  '${sorted.length} ảnh chụp liên tiếp trong vòng '
                  '${options.burstWindowSeconds}s tại ${sorted.first.relativeParent}',
              entries: sorted,
              recommendedKeepPath: keep,
            ),
          );
        }

        for (var i = 1; i < timed.length; i++) {
          final (img, time) = timed[i];
          final gapSec = time.difference(lastTime).inSeconds.abs();
          final sizeOk = _withinSizeRatio(anchorSize, img.sizeBytes, maxRatio: 3.0);
          if (gapSec <= options.burstWindowSeconds && sizeOk) {
            cluster.add(img);
          } else {
            flushCluster();
            cluster = [img];
            anchorSize = img.sizeBytes;
          }
          lastTime = time;
        }
        flushCluster();
      }
    }

    // ------------------------------------------------------------------
    // 4. Optional visual near-duplicate comparison via 64-bit dHash
    // ------------------------------------------------------------------
    if (options.includeVisualSimilar &&
        previewService != null &&
        !cancelled()) {
      final pool = images
          .where((img) => !claimedPaths.contains(img.path) && img.isPreviewableImage)
          .take(options.maxVisualScanCount)
          .toList();

      final dHashes = <(MobileFileEntry, int)>[];
      for (var i = 0; i < pool.length; i++) {
        if (cancelled()) return const [];
        final img = pool[i];
        onPhase?.call(
          'Phân tích hình ảnh tương tự (${i + 1}/${pool.length}): ${img.name}',
        );
        final localPath = await previewService!.ensureThumbnail(deviceId, img);
        if (localPath == null) continue;
        final rgba = await _rgbaDecoder(localPath);
        if (rgba == null || rgba.length < 9 * 8 * 4) continue;
        final hash = computeDHash64FromRgba(rgba, 9, 8);
        dHashes.add((img, hash));
      }

      // Greedy connected clustering within Hamming distance threshold.
      final used = List<bool>.filled(dHashes.length, false);
      for (var i = 0; i < dHashes.length; i++) {
        if (used[i]) continue;
        final cluster = <MobileFileEntry>[dHashes[i].$1];
        used[i] = true;
        final baseHash = dHashes[i].$2;
        var minDist = 64;

        for (var j = i + 1; j < dHashes.length; j++) {
          if (used[j]) continue;
          final dist = hammingDistance64(baseHash, dHashes[j].$2);
          if (dist <= options.visualHammingThreshold) {
            used[j] = true;
            cluster.add(dHashes[j].$1);
            if (dist < minDist) minDist = dist;
          }
        }

        if (cluster.length >= 2) {
          final sorted = _sortGroupEntries(cluster, marks);
          final keep = pickRecommendedKeep(sorted, marks);
          claimedPaths.addAll(sorted.map((e) => e.path));
          final similarity = ((64 - minDist) / 64 * 100).round();
          groups.add(
            DuplicatePhotoGroup(
              id: 'dup_visual_${nextId++}',
              kind: DuplicateMatchKind.visualSimilar,
              reason: 'Bố cục hình ảnh tương tự ~$similarity% (dHash)',
              entries: sorted,
              recommendedKeepPath: keep,
            ),
          );
        }
      }
    }

    groups.sort((a, b) => b.reclaimableBytes.compareTo(a.reclaimableBytes));
    return groups;
  }

  /// Picks the highest-value copy to keep inside a duplicate group:
  /// 1. User-marked `keep` photo
  /// 2. Not user-marked `markedDelete`
  /// 3. Original source (`Camera` > `Screenshots` > `Other` > `Downloads` > `Messaging`)
  /// 4. Largest file size (uncompressed original)
  /// 5. Cleanest filename (without copy suffix) & oldest timestamp
  static String pickRecommendedKeep(
    List<MobileFileEntry> entries,
    Map<String, PhotoMarkKind> marks,
  ) {
    final sorted = _sortGroupEntries(entries, marks);
    return sorted.first.path;
  }

  static List<MobileFileEntry> _sortGroupEntries(
    List<MobileFileEntry> entries,
    Map<String, PhotoMarkKind> marks,
  ) {
    final copy = [...entries];
    copy.sort((a, b) {
      final scoreA = _keepScore(a, marks[a.path]);
      final scoreB = _keepScore(b, marks[b.path]);
      if (scoreA != scoreB) return scoreB.compareTo(scoreA);
      final sizeCmp = b.sizeBytes.compareTo(a.sizeBytes);
      if (sizeCmp != 0) return sizeCmp;
      final copyA = _looksLikeCopyName(a.name) ? 1 : 0;
      final copyB = _looksLikeCopyName(b.name) ? 1 : 0;
      if (copyA != copyB) return copyA.compareTo(copyB);
      return a.modifiedAt.compareTo(b.modifiedAt);
    });
    return copy;
  }

  static int _keepScore(MobileFileEntry entry, PhotoMarkKind? mark) {
    var score = 0;
    if (mark == PhotoMarkKind.keep) score += 1000;
    if (mark == PhotoMarkKind.markedDelete) score -= 500;
    score += switch (entry.source) {
      MobileMediaSource.camera => 40,
      MobileMediaSource.screenshots => 30,
      MobileMediaSource.other => 20,
      MobileMediaSource.downloads => 10,
      MobileMediaSource.messaging => 5,
      _ => 0,
    };
    return score;
  }

  static bool _looksLikeCopyName(String name) {
    final base = p.posix.basenameWithoutExtension(name).toLowerCase();
    return RegExp(
      r'(\s*\(\d+\)$|[-_\s]copy(\d*)$|~(\d+)$|[-_]edited$)',
    ).hasMatch(base);
  }

  static bool _withinSizeRatio(int a, int b, {required double maxRatio}) {
    if (a <= 0 || b <= 0) return true;
    final hi = a > b ? a : b;
    final lo = a < b ? a : b;
    return (hi / lo) <= maxRatio;
  }
}

/// Normalizes a photo filename to its base stem by stripping extension and
/// common duplicate suffixes such as ` (1)`, `_copy`, `-copy`, `~2`, or
/// messaging prefixes like `zalo_`.
String normalizePhotoStem(String fileName) {
  var stem = p.posix.basenameWithoutExtension(fileName).trim().toLowerCase();
  stem = stem.replaceFirst(RegExp(r'^(zalo|fb_img|received)_'), '');
  stem = stem.replaceAll(
    RegExp(r'(\s*\(\d+\)|[-_\s]+copy\d*|~\d+)$'),
    '',
  );
  return stem.trim();
}

/// Extracts capture timestamp from common Android camera / screenshot naming
/// patterns (e.g. `IMG_20261220_101501.jpg`, `PXL_20261220_101501123.jpg`,
/// `Screenshot_2026-12-20-10-15-01.png`), or returns null when unrecognized.
DateTime? extractPhotoTimestamp(String fileName) {
  final compact = RegExp(
    r'(20\d{2})(\d{2})(\d{2})[_-](\d{2})(\d{2})(\d{2})',
  ).firstMatch(fileName);
  if (compact != null) {
    return _tryBuildDate(
      compact.group(1)!,
      compact.group(2)!,
      compact.group(3)!,
      compact.group(4)!,
      compact.group(5)!,
      compact.group(6)!,
    );
  }
  final dashed = RegExp(
    r'(20\d{2})-(\d{2})-(\d{2})[_ -](\d{2})[-:.](\d{2})[-:.](\d{2})',
  ).firstMatch(fileName);
  if (dashed != null) {
    return _tryBuildDate(
      dashed.group(1)!,
      dashed.group(2)!,
      dashed.group(3)!,
      dashed.group(4)!,
      dashed.group(5)!,
      dashed.group(6)!,
    );
  }
  return null;
}

DateTime? _tryBuildDate(
  String y,
  String mo,
  String d,
  String h,
  String mi,
  String s,
) {
  final year = int.tryParse(y);
  final month = int.tryParse(mo);
  final day = int.tryParse(d);
  final hour = int.tryParse(h);
  final minute = int.tryParse(mi);
  final second = int.tryParse(s);
  if (year == null ||
      month == null ||
      day == null ||
      hour == null ||
      minute == null ||
      second == null) {
    return null;
  }
  if (month < 1 ||
      month > 12 ||
      day < 1 ||
      day > 31 ||
      hour > 23 ||
      minute > 59 ||
      second > 59) {
    return null;
  }
  return DateTime(year, month, day, hour, minute, second);
}

/// Computes a 64-bit horizontal difference hash (dHash) from an RGBA8888 pixel
/// buffer of size `width x height` (expected `9 x 8`).
int computeDHash64FromRgba(Uint8List rgba, int width, int height) {
  var hash = 0;
  var bit = 0;
  final rows = height < 8 ? height : 8;
  final cols = width < 9 ? width - 1 : 8;

  for (var y = 0; y < rows; y++) {
    for (var x = 0; x < cols; x++) {
      final i1 = (y * width + x) * 4;
      final i2 = (y * width + (x + 1)) * 4;
      if (i2 + 2 >= rgba.length) break;
      final l1 = rgba[i1] * 299 + rgba[i1 + 1] * 587 + rgba[i1 + 2] * 114;
      final l2 = rgba[i2] * 299 + rgba[i2 + 1] * 587 + rgba[i2 + 2] * 114;
      if (l1 > l2) {
        hash |= (1 << bit);
      }
      bit++;
    }
  }
  return hash;
}

/// Counts differing bits between two 64-bit integer hashes.
int hammingDistance64(int a, int b) {
  var x = a ^ b;
  var dist = 0;
  for (var i = 0; i < 64; i++) {
    if ((x & 1) != 0) dist++;
    x = x >>> 1;
  }
  return dist;
}

/// Decodes a local image file to a 9x8 RGBA8888 byte buffer using Flutter's
/// built-in codec (no external package dependency).
Future<Uint8List?> decodeImageTo9x8Rgba(String localFilePath) async {
  try {
    final file = File(localFilePath);
    if (!file.existsSync()) return null;
    final bytes = await file.readAsBytes();
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 9,
      targetHeight: 8,
    );
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    frame.image.dispose();
    codec.dispose();
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}
