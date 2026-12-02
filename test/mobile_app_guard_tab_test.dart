import 'package:app_management_center/app/models/app_lock.dart';
import 'package:app_management_center/app/modules/app_guard/models/app_guard_remote.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_phone_service.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_remote_crypto.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/remote_control_service.dart';
import 'package:app_management_center/app/views/mobile_control_view.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_guard_remote_fakes.dart';
import 'ios_build_host_fakes.dart';

/// A desktop as the phone sees it through the relay: its key, the phones it
/// trusts, and a snapshot sealed for this phone. The answers it gets are
/// checked with the same code the hold's owner runs.
class _Desktop {
  _Desktop(this.relay, this.key);

  final FakeAppGuardRelay relay;
  final SimpleKeyPair key;
  final challenges = AppGuardChallenges();
  final decisions = <AppGuardPhoneDecision>[];
  bool trusted = false;
  String? refuseWith;

  static Future<_Desktop> create(FakeAppGuardRelay relay) async => _Desktop(
    relay,
    await AppGuardSeal.keyPairFromSeed(List<int>.filled(32, 5)),
  );

  Future<String> code(AppGuardPhoneService phone) async =>
      phone.safetyCode(appGuardBase64Url(await AppGuardSeal.publicKeyOf(key)));

  Future<void> publish({List<int> holds = const [7]}) async {
    final sealed = <String, Object?>{};
    final keys = relay.appGuardKeys;
    if (trusted && keys != null) {
      for (final hold in holds) {
        if (!challenges.has(hold)) challenges.open(hold);
      }
      final snapshot = AppGuardRemoteSnapshot(
        machine: 'DESKTOP-HOME',
        at: DateTime.now(),
        enabled: true,
        serviceMode: true,
        pending: [
          for (final hold in holds)
            if (challenges.current(hold) case final issued?)
              AppGuardHoldOffer(
                holdId: hold,
                app: 'Google Chrome',
                ruleId: 'r1',
                challenge: issued.challenge,
                challengeExpiresIn: issued.expiresIn,
              ),
        ],
        log: [
          AppGuardLogEntry(
            seq: 2,
            at: DateTime.now(),
            kind: AppGuardLogKind.wrong,
            app: 'Google Chrome',
            failures: 3,
          ),
          AppGuardLogEntry(
            seq: 1,
            at: DateTime.now(),
            kind: AppGuardLogKind.held,
            app: 'Google Chrome',
          ),
        ],
        failures: 3,
      );
      sealed['phone-1'] = await AppGuardSeal.seal(
        sender: key,
        recipientPublicKey: appGuardFromBase64Url(
          keys['boxPublicKey']! as String,
        ),
        body: snapshot.toJson(),
        associatedData: AppGuardSeal.associatedData(
          kind: 'state',
          desktopId: 'pc',
          deviceId: 'phone-1',
        ),
      );
    }
    relay.heartbeat('pc', {
      'v': 1,
      'desktopKey': appGuardBase64Url(await AppGuardSeal.publicKeyOf(key)),
      'trusted': [if (trusted) 'phone-1'],
      'sealed': sealed,
    });
  }

  /// What the desktop's control lane answers for one command.
  Future<String?> answer(Map<String, Object?> payload) async {
    final refusal = refuseWith;
    if (refusal != null) return refusal;
    final keys = relay.appGuardKeys!;
    final sign = appGuardFromBase64Url(keys['signPublicKey']! as String);
    final decision = AppGuardPhoneDecision.fromJson(payload)!;
    try {
      verifyAppGuardDecision(
        decision: decision,
        phones: [
          AppGuardPhone(
            deviceId: 'phone-1',
            name: 'Pixel',
            signPublicKey: keys['signPublicKey']! as String,
            boxPublicKey: keys['boxPublicKey']! as String,
            keyId: appGuardKeyId(sign),
            addedAt: DateTime.now(),
          ),
        ],
        challenges: challenges,
        wallNow: DateTime.now(),
      );
    } on AppGuardDecisionException catch (e) {
      return e.toString();
    }
    decisions.add(decision);
    return null;
  }
}

