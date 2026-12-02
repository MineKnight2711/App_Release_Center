import 'dart:convert';

/// Phase 2C: the access log, phone alerts and unlock from the phone.
///
/// Every shape here crosses a boundary — the App Guard service's pipe, the
/// relay or the sealed envelope a phone opens — so each one reads and writes
/// the same JSON the C++ service (windows/app_guard_service/guard_core.cpp)
/// does.

/// What happened at one prompt, or on the App Guard page.
enum AppGuardLogKind {
  /// A locked app was frozen and asked for its password (or, with [relock],
  /// was frozen again while open).
  held('held'),
  unlocked('unlocked'),
  wrong('wrong'),

  /// A password arrived during a lockout and was not checked.
  blocked('blocked'),
  timedOut('timedOut'),
  cancelled('cancelled'),
  phoneApproved('phoneApproved'),
  phoneDenied('phoneDenied');

  const AppGuardLogKind(this.wire);
  final String wire;

  static AppGuardLogKind? fromWire(Object? value) {
    for (final kind in values) {
      if (kind.wire == value) return kind;
    }
    return null;
  }
}

/// Where the attempt was made.
enum AppGuardLogSource {
  /// The password prompt of a frozen app.
  prompt('prompt'),

  /// The App Guard page in AMC (or the uninstall script).
  settings('settings'),
  phone('phone');

  const AppGuardLogSource(this.wire);
  final String wire;

  static AppGuardLogSource fromWire(Object? value) {
    for (final source in values) {
      if (source.wire == value) return source;
    }
    return AppGuardLogSource.prompt;
  }
}

/// One line of the access log. Never carries what was typed.
class AppGuardLogEntry {
  const AppGuardLogEntry({
    required this.seq,
    required this.at,
    required this.kind,
    this.app = '',
    this.ruleId = '',
    this.failures = 0,
    this.by = '',
    this.relock = false,
    this.source = AppGuardLogSource.prompt,
  });

  /// Increases by one per entry and survives restarts, so a reader can ask
  /// for what is new since the last entry it saw.
  final int seq;
  final DateTime at;
  final AppGuardLogKind kind;
  final String app;
  final String ruleId;

  /// Wrong passwords in a row after this attempt ([AppGuardLogKind.wrong]).
  final int failures;

  /// The phone that approved or denied.
  final String by;
  final bool relock;
  final AppGuardLogSource source;

  AppGuardLogEntry withSeq(int value) => AppGuardLogEntry(
    seq: value,
    at: at,
    kind: kind,
    app: app,
    ruleId: ruleId,
    failures: failures,
    by: by,
    relock: relock,
    source: source,
  );

  Map<String, Object?> toJson() => {
    'seq': seq,
    'at': at.toUtc().millisecondsSinceEpoch,
    'kind': kind.wire,
    if (app.isNotEmpty) 'app': app,
    if (ruleId.isNotEmpty) 'ruleId': ruleId,
    if (failures > 0) 'failures': failures,
    if (by.isNotEmpty) 'by': by,
    if (relock) 'relock': true,
    if (source != AppGuardLogSource.prompt) 'source': source.wire,
  };

