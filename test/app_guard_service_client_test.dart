import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:amc_app_guard/amc_app_guard.dart';
import 'package:app_management_center/app/modules/app_guard/models/app_guard_models.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_password.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_prompt_host.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_service.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_service_client.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_store.dart';
import 'package:app_management_center/app/modules/app_guard/views/app_guard_prompt_app.dart';
import 'package:app_management_center/app/modules/safe/services/safe_vault.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'app_guard_test_support.dart';

/// A stand-in for amc_app_guard_service.exe behind the pipe: the same ops and
/// reply shapes as windows/app_guard_service/guard_core.cpp.
class FakeService implements AppGuardServiceTransport {
  bool present = true;
  bool installed = true;
  bool hasPassword = true;
  String password = '2468';
  bool enabled = true;
  bool relockOnScreenLock = false;
  int maxUnlockMinutes = 0;
  List<Map<String, Object?>> apps = [
    {
      'id': 'svc1',
      'name': 'Google Chrome',
      'path': r'C:\Chrome\chrome.exe',
      'exeName': 'chrome.exe',
      'enabled': true,
    },
  ];
  List<Map<String, Object?>> pending = [];
  int failures = 0;
  String? token;
  int tokens = 0;
  bool uninstallAuthorized = false;
  final requests = <Map<String, Object?>>[];

  // Phase 2C.
  List<Map<String, Object?>> logEntries = [];
  List<Map<String, Object?>> phones = [];
  String alertMode = 'failures';
  int alertAfter = 3;
  Map<String, Object?> decisionReply = {'ok': true};

  List<String> get ops => [for (final r in requests) r['op'] as String];
  Map<String, Object?> last(String op) =>
      requests.lastWhere((r) => r['op'] == op);

  Map<String, Object?> _check(Object? typed) {
    if (!hasPassword) return {'ok': false, 'error': 'no_password'};
    if (typed == password) {
      failures = 0;
      return {'ok': true};
    }
    failures++;
    return {
      'ok': false,
      'error': 'wrong',
      'failures': failures,
      'triesLeft': failures < 5 ? 5 - failures : 1,
      if (failures >= 5) 'lockedForMs': 30000,
    };
  }

  String _newToken() => token = 'token${++tokens}'.padRight(32, '0');

  void _settings(Map<String, Object?> r) {
    if (r.containsKey('apps')) {
      apps = [
        for (final a in r['apps'] as List) Map<String, Object?>.from(a as Map),
      ];
    }
    if (r.containsKey('enabled')) enabled = r['enabled'] == true;
    if (r.containsKey('relockOnScreenLock')) {
      relockOnScreenLock = r['relockOnScreenLock'] == true;
    }
    if (r.containsKey('maxUnlockMinutes')) {
      maxUnlockMinutes = r['maxUnlockMinutes'] as int;
    }
    if (r.containsKey('phones')) {
      phones = [
        for (final p in r['phones'] as List)
          Map<String, Object?>.from(p as Map),
      ];
    }
    if (r.containsKey('alertMode')) alertMode = r['alertMode'] as String;
    if (r.containsKey('alertAfter')) alertAfter = r['alertAfter'] as int;
  }

  int get logLast =>
      logEntries.isEmpty ? 0 : logEntries.last['seq'] as int;

