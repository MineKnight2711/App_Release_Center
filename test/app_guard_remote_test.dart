import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/modules/app_guard/models/app_guard_remote.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_phone_service.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_remote_bridge.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_remote_crypto.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_service.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_service_client.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_store.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/remote_control_service.dart';
import 'package:app_management_center/app/modules/app_guard/views/app_guard_remote_sections.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_guard_remote_fakes.dart';
import 'app_guard_service_client_test.dart' show FakeService;
import 'app_guard_service_test.dart'
    show
        FakeHooks,
        FakePlatform,
        FakePrompt,
        FakeSystemAuth,
        cheapHasher,
        chrome;
import 'app_guard_test_support.dart';
import 'ios_build_host_fakes.dart';

/// The signature the C++ service's --self-test and the relay tests pin.
const _vectorPublic =
    'BFFcPW6545a5BNP-yn9U_c0MwemXvzddylFa0KbDtANfRTa-OlDzGPv5pUdZAqIhUCvvDVfgjFOyzApW8X2fk1Q';
const _vectorSignature =
    '5uqxTNDpBQzdhMbYoT3epMmkdOudj2OMmL7TIkaxESoM4CZHe7OvnqKjHDYJN8NHazvGiV1AC2DoTHabg6pqVQ';

AppGuardLogEntry _entry(
  AppGuardLogKind kind, {
  int failures = 0,
  bool relock = false,
}) => AppGuardLogEntry(
  seq: 0,
  at: DateTime.utc(2026, 11, 28),
  kind: kind,
  app: 'Google Chrome',
  failures: failures,
  relock: relock,
);

