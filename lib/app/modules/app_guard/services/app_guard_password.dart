import 'dart:math';

import '../../safe/services/safe_vault.dart'
    show SafeKdfParams, deriveSafeKeyInIsolate;
import '../models/app_guard_models.dart';

typedef AppGuardKeyDeriver =
    Future<List<int>> Function(
      String password,
      List<int> salt,
      SafeKdfParams params,
    );

/// Hashes and checks the App Guard password with the same Argon2id cost the
/// Safe uses, off the UI isolate.
class AppGuardPasswordHasher {
  AppGuardPasswordHasher({
    AppGuardKeyDeriver? derive,
    SafeKdfParams params = SafeKdfParams.standard,
    Random? random,
  }) : _derive = derive ?? deriveSafeKeyInIsolate,
       _params = params,
       _random = random ?? Random.secure();

  static const minLength = 4;

  final AppGuardKeyDeriver _derive;
  final SafeKdfParams _params;
  final Random _random;

  Future<AppGuardCredential> create(String password) async {
    final salt = List<int>.generate(16, (_) => _random.nextInt(256));
    final hash = await _derive(password, salt, _params);
    return AppGuardCredential(salt: salt, hash: hash, kdf: _params.toJson());
  }

  Future<bool> verify(AppGuardCredential credential, String password) async {
    final SafeKdfParams params;
    try {
      params = SafeKdfParams.fromJson(credential.kdf.cast<String, dynamic>());
    } catch (_) {
      return false;
    }
    final hash = await _derive(password, credential.salt, params);
    if (hash.length != credential.hash.length) return false;
    var difference = 0;
    for (var i = 0; i < hash.length; i++) {
      difference |= hash[i] ^ credential.hash[i];
    }
    return difference == 0;
  }
}

/// How long to wait after [failures] wrong passwords in a row: nothing for
/// the first few typos, then 30 s doubling to a 15 minute ceiling.
Duration appGuardLockout(int failures) {
  const free = 5;
  if (failures < free) return Duration.zero;
  final seconds = 30 * pow(2, min(failures - free, 5)).toInt();
  return Duration(seconds: min(seconds, 15 * 60));
}

/// Tries left before the next lockout starts.
int appGuardTriesLeft(int failures) {
  const free = 5;
  return failures < free ? free - failures : 1;
}
