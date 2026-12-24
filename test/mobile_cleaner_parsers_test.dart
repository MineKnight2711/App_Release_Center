import 'package:app_management_center/app/modules/mobile_cleaner/models/auto_clean_rule.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/mobile_app_info.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/mobile_device.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/models/mobile_file_entry.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/services/adb_shell.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/services/android_adb_backend.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/services/android_bloatware_catalog.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/services/android_shell_parsers.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/services/mobile_cleaner_backend.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAdbShell extends AdbShell {
  _FakeAdbShell({this.responder});

  final AdbProcessResult Function(List<String> args)? responder;
  final List<List<String>> recorded = [];

  @override
  String? resolveExecutable() => '/fake/adb';

  @override
  Future<AdbProcessResult> run(
    List<String> args, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    recorded.add(args);
    return responder?.call(args) ?? const AdbProcessResult(exitCode: 0);
  }
}

void main() {
  group('parseAdbDevices', () {
    test('parses USB, Wi-Fi, mDNS, emulator, unauthorized and offline', () {
      const raw = '''
* daemon not running; starting now at tcp:5037
* daemon started successfully
List of devices attached
R5CR123456A            device usb:1-1 product:o1qxxx model:SM_G991B device:o1q transport_id:1
192.168.1.42:5555      device product:husky model:Pixel_8_Pro device:husky transport_id:2
adb-ABC-xyz._adb-tls-connect._tcp device product:mi13 model:2211133G transport_id:3
emulator-5554          device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 transport_id:4
UNAUTH999              unauthorized usb:1-2 transport_id:5
OFFLINE888             offline usb:1-3 transport_id:6
''';
      final devices = parseAdbDevices(raw);
      expect(devices, hasLength(6));

      expect(devices[0].id, 'R5CR123456A');
      expect(devices[0].state, MobileDeviceState.ready);
      expect(devices[0].connectionType, MobileConnectionType.usb);
      expect(devices[0].model, 'SM_G991B');

      expect(devices[1].connectionType, MobileConnectionType.wifi);
      expect(devices[1].isWireless, isTrue);

      expect(devices[2].connectionType, MobileConnectionType.wifi);

      expect(devices[3].connectionType, MobileConnectionType.emulator);

      expect(devices[4].state, MobileDeviceState.unauthorized);
      expect(devices[4].guidanceMessage, contains('USB Debugging'));

      expect(devices[5].state, MobileDeviceState.offline);
    });
  });

  group('parseDfKilobytes', () {
    test('handles single-line and two-line wrapped Android df output', () {
      const wrapped = '''
Filesystem               1K-blocks     Used Available Use% Mounted on
/dev/block/dm-52
                         115000000 45000000  70000000  39% /data
/dev/fuse                115000000 48000000  67000000  42% /storage/emulated/0
''';
      final usage = parseDfKilobytes(wrapped);
      expect(usage.total, 115000000 * 1024);
      expect(usage.used, 48000000 * 1024);
      expect(usage.free, 67000000 * 1024);
    });
  });

  group('package parsers', () {
    test('parsePmPackagesWithPaths splits on the last equals sign', () {
      const raw = '''
package:/data/app/~~aB==/com.example.app-xy==/base.apk=com.example.app
package:/system/priv-app/MiuiAnalytics/MiuiAnalytics.apk=com.miui.analytics
''';
      final map = parsePmPackagesWithPaths(raw);
      expect(
        map['com.example.app'],
        '/data/app/~~aB==/com.example.app-xy==/base.apk',
      );
      expect(
        map['com.miui.analytics'],
        '/system/priv-app/MiuiAnalytics/MiuiAnalytics.apk',
      );
    });

    test('parseDumpsysDiskstats extracts code, data and cache sizes', () {
      const raw = '''
Latency: 1ms
Package Names: ["com.zing.zalo","com.miui.analytics"]
App Sizes: [120000000, 15000000]
App Data Sizes: [350000000, 2000000]
Cache Sizes: [85000000, 500000]
''';
      final stats = parseDumpsysDiskstats(raw);
      expect(stats['com.zing.zalo']?.codeBytes, 120000000);
      expect(stats['com.zing.zalo']?.dataBytes, 350000000);
      expect(stats['com.zing.zalo']?.cacheBytes, 85000000);
      expect(stats['com.miui.analytics']?.codeBytes, 15000000);
    });

    test('parseDumpsysPackagesMetadata reads version, flags and label', () {
      const raw = '''
  Package [com.miui.analytics] (12345):
    versionName=2.9.1
    installerPackageName=null
    pkgFlags=[ SYSTEM HAS_CODE ALLOW_CLEAR_USER_DATA ]
    nonLocalizedLabel=MIUI Analytics
  Package [com.zing.zalo] (67890):
    versionName=24.10.01
    installerPackageName=com.android.vending
    pkgFlags=[ HAS_CODE ]
''';
      final meta = parseDumpsysPackagesMetadata(raw);
      expect(meta['com.miui.analytics']?.isSystem, isTrue);
      expect(meta['com.miui.analytics']?.versionName, '2.9.1');
      expect(meta['com.miui.analytics']?.nonLocalizedLabel, 'MIUI Analytics');
      expect(meta['com.zing.zalo']?.isSystem, isFalse);
      expect(meta['com.zing.zalo']?.installerPackage, 'com.android.vending');
    });
  });

  group('file scanner parsing & classification', () {
    test('parses UTF-8 Vietnamese filenames, spaces, and classifies buckets', () {
      const raw =
          '4500000\t1700000000\t/sdcard/DCIM/Camera/Ảnh du lịch Đà Nẵng (1).jpg\n'
          '250000000\t1700000100\t/storage/emulated/0/Zalo/video họp nhóm.mp4\n'
          '95000000\t1700000200\t/storage/emulated/0/Download/app-release.apk\n'
          '3200000\t1700000300\t/storage/emulated/0/DCIM/.thumbnails/98765.jpg\n'
          '1200000\t1700000400\t/storage/emulated/0/DCIM/Camera/.trashed-171-IMG.jpg\n'
          '800000\t1700000500\t/storage/emulated/0/Android/data/com.foo/cache/net.bin\n'
          '45000\t1700000600\t/storage/emulated/0/Download/debug.log\n'
          '5200000\t1700000700\t/storage/emulated/0/Documents/bao_cao.pdf\n';

      final files = parseStatFileLines(raw);
      expect(files, hasLength(8));

      expect(
        files[0].path,
        '/storage/emulated/0/DCIM/Camera/Ảnh du lịch Đà Nẵng (1).jpg',
      );
      expect(files[0].category, MobileFileCategory.image);
      expect(files[0].source, MobileMediaSource.camera);
      expect(files[0].junkRuleKind, isNull);

      expect(files[1].category, MobileFileCategory.video);
      expect(files[1].source, MobileMediaSource.messaging);

      expect(files[2].category, MobileFileCategory.apk);
      expect(files[2].junkRuleKind, AutoCleanRuleKind.leftoverApks);

      expect(files[3].category, MobileFileCategory.junk);
      expect(files[3].junkRuleKind, AutoCleanRuleKind.thumbnailCaches);

      expect(files[4].category, MobileFileCategory.junk);
      expect(files[4].junkRuleKind, AutoCleanRuleKind.trashFiles);

      expect(files[5].category, MobileFileCategory.junk);
      expect(files[5].junkRuleKind, AutoCleanRuleKind.appExternalCaches);

      expect(files[6].category, MobileFileCategory.junk);
      expect(files[6].junkRuleKind, AutoCleanRuleKind.tempAndLogs);

      expect(files[7].category, MobileFileCategory.document);
    });
  });

  group('security guards & helpers', () {
    test('isAndroidPathAllowed blocks traversal, root & protected dirs', () {
      expect(isAndroidPathAllowed('/storage/emulated/0'), isFalse);
      expect(isAndroidPathAllowed('/sdcard'), isFalse);
      expect(isAndroidPathAllowed('/storage/emulated/0/DCIM'), isFalse);
      expect(isAndroidPathAllowed('/storage/emulated/0/DCIM/Camera'), isFalse);
      expect(isAndroidPathAllowed('/storage/emulated/0/Download'), isFalse);
      expect(isAndroidPathAllowed('/storage/emulated/0/Android/data'), isFalse);
      expect(
        isAndroidPathAllowed('/storage/emulated/0/Download/../../etc/passwd'),
        isFalse,
      );
      expect(isAndroidPathAllowed('/system/app/foo.apk'), isFalse);
      expect(isAndroidPathAllowed('/storage/emulated/0/a\nb.txt'), isFalse);
      expect(isAndroidPathAllowed('/storage/emulated/0/a\x00b.txt'), isFalse);

      expect(
        isAndroidPathAllowed('/storage/emulated/0/Download/old.apk'),
        isTrue,
      );
      expect(isAndroidPathAllowed('/sdcard/DCIM/Camera/IMG_001.jpg'), isTrue);
      expect(
        isAndroidPathAllowed('/storage/emulated/0/MyOldEmptyDir'),
        isTrue,
      );
    });

    test('quotePosixArg escapes single quotes and rejects control chars', () {
      expect(quotePosixArg("a'b c"), "'a'\\''b c'");
      expect(() => quotePosixArg('bad\npath'), throwsArgumentError);
      expect(() => quotePosixArg('bad\x00path'), throwsArgumentError);
    });

    test('parseWifiIpv4 ignores loopback and finds wlan0 address', () {
      const ipOut = '''
1: lo: <LOOPBACK>
    inet 127.0.0.1/8 scope host lo
24: wlan0: <BROADCAST,MULTICAST,UP>
    inet 192.168.1.88/24 brd 192.168.1.255 scope global wlan0
''';
      expect(parseWifiIpv4(ipOut), '192.168.1.88');
    });

    test('validates package names and host:port endpoints', () {
      expect(isValidAndroidPackageName('com.miui.analytics'), isTrue);
      expect(isValidAndroidPackageName('com.bad;rm -rf /'), isFalse);
      expect(isValidHostPort('192.168.1.25:5555'), isTrue);
      expect(isValidHostPort('192.168.1.25:99999'), isFalse);
      expect(isValidHostPort('192.168.1.25:5555;id'), isFalse);
    });
  });

  group('AndroidBloatwareCatalog', () {
    test('hard-locks core OS and anti-bootloop OEM packages', () {
      for (final pkg in const [
        'android',
        'com.android.systemui',
        'com.android.settings',
        'com.android.phone',
        'com.android.providers.settings',
        'com.miui.securitycenter',
        'com.xiaomi.finddevice',
      ]) {
        final info = AndroidBloatwareCatalog.classify(
          packageName: pkg,
          isSystem: true,
        );
        expect(info.safety, SystemAppSafety.coreLocked, reason: pkg);
      }
    });

    test('classifies safe bloatware, caution apps and unknown system apps', () {
      expect(
        AndroidBloatwareCatalog.classify(
          packageName: 'com.miui.analytics',
          isSystem: true,
        ).safety,
        SystemAppSafety.safe,
      );
      expect(
        AndroidBloatwareCatalog.classify(
          packageName: 'com.android.chrome',
          isSystem: true,
        ).safety,
        SystemAppSafety.caution,
      );
      expect(
        AndroidBloatwareCatalog.classify(
          packageName: 'com.google.android.gms',
          isSystem: true,
        ).safety,
        SystemAppSafety.expert,
      );
      expect(
        AndroidBloatwareCatalog.classify(
          packageName: 'com.unknown.oem.daemon',
          isSystem: true,
        ).safety,
        SystemAppSafety.expert,
      );
    });
  });

  group('AndroidAdbBackend safety enforcement', () {
    test('refuses coreLocked app uninstall without invoking adb', () async {
      final shell = _FakeAdbShell();
      final backend = AndroidAdbBackend(shell: shell);
      const coreApp = MobileAppInfo(
        packageName: 'com.android.systemui',
        displayName: 'System UI',
        isSystem: true,
        safety: SystemAppSafety.coreLocked,
      );

      await expectLater(
        backend.uninstallApp('SER1', coreApp),
        throwsA(isA<MobileCleanerException>()),
      );
      expect(shell.recorded, isEmpty);
    });

    test('uses --user 0 for system apps and adb uninstall for user apps', () async {
      final shell = _FakeAdbShell(
        responder: (_) => const AdbProcessResult(exitCode: 0, stdout: 'Success'),
      );
      final backend = AndroidAdbBackend(shell: shell);

      await backend.uninstallApp(
        'SER1',
        const MobileAppInfo(
          packageName: 'com.miui.analytics',
          displayName: 'MIUI Analytics',
          isSystem: true,
          safety: SystemAppSafety.safe,
        ),
      );
      await backend.uninstallApp(
        'SER1',
        const MobileAppInfo(
          packageName: 'com.example.game',
          displayName: 'Game',
          isSystem: false,
          safety: SystemAppSafety.safe,
        ),
      );

      expect(
        shell.recorded[0],
        ['-s', 'SER1', 'shell', "pm uninstall -k --user 0 'com.miui.analytics'"],
      );
      expect(shell.recorded[1], ['-s', 'SER1', 'uninstall', 'com.example.game']);
    });

    test('deleteRemotePaths refuses protected folders and deletes valid paths', () async {
      final shell = _FakeAdbShell();
      final backend = AndroidAdbBackend(shell: shell);

      final res = await backend.deleteRemotePaths(
        'SER1',
        const [
          '/storage/emulated/0/DCIM',
          '/etc/hosts',
          '/storage/emulated/0/Download/old.apk',
        ],
        notifyMediaStore: false,
      );

      expect(res.deleted, ['/storage/emulated/0/Download/old.apk']);
      expect(res.errors, hasLength(2));
      expect(shell.recorded, hasLength(1));
      expect(
        shell.recorded.single.last,
        "rm -f -- '/storage/emulated/0/Download/old.apk'",
      );
    });
  });
}
