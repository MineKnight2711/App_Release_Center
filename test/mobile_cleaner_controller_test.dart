import 'dart:io';

import 'package:app_management_center/app/modules/disk_cleaner/models/cleaner_item.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/controllers/mobile_cleaner_controller.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/auto_clean_rule.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/mobile_app_info.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/mobile_device.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/mobile_file_entry.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/services/mobile_cleaner_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeMobileCleanerBackend implements MobileCleanerBackend {
  FakeMobileCleanerBackend({
    this.available = true,
    List<MobileDevice>? devices,
    DeviceStorageUsage? storage,
    List<MobileAppInfo>? apps,
    List<MobileFileEntry>? files,
    List<String>? emptyDirs,
    this.failPullForPaths = const {},
    this.fileHashes = const {},
  }) : devices =
           devices ??
           const [
             MobileDevice(
               id: 'PIXEL8-USB',
               platform: MobilePlatform.android,
               state: MobileDeviceState.ready,
               connectionType: MobileConnectionType.usb,
               model: 'Pixel 8',
               manufacturer: 'Google',
               osVersion: '15',
               sdkInt: 35,
             ),
           ],
       storage =
           storage ??
           const DeviceStorageUsage(
             total: 128000000000,
             used: 64000000000,
             free: 64000000000,
           ),
       apps = apps ?? _defaultApps(),
       files = files ?? _defaultFiles(),
       emptyDirs =
           emptyDirs ??
           const ['/storage/emulated/0/TempEmpty', '/storage/emulated/0/OldDir'];

  final bool available;
  List<MobileDevice> devices;
  DeviceStorageUsage storage;
  List<MobileAppInfo> apps;
  List<MobileFileEntry> files;
  List<String> emptyDirs;
  Set<String> failPullForPaths;
  Map<String, String> fileHashes;
  final List<List<String>> hashedBatches = [];

  final List<String> actions = [];
  final List<String> deletedRemotePaths = [];
  final List<String> deletedEmptyDirs = [];
  final List<String> uninstalledPackages = [];
  final List<String> restoredPackages = [];
  int trimCacheCalls = 0;

  static List<MobileAppInfo> _defaultApps() => const [
    MobileAppInfo(
      packageName: 'com.zing.zalo',
      displayName: 'Zalo',
      codeBytes: 120000000,
      dataBytes: 300000000,
      cacheBytes: 80000000,
      isSystem: false,
      safety: SystemAppSafety.safe,
      vendorGroup: 'Bên thứ ba',
    ),
    MobileAppInfo(
      packageName: 'com.miui.analytics',
      displayName: 'MIUI Analytics',
      codeBytes: 25000000,
      dataBytes: 5000000,
      cacheBytes: 10000000,
      isSystem: true,
      safety: SystemAppSafety.safe,
      vendorGroup: 'Xiaomi / MIUI',
    ),
    MobileAppInfo(
      packageName: 'com.android.systemui',
      displayName: 'System UI',
      codeBytes: 60000000,
      isSystem: true,
      safety: SystemAppSafety.coreLocked,
      safetyNote: 'Thành phần lõi hệ thống.',
      vendorGroup: 'Android AOSP',
    ),
    MobileAppInfo(
      packageName: 'com.facebook.services',
      displayName: 'Facebook Services',
      isSystem: true,
      isUninstalledForUser: true,
      safety: SystemAppSafety.safe,
      vendorGroup: 'Meta',
    ),
  ];

  static List<MobileFileEntry> _defaultFiles() => [
    MobileFileEntry(
      path: '/storage/emulated/0/DCIM/Camera/IMG_001.jpg',
      name: 'IMG_001.jpg',
      parentDir: '/storage/emulated/0/DCIM/Camera',
      extension: 'jpg',
      sizeBytes: 4000000,
      modifiedAt: DateTime(2026, 12, 1),
      category: MobileFileCategory.image,
      source: MobileMediaSource.camera,
    ),
    MobileFileEntry(
      path: '/storage/emulated/0/DCIM/Camera/VID_001.mp4',
      name: 'VID_001.mp4',
      parentDir: '/storage/emulated/0/DCIM/Camera',
      extension: 'mp4',
      sizeBytes: 180000000,
      modifiedAt: DateTime(2026, 12, 2),
      category: MobileFileCategory.video,
      source: MobileMediaSource.camera,
    ),
    MobileFileEntry(
      path: '/storage/emulated/0/Download/old_installer.apk',
      name: 'old_installer.apk',
      parentDir: '/storage/emulated/0/Download',
      extension: 'apk',
      sizeBytes: 65000000,
      modifiedAt: DateTime(2026, 11, 15),
      category: MobileFileCategory.apk,
      source: MobileMediaSource.downloads,
      safety: CleanerSafety.safe,
      junkRuleKind: AutoCleanRuleKind.leftoverApks,
    ),
    MobileFileEntry(
      path: '/storage/emulated/0/DCIM/.thumbnails/1234.jpg',
      name: '1234.jpg',
      parentDir: '/storage/emulated/0/DCIM/.thumbnails',
      extension: 'jpg',
      sizeBytes: 22000000,
      modifiedAt: DateTime(2026, 12, 3),
      category: MobileFileCategory.junk,
      source: MobileMediaSource.thumbnails,
      safety: CleanerSafety.safe,
      junkRuleKind: AutoCleanRuleKind.thumbnailCaches,
    ),
    MobileFileEntry(
      path: '/storage/emulated/0/Download/crash.log',
      name: 'crash.log',
      parentDir: '/storage/emulated/0/Download',
      extension: 'log',
      sizeBytes: 5000000,
      modifiedAt: DateTime(2026, 12, 4),
      category: MobileFileCategory.junk,
      source: MobileMediaSource.downloads,
      safety: CleanerSafety.safe,
      junkRuleKind: AutoCleanRuleKind.tempAndLogs,
    ),
  ];

  @override
  MobilePlatform get platform => MobilePlatform.android;

  @override
  Future<bool> isToolchainAvailable() async => available;

  @override
  String? get resolvedToolchainPath => available ? '/fake/adb' : null;

  @override
  String get toolchainInstallHint => 'Install adb';

  @override
  Future<List<MobileDevice>> listDevices() async => devices;

  @override
  Future<DeviceStorageUsage> storageUsage(String deviceId) async => storage;

  @override
  Future<String> pairWireless(String hostPort, String pairingCode) async {
    actions.add('pair:$hostPort:$pairingCode');
    return 'Paired $hostPort';
  }

  @override
  Future<String> connectWireless(String hostPort) async {
    actions.add('connect:$hostPort');
    if (!devices.any((d) => d.id == hostPort)) {
      devices = [
        ...devices,
        MobileDevice(
          id: hostPort,
          platform: MobilePlatform.android,
          state: MobileDeviceState.ready,
          connectionType: MobileConnectionType.wifi,
          model: 'Pixel 8 WiFi',
          osVersion: '15',
        ),
      ];
    }
    return 'connected to $hostPort';
  }

  @override
  Future<void> disconnectWireless(String hostPort) async {
    actions.add('disconnect:$hostPort');
    devices = devices.where((d) => d.id != hostPort).toList();
  }

  @override
  Future<String> enableTcpIpAndConnect(
    String usbDeviceId, {
    int port = 5555,
  }) async {
    final endpoint = '192.168.1.50:$port';
    await connectWireless(endpoint);
    return endpoint;
  }

  @override
  Future<List<MobileAppInfo>> listApps(
    String deviceId, {
    void Function(String phase)? onPhase,
  }) async => apps;

  @override
  Future<MobileFilesScanResult> scanStorage(
    String deviceId, {
    required bool Function() isCancelled,
    void Function(String phase)? onPhase,
  }) async {
    return MobileFilesScanResult(
      files: files,
      emptyDirs: emptyDirs,
      scannedAt: DateTime(2026, 12, 23, 10, 0),
    );
  }

  @override
  Future<void> uninstallApp(String deviceId, MobileAppInfo app) async {
    if (app.isLocked) {
      throw const MobileCleanerException('Locked');
    }
    uninstalledPackages.add(app.packageName);
  }

  @override
  Future<void> disableApp(String deviceId, MobileAppInfo app) async {
    if (app.isLocked) throw const MobileCleanerException('Locked');
    actions.add('disable:${app.packageName}');
  }

  @override
  Future<void> restoreApp(String deviceId, MobileAppInfo app) async {
    restoredPackages.add(app.packageName);
  }

  @override
  Future<void> clearAppData(String deviceId, MobileAppInfo app) async {
    actions.add('clear:${app.packageName}');
  }

  @override
  Future<int> trimAllAppCaches(String deviceId) async {
    trimCacheCalls++;
    storage = DeviceStorageUsage(
      total: storage.total,
      used: storage.used - 90000000,
      free: storage.free + 90000000,
    );
    return 90000000;
  }

  @override
  Future<List<String>> backupAppApks(
    String deviceId,
    String packageName,
    String localDestDir,
  ) async {
    final file = File('$localDestDir/$packageName/base.apk')
      ..createSync(recursive: true)
      ..writeAsStringSync('apk-bytes');
    return [file.path];
  }

  @override
  Future<Map<String, String>> hashRemoteFiles(
    String deviceId,
    List<String> remotePaths,
  ) async {
    hashedBatches.add(remotePaths);
    return {
      for (final path in remotePaths)
        if (fileHashes.containsKey(path)) path: fileHashes[path]!,
    };
  }

  @override
  Future<String> pullFile(
    String deviceId,
    String remotePath,
    String localDestPath,
  ) async {
    if (failPullForPaths.contains(remotePath)) {
      throw const MobileCleanerException('Simulated USB drop during pull');
    }
    final file = File(localDestPath)
      ..createSync(recursive: true)
      ..writeAsStringSync('backed-up-content');
    return file.path;
  }

  @override
  Future<({List<String> deleted, List<String> errors})> deleteRemotePaths(
    String deviceId,
    List<String> remotePaths, {
    bool notifyMediaStore = true,
  }) async {
    deletedRemotePaths.addAll(remotePaths);
    final freed = files
        .where((f) => remotePaths.contains(f.path))
        .fold<int>(0, (s, f) => s + f.sizeBytes);
    storage = DeviceStorageUsage(
      total: storage.total,
      used: storage.used - freed,
      free: storage.free + freed,
    );
    return (deleted: remotePaths, errors: const <String>[]);
  }

  @override
  Future<({List<String> deleted, List<String> errors})> deleteEmptyDirectories(
    String deviceId,
    List<String> dirPaths,
  ) async {
    deletedEmptyDirs.addAll(dirPaths);
    return (deleted: dirPaths, errors: const <String>[]);
  }
}

