import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:amc_app_guard/amc_app_guard.dart';
import 'package:app_management_center/app/modules/app_guard/models/app_guard_models.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_mac_watchdog.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_password.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_prompt_host.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_service.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_store.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_uac.dart';
import 'package:app_management_center/app/modules/app_guard/views/app_guard_prompt_app.dart';
import 'package:app_management_center/app/modules/app_guard/views/app_guard_view.dart';
import 'package:app_management_center/app/modules/safe/services/safe_vault.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'app_guard_test_support.dart';

class FakePlatform implements AppGuardPlatform {
  final events_ = StreamController<AppGuardEvent>.broadcast(sync: true);
  final configures = <Map<String, Object?>>[];
  final released = <int>[];
  final killed = <int>[];
  AppGuardStatus nextStatus = const AppGuardStatus.idle();

  @override
  bool get supported => true;

  @override
  Stream<AppGuardEvent> get events => events_.stream;

  @override
  Future<void> configure({
    required bool enabled,
    required List<AppGuardRule> rules,
    Set<String> trustRules = const {},
    List<AppGuardProcess> trustProcesses = const [],
    bool ignoreOwnTree = true,
  }) async {
    configures.add({
      'enabled': enabled,
      'rules': rules.map((r) => r.id).toList(),
      'trustRules': trustRules,
      'trustProcesses': trustProcesses,
    });
  }

  @override
  Future<bool> release(int holdId) async {
    released.add(holdId);
    return true;
  }

  @override
  Future<bool> kill(int holdId) async {
    killed.add(holdId);
    return true;
  }

  final relocks = <Set<String>>[];

  @override
  Future<int> relock(Set<String> ruleIds) async {
    relocks.add(ruleIds);
    return 1;
  }

  @override
  Future<AppGuardStatus> status() async => nextStatus;

  List<AppDescriptor> installed = const [];

  @override
  Future<List<AppDescriptor>> installedApps() async => installed;

  @override
  Future<List<AppDescriptor>> runningApps() async => const [];

  @override
  Future<AppDescriptor?> describe(String path) async => null;

  void hold(int holdId, String ruleId, {int pid = 100}) => events_.add(
    AppGuardHeld(
      holdId: holdId,
      ruleId: ruleId,
      pid: pid,
      name: 'chrome.exe',
      path: r'C:\Chrome\chrome.exe',
    ),
  );
}

class FakePrompt implements AppGuardPromptHost {
  late AppGuardSubmit submit;
  late AppGuardCancel cancel;
  final shown = <AppGuardPromptRequest>[];
  int hides = 0;

  @override
  void attach({
    required AppGuardSubmit onSubmit,
    required AppGuardCancel onCancel,
  }) {
    submit = onSubmit;
    cancel = onCancel;
  }

  @override
  Future<void> show(AppGuardPromptRequest request) async => shown.add(request);

  @override
  Future<void> hide() async => hides++;
}

class FakeHooks implements AppGuardDesktopHooks {
  final background = <bool>[];
  int autoStarts = 0;
  Future<void> Function()? shutdown;

  @override
  Future<String?> ensureAutoStart() async {
    autoStarts++;
    return null;
  }

  @override
  void onShutdown(Future<void> Function() save) => shutdown = save;

  @override
  Future<void> setBackground(bool enabled) async => background.add(enabled);
}

class FakeSystemAuth implements AppGuardSystemAuth {
  bool answer = true;
  @override
  Future<bool> available() async => true;
  @override
  Future<bool> authenticate(String reason) async => answer;
}

/// Argon2id costs seconds per test; a plain hash keeps the rules under test.
AppGuardPasswordHasher cheapHasher() => AppGuardPasswordHasher(
  derive: (password, salt, params) async =>
      sha256.convert([...utf8.encode(password), ...salt]).bytes,
);

const chrome = AppDescriptor(
  name: 'Google Chrome',
  path: r'C:\Chrome\chrome.exe',
  exeName: 'chrome.exe',
  originalFileName: 'chrome.exe',
  productName: 'Google Chrome',
);

const zalo = AppDescriptor(
  name: 'Zalo',
  path: r'C:\Zalo\Zalo.exe',
  exeName: 'Zalo.exe',
);

