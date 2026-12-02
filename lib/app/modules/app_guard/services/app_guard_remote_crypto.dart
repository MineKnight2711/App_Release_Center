import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';
import 'package:pointycastle/export.dart' as pc;

import '../models/app_guard_remote.dart';

/// The cryptography of Phase 2C.
///
/// - A phone answers a frozen app with an ECDSA P-256 signature. P-256
///   because the App Guard service verifies it with Windows' own CNG
///   (BCryptVerifySignature), so the C++ side carries no curve code of its
///   own; the desktop only ever stores the phone's public key.
/// - What the desktop tells a phone (frozen apps, the log, alerts) is sealed
///   to the phone's X25519 key and authenticated by the desktop's: the relay
///   carries ciphertext it can neither read nor forge.
/// - A safety code over all three keys, shown on both screens, is how the
///   owner checks the relay did not swap a key at pairing.

String appGuardBase64Url(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

Uint8List appGuardFromBase64Url(String value) {
  try {
    return Uint8List.fromList(
      base64Url.decode(base64Url.normalize(value.trim())),
    );
  } on FormatException {
    throw const FormatException('Khoá hoặc chữ ký không đọc được.');
  }
}

/// Hex of the first 8 bytes of SHA-256 over the uncompressed signing key.
String appGuardKeyId(List<int> signPublicKey) => hash.sha256
    .convert(signPublicKey)
    .bytes
    .take(8)
    .map((b) => b.toRadixString(16).padLeft(2, '0'))
    .join();

/// 16 hex digits in four groups, the same on the desktop and the phone when
/// both see the same three keys.
String appGuardSafetyCode({
  required List<int> desktopBoxPublicKey,
  required List<int> phoneSignPublicKey,
  required List<int> phoneBoxPublicKey,
}) {
  final digest = hash.sha256.convert([
    ...utf8.encode('amc-app-guard-pair-v1'),
    ...desktopBoxPublicKey,
    ...phoneSignPublicKey,
    ...phoneBoxPublicKey,
  ]).bytes;
  final hex = digest
      .take(8)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join()
      .toUpperCase();
  return [
    for (var i = 0; i < hex.length; i += 4) hex.substring(i, i + 4),
  ].join('-');
}

String appGuardNewChallenge([Random? random]) {
  final source = random ?? Random.secure();
  return appGuardBase64Url(List<int>.generate(32, (_) => source.nextInt(256)));
}

final _curve = pc.ECCurve_secp256r1();

/// A phone's signing key. The private half never leaves the phone's secure
/// storage.
class AppGuardSigningKey {
  AppGuardSigningKey._(this._d);

  factory AppGuardSigningKey.generate([Random? random]) {
    final source = random ?? Random.secure();
    final fortuna = pc.FortunaRandom()
      ..seed(
        pc.KeyParameter(
          Uint8List.fromList(
            List<int>.generate(32, (_) => source.nextInt(256)),
          ),
        ),
      );
    final generator = pc.ECKeyGenerator()
      ..init(
        pc.ParametersWithRandom(pc.ECKeyGeneratorParameters(_curve), fortuna),
      );
    final pair = generator.generateKeyPair();
    return AppGuardSigningKey._(pair.privateKey.d!);
  }

  factory AppGuardSigningKey.fromPrivate(List<int> bytes) {
    if (bytes.length != 32) {
      throw const FormatException('Khoá ký của điện thoại không hợp lệ.');
    }
    final d = _toBigInt(bytes);
    if (d <= BigInt.zero || d >= _curve.n) {
      throw const FormatException('Khoá ký của điện thoại không hợp lệ.');
    }
    return AppGuardSigningKey._(d);
  }

  final BigInt _d;

  Uint8List get privateBytes => _fromBigInt(_d, 32);

  /// Uncompressed: 0x04, X, Y.
  Uint8List get publicBytes => (_curve.G * _d)!.getEncoded(false);

  String get keyId => appGuardKeyId(publicBytes);

  /// Deterministic (RFC 6979) and low-s; r‖s, 64 bytes.
  Uint8List sign(List<int> message) {
    final signer =
        pc.ECDSASigner(pc.SHA256Digest(), pc.HMac(pc.SHA256Digest(), 64))..init(
          true,
          pc.PrivateKeyParameter<pc.ECPrivateKey>(pc.ECPrivateKey(_d, _curve)),
        );
    final signature =
        signer.generateSignature(Uint8List.fromList(message)) as pc.ECSignature;
    return Uint8List.fromList([
      ..._fromBigInt(signature.r, 32),
      ..._fromBigInt(signature.s, 32),
    ]);
  }
}

/// Whether [signature] (r‖s) is [publicKey]'s over [message].
bool appGuardVerifySignature({
  required List<int> publicKey,
  required List<int> message,
  required List<int> signature,
}) {
  if (publicKey.length != 65 || publicKey.first != 0x04) return false;
  if (signature.length != 64) return false;
  try {
    final point = _curve.curve.decodePoint(publicKey);
    if (point == null || point.isInfinity) return false;
    final r = _toBigInt(signature.sublist(0, 32));
    final s = _toBigInt(signature.sublist(32));
    if (r <= BigInt.zero || s <= BigInt.zero) return false;
    if (r >= _curve.n || s >= _curve.n) return false;
    final verifier = pc.ECDSASigner(pc.SHA256Digest())
      ..init(
        false,
        pc.PublicKeyParameter<pc.ECPublicKey>(pc.ECPublicKey(point, _curve)),
      );
    return verifier.verifySignature(
      Uint8List.fromList(message),
      pc.ECSignature(r, s),
    );
  } catch (_) {
    return false;
  }
}

BigInt _toBigInt(List<int> bytes) {
  var value = BigInt.zero;
  for (final byte in bytes) {
    value = (value << 8) | BigInt.from(byte);
  }
  return value;
}

Uint8List _fromBigInt(BigInt value, int length) {
  final out = Uint8List(length);
  var rest = value;
  for (var i = length - 1; i >= 0; i--) {
    out[i] = (rest & BigInt.from(0xff)).toInt();
    rest = rest >> 8;
  }
  return out;
}

/// Seals desktop → phone messages.
///
/// The key comes from two X25519 agreements: a fresh ephemeral key with the
/// phone's (secrecy), and the desktop's long-term key with the phone's (the
/// phone knows who wrote it). The relay holds the phone's public key like
/// everyone else, so without the second agreement it could write envelopes
/// of its own.
class AppGuardSeal {
  const AppGuardSeal._();

  static const _version = 1;
  static const _info = 'amc-app-guard-seal-v1';
  static final _x25519 = X25519();
  static final _aes = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  static String associatedData({
    required String kind,
    required String desktopId,
    required String deviceId,
  }) => ['amc-app-guard-v1', kind, desktopId, deviceId].join('\n');

  static Future<SimpleKeyPair> keyPairFromSeed(List<int> seed) =>
      _x25519.newKeyPairFromSeed(seed);

  static Future<Uint8List> publicKeyOf(SimpleKeyPair pair) async =>
      Uint8List.fromList((await pair.extractPublicKey()).bytes);

  static Future<String> seal({
    required SimpleKeyPair sender,
    required List<int> recipientPublicKey,
    required Map<String, Object?> body,
    required String associatedData,
  }) async {
    if (recipientPublicKey.length != 32) {
      throw const FormatException('Khoá nhận của điện thoại không hợp lệ.');
    }
    final recipient = SimplePublicKey(
      recipientPublicKey,
      type: KeyPairType.x25519,
    );
    final ephemeral = await _x25519.newKeyPair();
    final ephemeralPublic = (await ephemeral.extractPublicKey()).bytes;
    final senderPublic = (await sender.extractPublicKey()).bytes;
    final key = await _derive(
      first: await _x25519.sharedSecretKey(
        keyPair: ephemeral,
        remotePublicKey: recipient,
      ),
      second: await _x25519.sharedSecretKey(
        keyPair: sender,
        remotePublicKey: recipient,
      ),
      ephemeralPublic: ephemeralPublic,
      senderPublic: senderPublic,
      recipientPublic: recipientPublicKey,
    );
    final box = await _aes.encrypt(
      utf8.encode(jsonEncode(body)),
      secretKey: key,
      nonce: _aes.newNonce(),
      aad: utf8.encode(associatedData),
    );
    final bytes = BytesBuilder(copy: false)
      ..addByte(_version)
      ..add(ephemeralPublic)
      ..add(box.nonce)
      ..add(box.cipherText)
      ..add(box.mac.bytes);
    return appGuardBase64Url(bytes.takeBytes());
  }

  /// Throws [FormatException] unless [envelope] was sealed for [recipient]
  /// by [senderPublicKey] with [associatedData].
  static Future<Map<String, Object?>> open({
    required SimpleKeyPair recipient,
    required List<int> senderPublicKey,
    required String envelope,
    required String associatedData,
  }) async {
    final bytes = appGuardFromBase64Url(envelope);
    const header = 1 + 32 + 12;
    if (bytes.length < header + 16 || bytes.first != _version) {
      throw const FormatException('Dữ liệu từ máy tính sai định dạng.');
    }
    if (senderPublicKey.length != 32) {
      throw const FormatException('Khoá của máy tính không hợp lệ.');
    }
    final ephemeralPublic = bytes.sublist(1, 33);
    final recipientPublic = (await recipient.extractPublicKey()).bytes;
    final key = await _derive(
      first: await _x25519.sharedSecretKey(
        keyPair: recipient,
        remotePublicKey: SimplePublicKey(
          ephemeralPublic,
          type: KeyPairType.x25519,
        ),
      ),
      second: await _x25519.sharedSecretKey(
        keyPair: recipient,
        remotePublicKey: SimplePublicKey(
          senderPublicKey,
          type: KeyPairType.x25519,
        ),
      ),
      ephemeralPublic: ephemeralPublic,
      senderPublic: senderPublicKey,
      recipientPublic: recipientPublic,
    );
    final List<int> plain;
    try {
      plain = await _aes.decrypt(
        SecretBox(
          bytes.sublist(header, bytes.length - 16),
          nonce: bytes.sublist(33, header),
          mac: Mac(bytes.sublist(bytes.length - 16)),
        ),
        secretKey: key,
        aad: utf8.encode(associatedData),
      );
    } on SecretBoxAuthenticationError {
      throw const FormatException(
        'Dữ liệu không do máy tính đã xác nhận gửi, hoặc đã bị sửa.',
      );
    }
    final decoded = jsonDecode(utf8.decode(plain));
    if (decoded is! Map) {
      throw const FormatException('Dữ liệu từ máy tính sai định dạng.');
    }
    return Map<String, Object?>.from(decoded);
  }

  static Future<SecretKey> _derive({
    required SecretKey first,
    required SecretKey second,
    required List<int> ephemeralPublic,
    required List<int> senderPublic,
    required List<int> recipientPublic,
  }) async => _hkdf.deriveKey(
    secretKey: SecretKey([
      ...await first.extractBytes(),
      ...await second.extractBytes(),
    ]),
    nonce: [...ephemeralPublic, ...senderPublic, ...recipientPublic],
    info: utf8.encode(_info),
  );
}

/// The challenge a phone has to sign, per frozen app.
///
/// A challenge lives [lifetime] on a monotonic clock. A new one is issued
/// [rotateBefore] the current one ends, and the old one is still accepted
/// until it does, so an answer signed just before a rotation lands. Any
/// accepted answer removes both: the hold is over.
class AppGuardChallenges {
  AppGuardChallenges({Random? random, Duration Function()? clock})
    : _random = random ?? Random.secure(),
      _clock = clock ?? (Stopwatch()..start()).elapsedFn;

  static const lifetime = Duration(minutes: 5);
  static const rotateBefore = Duration(minutes: 2);

  final Random _random;
  final Duration Function() _clock;
  final Map<int, _HoldChallenges> _holds = {};

  void open(int holdId) {
    _holds[holdId] = _HoldChallenges(
      current: _Challenge(appGuardNewChallenge(_random), _clock() + lifetime),
      openedAt: _clock(),
    );
  }

  void close(int holdId) => _holds.remove(holdId);

  bool has(int holdId) => _holds.containsKey(holdId);

  /// The challenge to hand a phone now, and how long it has left.
  ({String challenge, Duration expiresIn, Duration waiting})? current(
    int holdId,
  ) {
    final hold = _holds[holdId];
    if (hold == null) return null;
    final now = _clock();
    if (hold.current.expires - now <= rotateBefore) {
      hold.previous = hold.current;
      hold.current = _Challenge(appGuardNewChallenge(_random), now + lifetime);
    }
    return (
      challenge: hold.current.value,
      expiresIn: hold.current.expires - now,
      waiting: now - hold.openedAt,
    );
  }

  /// Whether [challenge] is one [holdId] would accept right now.
  bool accepts(int holdId, String challenge) {
    final hold = _holds[holdId];
    if (hold == null || challenge.isEmpty) return false;
    final now = _clock();
    bool live(_Challenge? c) =>
        c != null && c.value == challenge && now < c.expires;
    return live(hold.current) || live(hold.previous);
  }

  /// Accepts [challenge] once: true, and the hold's challenges are gone.
  bool consume(int holdId, String challenge) {
    if (!accepts(holdId, challenge)) return false;
    _holds.remove(holdId);
    return true;
  }
}

class _Challenge {
  _Challenge(this.value, this.expires);
  final String value;
  final Duration expires;
}

class _HoldChallenges {
  _HoldChallenges({required this.current, required this.openedAt});
  _Challenge current;
  _Challenge? previous;
  final Duration openedAt;
}

extension on Stopwatch {
  Duration Function() get elapsedFn =>
      () => elapsed;
}

/// Checks [decision] for [holdId]'s owner: a phone it trusts, in time, over
/// a challenge the hold still accepts. Consumes the challenge and returns
/// the phone; throws [AppGuardDecisionException] otherwise.
///
/// The signature is checked before the challenge is spent, so a forged
/// answer cannot use up a real one.
AppGuardPhone verifyAppGuardDecision({
  required AppGuardPhoneDecision decision,
  required List<AppGuardPhone> phones,
  required AppGuardChallenges challenges,
  required DateTime wallNow,
}) {
  AppGuardPhone? phone;
  for (final candidate in phones) {
    if (candidate.keyId == decision.keyId) phone = candidate;
  }
  if (phone == null) {
    throw const AppGuardDecisionException(AppGuardDecisionError.key);
  }
  final Uint8List publicKey;
  final Uint8List signature;
  try {
    publicKey = appGuardFromBase64Url(phone.signPublicKey);
    signature = appGuardFromBase64Url(decision.signature);
  } on FormatException {
    throw const AppGuardDecisionException(AppGuardDecisionError.badRequest);
  }
  if (appGuardKeyId(publicKey) != phone.keyId) {
    throw const AppGuardDecisionException(AppGuardDecisionError.key);
  }
  final now = wallNow.toUtc();
  final exp = decision.expiresAt.toUtc();
  if (!exp.isAfter(now) ||
      exp.isAfter(now.add(AppGuardPhoneDecision.maxLifetime))) {
    throw const AppGuardDecisionException(AppGuardDecisionError.expired);
  }
  if (!challenges.has(decision.holdId)) {
    throw const AppGuardDecisionException(AppGuardDecisionError.notFound);
  }
  if (!challenges.accepts(decision.holdId, decision.challenge)) {
    throw const AppGuardDecisionException(AppGuardDecisionError.challenge);
  }
  if (!appGuardVerifySignature(
    publicKey: publicKey,
    message: decision.signedBytes,
    signature: signature,
  )) {
    throw const AppGuardDecisionException(AppGuardDecisionError.signature);
  }
  if (!challenges.consume(decision.holdId, decision.challenge)) {
    throw const AppGuardDecisionException(AppGuardDecisionError.challenge);
  }
  return phone;
}
