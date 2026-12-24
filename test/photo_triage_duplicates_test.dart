import 'dart:io';

import 'package:app_management_center/app/modules/disk_cleaner/controllers/disk_cleaner_controller.dart';
import 'package:app_management_center/app/modules/disk_cleaner/services/cleaner_shell.dart';
import 'package:app_management_center/app/modules/disk_cleaner/services/disk_cleaner_scanner.dart';
import 'package:app_management_center/app/modules/disk_cleaner/views/disk_cleaner_view.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/controllers/mobile_cleaner_controller.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/mobile_file_entry.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/photo_triage.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/services/android_shell_parsers.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/services/media_preview_service.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/services/photo_duplicate_detector.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/views/widgets/quick_photo_triage_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mobile_cleaner_controller_test.dart';

class _StubPreviewService extends MediaPreviewService {
  _StubPreviewService({required super.backend, this.fakePaths = const {}});

  final Map<String, String> fakePaths;

  @override
  Future<String?> ensureThumbnail(
    String deviceId,
    MobileFileEntry entry, {
    bool forceLarge = false,
  }) async => fakePaths[entry.path];
}

class _NoopDiskShell extends CleanerShell {
  @override
  String? which(String name) => null;

  @override
  Future<CleanerProcessResult> run(
    List<String> argv, {
    Duration timeout = const Duration(minutes: 10),
  }) async => const CleanerProcessResult(exitCode: 0);

  @override
  Future<int> du(List<String> paths) async => 0;
}

MobileFileEntry _photo(
  String path, {
  required int size,
  required DateTime modifiedAt,
  MobileMediaSource source = MobileMediaSource.camera,
}) {
  final parts = path.split('/');
  final name = parts.last;
  final parent = parts.sublist(0, parts.length - 1).join('/');
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : 'jpg';
  return MobileFileEntry(
    path: path,
    name: name,
    parentDir: parent,
    extension: ext,
    sizeBytes: size,
    modifiedAt: modifiedAt,
    category: MobileFileCategory.image,
    source: source,
  );
}