  static AppGuardLogEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = AppGuardLogKind.fromWire(raw['kind']);
    final seq = raw['seq'];
    final at = raw['at'];
    if (kind == null || seq is! num || at is! num) return null;
    String text(String key) => raw[key] is String ? raw[key] as String : '';
    final failures = raw['failures'];
    return AppGuardLogEntry(
      seq: seq.toInt(),
      at: DateTime.fromMillisecondsSinceEpoch(at.toInt(), isUtc: true),
      kind: kind,
      app: text('app'),
      ruleId: text('ruleId'),
      failures: failures is num && failures > 0 ? failures.toInt() : 0,
      by: text('by'),
      relock: raw['relock'] == true,
      source: AppGuardLogSource.fromWire(raw['source']),
    );
  }

  /// What the log line says, in the page's and the phone's words.
  String get label {
    final settings = source == AppGuardLogSource.settings;
    switch (kind) {
      case AppGuardLogKind.held:
        return relock ? 'Khoá lại khi đang mở' : 'Mở, chờ mật khẩu';
      case AppGuardLogKind.unlocked:
        return settings ? 'Mở trang cài đặt' : 'Đúng mật khẩu';
      case AppGuardLogKind.wrong:
        final count = failures > 0 ? ' ($failures lần liền)' : '';
        return settings
            ? 'Sai mật khẩu ở trang cài đặt$count'
            : 'Sai mật khẩu$count';
      case AppGuardLogKind.blocked:
        return 'Nhập trong lúc bị khoá tạm';
      case AppGuardLogKind.timedOut:
        return 'Hết giờ, đã đóng ứng dụng';
      case AppGuardLogKind.cancelled:
        return 'Huỷ, đã đóng ứng dụng';
      case AppGuardLogKind.phoneApproved:
        return by.isEmpty ? 'Mở khoá từ điện thoại' : 'Mở khoá từ $by';
      case AppGuardLogKind.phoneDenied:
        return by.isEmpty ? 'Đóng từ điện thoại' : 'Đóng từ $by';
    }
  }

  /// The app the line is about, or the page.
  String get subject {
    if (app.isNotEmpty) return app;
    return source == AppGuardLogSource.settings
        ? 'Trang Khoá ứng dụng'
        : 'Ứng dụng';
  }

  /// Lines worth a second look: guessing, or an app ended unanswered.
  bool get warning =>
      kind == AppGuardLogKind.wrong ||
      kind == AppGuardLogKind.blocked ||
      kind == AppGuardLogKind.timedOut;
}

/// Keeps the newest [capacity] entries, numbering them as they come.
class AppGuardLog {
  AppGuardLog({
    this.capacity = 200,
    Iterable<AppGuardLogEntry> entries = const [],
  }) {
    for (final entry in entries) {
      _entries.add(entry);
      if (entry.seq > _last) _last = entry.seq;
    }
    _entries.sort((a, b) => a.seq.compareTo(b.seq));
    _trim();
  }

  final int capacity;
  final List<AppGuardLogEntry> _entries = [];
  int _last = 0;

  int get lastSeq => _last;

  /// Oldest first.
  List<AppGuardLogEntry> get entries => List.unmodifiable(_entries);

  AppGuardLogEntry add(AppGuardLogEntry entry) {
    final numbered = entry.withSeq(++_last);
    _entries.add(numbered);
    _trim();
    return numbered;
  }

  List<AppGuardLogEntry> after(int seq, {int? limit}) {
    final found = _entries.where((e) => e.seq > seq).toList();
    if (limit != null && found.length > limit) {
      return found.sublist(found.length - limit);
    }
    return found;
  }

  /// The newest [count], newest first, for the page and the phone.
  List<AppGuardLogEntry> recent(int count) =>
      _entries.reversed.take(count).toList();

  void _trim() {
    if (_entries.length > capacity) {
      _entries.removeRange(0, _entries.length - capacity);
    }
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'last': _last,
    'entries': [for (final entry in _entries) entry.toJson()],
  };

  factory AppGuardLog.fromJson(
    Map<String, Object?> json, {
    int capacity = 200,
  }) {
    final log = AppGuardLog(
      capacity: capacity,
      entries: [
        for (final raw in json['entries'] as List? ?? const [])
          ?AppGuardLogEntry.fromJson(raw),
      ],
    );
    final last = json['last'];
    if (last is num && last > log._last) log._last = last.toInt();
    return log;
  }
}

/// When the paired phones hear about the lock.
enum AppGuardAlertMode {
  off('off'),

  /// After [AppGuardConfig.alertAfter] wrong passwords in a row, and on every
  /// wrong one after that.
  failures('failures'),

  /// Every time a locked app asks for its password, and every wrong one.
  every('every');

