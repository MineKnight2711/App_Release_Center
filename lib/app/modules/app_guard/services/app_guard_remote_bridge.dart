import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

import '../../../models/remote_control.dart';
import '../../../services/ch_play_credential_store_service.dart';
import '../../../services/remote_app_guard_handler.dart';
import '../../../services/remote_control_service.dart';
import '../models/app_guard_remote.dart';
import 'app_guard_remote_crypto.dart';
import 'app_guard_service.dart';

/// The desktop's long-term X25519 key: alerts and the heartbeat envelope are
/// sealed with it, so a phone that pinned it knows they came from here.
///
/// Kept in the person's secure storage. Someone signed in as them could read
/// it and write envelopes of their own — the most that buys is a false alert,
/// since an approval still has to sign a challenge the lock issued.
class AppGuardDesktopKey {
  AppGuardDesktopKey({SecureKeyValueStore? store, Random? random})
    : _store = store ?? SecureKeyValueStore.platform(),
      _random = random ?? Random.secure();

  static const _seedKey = 'app_guard.desktop_box_seed_v1';

  final SecureKeyValueStore _store;
  final Random _random;
  SimpleKeyPair? _pair;
  Uint8List? _public;

  Future<SimpleKeyPair> keyPair() async {
    final cached = _pair;
    if (cached != null) return cached;
    final stored = (await _store.read(key: _seedKey))?.trim() ?? '';
    List<int>? seed;
    if (stored.isNotEmpty) {
      try {
        seed = appGuardFromBase64Url(stored);
      } on FormatException {
        seed = null;
      }
    }
    if (seed == null || seed.length != 32) {
      seed = List<int>.generate(32, (_) => _random.nextInt(256));
      await _store.write(key: _seedKey, value: appGuardBase64Url(seed));
    }
    final pair = await AppGuardSeal.keyPairFromSeed(seed);
    _public = await AppGuardSeal.publicKeyOf(pair);
    return _pair = pair;
  }

  Future<Uint8List> publicKey() async {
    if (_public == null) await keyPair();
    return _public!;
  }
}

/// Connects App Guard to the relay agent (Phase 2C).
///
/// - Every heartbeat carries the frozen apps (each with the challenge its
///   owner issued) and the latest log, sealed for each trusted phone.
/// - Every few seconds it asks App Guard for log entries the alert settings
///   want sent, seals each for each phone and hands them to the relay, which
///   buzzes the phones that asked.
/// - A phone's signed answer arrives as an `appGuard` command and goes to
///   whoever holds the app: the service, or AMC.
///
/// Alerts need AMC running: it holds the relay link, the service does not.
class AppGuardRemoteBridge implements RemoteAppGuardHandler {
  AppGuardRemoteBridge({
    required this.guard,
    required this.remote,
    AppGuardDesktopKey? key,
    String? machineName,
    DateTime Function()? now,
    Future<void> Function()? sendHeartbeat,
    this.alertEvery = const Duration(seconds: 3),
  }) : _key = key ?? AppGuardDesktopKey(),
       machineName = machineName ?? Platform.localHostname,
       _now = now ?? DateTime.now,
       _sendHeartbeat = sendHeartbeat ?? remote.sendHeartbeatNow;

  static AppGuardRemoteBridge? get current =>
      Get.isRegistered<AppGuardRemoteBridge>()
      ? Get.find<AppGuardRemoteBridge>()
      : null;

  final AppGuardService guard;
  final RemoteControlService remote;
  final AppGuardDesktopKey _key;
  final String machineName;
  final DateTime Function() _now;

  /// Sends a heartbeat now; the tests count calls instead.
  final Future<void> Function() _sendHeartbeat;
  final Duration alertEvery;

  /// How much of the log a phone gets in each heartbeat.
  static const logLines = 20;

  Timer? _timer;
  bool _ticking = false;
  String _seen = '';

  void attach() {
    remote.appGuardHandler = this;
    guard.addListener(_onGuardChanged);
    _timer?.cancel();
    _timer = Timer.periodic(alertEvery, (_) => unawaited(tick()));
  }

  void detach() {
    _timer?.cancel();
    _timer = null;
    guard.removeListener(_onGuardChanged);
    if (identical(remote.appGuardHandler, this)) remote.appGuardHandler = null;
  }

  String _signature() {
    final pending = [for (final hold in guard.pending) hold.holdId].join(',');
    final log = guard.recentLog(1);
    return '$pending|${log.isEmpty ? 0 : log.first.seq}';
  }

  /// A new frozen app or log line reaches the phones with the next
  /// heartbeat, sent now rather than at the next tick.
  void _onGuardChanged() {
    if (guard.phones.isEmpty) return;
    final signature = _signature();
    if (signature == _seen) return;
    _seen = signature;
    unawaited(_sendHeartbeat());
  }

  Future<Uint8List> desktopPublicKey() => _key.publicKey();

  /// The code both screens show for [phone]: equal only when neither key was
  /// swapped on the way.
  Future<String> safetyCodeFor({
    required String signPublicKey,
    required String boxPublicKey,
  }) async => appGuardSafetyCode(
    desktopBoxPublicKey: await desktopPublicKey(),
    phoneSignPublicKey: appGuardFromBase64Url(signPublicKey),
    phoneBoxPublicKey: appGuardFromBase64Url(boxPublicKey),
  );

  Future<List<RelayAppGuardPhone>> relayPhones() => remote.listAppGuardPhones();