void main() {
  late Directory directory;
  late FakePlatform platform;
  late FakePrompt prompt;
  late DateTime now;
  late Duration clock;
  late int ids;

  AppGuardService make({
    Duration timeout = const Duration(minutes: 2),
    AppGuardServiceClient? client,
  }) => AppGuardService(
    platform: platform,
    store: AppGuardStore(path: p.join(directory.path, 'app_guard.json')),
    hasher: cheapHasher(),
    prompt: prompt,
    systemAuth: FakeSystemAuth(),
    hooks: FakeHooks(),
    serviceClient: client,
    challenges: AppGuardChallenges(clock: () => clock),
    now: () => now,
    newId: () => 'app${ids++}',
    promptTimeout: timeout,
  );

  Future<AppGuardService> ready({
    Duration timeout = const Duration(minutes: 2),
  }) async {
    final service = make(timeout: timeout);
    await service.start();
    await service.setPassword('2468');
    await service.addApp(chrome);
    await service.setEnabled(true);
    return service;
  }

  final phoneKey = AppGuardSigningKey.fromPrivate(
    List<int>.generate(32, (i) => i + 1),
  );
  final strangerKey = AppGuardSigningKey.fromPrivate(
    List<int>.generate(32, (i) => 200 - i),
  );
  final phone = AppGuardPhone(
    deviceId: 'phone-1',
    name: 'Pixel',
    signPublicKey: appGuardBase64Url(phoneKey.publicBytes),
    boxPublicKey: appGuardBase64Url(List<int>.filled(32, 7)),
    keyId: phoneKey.keyId,
    addedAt: DateTime.utc(2026, 11, 28),
  );

  AppGuardPhoneDecision sign({
    required AppGuardHoldOffer hold,
    AppGuardDecisionKind decision = AppGuardDecisionKind.approve,
    AppGuardSigningKey? key,
    String? keyId,
    int? signedHoldId,
    int? sentHoldId,
    String? challenge,
    Duration expiresIn = const Duration(seconds: 60),
  }) {
    final signer = key ?? phoneKey;
    final expiresAt = now.add(expiresIn);
    final id = keyId ?? signer.keyId;
    final text = AppGuardPhoneDecision.signedTextFor(
      decision: decision,
      holdId: signedHoldId ?? hold.holdId,
      challenge: challenge ?? hold.challenge,
      expiresAt: expiresAt,
      keyId: id,
    );
    return AppGuardPhoneDecision(
      decision: decision,
      holdId: sentHoldId ?? hold.holdId,
      challenge: challenge ?? hold.challenge,
      expiresAt: expiresAt,
      keyId: id,
      signature: appGuardBase64Url(signer.sign(utf8.encode(text))),
    );
  }

  Future<void> refused(
    AppGuardService service,
    AppGuardPhoneDecision decision,
    AppGuardDecisionError error,
  ) async {
    await expectLater(
      service.applyPhoneDecision(decision),
      throwsA(
        isA<AppGuardDecisionException>().having((e) => e.error, 'error', error),
      ),
    );
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('app_guard_2c');
    platform = FakePlatform();
    prompt = FakePrompt();
    now = DateTime.utc(2026, 11, 28, 9);
    clock = const Duration(hours: 1);
    ids = 1;
  });

  tearDown(() => deleteWhenFree(directory));

  group('access log', () {
    test('numbers entries and keeps only the newest', () {
      final log = AppGuardLog(capacity: 3);
      for (var i = 0; i < 5; i++) {
        log.add(_entry(AppGuardLogKind.wrong, failures: i + 1));
      }
      expect([for (final e in log.entries) e.seq], [3, 4, 5]);
      expect(log.lastSeq, 5);
      expect([for (final e in log.after(4)) e.seq], [5]);
      expect(log.recent(2).first.seq, 5);
      final copy = AppGuardLog.fromJson(
        jsonDecode(jsonEncode(log.toJson())) as Map<String, Object?>,
        capacity: 3,
      );
      expect(copy.lastSeq, 5);
      expect(copy.entries.last.failures, 5);
      // A reader that saw 5 never sees an old number again.
      expect(copy.add(_entry(AppGuardLogKind.held)).seq, 6);
    });

    test(
      'every prompt outcome is logged in-process, never the password',
      () async {
        final service = await ready(timeout: const Duration(milliseconds: 60));
        final id = service.apps.single.id;
        platform.hold(7, id);
        await pumpEventQueue();
        expect((await prompt.submit(7, 'typo-pass')).ok, isFalse);
        expect((await prompt.submit(7, '2468')).ok, isTrue);
        platform.hold(8, id);
        await pumpEventQueue();
        await prompt.cancel(8);
        platform.hold(9, id);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await service.checkPassword('guess-pass');

        final log = service.recentLog().reversed.toList();
        expect(
          [for (final e in log) e.kind],
          [
            AppGuardLogKind.held,
            AppGuardLogKind.wrong,
            AppGuardLogKind.unlocked,
            AppGuardLogKind.held,
            AppGuardLogKind.cancelled,
            AppGuardLogKind.held,
            AppGuardLogKind.timedOut,
            AppGuardLogKind.wrong,
          ],
        );
        expect(log[1].app, 'Google Chrome');
        expect(log[1].failures, 1);
        expect(log[1].source, AppGuardLogSource.prompt);
        expect(log.last.source, AppGuardLogSource.settings);
        expect(log.last.subject, 'Trang Khoá ứng dụng');

        // The file is written without waiting; give the last write a moment.
        await Future<void>.delayed(const Duration(milliseconds: 150));
        final file = File(p.join(directory.path, 'app_guard_log.json'));
        final text = await file.readAsString();
        expect(text, isNot(contains('typo-pass')));
        expect(text, isNot(contains('guess-pass')));
        final saved = AppGuardLog.fromJson(
          jsonDecode(text) as Map<String, Object?>,
        );
        expect(saved.entries, hasLength(8));
        for (final entry in saved.entries) {
          expect(entry.toJson().values, isNot(contains('2468')));
        }
      },
    );
  });

  group('alerts', () {
    test('which entries reach the phones', () {
      bool alert(AppGuardLogEntry e, AppGuardAlertMode mode, [int after = 3]) =>
          appGuardShouldAlert(e, mode: mode, alertAfter: after);
      final held = _entry(AppGuardLogKind.held);
      final relocked = _entry(AppGuardLogKind.held, relock: true);
      final second = _entry(AppGuardLogKind.wrong, failures: 2);
      final third = _entry(AppGuardLogKind.wrong, failures: 3);
      final right = _entry(AppGuardLogKind.unlocked);

      expect(alert(third, AppGuardAlertMode.off), isFalse);
      expect(alert(second, AppGuardAlertMode.failures), isFalse);
      expect(alert(third, AppGuardAlertMode.failures), isTrue);
      expect(
        alert(
          _entry(AppGuardLogKind.wrong, failures: 7),
          AppGuardAlertMode.failures,
        ),
        isTrue,
      );
      expect(alert(second, AppGuardAlertMode.failures, 2), isTrue);
      expect(alert(held, AppGuardAlertMode.failures), isFalse);
      expect(alert(held, AppGuardAlertMode.every), isTrue);
      expect(alert(second, AppGuardAlertMode.every), isTrue);
      // The owner locking their own screen is not an attempt.
      expect(alert(relocked, AppGuardAlertMode.every), isFalse);
      expect(alert(right, AppGuardAlertMode.every), isFalse);
    });

    test('history is skipped, then the third wrong password alerts', () async {
      final service = await ready();
      final id = service.apps.single.id;
      platform.hold(7, id);
      await pumpEventQueue();
      await prompt.submit(7, '1111');
      // The first look only notes where the log is.
      expect(await service.takeAlerts(), isEmpty);
      expect(service.alertAfter, appGuardDefaultAlertAfter);

      await prompt.submit(7, '1112');
      expect(await service.takeAlerts(), isEmpty);
      await prompt.submit(7, '1113');
      final alerts = await service.takeAlerts();
      expect(alerts.single.kind, AppGuardLogKind.wrong);
      expect(alerts.single.failures, 3);
      expect(await service.takeAlerts(), isEmpty);

      await service.setAlertMode(AppGuardAlertMode.every);
      platform.hold(8, id);
      await pumpEventQueue();
      expect((await service.takeAlerts()).single.kind, AppGuardLogKind.held);

      await service.setAlertMode(AppGuardAlertMode.off);
      await prompt.submit(7, '1114');
      expect(await service.takeAlerts(), isEmpty);
    });

    test('an alert threshold is saved and checked', () async {
      final service = await ready();
      await service.setAlertAfter(5);
      expect(service.alertAfter, 5);
      await expectLater(
        service.setAlertAfter(0),
        throwsA(isA<AppGuardException>()),
      );
      final again = make();
      await again.start();
      expect(again.alertAfter, 5);
    });

    test('entries older than a quarter of an hour are not sent', () async {
      final service = await ready();
      await service.setAlertMode(AppGuardAlertMode.every);
      expect(await service.takeAlerts(), isEmpty);
      platform.hold(7, service.apps.single.id);
      await pumpEventQueue();
      now = now.add(const Duration(minutes: 20));
      expect(await service.takeAlerts(), isEmpty);
    });
  });

  group('answers from the phone', () {
    Future<(AppGuardService, AppGuardHoldOffer)> held({int holdId = 7}) async {
      final service = await ready();
      await service.trustPhone(phone);
      platform.hold(holdId, service.apps.single.id);
      await pumpEventQueue();
      final offer = service.holdOffers().singleWhere((h) => h.holdId == holdId);
      return (service, offer);
    }

    test('a signed approval opens the app, once', () async {
      final (service, offer) = await held();
      expect(offer.challenge, hasLength(43));
      expect(offer.app, 'Google Chrome');
      expect(offer.challengeExpiresIn, AppGuardChallenges.lifetime);

      final answer = sign(hold: offer);
      final who = await service.applyPhoneDecision(answer);
      expect(who.name, 'Pixel');
      expect(platform.released, [7]);
      expect(service.pending, isEmpty);
      expect(service.unlockedRules, {service.apps.single.id});
      final entry = service.recentLog().first;
      expect(entry.kind, AppGuardLogKind.phoneApproved);
      expect(entry.by, 'Pixel');
      expect(entry.label, 'Mở khoá từ Pixel');

      // Replayed: the hold, and its challenge, are gone.
      await refused(service, answer, AppGuardDecisionError.notFound);
      expect(platform.released, [7]);
    });

    test('a signed deny ends the app', () async {
      final (service, offer) = await held();
      await service.applyPhoneDecision(
        sign(hold: offer, decision: AppGuardDecisionKind.deny),
      );
      expect(platform.killed, [7]);
      expect(platform.released, isEmpty);
      expect(service.recentLog().first.kind, AppGuardLogKind.phoneDenied);
    });

    test('a late answer, or one dated too far ahead, is refused', () async {
      final (service, offer) = await held();
      await refused(
        service,
        sign(hold: offer, expiresIn: const Duration(seconds: -1)),
        AppGuardDecisionError.expired,
      );
      await refused(
        service,
        sign(hold: offer, expiresIn: const Duration(minutes: 3)),
        AppGuardDecisionError.expired,
      );
      // Made in time, delivered after it ran out.
      final answer = sign(hold: offer);
      now = now.add(const Duration(seconds: 61));
      await refused(service, answer, AppGuardDecisionError.expired);
      expect(platform.released, isEmpty);
      expect(service.pending, hasLength(1));
    });

    test('an answer is bound to its hold and its challenge', () async {
      final (service, seven) = await held();
      platform.hold(8, service.apps.single.id);
      await pumpEventQueue();
      final eight = service.holdOffers().singleWhere((h) => h.holdId == 8);
      expect(eight.challenge, isNot(seven.challenge));

      // 7's challenge sent for 8.
      await refused(
        service,
        sign(hold: seven, sentHoldId: 8),
        AppGuardDecisionError.challenge,
      );
      // Signed for 7, sent as 8 with 8's challenge.
      await refused(
        service,
        sign(hold: eight, signedHoldId: 7),
        AppGuardDecisionError.signature,
      );
      // A challenge nobody issued.
      await refused(
        service,
        sign(hold: seven, challenge: appGuardNewChallenge()),
        AppGuardDecisionError.challenge,
      );
      expect(platform.released, isEmpty);
      await service.applyPhoneDecision(sign(hold: eight));
      expect(platform.released, [8]);
    });

    test(
      'a forged answer is refused and does not spend the challenge',
      () async {
        final (service, offer) = await held();
        await refused(
          service,
          sign(hold: offer, key: strangerKey, keyId: phoneKey.keyId),
          AppGuardDecisionError.signature,
        );
        await refused(
          service,
          sign(hold: offer, key: strangerKey),
          AppGuardDecisionError.key,
        );
        await service.applyPhoneDecision(sign(hold: offer));
        expect(platform.released, [7]);
      },
    );

    test('a removed phone can no longer answer', () async {
      final (service, offer) = await held();
      await service.removePhone(phone.deviceId);
      await refused(service, sign(hold: offer), AppGuardDecisionError.key);
    });

    test('a challenge rotates, and the old one lasts until it ends', () async {
      final (service, first) = await held();
      clock += const Duration(minutes: 3, seconds: 1);
      final second = service.holdOffers().single;
      expect(second.challenge, isNot(first.challenge));
      expect(second.challengeExpiresIn, AppGuardChallenges.lifetime);
      // Still inside the first challenge's five minutes.
      final late = sign(hold: first);
      clock += const Duration(minutes: 2);
      await refused(service, late, AppGuardDecisionError.challenge);
      await service.applyPhoneDecision(sign(hold: second));
      expect(platform.released, [7]);
    });

    test('the previous challenge is accepted before it ends', () async {
      final (service, first) = await held();
      clock += const Duration(minutes: 3, seconds: 1);
      service.holdOffers();
      await service.applyPhoneDecision(sign(hold: first));
      expect(platform.released, [7]);
    });

    test('nothing is answered while the guard is off', () async {
      final (service, offer) = await held();
      await service.setEnabled(false);
      await refused(
        service,
        sign(hold: offer),
        AppGuardDecisionError.unavailable,
      );
    });
  });

  group('with the App Guard service', () {
    test('answers go to the service, which decides', () async {
      final remote = FakeService()
        ..pending = [
          {
            'holdId': 7,
            'ruleId': 'svc1',
            'pid': 100,
            'name': 'chrome.exe',
            'path': r'C:\Chrome\chrome.exe',
            'challenge': 'Q2hhbGxlbmdlLWZvci1ob2xkLTctMDEyMzQ1Njc4OWFi',
            'challengeExpiresInMs': 250000,
            'heldForMs': 4000,
          },
        ];
      final service = make(client: AppGuardServiceClient(transport: remote));
      await service.start();
      expect(service.serviceMode, isTrue);
      final offer = service.holdOffers().single;
      expect(offer.app, 'Google Chrome');
      expect(offer.challengeExpiresIn, const Duration(milliseconds: 250000));
      expect(offer.waiting, const Duration(seconds: 4));

      await service.applyPhoneDecision(sign(hold: offer));
      final sent = remote.last('phoneDecision');
      expect(sent['decision'], 'approve');
      expect(sent['holdId'], 7);
      expect(sent['challenge'], offer.challenge);
      expect(sent['keyId'], phoneKey.keyId);
      expect(appGuardFromBase64Url(sent['signature'] as String), hasLength(64));
      // AMC passes it on and never decides it: no in-process release.
      expect(platform.released, isEmpty);

      remote.decisionReply = {'ok': false, 'error': 'challenge'};
      await refused(
        service,
        sign(hold: offer),
        AppGuardDecisionError.challenge,
      );
    }, skip: !Platform.isWindows);

    test('the log, phones and alert settings are the service\'s', () async {
      final remote = FakeService()
        ..logEntries = [
          {
            'seq': 1,
            'at': 1764320000000,
            'kind': 'held',
            'app': 'Google Chrome',
          },
          {
            'seq': 2,
            'at': 1764320001000,
            'kind': 'wrong',
            'app': 'Google Chrome',
            'failures': 1,
          },
        ];
      final service = make(client: AppGuardServiceClient(transport: remote));
      await service.start();
      expect([for (final e in service.recentLog()) e.seq], [2, 1]);

      // Changing them needs the password's token.
      expect((await service.checkPassword('2468')).ok, isTrue);
      await service.trustPhone(phone);
      await service.setAlertMode(AppGuardAlertMode.every);
      expect(remote.phones.single['keyId'], phone.keyId);
      expect(remote.alertMode, 'every');
      expect(service.phones.single.name, 'Pixel');

      now = DateTime.fromMillisecondsSinceEpoch(1764320005000, isUtc: true);
      expect(await service.takeAlerts(), isEmpty);
      remote.logEntries.add({
        'seq': 3,
        'at': 1764320004000,
        'kind': 'held',
        'app': 'Zalo',
      });
      final alerts = await service.takeAlerts();
      expect(alerts.single.app, 'Zalo');
      expect(service.recentLog().first.seq, 3);
    }, skip: !Platform.isWindows);
  });

  group('crypto', () {
    test('a signature interoperates with Node and Windows CNG', () {
      final key = appGuardFromBase64Url(_vectorPublic);
      expect(appGuardKeyId(key), '4269889431e31319');
      expect(appGuardBase64Url(phoneKey.publicBytes), _vectorPublic);
      final text = AppGuardPhoneDecision.signedTextFor(
        decision: AppGuardDecisionKind.approve,
        holdId: 7,
        challenge: 'Q2hhbGxlbmdlLWZvci1ob2xkLTctMDEyMzQ1Njc4OWFi',
        expiresAt: DateTime.fromMillisecondsSinceEpoch(
          1764300060000,
          isUtc: true,
        ),
        keyId: '4269889431e31319',
      );
      final signature = appGuardFromBase64Url(_vectorSignature);
      expect(
        appGuardVerifySignature(
          publicKey: key,
          message: utf8.encode(text),
          signature: signature,
        ),
        isTrue,
      );
      // Deterministic: the same key and text give the same bytes.
      expect(
        appGuardBase64Url(phoneKey.sign(utf8.encode(text))),
        _vectorSignature,
      );
      final flipped = [...signature]..[5] ^= 1;
      expect(
        appGuardVerifySignature(
          publicKey: key,
          message: utf8.encode(text),
          signature: flipped,
        ),
        isFalse,
      );
      expect(
        appGuardVerifySignature(
          publicKey: key,
          message: utf8.encode('$text.'),
          signature: signature,
        ),
        isFalse,
      );
    });

    test('only the trusted phone opens what this desktop sealed', () async {
      final desktop = await AppGuardSeal.keyPairFromSeed(
        List<int>.filled(32, 1),
      );
      final other = await AppGuardSeal.keyPairFromSeed(List<int>.filled(32, 2));
      final receiver = await AppGuardSeal.keyPairFromSeed(
        List<int>.filled(32, 3),
      );
      final aad = AppGuardSeal.associatedData(
        kind: 'state',
        desktopId: 'pc',
        deviceId: 'phone-1',
      );
      final envelope = await AppGuardSeal.seal(
        sender: desktop,
        recipientPublicKey: await AppGuardSeal.publicKeyOf(receiver),
        body: {'app': 'Google Chrome'},
        associatedData: aad,
      );
      expect(envelope, isNot(contains('Chrome')));
      Future<Map<String, Object?>> open({
        Object? sender,
        String? data,
        String? text,
      }) async => AppGuardSeal.open(
        recipient: receiver,
        senderPublicKey: await AppGuardSeal.publicKeyOf(
          (sender ?? desktop) as dynamic,
        ),
        envelope: text ?? envelope,
        associatedData: data ?? aad,
      );
      expect(await open(), {'app': 'Google Chrome'});
      // Anyone holding the phone's public key (the relay does) can seal to
      // it; only the desktop's key makes it open.
      await expectLater(open(sender: other), throwsFormatException);
      await expectLater(
        open(
          data: AppGuardSeal.associatedData(
            kind: 'state',
            desktopId: 'pc',
            deviceId: 'phone-2',
          ),
        ),
        throwsFormatException,
      );
      await expectLater(
        open(
          data: AppGuardSeal.associatedData(
            kind: 'alert',
            desktopId: 'pc',
            deviceId: 'phone-1',
          ),
        ),
        throwsFormatException,
      );
      final bytes = appGuardFromBase64Url(envelope);
      bytes[bytes.length - 20] ^= 1;
      await expectLater(
        open(text: appGuardBase64Url(bytes)),
        throwsFormatException,
      );
    });

    test(
      'the safety code is the same on both screens and changes with any key',
      () {
        final desktop = List<int>.filled(32, 1);
        final box = List<int>.filled(32, 3);
        final code = appGuardSafetyCode(
          desktopBoxPublicKey: desktop,
          phoneSignPublicKey: phoneKey.publicBytes,
          phoneBoxPublicKey: box,
        );
        expect(code, matches(RegExp(r'^[0-9A-F]{4}(-[0-9A-F]{4}){3}$')));
        expect(
          appGuardSafetyCode(
            desktopBoxPublicKey: desktop,
            phoneSignPublicKey: strangerKey.publicBytes,
            phoneBoxPublicKey: box,
          ),
          isNot(code),
        );
        expect(
          appGuardSafetyCode(
            desktopBoxPublicKey: List<int>.filled(32, 9),
            phoneSignPublicKey: phoneKey.publicBytes,
            phoneBoxPublicKey: box,
          ),
          isNot(code),
        );
      },
    );
  });

  group('desktop and phone through the relay', () {
    late FakeAppGuardRelay relay;
    late RemoteControlService desktopRemote;
    late RemoteControlService phoneRemote;
    late AppGuardService guard;
    late AppGuardRemoteBridge bridge;
    late AppGuardPhoneService phoneService;
    var heartbeats = 0;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      relay = FakeAppGuardRelay();
      final store = await ProjectStoreService().init();
      final remotes = await appGuardRemotes(relay, store);
      desktopRemote = remotes.desktop;
      phoneRemote = remotes.phone;
      guard = await ready();
      heartbeats = 0;
      bridge = AppGuardRemoteBridge(
        guard: guard,
        remote: desktopRemote,
        key: AppGuardDesktopKey(store: MemorySecureStore()),
        machineName: 'DESKTOP-HOME',
        now: () => now,
        sendHeartbeat: () async => heartbeats++,
      );
      desktopRemote.appGuardHandler = bridge;
      phoneService = AppGuardPhoneService(
        remote: phoneRemote,
        store: MemorySecureStore(),
        now: () => now,
      );
      relay.onCommand = (command) async {
        try {
          await desktopRemote.appGuardHandler!.handleCommand(command);
          return null;
        } on RemoteControlException catch (e) {
          return e.message;
        }
      };
    });

    Future<AppGuardPhoneView> heartbeat() async {
      relay.heartbeat('pc', await bridge.heartbeatState('pc'));
      await phoneRemote.refreshMobileDesktopState();
      return phoneService.read(phoneRemote.desktopState.value);
    }

    Future<void> pair() async {
      await phoneService.enable(push: false);
      final listed = (await bridge.relayPhones()).single;
      expect(listed.name, 'Pixel');
      final view = await heartbeat();
      final waiting = view as AppGuardPhoneAwaitingTrust;
      // The owner compares the two screens.
      expect(
        await bridge.safetyCodeFor(
          signPublicKey: listed.signPublicKey,
          boxPublicKey: listed.boxPublicKey,
        ),
        waiting.code,
      );
      await bridge.trust(listed);
      final confirm = await heartbeat() as AppGuardPhoneConfirm;
      expect(confirm.code, waiting.code);
      expect(confirm.changed, isFalse);
      await phoneService.confirmDesktop('pc', confirm.desktopKey);
    }

    test('a phone pairs, sees a frozen app, and opens it', () async {
      expect(await phoneService.read(null), isA<AppGuardPhoneOff>());
      await pair();
      guard.addListener(() {});
      platform.hold(7, guard.apps.single.id);
      await pumpEventQueue();

      final ready = await heartbeat() as AppGuardPhoneReady;
      expect(ready.snapshot.machine, 'DESKTOP-HOME');
      final hold = ready.snapshot.pending.single;
      expect(hold.app, 'Google Chrome');
      expect(ready.snapshot.log.first.kind, AppGuardLogKind.held);

      await phoneService.decide(
        desktopId: 'pc',
        hold: hold,
        decision: AppGuardDecisionKind.approve,
        receivedAt: ready.receivedAt,
      );
      expect(platform.released, [7]);
      expect(relay.commands.single['type'], 'appGuard');
      expect(relay.commands.single['targetDesktopId'], 'pc');
      final after = await heartbeat() as AppGuardPhoneReady;
      expect(after.snapshot.pending, isEmpty);
      expect(after.snapshot.log.first.kind, AppGuardLogKind.phoneApproved);

      // Nothing the relay carried names the app or the machine.
      final carried = jsonEncode(relay.traffic);
      expect(carried, isNot(contains('Chrome')));
      expect(carried, isNot(contains('DESKTOP-HOME')));
    });

    test(
      'the relay cannot replay an answer or pass one off as another phone\'s',
      () async {
        await pair();
        platform.hold(7, guard.apps.single.id);
        await pumpEventQueue();
        final ready = await heartbeat() as AppGuardPhoneReady;
        final hold = ready.snapshot.pending.single;
        final answer = await phoneService.sign(
          hold: hold,
          decision: AppGuardDecisionKind.approve,
          receivedAt: ready.receivedAt,
        );
        relay.commandDevice = 'someone-else';
        await expectLater(
          phoneRemote.sendAppGuardCommand(
            desktopId: 'pc',
            payload: answer.toJson(),
            step: Duration.zero,
          ),
          throwsA(isA<RemoteControlException>()),
        );
        expect(platform.released, isEmpty);
        relay.commandDevice = 'phone-1';
        await phoneRemote.sendAppGuardCommand(
          desktopId: 'pc',
          payload: answer.toJson(),
          step: Duration.zero,
        );
        expect(platform.released, [7]);
        await expectLater(
          phoneRemote.sendAppGuardCommand(
            desktopId: 'pc',
            payload: answer.toJson(),
            step: Duration.zero,
          ),
          throwsA(
            isA<RemoteControlException>().having(
              (e) => e.message,
              'message',
              AppGuardDecisionError.notFound.message,
            ),
          ),
        );
      },
    );

    test('a phone refuses a challenge about to run out', () async {
      await pair();
      platform.hold(7, guard.apps.single.id);
      await pumpEventQueue();
      final ready = await heartbeat() as AppGuardPhoneReady;
      now = now.add(const Duration(minutes: 4));
      await expectLater(
        phoneService.sign(
          hold: ready.snapshot.pending.single,
          decision: AppGuardDecisionKind.approve,
          receivedAt: ready.receivedAt,
        ),
        throwsA(isA<AppGuardDecisionException>()),
      );
    });

    test('alerts are sealed for each trusted phone and open there', () async {
      await pair();
      await guard.setAlertMode(AppGuardAlertMode.every);
      expect(await bridge.tick(), 0);
      platform.hold(7, guard.apps.single.id);
      await pumpEventQueue();
      expect(await bridge.tick(), 1);
      final alert = relay.alerts.single;
      expect(alert['deviceId'], 'phone-1');
      expect(alert['tag'], 'app-guard-${guard.apps.single.id}');
      expect(jsonEncode(alert), isNot(contains('Chrome')));
      final opened = await phoneService.openAlert(
        desktopId: 'pc',
        envelope: alert['envelope']! as String,
      );
      expect(opened!.machine, 'DESKTOP-HOME');
      expect(opened.entry.app, 'Google Chrome');
      expect(opened.title, 'Google Chrome đang chờ mật khẩu');
      expect(heartbeats, greaterThan(0));
      // Nothing new, nothing sent.
      expect(await bridge.tick(), 0);
    });

    test('a desktop whose key changed has to be confirmed again', () async {
      await pair();
      final otherBridge = AppGuardRemoteBridge(
        guard: guard,
        remote: desktopRemote,
        key: AppGuardDesktopKey(store: MemorySecureStore()),
        sendHeartbeat: () async {},
      );
      relay.heartbeat('pc', await otherBridge.heartbeatState('pc'));
      await phoneRemote.refreshMobileDesktopState();
      final view = await phoneService.read(phoneRemote.desktopState.value);
      expect(view, isA<AppGuardPhoneConfirm>());
      expect((view as AppGuardPhoneConfirm).changed, isTrue);
    });
  });

  testWidgets('the page lists the log and the phones', (tester) async {
    late AppGuardService service;
    await tester.runAsync(() async {
      service = await ready();
      platform.hold(7, service.apps.single.id);
      await pumpEventQueue();
      await prompt.submit(7, 'typo-pass');
      await service.trustPhone(phone);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: service,
            builder: (context, _) => ListView(
              children: [
                AppGuardPhonesSection(service: service, bridge: null),
                AppGuardLogSection(service: service),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('ĐIỆN THOẠI (1)'), findsOneWidget);
    expect(find.text('Pixel'), findsOneWidget);
    // Without the relay agent there is nobody to add.
    expect(find.textContaining('Cần bật điều khiển từ xa'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('app-guard-add-phone')))
          .onPressed,
      isNull,
    );
    expect(
      find.text('Khi sai mật khẩu 3 lần liền, và mỗi lần sai sau đó.'),
      findsOneWidget,
    );
    expect(find.text('Sai mật khẩu (1 lần liền)'), findsOneWidget);
    expect(find.text('Mở, chờ mật khẩu'), findsOneWidget);
    expect(find.text('Google Chrome'), findsNWidgets(2));
  });
}