  const AppGuardAlertMode(this.wire);
  final String wire;

  static AppGuardAlertMode fromWire(Object? value) {
    for (final mode in values) {
      if (mode.wire == value) return mode;
    }
    return AppGuardAlertMode.failures;
  }
}

const appGuardDefaultAlertAfter = 3;
const appGuardAlertAfterChoices = [1, 2, 3, 5, 10];

/// Whether [entry] should reach the paired phones.
///
/// A launch that asks for its password is what "every attempt" means — the
/// phone should hear while the app is still waiting, so it can be approved.
/// An app frozen again because the screen locked is the owner's own doing
/// and never alerts.
bool appGuardShouldAlert(
  AppGuardLogEntry entry, {
  required AppGuardAlertMode mode,
  required int alertAfter,
}) {
  switch (mode) {
    case AppGuardAlertMode.off:
      return false;
    case AppGuardAlertMode.failures:
      return entry.kind == AppGuardLogKind.wrong &&
          entry.failures >= (alertAfter < 1 ? 1 : alertAfter);
    case AppGuardAlertMode.every:
      return (entry.kind == AppGuardLogKind.held && !entry.relock) ||
          entry.kind == AppGuardLogKind.wrong;
  }
}

/// A phone the owner trusted on the App Guard page: its approvals open a
/// frozen app, and alerts are sealed to it.
class AppGuardPhone {
  const AppGuardPhone({
    required this.deviceId,
    required this.name,
    required this.signPublicKey,
    required this.boxPublicKey,
    required this.keyId,
    required this.addedAt,
  });

  /// The relay's id for the phone.
  final String deviceId;
  final String name;

  /// ECDSA P-256, uncompressed (65 bytes), base64url without padding.
  final String signPublicKey;

  /// X25519 (32 bytes), base64url without padding.
  final String boxPublicKey;

  /// Hex of the first 8 bytes of SHA-256 over the signing key.
  final String keyId;
  final DateTime addedAt;

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    'name': name,
    'signPublicKey': signPublicKey,
    'boxPublicKey': boxPublicKey,
    'keyId': keyId,
    'addedAt': addedAt.toUtc().toIso8601String(),
  };

  static AppGuardPhone? fromJson(Object? raw) {
    if (raw is! Map) return null;
    String text(String key) => raw[key] is String ? raw[key] as String : '';
    final phone = AppGuardPhone(
      deviceId: text('deviceId'),
      name: text('name'),
      signPublicKey: text('signPublicKey'),
      boxPublicKey: text('boxPublicKey'),
      keyId: text('keyId'),
      addedAt:
          DateTime.tryParse(text('addedAt')) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
    if (phone.deviceId.isEmpty ||
        phone.signPublicKey.isEmpty ||
        phone.keyId.isEmpty) {
      return null;
    }
    return phone;
  }
}

/// A frozen app as a phone sees it: enough to show it and answer it.
class AppGuardHoldOffer {
  const AppGuardHoldOffer({
    required this.holdId,
    required this.app,
    required this.ruleId,
    required this.challenge,
    required this.challengeExpiresIn,
    this.relock = false,
    this.waiting = Duration.zero,
  });

  final int holdId;
  final String app;
  final String ruleId;
  final bool relock;

  /// Issued by whoever holds the app (the service, or AMC); an approval has
  /// to sign it.
  final String challenge;
  final Duration challengeExpiresIn;

  /// How long the app has been frozen.
  final Duration waiting;

  Map<String, Object?> toJson() => {
    'holdId': holdId,
    'app': app,
    'ruleId': ruleId,
    if (relock) 'relock': true,
    'challenge': challenge,
    'challengeExpiresInMs': challengeExpiresIn.inMilliseconds,
    'waitingMs': waiting.inMilliseconds,
  };

