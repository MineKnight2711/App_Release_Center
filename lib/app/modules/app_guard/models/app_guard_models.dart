import 'dart:convert';
import 'dart:typed_data';

import 'package:amc_app_guard/amc_app_guard.dart';

/// One app the person chose to lock.
class GuardedApp {
  const GuardedApp({
    required this.id,
    required this.name,
    required this.path,
    required this.addedAt,
    this.exeName = '',
    this.originalFileName = '',
    this.productName = '',
    this.bundleId = '',
    this.iconBase64,
    this.enabled = true,
  });

  factory GuardedApp.fromDescriptor(
    AppDescriptor app, {
    required String id,
    required DateTime addedAt,
  }) => GuardedApp(
    id: id,
    name: app.name,
    path: app.path,
    addedAt: addedAt,
    exeName: app.exeName.toLowerCase(),
    originalFileName: app.originalFileName,
    productName: app.productName,
    bundleId: app.bundleId,
    iconBase64: app.icon == null ? null : base64Encode(app.icon!),
  );

  final String id;
  final String name;
  final String path;
  final DateTime addedAt;
  final String exeName;
  final String originalFileName;
  final String productName;
  final String bundleId;
  final String? iconBase64;
  final bool enabled;

  Uint8List? get icon {
    final value = iconBase64;
    if (value == null || value.isEmpty) return null;
    try {
      return base64Decode(value);
    } on FormatException {
      return null;
    }
  }

  /// Whether this entry names the same app as [app], so the picker does not
  /// add it twice.
  bool sameAppAs(AppDescriptor app) {
    if (bundleId.isNotEmpty || app.bundleId.isNotEmpty) {
      return bundleId == app.bundleId;
    }
    return exeName == app.exeName.toLowerCase();
  }

  AppGuardRule toRule() => AppGuardRule(
    id: id,
    exeName: exeName,
    // The version match is what stops a renamed copy; without a product name
    // to pair it with, an "electron.exe" original would lock every Electron
    // app on the machine.
    originalFileName: productName.isEmpty ? '' : originalFileName,
    productName: productName,
    bundleId: bundleId,
  );

  GuardedApp copyWith({bool? enabled}) => GuardedApp(
    id: id,
    name: name,
    path: path,
    addedAt: addedAt,
    exeName: exeName,
    originalFileName: originalFileName,
    productName: productName,
    bundleId: bundleId,
    iconBase64: iconBase64,
    enabled: enabled ?? this.enabled,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'path': path,
    'addedAt': addedAt.toUtc().toIso8601String(),
    'exeName': exeName,
    'originalFileName': originalFileName,
    'productName': productName,
    'bundleId': bundleId,
    if (iconBase64 != null) 'icon': iconBase64,
    'enabled': enabled,
  };

  static GuardedApp? fromJson(Object? raw) {
    if (raw is! Map) return null;
    String text(String key) => raw[key] is String ? raw[key] as String : '';
    final id = text('id');
    if (id.isEmpty) return null;
    return GuardedApp(
      id: id,
      name: text('name').isEmpty ? text('path') : text('name'),
      path: text('path'),
      addedAt:
          DateTime.tryParse(text('addedAt')) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      exeName: text('exeName').toLowerCase(),
      originalFileName: text('originalFileName'),
      productName: text('productName'),
      bundleId: text('bundleId'),
      iconBase64: text('icon').isEmpty ? null : text('icon'),
      enabled: raw['enabled'] != false,
    );
  }
}

/// The App Guard password, as an Argon2id hash. The password itself is never
/// written anywhere.
class AppGuardCredential {
  const AppGuardCredential({
    required this.salt,
    required this.hash,
    required this.kdf,
  });

  final List<int> salt;
  final List<int> hash;
  final Map<String, Object?> kdf;

  Map<String, Object?> toJson() => {
    'salt': base64Encode(salt),
    'hash': base64Encode(hash),
    'kdf': kdf,
  };

  static AppGuardCredential? fromJson(Object? raw) {
    if (raw is! Map) return null;
    try {
      final salt = base64Decode(raw['salt'] as String);
      final hash = base64Decode(raw['hash'] as String);
      final kdf = Map<String, Object?>.from(raw['kdf'] as Map);
      if (salt.length < 16 || hash.length != 32) return null;
      return AppGuardCredential(salt: salt, hash: hash, kdf: kdf);
    } catch (_) {
      return null;
    }
  }
}

class AppGuardConfig {
  const AppGuardConfig({
    this.enabled = false,
    this.apps = const [],
    this.credential,
    this.failures = 0,
    this.lockedUntil,
    this.handoff = const [],
  });

  /// Watching at all. Off until a password exists and the person turns it on.
  final bool enabled;
  final List<GuardedApp> apps;
  final AppGuardCredential? credential;

  /// Wrong passwords in a row, kept across restarts so that quitting AMC does
  /// not reset the count.
  final int failures;
  final DateTime? lockedUntil;

  /// Processes that were unlocked when AMC last quit cleanly, so an AMC
  /// restart (an update, a sign-out of AMC) does not freeze apps the person
  /// already opened. Matched by PID *and* creation time.
  final List<AppGuardProcess> handoff;

  AppGuardConfig copyWith({
    bool? enabled,
    List<GuardedApp>? apps,
    AppGuardCredential? credential,
    int? failures,
    DateTime? lockedUntil,
    bool clearLockedUntil = false,
    List<AppGuardProcess>? handoff,
  }) => AppGuardConfig(
    enabled: enabled ?? this.enabled,
    apps: apps ?? this.apps,
    credential: credential ?? this.credential,
    failures: failures ?? this.failures,
    lockedUntil: clearLockedUntil ? null : lockedUntil ?? this.lockedUntil,
    handoff: handoff ?? this.handoff,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'enabled': enabled,
    'apps': [for (final app in apps) app.toJson()],
    if (credential != null) 'credential': credential!.toJson(),
    'failures': failures,
    if (lockedUntil != null)
      'lockedUntil': lockedUntil!.toUtc().toIso8601String(),
    'handoff': [for (final process in handoff) process.toWire()],
  };

  factory AppGuardConfig.fromJson(Map<String, Object?> json) {
    final failures = json['failures'];
    return AppGuardConfig(
      enabled: json['enabled'] == true,
      apps: [
        for (final raw in json['apps'] as List? ?? const [])
          ?GuardedApp.fromJson(raw),
      ],
      credential: AppGuardCredential.fromJson(json['credential']),
      failures: failures is int && failures > 0 ? failures : 0,
      lockedUntil: DateTime.tryParse(json['lockedUntil'] as String? ?? ''),
      handoff: [
        for (final raw in json['handoff'] as List? ?? const [])
          ?AppGuardProcess.fromWire(raw),
      ],
    );
  }
}

/// What a password check answered.
class AppGuardCheck {
  const AppGuardCheck.ok() : ok = true, error = null, lockedUntil = null;

  const AppGuardCheck.rejected(this.error, {this.lockedUntil}) : ok = false;

  final bool ok;
  final String? error;
  final DateTime? lockedUntil;
}

/// An app frozen and waiting for its password.
class PendingHold {
  const PendingHold({
    required this.holdId,
    required this.ruleId,
    required this.pid,
    required this.name,
    required this.path,
  });

  final int holdId;
  final String ruleId;
  final int pid;
  final String name;
  final String path;
}

/// A locked app that started and could not be frozen.
class UnprotectedLaunch {
  const UnprotectedLaunch({
    required this.ruleId,
    required this.path,
    required this.reason,
    required this.at,
  });

  final String ruleId;
  final String path;
  final String reason;
  final DateTime at;
}