  Map<String, Object?> handle(Map<String, Object?> r) {
    switch (r['op']) {
      case 'hello':
        return {
          'ok': true,
          'version': 1,
          'mode': 'service',
          'hasPassword': hasPassword,
          'enabled': enabled,
        };
      case 'status':
        return {
          'ok': true,
          'mode': 'service',
          'enabled': enabled,
          'hasPassword': hasPassword,
          'relockOnScreenLock': relockOnScreenLock,
          'maxUnlockMinutes': maxUnlockMinutes,
          'failures': failures,
          'apps': [
            for (final a in apps)
              if (r['icons'] == true) a else ({...a}..remove('icon')),
          ],
          'pending': pending,
          'unlocked': ['svc1'],
          'unprotected': const [],
          'etw': true,
          'watching': enabled,
          'phones': phones,
          'alertMode': alertMode,
          'alertAfter': alertAfter,
          'logLast': logLast,
        };
      case 'login':
        final check = _check(r['password']);
        return check['ok'] == true ? {'ok': true, 'token': _newToken()} : check;
      case 'verify':
        return _check(r['password']);
      case 'setup':
        if (hasPassword) return {'ok': false, 'error': 'has_password'};
        hasPassword = true;
        password = r['password'] as String;
        _settings(r);
        return {'ok': true, 'token': _newToken()};
      case 'configure':
        if (r['token'] != token) return {'ok': false, 'error': 'auth'};
        _settings(r);
        return {'ok': true};
      case 'setPassword':
        if (r['token'] != token) return {'ok': false, 'error': 'auth'};
        password = r['newPassword'] as String;
        return {'ok': true};
      case 'authorizeUninstall':
        if (r['token'] != token) return {'ok': false, 'error': 'auth'};
        uninstallAuthorized = true;
        return {'ok': true};
      case 'prompt':
        if (r['holdId'] != 7) return {'ok': false, 'error': 'not_found'};
        return {
          'ok': true,
          'holdId': 7,
          'appName': 'Google Chrome',
          'appPath': r'C:\Chrome\chrome.exe',
          'relock': false,
          'timeoutSeconds': 118,
          'icon': base64Encode([1, 2, 3]),
          'lockedForMs': 30000,
        };
      case 'unlock':
        final check = _check(r['password']);
        return check;
      case 'cancel':
        return {'ok': true};
      case 'log':
        final after = r['after'] as int? ?? 0;
        return {
          'ok': true,
          'entries': [
            for (final e in logEntries)
              if ((e['seq'] as int) > after) e,
          ],
          'last': logLast,
        };
      case 'phoneDecision':
        return decisionReply;
    }
    return {'ok': false, 'error': 'unknown_op'};
  }

  @override
  Future<AppGuardTransportReply> send(String request, Duration timeout) async {
    if (!present) {
      return const AppGuardTransportReply(
        connected: false,
        error: 'not_running',
      );
    }
    final decoded = Map<String, Object?>.from(jsonDecode(request) as Map);
    requests.add(decoded);
    return AppGuardTransportReply(
      connected: true,
      reply: jsonEncode(handle(decoded)),
    );
  }

  @override
  Future<AppGuardServiceState> state() async =>
      AppGuardServiceState(installed: installed, running: present);
}

class FakePlatform implements AppGuardPlatform {
  final _events = StreamController<AppGuardEvent>.broadcast(sync: true);
  final configures = <Map<String, Object?>>[];
  AppGuardStatus nextStatus = const AppGuardStatus.idle();

  @override
  bool get supported => true;
  @override
  Stream<AppGuardEvent> get events => _events.stream;

  @override
  Future<void> configure({
    required bool enabled,
    required List<AppGuardRule> rules,
    Set<String> trustRules = const {},
    List<AppGuardProcess> trustProcesses = const [],
    bool ignoreOwnTree = true,
  }) async => configures.add({
    'enabled': enabled,
    'rules': [for (final r in rules) r.id],
    'trustRules': trustRules,
  });

  @override
  Future<bool> release(int holdId) async => true;
  @override
  Future<bool> kill(int holdId) async => true;
  @override
  Future<int> relock(Set<String> ruleIds) async => 0;
  @override
  Future<AppGuardStatus> status() async => nextStatus;
  @override
  Future<List<AppDescriptor>> installedApps() async => const [];
  @override
  Future<List<AppDescriptor>> runningApps() async => const [];
  @override
  Future<AppDescriptor?> describe(String path) async => null;
}

