import 'dart:io';

import 'package:app_management_center/app/modules/disk_cleaner/controllers/disk_cleaner_controller.dart';
import 'package:app_management_center/app/modules/disk_cleaner/services/cleaner_shell.dart';
import 'package:app_management_center/app/modules/disk_cleaner/services/disk_cleaner_scanner.dart';
import 'package:app_management_center/app/modules/disk_cleaner/views/disk_cleaner_view.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/controllers/mobile_cleaner_controller.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/mobile_file_entry.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/services/media_preview_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mobile_cleaner_controller_test.dart';

class _NoopPreviewService extends MediaPreviewService {
  _NoopPreviewService({required super.backend});

  @override
  Future<String?> ensureThumbnail(
    String deviceId,
    MobileFileEntry entry, {
    bool forceLarge = false,
  }) async => null;
}

class _NoopShell extends CleanerShell {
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

void main() {
  late Directory tmp;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('mobile_cleaner_view_test');
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  testWidgets(
    'DiskCleanerView switches to Mobile tab, scans, manages apps, media and Wi-Fi ADB',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pcController = DiskCleanerController(
        scanner: DiskCleanerScanner(home: tmp.path, shell: _NoopShell()),
      );
      final backend = FakeMobileCleanerBackend();
      final mobileController = MobileCleanerController(
        backend: backend,
        previewService: _NoopPreviewService(backend: backend),
      );
      addTearDown(pcController.dispose);
      addTearDown(mobileController.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: DiskCleanerView(
            controller: pcController,
            mobileController: mobileController,
            initialTab: DiskCleanerTab.mobile,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Unified tabs visible.
      expect(
        find.descendant(
          of: find.byType(TabBar),
          matching: find.text('Máy tính'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(TabBar),
          matching: find.text('Thiết bị di động'),
        ),
        findsOneWidget,
      );
      expect(find.text('ADB Wi-Fi'), findsOneWidget);

      // Open Wireless ADB dialog and close it.
      await tester.tap(find.text('ADB Wi-Fi'));
      await tester.pumpAndSettle();
      expect(find.text('Kết nối ADB qua Wi-Fi'), findsOneWidget);
      expect(find.text('USB → Wi-Fi'), findsOneWidget);
      await tester.tap(find.text('Đóng'));
      await tester.pumpAndSettle();

      // Scan device -> Auto Clean tab renders safe rules & 1-click button.
      await tester.tap(find.text('Quét thiết bị'));
      await tester.pumpAndSettle();
      expect(find.text('Dọn tự động 1-click'), findsOneWidget);
      expect(find.text('Cắt giảm cache toàn bộ ứng dụng'), findsOneWidget);

      // Switch to Apps & System Apps sub-tab.
      await tester.tap(find.textContaining('Ứng dụng & Hệ thống'));
      await tester.pumpAndSettle();
      expect(find.text('MIUI Analytics'), findsOneWidget);
      expect(find.text('System UI'), findsOneWidget);
      expect(find.text('Lõi hệ thống'), findsOneWidget);

      // Select safe bloatware and verify uninstall confirm dialog.
      await tester.tap(find.textContaining('Chọn bloatware an toàn'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gỡ đã chọn'));
      await tester.pumpAndSettle();
      expect(find.text('Xác nhận gỡ 1 ứng dụng'), findsOneWidget);
      expect(
        find.text('Sao lưu file APK về máy tính trước khi gỡ'),
        findsOneWidget,
      );
      await tester.tap(find.text('Huỷ'));
      await tester.pumpAndSettle();

      // Verify uninstalled system apps filter offers 1-click Restore.
      await tester.tap(find.textContaining('Đã gỡ (Khôi phục)'));
      await tester.pumpAndSettle();
      expect(find.text('Facebook Services'), findsOneWidget);
      expect(find.text('Khôi phục'), findsOneWidget);

      // Switch to Media, Large Files & Folder Browser sub-tab.
      final scrollView = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.tap(find.textContaining('Ảnh, Video & File lớn'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('IMG_001.jpg'),
        200,
        scrollable: scrollView,
      );
      expect(find.text('IMG_001.jpg'), findsOneWidget);

      // Switch to Large Files category -> shows VID_001.mp4 & old_installer.apk.
      final largeChip = find.descendant(
        of: find.byType(ChoiceChip),
        matching: find.textContaining('File lớn'),
      );
      await tester.scrollUntilVisible(
        largeChip,
        -200,
        scrollable: scrollView,
      );
      await tester.tap(largeChip);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('VID_001.mp4'),
        200,
        scrollable: scrollView,
      );
      expect(find.text('VID_001.mp4'), findsOneWidget);

      // Select all filtered large files -> verify delete dialog offers backup toggle.
      await tester.scrollUntilVisible(
        find.textContaining('Chọn tất cả'),
        -200,
        scrollable: scrollView,
      );
      await tester.tap(find.textContaining('Chọn tất cả'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Xoá đã chọn'));
      await tester.pumpAndSettle();
      expect(
        find.text('Sao lưu về máy tính trước khi xoá'),
        findsOneWidget,
      );
      await tester.tap(find.text('Huỷ'));
      await tester.pumpAndSettle();

      // Switch to Folder Browser and verify top-level Android folders appear.
      await tester.scrollUntilVisible(
        find.text(MobileMediaViewTab.browser.label),
        -200,
        scrollable: scrollView,
      );
      await tester.tap(find.text(MobileMediaViewTab.browser.label));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('DCIM'),
        200,
        scrollable: scrollView,
      );
      expect(find.text('DCIM'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
    },
  );
}
