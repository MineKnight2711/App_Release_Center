import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../../../models/remote_control.dart';
import '../../../services/ch_play_credential_store_service.dart';
import '../../../services/release_push_device.dart';
import '../../../services/remote_control_service.dart';
import '../models/app_guard_remote.dart';
import 'app_guard_remote_crypto.dart';

/// This phone's two App Guard keys.
class AppGuardPhoneKeys {
  const AppGuardPhoneKeys({
    required this.signing,
    required this.box,
    required this.boxPublic,
  });

  /// Signs answers to frozen apps (ECDSA P-256).
  final AppGuardSigningKey signing;

  /// Opens what the desktop seals for this phone (X25519).
  final SimpleKeyPair box;
  final Uint8List boxPublic;

  String get signPublicKey => appGuardBase64Url(signing.publicBytes);
  String get boxPublicKey => appGuardBase64Url(boxPublic);
}

/// What the phone's App Guard tab shows for one desktop.
sealed class AppGuardPhoneView {
  const AppGuardPhoneView();
}

/// This phone has not turned App Guard on.
class AppGuardPhoneOff extends AppGuardPhoneView {
  const AppGuardPhoneOff();
}

/// The desktop does not report App Guard: an older AMC, App Guard not
/// started, or no heartbeat yet.
class AppGuardPhoneNoDesktop extends AppGuardPhoneView {
  const AppGuardPhoneNoDesktop();
}

/// Waiting for the desktop's owner to trust this phone on the App Guard
/// page, comparing [code] with what the desktop shows.
class AppGuardPhoneAwaitingTrust extends AppGuardPhoneView {
  const AppGuardPhoneAwaitingTrust(this.code);
  final String code;
}

/// The desktop trusts this phone; the phone has yet to confirm the
/// desktop's key — or the key changed since it did ([changed]).
class AppGuardPhoneConfirm extends AppGuardPhoneView {
  const AppGuardPhoneConfirm({
    required this.code,
    required this.desktopKey,
    this.changed = false,
  });
  final String code;
  final String desktopKey;
  final bool changed;
}

class AppGuardPhoneReady extends AppGuardPhoneView {
  const AppGuardPhoneReady({
    required this.snapshot,
    required this.receivedAt,
    required this.desktopId,
  });
  final AppGuardRemoteSnapshot snapshot;

  /// When this phone opened it, by its own clock: what challenge lifetimes
  /// count from.
  final DateTime receivedAt;
  final String desktopId;
}

class AppGuardPhoneFailed extends AppGuardPhoneView {
  const AppGuardPhoneFailed(this.message);
  final String message;
}

/// The phone's side of App Guard (Phase 2C): its keys, the desktop key it
/// pinned, opening the sealed state and signing answers.
///
/// Both private keys stay in this phone's secure storage. The relay sees
/// the public halves, the ciphertext and the signed answers — never an app
/// name, and nothing it could replay.
class AppGuardPhoneService {
  AppGuardPhoneService({
    required this.remote,
    SecureKeyValueStore? store,
    ReleasePushDevice? push,
    Random? random,
    DateTime Function()? now,
  }) : _store = store ?? SecureKeyValueStore.platform(),
       _push = push ?? remote.releasePushDevice,
       _random = random ?? Random.secure(),
       _now = now ?? DateTime.now;

  static const _signKey = 'app_guard.phone_sign_v1';
  static const _boxKey = 'app_guard.phone_box_v1';
  static const _enabledKey = 'app_guard.phone_enabled_v1';
  static const _pinPrefix = 'app_guard.desktop_pin_v1.';

  /// An answer needs this much challenge left, or the phone asks for a
  /// fresh one first: the answer itself lives a minute.
  static const minimumChallengeLeft = Duration(seconds: 75);

  final RemoteControlService remote;
  final SecureKeyValueStore _store;
  final ReleasePushDevice _push;
  final Random _random;
  final DateTime Function() _now;
  AppGuardPhoneKeys? _keys;