class FakePrompt implements AppGuardPromptHost {
  int hides = 0;
  @override
  void attach({
    required AppGuardSubmit onSubmit,
    required AppGuardCancel onCancel,
  }) {}
  @override
  Future<void> show(AppGuardPromptRequest request) async {}
  @override
  Future<void> hide() async => hides++;
}

class FakeHooks implements AppGuardDesktopHooks {
  final background = <bool>[];
  @override
  Future<String?> ensureAutoStart() async => null;
  @override
  void onShutdown(Future<void> Function() save) {}
  @override
  Future<void> setBackground(bool enabled) async => background.add(enabled);
}

class FakeInstaller extends AppGuardServiceInstaller {
  FakeInstaller(this.service);
  final FakeService service;
  final calls = <String>[];
  String? failWith;

  @override
  Future<void> install() async {
    calls.add('install');
    if (failWith != null) throw AppGuardServiceException(failWith!);
    service
      ..present = true
      ..installed = true
      ..hasPassword = false
      ..apps = [];
  }

  @override
  Future<void> uninstall() async {
    calls.add('uninstall');
    if (!service.uninstallAuthorized) {
      throw const AppGuardServiceException('refused');
    }
    service
      ..present = false
      ..installed = false;
  }

  @override
  Future<void> resetPassword() async {
    calls.add('reset');
    service
      ..hasPassword = false
      ..enabled = false;
  }
}

AppGuardPasswordHasher cheapHasher() => AppGuardPasswordHasher(
  derive: (password, salt, params) async =>
      sha256.convert([...utf8.encode(password), ...salt]).bytes,
);