  static AppGuardHoldOffer? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final holdId = raw['holdId'];
    final challenge = raw['challenge'];
    if (holdId is! num || challenge is! String || challenge.isEmpty) {
      return null;
    }
    int ms(String key) => (raw[key] as num?)?.toInt() ?? 0;
    return AppGuardHoldOffer(
      holdId: holdId.toInt(),
      app: raw['app'] is String ? raw['app'] as String : '',
      ruleId: raw['ruleId'] is String ? raw['ruleId'] as String : '',
      relock: raw['relock'] == true,
      challenge: challenge,
      challengeExpiresIn: Duration(milliseconds: ms('challengeExpiresInMs')),
      waiting: Duration(milliseconds: ms('waitingMs')),
    );
  }
}

enum AppGuardDecisionKind {
  approve('approve'),
  deny('deny');

  const AppGuardDecisionKind(this.wire);
  final String wire;

  static AppGuardDecisionKind? fromWire(Object? value) {
    for (final kind in values) {
      if (kind.wire == value) return kind;
    }
    return null;
  }
}

/// A phone's signed answer to one frozen app.
///
/// Single use and short lived: it signs the challenge the hold's owner
/// issued, which is gone once any answer is accepted, and carries its own
/// expiry no more than [maxLifetime] ahead.
class AppGuardPhoneDecision {
  const AppGuardPhoneDecision({
    required this.decision,
    required this.holdId,
    required this.challenge,
    required this.expiresAt,
    required this.keyId,
    required this.signature,
  });

  static const purpose = 'amc-app-guard-decision-v1';

  /// How far ahead a phone may date its answer.
  static const maxLifetime = Duration(minutes: 2);

  /// What the phone dates it to.
  static const lifetime = Duration(seconds: 60);

  final AppGuardDecisionKind decision;
  final int holdId;
  final String challenge;
  final DateTime expiresAt;
  final String keyId;

  /// ECDSA P-256 over [signedText], r‖s (64 bytes), base64url.
  final String signature;

  static String signedTextFor({
    required AppGuardDecisionKind decision,
    required int holdId,
    required String challenge,
    required DateTime expiresAt,
    required String keyId,
  }) => [
    purpose,
    decision.wire,
    '$holdId',
    challenge,
    '${expiresAt.toUtc().millisecondsSinceEpoch}',
    keyId,
  ].join('\n');

  String get signedText => signedTextFor(
    decision: decision,
    holdId: holdId,
    challenge: challenge,
    expiresAt: expiresAt,
    keyId: keyId,
  );

  List<int> get signedBytes => utf8.encode(signedText);

  Map<String, Object?> toJson() => {
    'action': decision.wire,
    'holdId': holdId,
    'challenge': challenge,
    'exp': expiresAt.toUtc().millisecondsSinceEpoch,
    'keyId': keyId,
    'signature': signature,
  };

  static AppGuardPhoneDecision? fromJson(Map<String, Object?> raw) {
    final decision = AppGuardDecisionKind.fromWire(
      raw['action'] ?? raw['decision'],
    );
    final holdId = raw['holdId'];
    final exp = raw['exp'];
    String text(String key) => raw[key] is String ? raw[key] as String : '';
    if (decision == null || holdId is! num || exp is! num) return null;
    if (text('challenge').isEmpty ||
        text('keyId').isEmpty ||
        text('signature').isEmpty) {
      return null;
    }
    return AppGuardPhoneDecision(
      decision: decision,
      holdId: holdId.toInt(),
      challenge: text('challenge'),
      expiresAt: DateTime.fromMillisecondsSinceEpoch(exp.toInt(), isUtc: true),
      keyId: text('keyId'),
      signature: text('signature'),
    );
  }
}