  Future<AppGuardPhoneKeys> keys() async {
    final cached = _keys;
    if (cached != null) return cached;
    AppGuardSigningKey? signing;
    final storedSign = (await _store.read(key: _signKey))?.trim() ?? '';
    if (storedSign.isNotEmpty) {
      try {
        signing = AppGuardSigningKey.fromPrivate(
          appGuardFromBase64Url(storedSign),
        );
      } on FormatException {
        signing = null;
      }
    }
    if (signing == null) {
      signing = AppGuardSigningKey.generate(_random);
      await _store.write(
        key: _signKey,
        value: appGuardBase64Url(signing.privateBytes),
      );
    }
    List<int>? seed;
    final storedBox = (await _store.read(key: _boxKey))?.trim() ?? '';
    if (storedBox.isNotEmpty) {
      try {
        seed = appGuardFromBase64Url(storedBox);
      } on FormatException {
        seed = null;
      }
    }
    if (seed == null || seed.length != 32) {
      seed = List<int>.generate(32, (_) => _random.nextInt(256));
      await _store.write(key: _boxKey, value: appGuardBase64Url(seed));
    }
    final box = await AppGuardSeal.keyPairFromSeed(seed);
    return _keys = AppGuardPhoneKeys(
      signing: signing,
      box: box,
      boxPublic: await AppGuardSeal.publicKeyOf(box),
    );
  }

  Future<bool> enabled() async =>
      (await _store.read(key: _enabledKey))?.startsWith('1') ?? false;

  /// Whether this phone asked to be buzzed for alerts.
  Future<bool> pushEnabled() async =>
      _push.supported && (await _store.read(key: _enabledKey)) == '1+push';

  /// Publishes this phone's keys to the relay so the desktop can trust it.
  /// With [push], also hands over the push token for alerts.
  Future<void> enable({bool push = true}) async {
    final keys = await this.keys();
    var token = '';
    if (push && _push.supported) {
      final status = await _push.status();
      if (status.available && await _push.requestPermission()) {
        token = await _push.token();
      }
    }
    await remote.publishAppGuardKeys(
      signPublicKey: keys.signPublicKey,
      boxPublicKey: keys.boxPublicKey,
      pushToken: token,
    );
    await _store.write(key: _enabledKey, value: token.isEmpty ? '1' : '1+push');
  }

  /// Takes the keys back from the relay. The desktop keeps trusting the
  /// old keys until its owner removes the phone on the App Guard page.
  Future<void> disable() async {
    try {
      await remote.publishAppGuardKeys(signPublicKey: '', boxPublicKey: '');
    } finally {
      await _store.write(key: _enabledKey, value: '0');
    }
  }

  Future<String?> pinnedDesktopKey(String desktopId) =>
      _store.read(key: '$_pinPrefix$desktopId');

  /// The person compared the code on both screens and they matched.
  Future<void> confirmDesktop(String desktopId, String desktopKey) =>
      _store.write(key: '$_pinPrefix$desktopId', value: desktopKey);

  Future<String> safetyCode(String desktopKey) async {
    final keys = await this.keys();
    return appGuardSafetyCode(
      desktopBoxPublicKey: appGuardFromBase64Url(desktopKey),
      phoneSignPublicKey: keys.signing.publicBytes,
      phoneBoxPublicKey: keys.boxPublic,
    );
  }