void main() {
  late FakeAppGuardRelay relay;
  late RemoteControlService remote;
  late AppGuardPhoneService phone;
  late _Desktop desktop;
  late List<AppLockReason> asked;
  late bool allow;

  tearDown(Get.reset);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      relay = FakeAppGuardRelay();
      final store = await ProjectStoreService().init();
      remote = (await appGuardRemotes(relay, store)).phone;
      phone = AppGuardPhoneService(remote: remote, store: MemorySecureStore());
      desktop = await _Desktop.create(relay);
      relay.onCommand = (command) => desktop.answer(command.payload);
    });
    asked = [];
    allow = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MobileAppGuardTab(
            remote: remote,
            phone: phone,
            confirm: (reason) async {
              asked.add(reason);
              return allow;
            },
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> heartbeat(WidgetTester tester) async {
    await tester.runAsync(() async {
      await desktop.publish();
      await remote.refreshMobileDesktopState();
      // The tab reloads on the new state in this (real) zone; let it land
      // before the frame is pumped.
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settle(tester);
  }

  /// Through turning it on, being trusted and confirming the desktop.
  Future<void> paired(WidgetTester tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('app-guard-enable')));
    await settle(tester);
    desktop.trusted = true;
    await heartbeat(tester);
    await tester.tap(find.byKey(const Key('app-guard-confirm-desktop')));
    await settle(tester);
    await heartbeat(tester);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(Key(key));
    await tester.ensureVisible(target);
    await tester.tap(target);
    await settle(tester);
  }

  String status(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('app-guard-status'))).data!;

  testWidgets('turning it on publishes keys and shows the code to compare', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Khoá ứng dụng trên máy tính'), findsOneWidget);
    expect(relay.appGuardKeys, isNull);

    await tester.tap(find.byKey(const Key('app-guard-enable')));
    await settle(tester);
    final keys = relay.appGuardKeys!;
    expect(
      appGuardFromBase64Url(keys['signPublicKey']! as String),
      hasLength(65),
    );
    expect(
      appGuardFromBase64Url(keys['boxPublicKey']! as String),
      hasLength(32),
    );
    // Not on a phone build here, so no push token was asked for.
    expect(keys['pushToken'], '');

    await heartbeat(tester);
    expect(find.text('Chờ máy tính tin cậy'), findsOneWidget);
    final code = await tester.runAsync(() => desktop.code(phone));
    expect(
      tester
          .widget<SelectableText>(find.byKey(const Key('app-guard-code')))
          .data,
      code,
    );

    desktop.trusted = true;
    await heartbeat(tester);
    expect(find.text('Xác nhận máy tính'), findsOneWidget);
    expect(find.text('Google Chrome'), findsNothing);
    await tester.tap(find.byKey(const Key('app-guard-confirm-desktop')));
    await settle(tester);

    expect(find.text('DESKTOP-HOME'), findsOneWidget);
    expect(find.text('Google Chrome'), findsOneWidget);
    expect(find.textContaining('Sai mật khẩu (3 lần liền)'), findsOneWidget);
  });

  testWidgets('opening a frozen app asks for the phone lock, then signs', (
    tester,
  ) async {
    await paired(tester);
    await tap(tester, 'app-guard-approve-7');

    expect(asked, [AppLockReason.appGuardApprove]);
    final sent = relay.commands.single;
    expect(sent['type'], 'appGuard');
    expect(sent['targetDesktopId'], 'pc');
    expect((sent['payload']! as Map)['action'], 'approve');
    expect(desktop.decisions.single.holdId, 7);
    expect(status(tester), 'Đã mở khoá Google Chrome trên máy tính.');
  });

  testWidgets('without the phone lock nothing is sent', (tester) async {
    await paired(tester);
    allow = false;
    await tap(tester, 'app-guard-approve-7');

    expect(relay.commands, isEmpty);
    expect(status(tester), startsWith('Chưa xác thực nên chưa mở khoá'));
  });

  testWidgets('closing a frozen app sends a signed deny', (tester) async {
    await paired(tester);
    await tap(tester, 'app-guard-deny-7');

    expect(asked, [AppLockReason.appGuardDeny]);
    expect(desktop.decisions.single.decision, AppGuardDecisionKind.deny);
    expect(status(tester), 'Đã đóng Google Chrome trên máy tính.');
  });

  testWidgets('a refusal from the desktop is shown as it came', (tester) async {
    await paired(tester);
    desktop.refuseWith = AppGuardDecisionError.challenge.message;
    await tap(tester, 'app-guard-approve-7');

    expect(desktop.decisions, isEmpty);
    expect(status(tester), AppGuardDecisionError.challenge.message);
  });

  testWidgets('a desktop that answers with a new key must be confirmed again', (
    tester,
  ) async {
    await paired(tester);
    await tester.runAsync(() async {
      desktop = _Desktop(
        relay,
        await AppGuardSeal.keyPairFromSeed(List<int>.filled(32, 6)),
      )..trusted = true;
    });
    await heartbeat(tester);
    expect(find.text('Khoá của máy tính đã đổi'), findsOneWidget);
    expect(find.text('Google Chrome'), findsNothing);
  });
}