/// Why a phone's answer was refused. The codes are the service's.
enum AppGuardDecisionError {
  notFound('not_found', 'Ứng dụng này không còn chờ mở khoá.'),
  challenge(
    'challenge',
    'Yêu cầu đã cũ hoặc đã được trả lời. Làm mới rồi thử lại.',
  ),
  expired(
    'expired',
    'Lệnh từ điện thoại đã hết hạn. Kiểm tra giờ trên điện thoại rồi thử lại.',
  ),
  key('key', 'Điện thoại này chưa được tin cậy trên trang Khoá ứng dụng.'),
  signature('signature', 'Chữ ký của điện thoại không hợp lệ.'),
  badRequest('bad_request', 'Lệnh từ điện thoại sai định dạng.'),
  unavailable('unavailable', 'Máy tính chưa sẵn sàng nhận lệnh này.');

  const AppGuardDecisionError(this.code, this.message);
  final String code;
  final String message;

  static AppGuardDecisionError fromCode(Object? code) {
    for (final error in values) {
      if (error.code == code) return error;
    }
    return AppGuardDecisionError.unavailable;
  }
}

class AppGuardDecisionException implements Exception {
  const AppGuardDecisionException(this.error, [this.detail]);
  final AppGuardDecisionError error;
  final String? detail;
  @override
  String toString() => detail ?? error.message;
}

/// What a trusted phone reads out of the desktop's heartbeat, sealed for it.
class AppGuardRemoteSnapshot {
  const AppGuardRemoteSnapshot({
    required this.machine,
    required this.at,
    required this.enabled,
    required this.serviceMode,
    this.pending = const [],
    this.log = const [],
    this.failures = 0,
    this.lockedFor,
  });

  final String machine;
  final DateTime at;
  final bool enabled;
  final bool serviceMode;
  final List<AppGuardHoldOffer> pending;

  /// Newest first.
  final List<AppGuardLogEntry> log;
  final int failures;
  final Duration? lockedFor;

  Map<String, Object?> toJson() => {
    'v': 1,
    'machine': machine,
    'at': at.toUtc().millisecondsSinceEpoch,
    'enabled': enabled,
    'serviceMode': serviceMode,
    'pending': [for (final hold in pending) hold.toJson()],
    'log': [for (final entry in log) entry.toJson()],
    'failures': failures,
    if (lockedFor != null) 'lockedForMs': lockedFor!.inMilliseconds,
  };

  static AppGuardRemoteSnapshot? fromJson(Map<String, Object?> raw) {
    final at = raw['at'];
    if (at is! num) return null;
    final locked = (raw['lockedForMs'] as num?)?.toInt() ?? 0;
    return AppGuardRemoteSnapshot(
      machine: raw['machine'] is String ? raw['machine'] as String : '',
      at: DateTime.fromMillisecondsSinceEpoch(at.toInt(), isUtc: true),
      enabled: raw['enabled'] == true,
      serviceMode: raw['serviceMode'] == true,
      pending: [
        for (final hold in raw['pending'] as List? ?? const [])
          ?AppGuardHoldOffer.fromJson(hold),
      ],
      log: [
        for (final entry in raw['log'] as List? ?? const [])
          ?AppGuardLogEntry.fromJson(entry),
      ],
      failures: (raw['failures'] as num?)?.toInt() ?? 0,
      lockedFor: locked > 0 ? Duration(milliseconds: locked) : null,
    );
  }
}

/// One alert as the phone opens it.
class AppGuardAlert {
  const AppGuardAlert({required this.machine, required this.entry});

  final String machine;
  final AppGuardLogEntry entry;

  String get title => entry.kind == AppGuardLogKind.held
      ? '${entry.subject} đang chờ mật khẩu'
      : '${entry.subject}: ${entry.label.toLowerCase()}';

  Map<String, Object?> toJson() => {
    'v': 1,
    'machine': machine,
    'entry': entry.toJson(),
  };

  static AppGuardAlert? fromJson(Map<String, Object?> raw) {
    final entry = AppGuardLogEntry.fromJson(raw['entry']);
    if (entry == null) return null;
    return AppGuardAlert(
      machine: raw['machine'] is String ? raw['machine'] as String : '',
      entry: entry,
    );
  }
}