void main() {
  late Directory directory;
  late FakePlatform platform;
  late FakePrompt prompt;
  late FakeHooks hooks;
  late DateTime now;
  late int ids;

  AppGuardService make({Duration timeout = const Duration(minutes: 2)}) =>
      AppGuardService(
        platform: platform,
        store: AppGuardStore(path: p.join(directory.path, 'app_guard.json')),
        hasher: cheapHasher(),
        prompt: prompt,
        systemAuth: FakeSystemAuth(),
        hooks: hooks,
        now: () => now,
        newId: () => 'app${ids++}',
        promptTimeout: timeout,
      );

  Future<AppGuardService> ready({String password = '2468'}) async {
    final service = make();
    await service.start();
    await service.setPassword(password);
    await service.addApp(chrome);
    await service.setEnabled(true);
    return service;
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('app_guard_test');
    platform = FakePlatform();
    prompt = FakePrompt();
    hooks = FakeHooks();
    now = DateTime.utc(2026, 11, 27, 9);
    ids = 1;
  });

  tearDown(() => deleteWhenFree(directory));

  group('password', () {
    test('a short password is refused', () async {
      final service = make();
      await service.start();
      expect(
        () => service.setPassword('123'),
        throwsA(isA<AppGuardException>()),
      );
      expect(service.hasPassword, isFalse);
    });

    test(
      'wrong guesses count, lock out after five, and survive a restart',
      () async {
        final service = make();
        await service.start();
        await service.setPassword('2468');
        for (var i = 0; i < 4; i++) {
          final check = await service.checkPassword('0000');
          expect(check.ok, isFalse);
          expect(check.lockedUntil, isNull);
        }
        final fifth = await service.checkPassword('0000');
        expect(fifth.lockedUntil, now.add(const Duration(seconds: 30)));

        // Even the right password waits out the lockout.
        final early = await service.checkPassword('2468');
        expect(early.ok, isFalse);

        final reloaded = make();
        await reloaded.start();
        expect(reloaded.config.failures, 5);
        expect(reloaded.lockedUntil, isNotNull);

        now = now.add(const Duration(seconds: 31));
        expect((await reloaded.checkPassword('2468')).ok, isTrue);
        expect(reloaded.config.failures, 0);
      },
    );

    test('lockout doubles to a fifteen minute ceiling', () {
      expect(appGuardLockout(4), Duration.zero);
      expect(appGuardLockout(5), const Duration(seconds: 30));
      expect(appGuardLockout(6), const Duration(seconds: 60));
      expect(appGuardLockout(30), const Duration(minutes: 15));
    });

    test('the real Argon2id hasher round-trips', () async {
      final hasher = AppGuardPasswordHasher(
        params: const SafeKdfParams(
          memoryKiB: 64,
          iterations: 1,
          parallelism: 1,
        ),
      );
      final credential = await hasher.create('mật khẩu');
      expect(await hasher.verify(credential, 'mật khẩu'), isTrue);
      expect(await hasher.verify(credential, 'mat khau'), isFalse);
      final stored = AppGuardCredential.fromJson(
        jsonDecode(jsonEncode(credential.toJson())),
      );
      expect(await hasher.verify(stored!, 'mật khẩu'), isTrue);
    });

    test('the file never holds the password itself', () async {
      final service = make();
      await service.start();
      await service.setPassword('supersecret');
      final raw = await File(
        p.join(directory.path, 'app_guard.json'),
      ).readAsString();
      expect(raw, isNot(contains('supersecret')));
    });
  });

  group('apps', () {
    test('a new app is trusted while it is already running', () async {
      final service = make();
      await service.start();
      await service.setPassword('2468');
      await service.setEnabled(true);
      final guarded = await service.addApp(chrome);
      expect(platform.configures.last['enabled'], isTrue);
      expect(platform.configures.last['rules'], [guarded.id]);
      expect(platform.configures.last['trustRules'], {guarded.id});
    });

    test('the same app is not added twice', () async {
      final service = make();
      await service.start();
      final first = await service.addApp(chrome);
      final second = await service.addApp(chrome);
      expect(second.id, first.id);
      expect(service.apps, hasLength(1));
    });

    test('Windows and AMC itself cannot be locked', () async {
      final service = make();
      await service.start();
      for (final exe in ['explorer.exe', 'app_management_center.exe']) {
        expect(
          () => service.addApp(
            AppDescriptor(name: exe, path: 'C:\\$exe', exeName: exe),
          ),
          throwsA(isA<AppGuardException>()),
        );
      }
    });

    test('the version match is only sent with a product name', () {
      final withProduct = GuardedApp.fromDescriptor(
        chrome,
        id: 'a',
        addedAt: now,
      ).toRule();
      expect(withProduct.originalFileName, 'chrome.exe');
      final bare = GuardedApp.fromDescriptor(
        const AppDescriptor(
          name: 'X',
          path: r'C:\x.exe',
          exeName: 'x.exe',
          originalFileName: 'electron.exe',
        ),
        id: 'b',
        addedAt: now,
      ).toRule();
      expect(bare.originalFileName, isEmpty);
    });

    test('config round-trips through JSON', () {
      final config = AppGuardConfig(
        enabled: true,
        apps: [
          GuardedApp.fromDescriptor(
            AppDescriptor(
              name: 'Chrome',
              path: r'C:\c.exe',
              exeName: 'c.exe',
              icon: Uint8List.fromList([1, 2, 3]),
            ),
            id: 'a',
            addedAt: now,
          ),
        ],
        failures: 2,
        handoff: const [AppGuardProcess(pid: 4, created: 99)],
      );
      final back = AppGuardConfig.fromJson(
        jsonDecode(jsonEncode(config.toJson())) as Map<String, Object?>,
      );
      expect(back.enabled, isTrue);
      expect(back.apps.single.icon, [1, 2, 3]);
      expect(back.failures, 2);
      expect(back.handoff.single, const AppGuardProcess(pid: 4, created: 99));
    });
  });

  group('switching on', () {
    test('needs a password', () async {
      final service = make();
      await service.start();
      expect(() => service.setEnabled(true), throwsA(isA<AppGuardException>()));
    });

    test(
      'keeps AMC in the tray, starts it at sign-in, and trusts open apps',
      () async {
        final service = await ready();
        expect(hooks.background.last, isTrue);
        expect(hooks.autoStarts, 1);
        expect(platform.configures.last['trustRules'], {
          service.apps.single.id,
        });
      },
    );

    test(
      'a restart starts from the saved state without trusting rules',
      () async {
        await ready();
        final again = make();
        await again.start();
        expect(platform.configures.last['enabled'], isTrue);
        expect(platform.configures.last['trustRules'], isEmpty);
      },
    );
  });

  group('frozen apps', () {
    test('a hold shows the prompt with the app name', () async {
      final service = await ready();
      platform.hold(7, service.apps.single.id);
      await pumpEventQueue();
      expect(prompt.shown.single.holdId, 7);
      expect(prompt.shown.single.appName, 'Google Chrome');
      expect(service.pending.single.holdId, 7);
    });

    test('a wrong password leaves the app frozen', () async {
      final service = await ready();
      platform.hold(7, service.apps.single.id);
      await pumpEventQueue();
      final reply = await prompt.submit(7, '0000');
      expect(reply.ok, isFalse);
      expect(reply.error, contains('Còn 4 lần'));
      expect(platform.released, isEmpty);
      expect(service.pending, hasLength(1));
    });

    test('the right password releases the app and hides the prompt', () async {
      final service = await ready();
      final id = service.apps.single.id;
      platform.hold(7, id);
      await pumpEventQueue();
      final reply = await prompt.submit(7, '2468');
      expect(reply.ok, isTrue);
      expect(platform.released, [7]);
      expect(prompt.hides, greaterThan(0));
      expect(service.unlockedRules, {id});
      expect(service.pending, isEmpty);
    });

    test('a stale prompt cannot release a different hold', () async {
      final service = await ready();
      platform.hold(7, service.apps.single.id);
      await pumpEventQueue();
      final reply = await prompt.submit(8, '2468');
      expect(reply.ok, isFalse);
      expect(platform.released, isEmpty);
    });

    test('holds are answered one at a time, oldest first', () async {
      final service = await ready();
      final zaloApp = await service.addApp(zalo);
      platform.hold(1, service.apps.first.id);
      platform.hold(2, zaloApp.id, pid: 200);
      await pumpEventQueue();
      expect(prompt.shown.map((r) => r.holdId), [1]);
      await prompt.cancel(1);
      expect(platform.killed, [1]);
      expect(prompt.shown.map((r) => r.holdId), [1, 2]);
      expect(prompt.shown.last.appName, 'Zalo');
    });

    test('no answer before the timeout ends the app', () async {
      final service = make(timeout: const Duration(milliseconds: 40));
      await service.start();
      await service.setPassword('2468');
      await service.addApp(chrome);
      await service.setEnabled(true);
      platform.hold(9, service.apps.single.id);
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(platform.killed, [9]);
      expect(service.pending, isEmpty);
    });

    test('an app closed while frozen takes its prompt with it', () async {
      final service = await ready();
      platform.hold(7, service.apps.single.id);
      await pumpEventQueue();
      final hides = prompt.hides;
      platform.events_.add(
        const AppGuardHoldEnded(holdId: 7, reason: 'exited'),
      );
      await pumpEventQueue();
      expect(service.pending, isEmpty);
      expect(prompt.hides, hides + 1);
    });

    test('switching off drops waiting prompts (native resumes them)', () async {
      final service = await ready();
      platform.hold(7, service.apps.single.id);
      await pumpEventQueue();
      await service.setEnabled(false);
      expect(platform.configures.last['enabled'], isFalse);
      expect(service.pending, isEmpty);
      expect(hooks.background.last, isFalse);
    });

    test('relocked and unprotected events reach the state', () async {
      final service = await ready();
      final id = service.apps.single.id;
      platform.hold(7, id);
      await pumpEventQueue();
      await prompt.submit(7, '2468');
      platform.events_.add(AppGuardRelocked(ruleId: id));
      platform.events_.add(
        AppGuardUnprotected(
          ruleId: id,
          pid: 5,
          path: r'C:\Chrome\chrome.exe',
          reason: 'access_denied',
        ),
      );
      await pumpEventQueue();
      expect(service.unlockedRules, isEmpty);
      expect(service.unprotected.single.reason, 'access_denied');
    });
  });

  group('phase 2', () {
    test('turning the clock back does not shorten a lockout', () async {
      final service = make();
      await service.start();
      await service.setPassword('2468');
      for (var i = 0; i < 5; i++) {
        await service.checkPassword('0000');
      }
      final reloaded = make();
      await reloaded.start();
      now = now.subtract(const Duration(hours: 2));
      expect(reloaded.lockedUntil, isNotNull);
      expect((await reloaded.checkPassword('2468')).ok, isFalse);
    });

    test('a screen lock relocks open apps when asked to', () async {
      final service = await ready();
      final id = service.apps.single.id;
      platform.hold(7, id);
      await pumpEventQueue();
      await prompt.submit(7, '2468');
      platform.events_.add(const AppGuardSession(locked: true));
      await pumpEventQueue();
      expect(platform.relocks, isEmpty, reason: 'off by default');

      await service.setRelockOnScreenLock(true);
      platform.events_.add(const AppGuardSession(locked: true));
      await pumpEventQueue();
      expect(platform.relocks.single, isEmpty);
    });

    test('a relocked app is never killed by the prompt timeout', () async {
      final service = make(timeout: const Duration(milliseconds: 30));
      await service.start();
      await service.setPassword('2468');
      await service.addApp(chrome);
      await service.setEnabled(true);
      platform.events_.add(
        AppGuardHeld(
          holdId: 4,
          ruleId: service.apps.single.id,
          pid: 1,
          name: 'chrome.exe',
          path: r'C:\Chrome\chrome.exe',
          relock: true,
        ),
      );
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(platform.killed, isEmpty);
      expect(service.pending.single.relock, isTrue);
    });

    test('no prompt times out while the screen is locked', () async {
      final service = make(timeout: const Duration(milliseconds: 30));
      await service.start();
      await service.setPassword('2468');
      await service.addApp(chrome);
      await service.setEnabled(true);
      platform.events_.add(const AppGuardSession(locked: true));
      platform.hold(5, service.apps.single.id);
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(platform.killed, isEmpty);
      platform.events_.add(const AppGuardSession(locked: false));
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(platform.killed, [5]);
    });

    test('only valid unlock limits are accepted and saved', () async {
      final service = make();
      await service.start();
      await service.setMaxUnlockMinutes(30);
      expect(
        () => service.setMaxUnlockMinutes(7),
        throwsA(isA<AppGuardException>()),
      );
      final reloaded = make();
      await reloaded.start();
      expect(reloaded.config.maxUnlockMinutes, 30);
    });

    test(
      'lock all browsers adds every browser once and nothing else',
      () async {
        platform.installed = const [
          chrome,
          zalo,
          AppDescriptor(
            name: 'Edge',
            path: r'C:\Edge\msedge.exe',
            exeName: 'msedge.exe',
          ),
          AppDescriptor(
            name: 'Cốc Cốc',
            path: r'C:\CocCoc\browser.exe',
            exeName: 'browser.exe',
            productName: 'Cốc Cốc',
          ),
        ];
        final service = make();
        await service.start();
        expect(await service.lockAllBrowsers(), 3);
        expect(await service.lockAllBrowsers(), 0);
        expect(service.apps.map((a) => a.exeName).toSet(), {
          'chrome.exe',
          'msedge.exe',
          'browser.exe',
        });
      },
    );

    test(
      'the macOS watchdog restarts AMC only after a crash or a kill',
      () async {
        final calls = <String>[];
        final watchdog = AppGuardMacWatchdog(
          home: directory.path,
          executable: '/Applications/AMC.app/Contents/MacOS/AMC',
          run: (exe, args) async {
            calls.add('$exe ${args.join(' ')}');
            return ProcessResult(0, 0, exe == 'id' ? '501\n' : '', '');
          },
        );
        expect(await watchdog.install(), isNull);
        final plist = await File(watchdog.plistPath).readAsString();
        expect(plist, contains('<key>SuccessfulExit</key><false/>'));
        expect(plist, contains('/Applications/AMC.app/Contents/MacOS/AMC'));
        expect(calls.last, startsWith('launchctl bootstrap gui/501 '));
        await watchdog.remove();
        expect(File(watchdog.plistPath).existsSync(), isFalse);
        expect(
          await AppGuardMacWatchdog(
            home: directory.path,
            executable: '/tmp/amc',
          ).install(),
          isNotNull,
        );
      },
    );

    test('UAC status is read from the registry output', () {
      expect(
        AppGuardUac.parse('    ConsentPromptBehaviorAdmin    REG_DWORD    0x5'),
        5,
      );
      expect(
        AppGuardUac.parse('ConsentPromptBehaviorAdmin    REG_DWORD    0x1'),
        1,
      );
      expect(AppGuardUac.parse('nothing'), isNull);
    });
  });

  test('unlocked processes are handed to the next AMC start', () async {
    await ready();
    platform.nextStatus = const AppGuardStatus(
      running: true,
      holds: [],
      unlockedRules: {'app1'},
      allowed: [AppGuardProcess(pid: 42, created: 1234)],
    );
    await hooks.shutdown!();
    final again = make();
    await again.start();
    expect(platform.configures.last['trustProcesses'], const [
      AppGuardProcess(pid: 42, created: 1234),
    ]);
    // Used once, then forgotten.
    expect(again.config.handoff, isEmpty);
  });

  testWidgets('the prompt window shows the answer to a wrong password', (
    tester,
  ) async {
    const channel = MethodChannel('test/app_guard_prompt');
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      switch (call.method) {
        case 'ready':
          return {'holdId': 3, 'appName': 'Zalo', 'timeoutSeconds': 120};
        case 'submit':
          final password = (call.arguments as Map)['password'];
          return password == '2468'
              ? {'ok': true}
              : {'ok': false, 'error': 'Sai mật khẩu. Còn 4 lần thử.'};
      }
      return null;
    });
    await tester.pumpWidget(const AppGuardPromptApp(channel: channel));
    await tester.pumpAndSettle();
    expect(find.text('Zalo đang bị khoá'), findsOneWidget);
    expect(calls, contains('rendered'));

    await tester.enterText(
      find.byKey(const Key('app-guard-prompt-password')),
      '0000',
    );
    await tester.tap(find.byKey(const Key('app-guard-prompt-unlock')));
    await tester.pumpAndSettle();
    expect(find.text('Sai mật khẩu. Còn 4 lần thử.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('app-guard-prompt-cancel')));
    await tester.pumpAndSettle();
    expect(calls.last, 'cancel');
  });

  testWidgets('the page sets a password, switches on and locks an app', (
    tester,
  ) async {
    platform.installed = const [chrome, zalo];
    late AppGuardService service;
    await tester.runAsync(() async {
      service = make();
      await service.start();
    });
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // The store does real file IO, which only moves on in real time.
    Future<void> settle() async {
      // Each file operation needs one real turn and one pump to move on.
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    await tester.pumpWidget(MaterialApp(home: AppGuardView(service: service)));
    await tester.pump();

    await tester.enterText(
      find.byKey(const Key('app-guard-new-password')),
      '2468',
    );
    await tester.enterText(
      find.byKey(const Key('app-guard-confirm-password')),
      '2468',
    );
    await tester.tap(find.byKey(const Key('app-guard-save-password')));
    await settle();
    expect(service.hasPassword, isTrue);
    expect(find.text('Đang tắt'), findsOneWidget);

    await tester.tap(find.byKey(const Key('app-guard-enabled')));
    await settle();
    expect(service.enabled, isTrue);
    expect(find.text('Đang khoá'), findsOneWidget);

    await tester.tap(find.byKey(const Key('app-guard-add')));
    await settle();
    await tester.tap(find.text('Zalo'));
    await settle();
    await tester.pumpAndSettle();
    expect(service.apps.map((a) => a.name), ['Zalo']);
    expect(find.text('Ứng dụng bị khoá (1)'.toUpperCase()), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);

    // Locking the page asks for the password again.
    await tester.tap(find.byTooltip('Khoá trang này'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app-guard-unlock-password')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('app-guard-unlock-password')),
      '2468',
    );
    await tester.tap(find.byKey(const Key('app-guard-unlock')));
    await settle();
    expect(find.text('Ứng dụng bị khoá (1)'.toUpperCase()), findsOneWidget);
  });
}