/// Generates a 9x8 horizontal gradient RGBA buffer for deterministic dHash tests.
Uint8List _gradientRgba({required bool leftToRight, int brightnessOffset = 0}) {
  final out = Uint8List(9 * 8 * 4);
  for (var y = 0; y < 8; y++) {
    for (var x = 0; x < 9; x++) {
      final base = leftToRight ? (20 + x * 24) : (220 - x * 24);
      final v = (base + brightnessOffset).clamp(0, 255);
      final i = (y * 9 + x) * 4;
      out[i] = v;
      out[i + 1] = v;
      out[i + 2] = v;
      out[i + 3] = 255;
    }
  }
  return out;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('hash parsing & dHash math', () {
    test('parseFileHashes parses md5sum and sha256sum with UTF-8 spaces', () {
      const raw = '''
d41d8cd98f00b204e9800998ecf8427e  /sdcard/DCIM/Camera/Ảnh biển (1).jpg
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 */storage/emulated/0/Zalo/Ảnh biển.jpg
''';
      final parsed = parseFileHashes(raw);
      expect(
        parsed['/storage/emulated/0/DCIM/Camera/Ảnh biển (1).jpg'],
        'd41d8cd98f00b204e9800998ecf8427e',
      );
      expect(
        parsed['/storage/emulated/0/Zalo/Ảnh biển.jpg'],
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
    });

    test('normalizePhotoStem and extractPhotoTimestamp handle common patterns', () {
      expect(normalizePhotoStem('IMG_20261220_101501 (1).jpg'), 'img_20261220_101501');
      expect(normalizePhotoStem('zalo_IMG_20261220_101501_copy.webp'), 'img_20261220_101501');
      expect(
        extractPhotoTimestamp('IMG_20261220_101501.jpg'),
        DateTime(2026, 12, 20, 10, 15, 1),
      );
      expect(
        extractPhotoTimestamp('Screenshot_2026-12-20-10-15-05.png'),
        DateTime(2026, 12, 20, 10, 15, 5),
      );
    });

    test('computeDHash64FromRgba yields 0 for similar brightness and 64 for inverted', () {
      final a = computeDHash64FromRgba(_gradientRgba(leftToRight: true), 9, 8);
      final b = computeDHash64FromRgba(
        _gradientRgba(leftToRight: true, brightnessOffset: 15),
        9,
        8,
      );
      final c = computeDHash64FromRgba(_gradientRgba(leftToRight: false), 9, 8);

      expect(hammingDistance64(a, b), 0);
      expect(hammingDistance64(a, c), 64);
    });
  });

  group('PhotoDuplicateDetector', () {
    test('detects exact hash, same-name copies, burst shots, and visual dHash', () async {
      final files = [
        // 1. Exact duplicate pair (same size + same MD5)
        _photo(
          '/storage/emulated/0/DCIM/Camera/IMG_A.jpg',
          size: 4000000,
          modifiedAt: DateTime(2026, 12, 10, 9, 0, 0),
          source: MobileMediaSource.camera,
        ),
        _photo(
          '/storage/emulated/0/Zalo/IMG_A_forwarded.jpg',
          size: 4000000,
          modifiedAt: DateTime(2026, 12, 10, 9, 5, 0),
          source: MobileMediaSource.messaging,
        ),
        // 2. Same-name compressed copy (different size, same stem)
        _photo(
          '/storage/emulated/0/DCIM/Camera/IMG_20261211_120000.jpg',
          size: 5200000,
          modifiedAt: DateTime(2026, 12, 11, 12, 0, 0),
          source: MobileMediaSource.camera,
        ),
        _photo(
          '/storage/emulated/0/Download/IMG_20261211_120000 (1).jpg',
          size: 950000,
          modifiedAt: DateTime(2026, 12, 11, 12, 1, 0),
          source: MobileMediaSource.downloads,
        ),
        // 3. Burst shots (within 2 seconds in same folder)
        _photo(
          '/storage/emulated/0/DCIM/Camera/IMG_20261212_150001.jpg',
          size: 3100000,
          modifiedAt: DateTime(2026, 12, 12, 15, 0, 1),
          source: MobileMediaSource.camera,
        ),
        _photo(
          '/storage/emulated/0/DCIM/Camera/IMG_20261212_150003.jpg',
          size: 3500000,
          modifiedAt: DateTime(2026, 12, 12, 15, 0, 3),
          source: MobileMediaSource.camera,
        ),
        // 4. Visual similar pair (completely different names/dates/sizes)
        _photo(
          '/storage/emulated/0/Pictures/sunset_raw.jpg',
          size: 6100000,
          modifiedAt: DateTime(2026, 11, 1, 8, 0, 0),
          source: MobileMediaSource.other,
        ),
        _photo(
          '/storage/emulated/0/Zalo/received_998877.jpg',
          size: 720000,
          modifiedAt: DateTime(2026, 11, 20, 18, 0, 0),
          source: MobileMediaSource.messaging,
        ),
      ];

      final backend = FakeMobileCleanerBackend(
        files: files,
        fileHashes: {
          '/storage/emulated/0/DCIM/Camera/IMG_A.jpg':
              'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          '/storage/emulated/0/Zalo/IMG_A_forwarded.jpg':
              'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        },
      );
      final preview = _StubPreviewService(
        backend: backend,
        fakePaths: {
          '/storage/emulated/0/Pictures/sunset_raw.jpg': '/fake/sunset1.jpg',
          '/storage/emulated/0/Zalo/received_998877.jpg': '/fake/sunset2.jpg',
        },
      );
      final detector = PhotoDuplicateDetector(
        backend: backend,
        previewService: preview,
        rgbaDecoder: (localPath) async {
          if (localPath == '/fake/sunset1.jpg') {
            return _gradientRgba(leftToRight: true);
          }
          if (localPath == '/fake/sunset2.jpg') {
            return _gradientRgba(leftToRight: true, brightnessOffset: 10);
          }
          return _gradientRgba(leftToRight: false);
        },
      );

      final groups = await detector.detect(
        deviceId: 'PIXEL8-USB',
        images: files,
        marks: const {},
        options: const DuplicateScanOptions(includeVisualSimilar: true),
      );

      // Only the 2 size-colliding photos were sent to hashRemoteFiles!
      expect(backend.hashedBatches, hasLength(1));
      expect(backend.hashedBatches.single, hasLength(2));

      expect(
        groups.map((g) => g.kind),
        containsAll([
          DuplicateMatchKind.exact,
          DuplicateMatchKind.sameNameCopy,
          DuplicateMatchKind.burstShot,
          DuplicateMatchKind.visualSimilar,
        ]),
      );

      final exact = groups.firstWhere((g) => g.kind == DuplicateMatchKind.exact);
      expect(exact.recommendedKeepPath, '/storage/emulated/0/DCIM/Camera/IMG_A.jpg');

      final sameName = groups.firstWhere(
        (g) => g.kind == DuplicateMatchKind.sameNameCopy,
      );
      expect(
        sameName.recommendedKeepPath,
        '/storage/emulated/0/DCIM/Camera/IMG_20261211_120000.jpg',
      );

      final burst = groups.firstWhere(
        (g) => g.kind == DuplicateMatchKind.burstShot,
      );
      // Larger file in the burst is preferred when both are Camera photos.
      expect(
        burst.recommendedKeepPath,
        '/storage/emulated/0/DCIM/Camera/IMG_20261212_150003.jpg',
      );
    });
  });

  group('MobileCleanerController marking, duplicates & quick delete', () {
    test('persists marks, protects keep photos, marks extras & quick deletes', () async {
      final p1 = _photo(
        '/storage/emulated/0/DCIM/Camera/IMG_001.jpg',
        size: 4000000,
        modifiedAt: DateTime(2026, 12, 1, 10, 0, 0),
      );
      final p2 = _photo(
        '/storage/emulated/0/Zalo/IMG_001_zalo.jpg',
        size: 4000000,
        modifiedAt: DateTime(2026, 12, 1, 10, 1, 0),
        source: MobileMediaSource.messaging,
      );
      final p3 = _photo(
        '/storage/emulated/0/Download/meme.jpg',
        size: 1200000,
        modifiedAt: DateTime(2026, 12, 2, 10, 0, 0),
        source: MobileMediaSource.downloads,
      );

      final backend = FakeMobileCleanerBackend(
        files: [p1, p2, p3],
        fileHashes: {
          p1.path: '11111111111111111111111111111111',
          p2.path: '11111111111111111111111111111111',
        },
      );
      final controller = MobileCleanerController(
        backend: backend,
        previewService: _StubPreviewService(backend: backend),
      );
      addTearDown(controller.dispose);

      await controller.load();
      await controller.scanDevice();

      // Mark p3 as Keep -> selectAllFilteredFiles must NOT select p3!
      await controller.setPhotoMark(p3.path, PhotoMarkKind.keep);
      controller.selectAllFilteredFiles();
      expect(controller.selectedFilePaths, containsAll([p1.path, p2.path]));
      expect(controller.selectedFilePaths, isNot(contains(p3.path)));
      controller.clearFileSelection();

      // Persistence check: a fresh controller restores the saved keep mark.
      final restoredController = MobileCleanerController(
        backend: backend,
        previewService: _StubPreviewService(backend: backend),
      );
      addTearDown(restoredController.dispose);
      await restoredController.load();
      expect(restoredController.photoMarkOf(p3.path), PhotoMarkKind.keep);

      // Scan duplicates and auto-mark extra copy (p2).
      await controller.scanDuplicatePhotos();
      expect(controller.duplicateGroups, hasLength(1));
      final markedCount = await controller.markDuplicateExtrasForDelete();
      expect(markedCount, 1);
      expect(controller.photoMarkOf(p2.path), PhotoMarkKind.markedDelete);
      expect(controller.selectedFilePaths, {p2.path});

      // Quick-delete p2 -> removes file, clears its mark, and dissolves the 1-item group.
      final deleted = await controller.quickDeleteSinglePhoto(p2);
      expect(deleted, isTrue);
      expect(controller.files.any((f) => f.path == p2.path), isFalse);
      expect(controller.photoMarkOf(p2.path), isNull);
      expect(controller.duplicateGroups, isEmpty);
    });
  });

  testWidgets(
    'QuickPhotoTriageDialog supports K/D/R/Z shortcuts and instant delete toggle',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final photos = [
        _photo(
          '/storage/emulated/0/DCIM/Camera/IMG_1.jpg',
          size: 3000000,
          modifiedAt: DateTime(2026, 12, 1),
        ),
        _photo(
          '/storage/emulated/0/DCIM/Camera/IMG_2.jpg',
          size: 2500000,
          modifiedAt: DateTime(2026, 12, 2),
        ),
        _photo(
          '/storage/emulated/0/DCIM/Camera/IMG_3.jpg',
          size: 1800000,
          modifiedAt: DateTime(2026, 12, 3),
        ),
      ];
      final backend = FakeMobileCleanerBackend(files: photos);
      final controller = MobileCleanerController(
        backend: backend,
        previewService: _StubPreviewService(backend: backend),
      );
      addTearDown(controller.dispose);
      await controller.load();
      await controller.scanDevice();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: QuickPhotoTriageDialog(
              controller: controller,
              initialPhotos: photos,
              onDeleteBatch: (targets) async {
                await controller.deleteFiles(targets);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ảnh 1 / 3'), findsOneWidget);

      // Press K -> marks IMG_1 as Keep and advances to Ảnh 2 / 3.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.pumpAndSettle();
      expect(controller.photoMarkOf(photos[0].path), PhotoMarkKind.keep);
      expect(find.text('Ảnh 2 / 3'), findsOneWidget);

      // Press D -> marks IMG_2 as markedDelete and advances to Ảnh 3 / 3.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.pumpAndSettle();
      expect(
        controller.photoMarkOf(photos[1].path),
        PhotoMarkKind.markedDelete,
      );
      expect(find.text('Ảnh 3 / 3'), findsOneWidget);

      // Press Z -> undoes IMG_2 mark and jumps back to Ảnh 2 / 3.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.pumpAndSettle();
      expect(controller.photoMarkOf(photos[1].path), isNull);
      expect(find.text('Ảnh 2 / 3'), findsOneWidget);

      // Enable "Xoá ngay không hỏi lại" and tap "Xoá ngay ảnh này" -> deletes IMG_2 directly.
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Xoá ngay ảnh này'));
      await tester.pumpAndSettle();
      expect(backend.deletedRemotePaths, [photos[1].path]);
      expect(find.text('Ảnh 2 / 2'), findsOneWidget);
    },
  );

  testWidgets(
    'MediaFilesTab displays photo mark filters, quick triage, and duplicate panel',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final tmp = Directory.systemTemp.createTempSync('dup_view_test');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      final p1 = _photo(
        '/storage/emulated/0/DCIM/Camera/DUP_01.jpg',
        size: 4200000,
        modifiedAt: DateTime(2026, 12, 1),
      );
      final p2 = _photo(
        '/storage/emulated/0/Zalo/DUP_01_copy.jpg',
        size: 4200000,
        modifiedAt: DateTime(2026, 12, 2),
        source: MobileMediaSource.messaging,
      );
      final backend = FakeMobileCleanerBackend(
        files: [p1, p2],
        fileHashes: {
          p1.path: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          p2.path: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        },
      );
      final mobileCtrl = MobileCleanerController(
        backend: backend,
        previewService: _StubPreviewService(backend: backend),
      );
      final pcCtrl = DiskCleanerController(
        scanner: DiskCleanerScanner(home: tmp.path, shell: _NoopDiskShell()),
      );
      addTearDown(mobileCtrl.dispose);
      addTearDown(pcCtrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: DiskCleanerView(
            controller: pcCtrl,
            mobileController: mobileCtrl,
            initialTab: DiskCleanerTab.mobile,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Quét thiết bị'));
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('Ảnh, Video & File lớn'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Xoá ảnh nhanh'), findsOneWidget);
      expect(find.text('Tìm ảnh trùng'), findsOneWidget);

      // Tap "Tìm ảnh trùng" -> switches to Ảnh trùng & runs duplicate scan.
      await tester.tap(find.text('Tìm ảnh trùng'));
      await tester.pumpAndSettle();

      final scrollView = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Đề xuất giữ'),
        200,
        scrollable: scrollView,
      );
      expect(find.text('Đề xuất giữ'), findsOneWidget);
      expect(find.text('DUP_01.jpg'), findsOneWidget);
      expect(find.text('DUP_01_copy.jpg'), findsOneWidget);
    },
  );
}