  /// What the tab should show for [state].
  Future<AppGuardPhoneView> read(RemoteDesktopState? state) async {
    if (!await enabled()) return const AppGuardPhoneOff();
    final guard = state?.appGuard ?? const <String, Object?>{};
    final desktopKey = guard['desktopKey'];
    if (state == null || desktopKey is! String || desktopKey.isEmpty) {
      return const AppGuardPhoneNoDesktop();
    }
    final String code;
    try {
      code = await safetyCode(desktopKey);
    } on FormatException {
      return const AppGuardPhoneFailed('Khoá của máy tính không hợp lệ.');
    }
    final deviceId = remote.mobileSettings.value.deviceId;
    final trusted = guard['trusted'] is List
        ? (guard['trusted']! as List).whereType<String>().toList()
        : const <String>[];
    if (deviceId.isEmpty || !trusted.contains(deviceId)) {
      return AppGuardPhoneAwaitingTrust(code);
    }
    final pinned = await pinnedDesktopKey(state.desktopId);
    if (pinned != desktopKey) {
      return AppGuardPhoneConfirm(
        code: code,
        desktopKey: desktopKey,
        changed: pinned != null && pinned.isNotEmpty,
      );
    }
    final sealed = guard['sealed'] is Map
        ? (guard['sealed']! as Map)[deviceId]
        : null;
    if (sealed is! String || sealed.isEmpty) {
      return const AppGuardPhoneFailed(
        'Máy tính chưa gửi dữ liệu cho điện thoại này. Đợi vài giây rồi '
        'làm mới.',
      );
    }
    try {
      final keys = await this.keys();
      final body = await AppGuardSeal.open(
        recipient: keys.box,
        senderPublicKey: appGuardFromBase64Url(desktopKey),
        envelope: sealed,
        associatedData: AppGuardSeal.associatedData(
          kind: 'state',
          desktopId: state.desktopId,
          deviceId: deviceId,
        ),
      );
      final snapshot = AppGuardRemoteSnapshot.fromJson(body);
      if (snapshot == null) {
        return const AppGuardPhoneFailed('Dữ liệu từ máy tính sai định dạng.');
      }
      return AppGuardPhoneReady(
        snapshot: snapshot,
        receivedAt: _now(),
        desktopId: state.desktopId,
      );
    } on FormatException catch (e) {
      return AppGuardPhoneFailed(e.message);
    }
  }

  /// Opens one pushed alert, if it was sealed for this phone by the pinned
  /// desktop.
  Future<AppGuardAlert?> openAlert({
    required String desktopId,
    required String envelope,
  }) async {
    final pinned = await pinnedDesktopKey(desktopId);
    if (pinned == null || pinned.isEmpty) return null;
    final keys = await this.keys();
    try {
      final body = await AppGuardSeal.open(
        recipient: keys.box,
        senderPublicKey: appGuardFromBase64Url(pinned),
        envelope: envelope,
        associatedData: AppGuardSeal.associatedData(
          kind: 'alert',
          desktopId: desktopId,
          deviceId: remote.mobileSettings.value.deviceId,
        ),
      );
      return AppGuardAlert.fromJson(body);
    } on FormatException {
      return null;
    }
  }

  /// Signs an answer to [hold] — a challenge its owner issued, this phone's
  /// key, a minute to live — without sending it.
  Future<AppGuardPhoneDecision> sign({
    required AppGuardHoldOffer hold,
    required AppGuardDecisionKind decision,
    required DateTime receivedAt,
  }) async {
    final now = _now();
    final left = receivedAt.add(hold.challengeExpiresIn).difference(now);
    if (left < minimumChallengeLeft) {
      throw const AppGuardDecisionException(
        AppGuardDecisionError.challenge,
        'Yêu cầu này sắp hết hạn. Làm mới rồi thử lại.',
      );
    }
    final keys = await this.keys();
    final expiresAt = now.add(AppGuardPhoneDecision.lifetime);
    final text = AppGuardPhoneDecision.signedTextFor(
      decision: decision,
      holdId: hold.holdId,
      challenge: hold.challenge,
      expiresAt: expiresAt,
      keyId: keys.signing.keyId,
    );
    return AppGuardPhoneDecision(
      decision: decision,
      holdId: hold.holdId,
      challenge: hold.challenge,
      expiresAt: expiresAt,
      keyId: keys.signing.keyId,
      signature: appGuardBase64Url(keys.signing.sign(utf8.encode(text))),
    );
  }

  /// Signs and sends an answer, and waits for the desktop's verdict.
  Future<void> decide({
    required String desktopId,
    required AppGuardHoldOffer hold,
    required AppGuardDecisionKind decision,
    required DateTime receivedAt,
  }) async {
    final signed = await sign(
      hold: hold,
      decision: decision,
      receivedAt: receivedAt,
    );
    await remote.sendAppGuardCommand(
      desktopId: desktopId,
      payload: signed.toJson(),
    );
  }
}