void main() {
  late Directory tempBackupDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tempBackupDir = Directory.systemTemp.createTempSync('mobile_cleaner_test');
  });

  tearDown(() {
    if (tempBackupDir.existsSync()) tempBackupDir.deleteSync(recursive: true);
  });

  group('MobileCleanerController', () {
    test('scans device and runs 1-click auto clean respecting toggles', () async {
      final backend = FakeMobileCleanerBackend();
      final controller = MobileCleanerController(backend: backend);
      addTearDown(controller.dispose);

      await controller.load();
      expect(controller.hasReadyDevice, isTrue);

      await controller.scanDevice();
      expect(controller.hasScanned, isTrue);
      expect(controller.apps, hasLength(4));
      expect(controller.files, hasLength(5));
      expect(controller.storage.segments, isNotEmpty);

      // Disable leftover APK rule so the APK is preserved during auto-clean.
      await controller.toggleAutoRule(AutoCleanRuleKind.leftoverApks, false);

      final result = await controller.runAutoClean();
      expect(backend.trimCacheCalls, 1);
      expect(
        backend.deletedRemotePaths,
        containsAll([
          '/storage/emulated/0/DCIM/.thumbnails/1234.jpg',
          '/storage/emulated/0/Download/crash.log',
        ]),
      );
      expect(
        backend.deletedRemotePaths,
        isNot(contains('/storage/emulated/0/Download/old_installer.apk')),
      );
      expect(backend.deletedEmptyDirs, hasLength(2));
      expect(controller.emptyDirs, isEmpty);
      expect(result.freedBytes, greaterThan(0));
      expect(controller.gainedFreeBytes, greaterThan(0));
    });

    test('protects coreLocked apps and supports system app uninstall & restore', () async {
      final backend = FakeMobileCleanerBackend();
      final controller = MobileCleanerController(backend: backend);
      addTearDown(controller.dispose);

      await controller.load();
      await controller.scanDevice();

      final core = controller.apps.firstWhere(
        (a) => a.packageName == 'com.android.systemui',
      );
      controller.toggleAppSelected(core, true);
      expect(controller.selectedAppPackages, isNot(contains(core.packageName)));

      // Selecting safe system bloatware picks MIUI Analytics only.
      controller.selectSafeSystemApps();
      expect(controller.selectedAppPackages, {'com.miui.analytics'});

      await controller.uninstallApps(controller.selectedApps);
      expect(backend.uninstalledPackages, ['com.miui.analytics']);

      // System app now appears under uninstalledSystem filter and can be restored.
      controller.setAppFilter(MobileAppFilter.uninstalledSystem);
      expect(
        controller.filteredApps.map((a) => a.packageName),
        containsAll(['com.miui.analytics', 'com.facebook.services']),
      );

      final miui = controller.apps.firstWhere(
        (a) => a.packageName == 'com.miui.analytics',
      );
      final restored = await controller.restoreApp(miui);
      expect(restored, isTrue);
      expect(backend.restoredPackages, ['com.miui.analytics']);
      expect(
        controller.apps
            .firstWhere((a) => a.packageName == 'com.miui.analytics')
            .isUninstalledForUser,
        isFalse,
      );
    });

    test('backup-before-delete skips remote deletion if backup fails', () async {
      final backend = FakeMobileCleanerBackend(
        failPullForPaths: {'/storage/emulated/0/DCIM/Camera/VID_001.mp4'},
      );
      final controller = MobileCleanerController(backend: backend);
      addTearDown(controller.dispose);

      await controller.load();
      await controller.scanDevice();

      final img = controller.files.firstWhere((f) => f.name == 'IMG_001.jpg');
      final vid = controller.files.firstWhere((f) => f.name == 'VID_001.mp4');

      final res = await controller.deleteFiles(
        [img, vid],
        backupFirst: true,
        backupDir: tempBackupDir.path,
      );

      // IMG_001.jpg backed up cleanly -> deleted.
      // VID_001.mp4 backup failed -> skipped and preserved on the device!
      expect(res.succeeded, 1);
      expect(res.skipped, 1);
      expect(backend.deletedRemotePaths, [img.path]);
      expect(controller.files.any((f) => f.path == vid.path), isTrue);
      expect(controller.files.any((f) => f.path == img.path), isFalse);
    });

    test('categorizes large files, folder browser and wireless ADB', () async {
      final backend = FakeMobileCleanerBackend();
      final controller = MobileCleanerController(backend: backend);
      addTearDown(controller.dispose);

      await controller.load();
      await controller.scanDevice();

      // Default large file threshold is 50 MB -> VID_001 (180 MB) + APK (65 MB).
      controller.setMediaTab(MobileMediaViewTab.largeFiles);
      expect(controller.filteredMediaFiles.map((f) => f.name), [
        'VID_001.mp4',
        'old_installer.apk',
      ]);

      await controller.setLargeFileMinBytes(100 * 1000 * 1000);
      expect(controller.filteredMediaFiles.map((f) => f.name), ['VID_001.mp4']);

      // Manual folder browser aggregates subfolder sizes without extra ADB calls.
      controller.setMediaTab(MobileMediaViewTab.browser);
      expect(
        controller.currentSubfolders.map((d) => d.name),
        containsAll(['DCIM', 'Download']),
      );
      controller.openFolder('/storage/emulated/0/DCIM');
      expect(
        controller.currentSubfolders.map((d) => d.name),
        contains('Camera'),
      );
      controller.navigateUpFolder();
      expect(controller.currentBrowseDir, androidStorageRoot);

      // Wireless ADB switch remembers recent endpoint.
      final endpoint = await controller.switchUsbToWifi();
      expect(endpoint, '192.168.1.50:5555');
      expect(controller.settings.recentWifiHosts, contains('192.168.1.50:5555'));
      expect(controller.selectedDeviceId, '192.168.1.50:5555');
    });
  });
}