String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Argon2id matches the service', () {
    // The same vectors windows/app_guard_service/argon2.cpp checks in
    // Argon2SelfTest, so a hash made by either side verifies on the other.
    final salt = List<int>.generate(16, (i) => i);
    const params = SafeKdfParams(memoryKiB: 64, iterations: 2, parallelism: 1);

    test('ASCII password', () async {
      expect(
        hex(await deriveSafeKey('2468', salt, params)),
        '5e4693e7bdf87f22936aaad8ace098e355175796f6cdfaceb5e41a347fcae938',
      );
    });

    test('Vietnamese password is hashed as UTF-8', () async {
      expect(
        hex(await deriveSafeKey('mật khẩu', salt, params)),
        '60053471f05f56c2ead469678be260f3cd3f5f9f3a31b19aca8e191627be3ebf',
      );
    });
  });

  group('client', () {
    late FakeService service;
    late AppGuardServiceClient client;
    final now = DateTime.utc(2026, 11, 28, 9);

    setUp(() {
      service = FakeService();
      client = AppGuardServiceClient(transport: service, now: () => now);
    });

    test('no service answers: hello and status are null', () async {
      service.present = false;
      expect(await client.hello(), isNull);
      expect(await client.status(), isNull);
      final answer = await client.login('2468');
      expect(answer.ok, isFalse);
      expect(answer.connected, isFalse);
      expect(answer.message, 'Không liên lạc được với dịch vụ bảo vệ.');
    });

    test('status carries apps, holds, unlocks and a lockout', () async {
      service.pending = [
        {
          'holdId': 3,
          'ruleId': 'svc1',
          'pid': 42,
          'session': 1,
          'name': 'chrome.exe',
          'path': r'C:\Chrome\chrome.exe',
          'relock': true,
        },
      ];
      service.failures = 5;
      final raw = service.handle({'op': 'status'})..['lockedForMs'] = 45000;
      final status = AppGuardServiceStatus.fromJson(raw, now: now)!;
      expect(status.apps.single.exeName, 'chrome.exe');
      expect(status.pending.single.holdId, 3);
      expect(status.pending.single.relock, isTrue);
      expect(status.unlocked, {'svc1'});
      expect(status.lockedUntil, now.add(const Duration(seconds: 45)));
      expect(status.etw, isTrue);
    });

    test(
      'wrong passwords say how many tries are left, then how long to wait',
      () async {
        var answer = await client.login('nope');
        expect(answer.message, 'Sai mật khẩu. Còn 4 lần thử.');
        for (var i = 0; i < 3; i++) {
          answer = await client.login('nope');
        }
        answer = await client.login('nope');
        expect(answer.message, 'Sai mật khẩu. Thử lại sau 30 giây.');
        expect(answer.lockedUntil, now.add(const Duration(seconds: 30)));
        final locked = AppGuardServiceAnswer({
          'ok': false,
          'error': 'locked',
          'lockedForMs': 125000,
        });
        expect(locked.message, 'Sai quá nhiều lần. Thử lại sau 3 phút.');
      },
    );

    test('setup sends the password, the apps and what to trust', () async {
      service.hasPassword = false;
      final app = GuardedApp(
        id: 'a1',
        name: 'Zalo',
        path: r'C:\Zalo\Zalo.exe',
        addedAt: DateTime.utc(2026),
        exeName: 'zalo.exe',
      );
      final answer = await client.setup(
        password: 'secret',
        enabled: true,
        apps: [app],
        trustProcesses: const [
          AppGuardProcess(pid: 9, created: 133000000000000000),
        ],
      );
      expect(answer.ok, isTrue);
      expect(answer.token, isNotNull);
      final sent = service.last('setup');
      expect(sent['password'], 'secret');
      expect(sent['enabled'], isTrue);
      expect((sent['apps'] as List).single['exeName'], 'zalo.exe');
      expect(sent['trustProcesses'], [
        {'pid': 9, 'created': 133000000000000000},
      ]);
      expect(sent.containsKey('relockOnScreenLock'), isFalse);
    });

    test('a console service is reached by name, without the strict check', () {
      addTearDown(() {
        AppGuardServiceClient.pipeName = 'AmcAppGuard';
        AppGuardServiceClient.strict = true;
      });
      AppGuardServiceClient.configureFromArgs([
        '--app-guard-prompt-standalone',
        '--app-guard-service-pipe=AmcAppGuard-console',
      ]);
      expect(AppGuardServiceClient.pipeName, 'AmcAppGuard-console');
      expect(AppGuardServiceClient.strict, isFalse);
    });
  });

  group('AppGuardService', () {
    late Directory directory;
    late FakeService remote;
    late FakePlatform platform;
    late FakeHooks hooks;
    late FakeInstaller installer;

    AppGuardService make({bool withClient = true}) => AppGuardService(
      platform: platform,
      store: AppGuardStore(path: p.join(directory.path, 'app_guard.json')),
      hasher: cheapHasher(),
      prompt: FakePrompt(),
      hooks: hooks,
      serviceClient: withClient
          ? AppGuardServiceClient(transport: remote)
          : null,
      serviceInstaller: installer,
      serviceWaitStep: Duration.zero,
    );

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('app_guard_svc_test');
      remote = FakeService();
      platform = FakePlatform();
      hooks = FakeHooks();
      installer = FakeInstaller(remote);
    });

    tearDown(() => deleteWhenFree(directory));

    Future<AppGuardService> localGuard() async {
      final guard = make();
      await guard.start();
      await guard.setPassword('2468');
      await guard.addApp(
        const AppDescriptor(
          name: 'Zalo',
          path: r'C:\Zalo\Zalo.exe',
          exeName: 'Zalo.exe',
        ),
      );
      await guard.setEnabled(true);
      return guard;
    }

    test(
      'falls back to the in-process watcher when no service answers',
      () async {
        remote.present = false;
        remote.installed = false;
        final guard = await localGuard();
        expect(guard.serviceMode, isFalse);
        expect(guard.serviceWarning, isNull);
        expect(platform.configures.last['enabled'], isTrue);
        expect(hooks.background.last, isTrue);
        expect(remote.requests, isEmpty);
      },
    );

    test('an installed service that does not answer is reported', () async {
      remote.present = false;
      remote.installed = true;
      final guard = make();
      await guard.start();
      expect(guard.serviceMode, isFalse);
      expect(guard.serviceWarning, contains('không phản hồi'));
    });

    test('without a client (macOS, tests) nothing is asked', () async {
      final guard = make(withClient: false);
      await guard.start();
      expect(guard.serviceSupported, isFalse);
      expect(remote.requests, isEmpty);
    });

    test(
      'uses the service when it answers, never the in-process watcher',
      () async {
        final guard = make();
        await guard.start();
        expect(guard.serviceMode, isTrue);
        expect(guard.hasPassword, isTrue);
        expect(guard.enabled, isTrue);
        expect(guard.apps.single.id, 'svc1');
        expect(guard.unlockedRules, {'svc1'});
        expect(platform.configures, isEmpty);
        expect(remote.ops, ['hello', 'status', 'log']);
        expect(remote.last('status')['icons'], isTrue);
      },
      skip: !Platform.isWindows,
    );

    test('changes need the password first, then carry its token', () async {
      final guard = make();
      await guard.start();
      await expectLater(
        guard.setRelockOnScreenLock(true),
        throwsA(isA<AppGuardException>()),
      );
      expect(remote.relockOnScreenLock, isFalse);

      final wrong = await guard.checkPassword('0000');
      expect(wrong.ok, isFalse);
      expect(wrong.error, 'Sai mật khẩu. Còn 4 lần thử.');

      expect((await guard.checkPassword('2468')).ok, isTrue);
      await guard.setRelockOnScreenLock(true);
      await guard.setMaxUnlockMinutes(30);
      expect(remote.relockOnScreenLock, isTrue);
      expect(remote.maxUnlockMinutes, 30);
      expect(remote.last('configure')['token'], remote.token);
      await guard.setEnabled(false);
      expect(remote.enabled, isFalse);
      expect(platform.configures, isEmpty);
    }, skip: !Platform.isWindows);

    test(
      'an expired token is dropped and the service state shown again',
      () async {
        final guard = make();
        await guard.start();
        await guard.checkPassword('2468');
        remote.token = 'expired';
        await expectLater(
          guard.setRelockOnScreenLock(true),
          throwsA(
            isA<AppGuardException>().having(
              (e) => e.message,
              'message',
              contains('hết hạn'),
            ),
          ),
        );
        expect(guard.config.relockOnScreenLock, isFalse);
        await expectLater(
          guard.setRelockOnScreenLock(true),
          throwsA(
            isA<AppGuardException>().having(
              (e) => e.message,
              'message',
              contains('Nhập lại'),
            ),
          ),
        );
      },
      skip: !Platform.isWindows,
    );

    test('installing moves the lock into the service', () async {
      remote.present = false;
      remote.installed = false;
      final guard = await localGuard();
      platform.nextStatus = const AppGuardStatus(
        running: true,
        holds: [],
        unlockedRules: {},
        allowed: [AppGuardProcess(pid: 77, created: 133000000000000001)],
      );
      await expectLater(
        guard.installService('0000'),
        throwsA(isA<AppGuardException>()),
      );
      expect(installer.calls, isEmpty);

      await guard.installService('2468');
      expect(installer.calls, ['install']);
      expect(guard.serviceMode, isTrue);
      final setup = remote.last('setup');
      expect(setup['password'], '2468');
      expect(setup['enabled'], isTrue);
      expect((setup['apps'] as List).single['exeName'], 'zalo.exe');
      expect(setup['trustProcesses'], [
        {'pid': 77, 'created': 133000000000000001},
      ]);
      // AMC lets go of its own watcher only after the service has it.
      expect(platform.configures.last['enabled'], isFalse);
      expect(hooks.background.last, isFalse);
      // The token from setup is good for the next change.
      await guard.setMaxUnlockMinutes(15);
      expect(remote.maxUnlockMinutes, 15);
    }, skip: !Platform.isWindows);

    test('a cancelled UAC prompt leaves AMC guarding in-process', () async {
      remote.present = false;
      remote.installed = false;
      final guard = await localGuard();
      installer.failWith = 'Bạn đã huỷ yêu cầu quyền quản trị.';
      await expectLater(
        guard.installService('2468'),
        throwsA(
          isA<AppGuardException>().having(
            (e) => e.message,
            'message',
            contains('huỷ'),
          ),
        ),
      );
      expect(guard.serviceMode, isFalse);
      expect(platform.configures.last['enabled'], isTrue);
    }, skip: !Platform.isWindows);

    test(
      'uninstalling asks the service, then AMC guards in-process again',
      () async {
        final guard = make();
        await guard.start();
        await guard.checkPassword('2468');
        // Also renews AMC's own hash, kept for guarding without the service.
        await guard.setPassword('2468');
        await guard.uninstallService();
        expect(remote.ops, contains('authorizeUninstall'));
        expect(installer.calls, ['uninstall']);
        expect(guard.serviceMode, isFalse);
        final last = platform.configures.last;
        expect(last['enabled'], isTrue);
        expect(last['trustRules'], {'svc1'});
        // AMC's own hash was kept in step, so the same password works here.
        expect((await guard.checkPassword('2468')).ok, isTrue);
      },
      skip: !Platform.isWindows,
    );

    test(
      'a forgotten password is cleared in the service, then set again',
      () async {
        final guard = make();
        await guard.start();
        await guard.resetServicePassword();
        expect(installer.calls, ['reset']);
        expect(guard.hasPassword, isFalse);
        await guard.setPassword('9999');
        expect(remote.last('setup')['password'], '9999');
        expect(guard.hasPassword, isTrue);
      },
      skip: !Platform.isWindows,
    );

    test('quitting AMC is not guarded while the service guards', () async {
      final guard = make();
      await guard.start();
      await guard.handOff();
      expect(remote.ops, isNot(contains('configure')));
    }, skip: !Platform.isWindows);
  });

  group('service prompt', () {
    late FakeService remote;
    late List<String> window;
    const channel = MethodChannel('test/app_guard_prompt_window');

    setUp(() {
      remote = FakeService();
      window = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            window.add(call.method);
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    ServicePromptLink link(int hold) => ServicePromptLink(
      client: AppGuardServiceClient(transport: remote),
      holdId: hold,
      window: channel,
    );

    test('shows what the service says about the frozen app', () async {
      final snapshot = await link(7).ready() as Map;
      expect(snapshot['holdId'], 7);
      expect(snapshot['appName'], 'Google Chrome');
      expect(snapshot['icon'], Uint8List.fromList([1, 2, 3]));
      expect(snapshot['lockedUntilMs'], isA<int>());
    });

    test('a hold answered elsewhere shows why', () async {
      final snapshot = await link(8).ready() as Map;
      expect(snapshot['holdId'], 0);
      expect(snapshot['error'], 'Yêu cầu mở khoá này đã hết hạn.');
    });

    test('the right password unlocks and closes the window', () async {
      final prompt = link(7);
      final wrong = await prompt.submit(7, '1111');
      expect(wrong!['ok'], isFalse);
      expect(wrong['error'], 'Sai mật khẩu. Còn 4 lần thử.');
      expect(window, isEmpty);
      final right = await prompt.submit(7, '2468');
      expect(right!['ok'], isTrue);
      expect(remote.last('unlock')['password'], '2468');
      expect(window, ['close']);
    });

    test('cancel tells the service and closes', () async {
      await link(7).cancel(7);
      expect(remote.last('cancel')['holdId'], 7);
      expect(window, ['close']);
    });
  });
}