  /// Trusts a phone the relay listed. The page has the password.
  Future<AppGuardPhone> trust(RelayAppGuardPhone phone) async {
    final sign = appGuardFromBase64Url(phone.signPublicKey);
    final box = appGuardFromBase64Url(phone.boxPublicKey);
    if (sign.length != 65 || sign.first != 0x04 || box.length != 32) {
      throw const AppGuardException('Khoá của điện thoại này không hợp lệ.');
    }
    final trusted = AppGuardPhone(
      deviceId: phone.deviceId,
      name: phone.name,
      signPublicKey: phone.signPublicKey,
      boxPublicKey: phone.boxPublicKey,
      keyId: appGuardKeyId(sign),
      addedAt: _now(),
    );
    await guard.trustPhone(trusted);
    unawaited(_sendHeartbeat());
    return trusted;
  }

  @override
  Future<Map<String, Object?>?> heartbeatState(String desktopId) async {
    if (!guard.supported || !guard.ready) return null;
    final pair = await _key.keyPair();
    final public = await _key.publicKey();
    final phones = guard.phones;
    final sealed = <String, Object?>{};
    if (phones.isNotEmpty) {
      // The service's challenges and log as of now, not as of the page.
      if (guard.serviceMode) await guard.refresh();
      final locked = guard.lockedUntil;
      final snapshot = AppGuardRemoteSnapshot(
        machine: machineName,
        at: _now(),
        enabled: guard.active,
        serviceMode: guard.serviceMode,
        pending: guard.holdOffers(),
        log: guard.recentLog(logLines),
        failures: guard.failures,
        lockedFor: locked?.difference(_now()),
      ).toJson();
      for (final phone in phones) {
        if (phone.boxPublicKey.isEmpty) continue;
        try {
          sealed[phone.deviceId] = await AppGuardSeal.seal(
            sender: pair,
            recipientPublicKey: appGuardFromBase64Url(phone.boxPublicKey),
            body: snapshot,
            associatedData: AppGuardSeal.associatedData(
              kind: 'state',
              desktopId: desktopId,
              deviceId: phone.deviceId,
            ),
          );
        } on FormatException catch (e) {
          debugPrint('App Guard could not seal for ${phone.name}: $e');
        }
      }
      _seen = _signature();
    }
    return {
      'v': 1,
      'desktopKey': appGuardBase64Url(public),
      'trusted': [for (final phone in phones) phone.deviceId],
      'sealed': sealed,
    };
  }

  @override
  Future<List<String>> handleCommand(RemoteCommand command) async {
    final action = command.payload['action'];
    if (action != 'approve' && action != 'deny') {
      throw RemoteControlException('Lệnh Khoá ứng dụng không hỗ trợ: $action.');
    }
    final decision = AppGuardPhoneDecision.fromJson(command.payload);
    if (decision == null) {
      throw RemoteControlException(AppGuardDecisionError.badRequest.message);
    }
    // The relay also says who sent it. A trusted key arriving from another
    // phone's account is refused before the signature is even looked at.
    final owner = guard.phones
        .where((phone) => phone.keyId == decision.keyId)
        .firstOrNull;
    if (owner != null &&
        command.createdByDeviceId.isNotEmpty &&
        owner.deviceId != command.createdByDeviceId) {
      throw RemoteControlException(AppGuardDecisionError.key.message);
    }
    final AppGuardPhone phone;
    try {
      phone = await guard.applyPhoneDecision(decision);
    } on AppGuardDecisionException catch (e) {
      throw RemoteControlException(e.toString());
    }
    unawaited(_sendHeartbeat());
    final who = phone.name.isEmpty ? 'Điện thoại' : phone.name;
    return [
      decision.decision == AppGuardDecisionKind.approve
          ? 'Khoá ứng dụng: $who đã mở khoá một ứng dụng.'
          : 'Khoá ứng dụng: $who đã đóng một ứng dụng đang chờ.',
    ];
  }

  /// One round of alerts. Public for tests; the timer calls it.
  Future<int> tick() async {
    if (_ticking || !guard.ready) return 0;
    _ticking = true;
    try {
      final entries = await guard.takeAlerts();
      final phones = guard.phones;
      if (entries.isEmpty || phones.isEmpty || !remote.settings.value.enabled) {
        return 0;
      }
      final pair = await _key.keyPair();
      final desktopId = remote.settings.value.desktopId;
      final alerts = <AppGuardRelayAlert>[];
      // A burst (a lockout being guessed at) is a handful of buzzes, not
      // dozens.
      final recent = entries.length > 5
          ? entries.sublist(entries.length - 5)
          : entries;
      for (final entry in recent) {
        final body = AppGuardAlert(machine: machineName, entry: entry).toJson();
        for (final phone in phones) {
          if (phone.boxPublicKey.isEmpty) continue;
          alerts.add(
            AppGuardRelayAlert(
              deviceId: phone.deviceId,
              envelope: await AppGuardSeal.seal(
                sender: pair,
                recipientPublicKey: appGuardFromBase64Url(phone.boxPublicKey),
                body: body,
                associatedData: AppGuardSeal.associatedData(
                  kind: 'alert',
                  desktopId: desktopId,
                  deviceId: phone.deviceId,
                ),
              ),
              tag:
                  'app-guard-${entry.ruleId.isEmpty ? 'settings' : entry.ruleId}',
            ),
          );
        }
      }
      unawaited(_sendHeartbeat());
      return await remote.postAppGuardAlerts(alerts);
    } catch (e) {
      debugPrint('App Guard alerts failed: $e');
      return 0;
    } finally {
      _ticking = false;
    }
  }
}
