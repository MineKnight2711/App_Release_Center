import 'dart:convert';
import 'dart:typed_data';

import 'package:amc_app_guard/amc_app_guard.dart';

import 'app_guard_remote.dart';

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
    this.lastSeen,
    this.handoff = const [],
    this.relockOnScreenLock = false,
    this.maxUnlockMinutes = 0,
    this.alertMode = AppGuardAlertMode.failures,
    this.alertAfter = appGuardDefaultAlertAfter,
    this.phones = const [],
    this.alertCursor = 0,
    this.alertCursorSource = '',
  });

  /// Watching at all. Off until a password exists and the person turns it on.
  final bool enabled;
  final List<GuardedApp> apps;
  final AppGuardCredential? credential;

  /// Wrong passwords in a row, kept across restarts so that quitting AMC does
  /// not reset the count.
  final int failures;
  final DateTime? lockedUntil;

  /// The latest wall-clock time any check has seen. A lockout is measured
  /// from the later of this and now, so turning the clock back does not
  /// shorten it.
  final DateTime? lastSeen;

  /// Processes that were unlocked when AMC last quit cleanly, so an AMC
  /// restart (an update, a sign-out of AMC) does not freeze apps the person
  /// already opened. Matched by PID *and* creation time.
  final List<AppGuardProcess> handoff;

  /// Locking the screen freezes every unlocked app again; they ask for the
  /// password once the screen is unlocked.
  final bool relockOnScreenLock;

  /// How long one unlock lasts before the app is frozen again. 0 is until the
  /// app closes.
  final int maxUnlockMinutes;

  static const unlockLimits = [0, 15, 30, 60, 120];

  /// When the trusted phones hear about the lock (Phase 2C).
  final AppGuardAlertMode alertMode;

  /// Wrong passwords in a row before [AppGuardAlertMode.failures] alerts.
  final int alertAfter;

  /// Phones whose signed answers open or end a frozen app, and that alerts
  /// are sealed to. With the service installed, its copy is the one that
  /// counts: AMC's file is the person's to edit.
  final List<AppGuardPhone> phones;

  /// The last log entry already considered for an alert, and whose log it
  /// numbers (`local` or `service`): the two count separately.
  final int alertCursor;
  final String alertCursorSource;

  AppGuardConfig copyWith({
    bool? enabled,
    List<GuardedApp>? apps,
    AppGuardCredential? credential,
    int? failures,
    DateTime? lockedUntil,
    bool clearLockedUntil = false,
    DateTime? lastSeen,
    List<AppGuardProcess>? handoff,
    bool? relockOnScreenLock,
    int? maxUnlockMinutes,
    AppGuardAlertMode? alertMode,
    int? alertAfter,
    List<AppGuardPhone>? phones,
    int? alertCursor,
    String? alertCursorSource,
  }) => AppGuardConfig(
    enabled: enabled ?? this.enabled,
    apps: apps ?? this.apps,
    credential: credential ?? this.credential,
    failures: failures ?? this.failures,
    lockedUntil: clearLockedUntil ? null : lockedUntil ?? this.lockedUntil,
    lastSeen: lastSeen ?? this.lastSeen,
    handoff: handoff ?? this.handoff,
    relockOnScreenLock: relockOnScreenLock ?? this.relockOnScreenLock,
    maxUnlockMinutes: maxUnlockMinutes ?? this.maxUnlockMinutes,
    alertMode: alertMode ?? this.alertMode,
    alertAfter: alertAfter ?? this.alertAfter,
    phones: phones ?? this.phones,
    alertCursor: alertCursor ?? this.alertCursor,
    alertCursorSource: alertCursorSource ?? this.alertCursorSource,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'enabled': enabled,
    'apps': [for (final app in apps) app.toJson()],
    if (credential != null) 'credential': credential!.toJson(),
    'failures': failures,
    if (lockedUntil != null)
      'lockedUntil': lockedUntil!.toUtc().toIso8601String(),
    if (lastSeen != null) 'lastSeen': lastSeen!.toUtc().toIso8601String(),
    'handoff': [for (final process in handoff) process.toWire()],
    'relockOnScreenLock': relockOnScreenLock,
    'maxUnlockMinutes': maxUnlockMinutes,
    'alertMode': alertMode.wire,
    'alertAfter': alertAfter,
    'phones': [for (final phone in phones) phone.toJson()],
    'alertCursor': alertCursor,
    if (alertCursorSource.isNotEmpty) 'alertCursorSource': alertCursorSource,
  };

  factory AppGuardConfig.fromJson(Map<String, Object?> json) {
    final failures = json['failures'];
    final limit = json['maxUnlockMinutes'];
    final alertAfter = json['alertAfter'];
    final cursor = json['alertCursor'];
    return AppGuardConfig(
      enabled: json['enabled'] == true,
      apps: [
        for (final raw in json['apps'] as List? ?? const [])
          ?GuardedApp.fromJson(raw),
      ],
      credential: AppGuardCredential.fromJson(json['credential']),
      failures: failures is int && failures > 0 ? failures : 0,
      lockedUntil: DateTime.tryParse(json['lockedUntil'] as String? ?? ''),
      lastSeen: DateTime.tryParse(json['lastSeen'] as String? ?? ''),
      handoff: [
        for (final raw in json['handoff'] as List? ?? const [])
          ?AppGuardProcess.fromWire(raw),
      ],
      relockOnScreenLock: json['relockOnScreenLock'] == true,
      maxUnlockMinutes: limit is int && unlockLimits.contains(limit)
          ? limit
          : 0,
      alertMode: AppGuardAlertMode.fromWire(json['alertMode']),
      alertAfter: alertAfter is int && alertAfter > 0
          ? alertAfter
          : appGuardDefaultAlertAfter,
      phones: [
        for (final raw in json['phones'] as List? ?? const [])
          ?AppGuardPhone.fromJson(raw),
      ],
      alertCursor: cursor is int && cursor > 0 ? cursor : 0,
      alertCursorSource: json['alertCursorSource'] as String? ?? '',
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
    this.relock = false,
    this.challenge = '',
    this.challengeExpiresIn = Duration.zero,
    this.waiting = Duration.zero,
  });

  final int holdId;
  final String ruleId;
  final int pid;
  final String name;
  final String path;

  /// What a phone signs to answer this hold, as the App Guard service issued
  /// it (empty in-process, where AMC keeps its own challenges).
  final String challenge;
  final Duration challengeExpiresIn;

  /// How long the app has been frozen, as the service reported it.
  final Duration waiting;

  /// Frozen again while already open (screen lock, unlock time limit) rather
  /// than at launch. Such a hold never times out into killing the app: the
  /// person may have work open in it.
  final bool relock;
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
