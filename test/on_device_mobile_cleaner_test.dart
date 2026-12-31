import 'package:app_management_center/app/modules/mobile_cleaner/controllers/mobile_cleaner_controller.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/mobile_app_info.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/mobile_device.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/mobile_file_entry.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/services/android_local_cleaner_backend.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/services/mobile_cleaner_backend.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/views/on_device_cleaner_view.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocalChannel {
  bool hasAllFilesAccess = false;
  bool hasUsageStats = false;
  int freeBytes = 12 * 1024 * 1024 * 1024;
  final int totalBytes = 128 * 1024 * 1024 * 1024;

  final List<Map<String, Object?>> files = [
    {
      'path': '/storage/emulated/0/DCIM/.thumbnails/thumb_1.jpg',
      'sizeBytes': 6 * 1024 * 1024,
      'modifiedMs': 1730000000000,
    },
    {
      'path': '/storage/emulated/0/Download/old_app.apk',
      'sizeBytes': 45 * 1024 * 1024,
      'modifiedMs': 1730000001000,
    },
    {
      'path': '/storage/emulated/0/DCIM/Camera/IMG_001.jpg',
      'sizeBytes': 4 * 1024 * 1024,
      'modifiedMs': 1730000002000,
    },
    {
      'path': '/storage/emulated/0/Download/IMG_001_copy.jpg',
      'sizeBytes': 4 * 1024 * 1024,
      'modifiedMs': 1730000003000,
    },
  ];

  final List<String> emptyDirs = [
    '/storage/emulated/0/Download/empty_tmp_dir',
  ];

  final List<String> invokedMethods = [];
  final List<String> deletedPaths = [];
  final List<String> uninstallRequests = [];

  Future<dynamic> invoke(String method, [Map<String, Object?>? args]) async {
    invokedMethods.add(method);
    switch (method) {
      case 'permissionStatus':
        return {
          'hasAllFilesAccess': hasAllFilesAccess,
          'hasUsageStats': hasUsageStats,
          'sdkInt': 34,
          'manufacturer': 'Samsung',
          'brand': 'samsung',
          'model': 'SM-S928B',
          'osVersion': '14',
          'storageRoot': '/storage/emulated/0',
          'ownPackage': 'com.example.app_release_center',
        };
      case 'requestAllFilesAccess':
        hasAllFilesAccess = true;
        return true;
      case 'openUsageAccessSettings':
      case 'openStorageSettings':
      case 'openAppSettings':
        return null;
      case 'requestUninstallApp':
        uninstallRequests.add(args?['packageName']?.toString() ?? '');
        return null;
      case 'storageUsage':
        return {
          'total': totalBytes,
          'free': freeBytes,
          'used': totalBytes - freeBytes,
        };
      case 'listInstalledApps':
        return [
          {
            'packageName': 'com.example.userapp',
            'displayName': 'Demo User App',
            'apkPath': '/data/app/demo/base.apk',
            'versionName': '2.1.0',
            'isSystem': false,
            'isUpdatedSystemApp': false,
            'isDisabled': false,
            'codeBytes': 80 * 1024 * 1024,
            'dataBytes': 30 * 1024 * 1024,
            'cacheBytes': 15 * 1024 * 1024,
          },
          {
            'packageName': 'com.android.systemui',
            'displayName': 'System UI',
            'apkPath': '/system_ext/priv-app/SystemUI/SystemUI.apk',
            'versionName': '14',
            'isSystem': true,
            'isUpdatedSystemApp': false,
            'isDisabled': false,
            'codeBytes': 50 * 1024 * 1024,
            'dataBytes': 5 * 1024 * 1024,
            'cacheBytes': 1 * 1024 * 1024,
          },
        ];
      case 'scanStorage':
        return {
          'files': List<Map<String, Object?>>.from(files),
          'emptyDirs': List<String>.from(emptyDirs),
        };
      case 'trimAppCaches':
        const freed = 18 * 1024 * 1024;
        freeBytes += freed;
        return freed;
      case 'deletePaths':
        final rawPaths = (args?['paths'] as List?)?.whereType<String>().toList() ??
            const <String>[];
        final deleted = <String>[];
        for (final path in rawPaths) {
          final idx = files.indexWhere((f) => f['path'] == path);
          if (idx >= 0) {
            freeBytes += (files[idx]['sizeBytes'] as int?) ?? 0;
            files.removeAt(idx);
            deleted.add(path);
            deletedPaths.add(path);
          }
        }
        return {'deleted': deleted, 'errors': const <String>[]};
      case 'deleteEmptyDirs':
        final rawDirs = (args?['paths'] as List?)?.whereType<String>().toList() ??
            const <String>[];
        emptyDirs.removeWhere(rawDirs.contains);
        return {'deleted': rawDirs, 'errors': const <String>[]};
      case 'hashFiles':
        final rawPaths = (args?['paths'] as List?)?.whereType<String>().toList() ??
            const <String>[];
        return {
          for (final path in rawPaths)
            path: path.contains('IMG_001')
                ? 'deadbeef00112233445566778899aabb'
                : '11111111222222223333333344444444',
        };
      case 'backupAppApks':
        return ['/storage/emulated/0/Download/AMC_Backup/APKs/demo.apk'];
      default:
        return null;
    }
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppCyberTheme.activate(AppThemeChoice.console);
  });

  tearDown(() {
    AppCyberTheme.activate(AppThemeChoice.console);
  });

  group('AndroidLocalCleanerBackend', () {
    test(
      'reports local device readiness, classifies files/apps, and enforces safety gates',
      () async {
        final channel = _FakeLocalChannel();
        final backend = AndroidLocalCleanerBackend(
          invoker: channel.invoke,
          isAndroidOverride: true,
        );

        expect(await backend.isToolchainAvailable(), isTrue);

        // Before granting All Files Access -> unauthorized local device
        var devices = await backend.listDevices();
        expect(devices, hasLength(1));
        expect(devices.first.connectionType, MobileConnectionType.local);
        expect(devices.first.isReady, isFalse);

        // Grant permission -> ready
        expect(await backend.requestAllFilesAccess(), isTrue);
        devices = await backend.listDevices();
        expect(devices.first.isReady, isTrue);
        expect(devices.first.displayName, contains('Samsung'));

        // Scan apps -> coreLocked SystemUI vs safe user app
        final apps = await backend.listApps(devices.first.id);
        expect(apps, hasLength(2));
        final systemUi = apps.firstWhere(
          (a) => a.packageName == 'com.android.systemui',
        );
        expect(systemUi.isLocked, isTrue);
        await expectLater(
          () => backend.uninstallApp(devices.first.id, systemUi),
          throwsA(isA<MobileCleanerException>()),
        );

        // Refuse self-uninstall
        await expectLater(
          () => backend.uninstallApp(
            devices.first.id,
            const MobileAppInfo(
              packageName: 'com.example.app_release_center',
              displayName: 'AMC',
            ),
          ),
          throwsA(isA<MobileCleanerException>()),
        );

        // Scan storage -> categorizes thumbnails, APK, photos & empty dirs
        final scan = await backend.scanStorage(
          devices.first.id,
          isCancelled: () => false,
        );
        expect(scan.files, hasLength(4));
        expect(
          scan.files.where((f) => f.category == MobileFileCategory.apk),
          hasLength(1),
        );
        expect(
          scan.files.where((f) => f.category == MobileFileCategory.junk),
          hasLength(1),
        );
        expect(scan.emptyDirs, ['/storage/emulated/0/Download/empty_tmp_dir']);

        // Safety gate rejects protected dirs & path traversal
        final blocked = await backend.deleteRemotePaths(
          devices.first.id,
          const ['/storage/emulated/0/DCIM', '/storage/emulated/0/../etc/hosts'],
        );
        expect(blocked.deleted, isEmpty);
        expect(blocked.errors, hasLength(2));

        // Valid deletion works
        final ok = await backend.deleteRemotePaths(
          devices.first.id,
          const ['/storage/emulated/0/Download/old_app.apk'],
        );
        expect(ok.deleted, ['/storage/emulated/0/Download/old_app.apk']);
        expect(ok.errors, isEmpty);
      },
    );
  });

  group('OnDeviceCleanerView widget flows', () {
    testWidgets(
      'grants storage permission, scans, runs 1-click auto clean, inspects apps & duplicates on phone viewport',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final channel = _FakeLocalChannel();
        final backend = AndroidLocalCleanerBackend(
          invoker: channel.invoke,
          isAndroidOverride: true,
        );
        final controller = MobileCleanerController(backend: backend);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppCyberTheme.themeData(AppThemeChoice.proBasicLight),
            home: OnDeviceCleanerPage(
              backend: backend,
              controller: controller,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Permission card shown before storage access is granted
        expect(find.byKey(const Key('on-device-grant-storage')), findsOneWidget);

        // Tap grant -> triggers permission + auto scan
        await tester.tap(find.byKey(const Key('on-device-grant-storage')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('on-device-grant-storage')), findsNothing);
        expect(controller.hasScanned, isTrue);
        expect(controller.apps, hasLength(2));
        expect(controller.files, hasLength(4));

        // Run 1-click Auto Clean
        await tester.tap(find.byKey(const Key('on-device-run-auto-clean')));
        await tester.pumpAndSettle();
        expect(find.text('Bắt đầu dọn tự động'), findsOneWidget);
        await tester.tap(find.text('Bắt đầu dọn tự động'));
        await tester.pumpAndSettle();

        // Junk thumbnail & APK deleted, empty dir deleted, caches trimmed
        expect(
          channel.deletedPaths,
          containsAll([
            '/storage/emulated/0/DCIM/.thumbnails/thumb_1.jpg',
            '/storage/emulated/0/Download/old_app.apk',
          ]),
        );
        expect(controller.emptyDirs, isEmpty);
        expect(controller.gainedFreeBytes, greaterThan(0));

        // Switch to Apps tab -> shows Usage Access card & both apps
        await tester.tap(find.byKey(const Key('on-device-subtab-apps')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('on-device-grant-usage')), findsOneWidget);
        expect(find.text('Demo User App'), findsOneWidget);

        // Switch to Media tab -> scan exact duplicate photos
        await tester.tap(find.byKey(const Key('on-device-subtab-mediaFiles')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('on-device-media-duplicates')));
        await tester.pumpAndSettle();
        expect(controller.duplicateGroups, hasLength(1));
        expect(find.text('Xoá bản thừa'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
