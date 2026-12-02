import 'dart:async';
import 'dart:convert';

import 'package:amc_app_guard/amc_app_guard.dart';
import 'package:flutter/services.dart';

import '../models/app_guard_models.dart';
import '../models/app_guard_remote.dart';

/// What the native pipe call answered: [reply] is the service's JSON, or
/// [connected] is false and [error] says why (`not_running`,
/// `untrusted_server`, `timeout`...).
class AppGuardTransportReply {
  const AppGuardTransportReply({
    required this.connected,
    this.reply,
    this.error,
  });

  final bool connected;
  final String? reply;
  final String? error;
}

/// What the service control manager says about the AmcAppGuard service.
class AppGuardServiceState {
  const AppGuardServiceState({this.installed = false, this.running = false});

  final bool installed;
  final bool running;
}

abstract class AppGuardServiceTransport {
  Future<AppGuardTransportReply> send(String request, Duration timeout);
  Future<AppGuardServiceState> state();
}

/// The pipe, through the amc_app_guard plugin. The plugin checks that the
/// other end really is the AmcAppGuard service before anything is written.
class ChannelAppGuardServiceTransport implements AppGuardServiceTransport {
  ChannelAppGuardServiceTransport({
    required this.pipe,
    required this.strict,
    MethodChannel? channel,
  }) : _channel =
           channel ?? const MethodChannel(MethodChannelAppGuard.channelName);

  final String pipe;
  final bool strict;
  final MethodChannel _channel;

  @override
  Future<AppGuardTransportReply> send(String request, Duration timeout) async {
    try {
      final raw = await _channel
          .invokeMapMethod<Object?, Object?>('serviceRequest', {
            'pipe': pipe,
            'strict': strict,
            'request': request,
            'timeoutMs': timeout.inMilliseconds,
          });
      return AppGuardTransportReply(
        connected: raw?['connected'] == true,
        reply: raw?['reply'] as String?,
        error: raw?['error'] as String?,
      );
    } on MissingPluginException {
      return const AppGuardTransportReply(connected: false, error: 'missing');
    } on PlatformException catch (e) {
      return AppGuardTransportReply(connected: false, error: e.code);
    }
  }

  @override
  Future<AppGuardServiceState> state() async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'serviceState',
      );
      return AppGuardServiceState(
        installed: raw?['installed'] == true,
        running: raw?['running'] == true,
      );
    } on MissingPluginException {
      return const AppGuardServiceState();
    } on PlatformException {
      return const AppGuardServiceState();
    }
  }
}

String appGuardWaitText(Duration wait) {
  final seconds = wait.inSeconds.clamp(1, 24 * 3600);
  if (seconds < 60) return '$seconds giây';
  return '${(seconds / 60).ceil()} phút';
}

/// One answer from the service. [message] is what to show the person.
class AppGuardServiceAnswer {
  AppGuardServiceAnswer(this.raw, {this.connected = true, DateTime? now})
    : _now = now ?? DateTime.now();

  AppGuardServiceAnswer.unreachable([String? reason])
    : raw = {'ok': false, 'error': 'unreachable', 'reason': ?reason},
      connected = false,
      _now = DateTime.now();

  final Map<String, Object?> raw;
  final bool connected;
  final DateTime _now;

  bool get ok => raw['ok'] == true;
  String? get error => ok ? null : raw['error'] as String? ?? 'unknown';
  String? get token => raw['token'] as String?;
  int? get triesLeft => (raw['triesLeft'] as num?)?.toInt();

  Duration? get lockedFor {
    final ms = (raw['lockedForMs'] as num?)?.toInt();
    return ms == null || ms <= 0 ? null : Duration(milliseconds: ms);
  }

  DateTime? get lockedUntil {
    final wait = lockedFor;
    return wait == null ? null : _now.add(wait);
  }

  String? get message {
    if (ok) return null;
    final wait = lockedFor;
    switch (error) {
      case 'unreachable':
        return 'Không liên lạc được với dịch vụ bảo vệ.';
      case 'wrong':
        return wait != null
            ? 'Sai mật khẩu. Thử lại sau ${appGuardWaitText(wait)}.'
            : 'Sai mật khẩu. Còn ${triesLeft ?? 1} lần thử.';
      case 'locked':
        return 'Sai quá nhiều lần. Thử lại sau ${appGuardWaitText(wait ?? const Duration(seconds: 1))}.';
      case 'auth':
        return 'Phiên đã hết hạn. Nhập lại mật khẩu khoá ứng dụng.';
      case 'no_password':
        return 'Chưa đặt mật khẩu khoá ứng dụng.';
      case 'has_password':
        return 'Dịch vụ bảo vệ đã có mật khẩu.';
      case 'too_short':
        return 'Mật khẩu cần ít nhất 4 ký tự.';
      case 'not_found':
        return 'Yêu cầu mở khoá này đã hết hạn.';
      default:
        return 'Dịch vụ bảo vệ báo lỗi: ${raw['message'] ?? error}.';
    }
  }
}

class AppGuardServiceHello {
  const AppGuardServiceHello({
    required this.version,
    required this.mode,
    required this.hasPassword,
    required this.enabled,
  });

  final int version;

  /// `service` (LocalSystem) or `console` (the test mode).
  final String mode;
  final bool hasPassword;
  final bool enabled;
}

/// Everything the page shows, as the service sees it.
class AppGuardServiceStatus {
  const AppGuardServiceStatus({
    required this.mode,
    required this.enabled,
    required this.hasPassword,
    required this.relockOnScreenLock,
    required this.maxUnlockMinutes,
    required this.failures,
    required this.apps,
    required this.pending,
    required this.unlocked,
    required this.unprotected,
    required this.etw,
    required this.watching,
    this.lockedUntil,
    this.phones = const [],
    this.alertMode = AppGuardAlertMode.failures,
    this.alertAfter = appGuardDefaultAlertAfter,
    this.logLast = 0,
  });

  final String mode;
  final bool enabled;
  final bool hasPassword;
  final bool relockOnScreenLock;
  final int maxUnlockMinutes;
  final int failures;
  final List<GuardedApp> apps;
  final List<PendingHold> pending;
  final Set<String> unlocked;
  final List<UnprotectedLaunch> unprotected;

  /// Process starts arrive as ETW events (only as SYSTEM or administrator);
  /// otherwise the 150 ms scan alone finds them.
  final bool etw;
  final bool watching;
  final DateTime? lockedUntil;

  /// Phase 2C: the phones the service accepts answers from, the alert
  /// settings it keeps for AMC, and the newest log entry's number.
  final List<AppGuardPhone> phones;
  final AppGuardAlertMode alertMode;
  final int alertAfter;
  final int logLast;

  static AppGuardServiceStatus? fromJson(
    Map<String, Object?> json, {
    DateTime? now,
  }) {
    if (json['ok'] != true) return null;
    final at = now ?? DateTime.now();
    int number(Object? value) => (value as num?)?.toInt() ?? 0;
    final limit = number(json['maxUnlockMinutes']);
    final lockedMs = number(json['lockedForMs']);
    return AppGuardServiceStatus(
      mode: json['mode'] as String? ?? 'service',
      enabled: json['enabled'] == true,
      hasPassword: json['hasPassword'] == true,
      relockOnScreenLock: json['relockOnScreenLock'] == true,
      maxUnlockMinutes: AppGuardConfig.unlockLimits.contains(limit) ? limit : 0,
      failures: number(json['failures']),
      apps: [
        for (final raw in json['apps'] as List? ?? const [])
          ?GuardedApp.fromJson(raw),
      ],
      pending: [
        for (final raw in json['pending'] as List? ?? const [])
          if (raw is Map)
            PendingHold(
              holdId: number(raw['holdId']),
              ruleId: raw['ruleId'] as String? ?? '',
              pid: number(raw['pid']),
              name: raw['name'] as String? ?? '',
              path: raw['path'] as String? ?? '',
              relock: raw['relock'] == true,
              challenge: raw['challenge'] as String? ?? '',
              challengeExpiresIn: Duration(
                milliseconds: number(raw['challengeExpiresInMs']),
              ),
              waiting: Duration(milliseconds: number(raw['heldForMs'])),
            ),
      ],
      unlocked: {
        for (final id in json['unlocked'] as List? ?? const [])
          if (id is String) id,
      },
      unprotected: [
        for (final raw in json['unprotected'] as List? ?? const [])
          if (raw is Map)
            UnprotectedLaunch(
              ruleId: raw['ruleId'] as String? ?? '',
              path: raw['path'] as String? ?? '',
              reason: raw['reason'] as String? ?? '',
              at: at.subtract(Duration(milliseconds: number(raw['ageMs']))),
            ),
      ],
      etw: json['etw'] == true,
      watching: json['watching'] == true,
      lockedUntil: lockedMs > 0
          ? at.add(Duration(milliseconds: lockedMs))
          : null,
      phones: [
        for (final raw in json['phones'] as List? ?? const [])
          ?AppGuardPhone.fromJson(raw),
      ],
      alertMode: AppGuardAlertMode.fromWire(json['alertMode']),
      alertAfter: number(json['alertAfter']) > 0
          ? number(json['alertAfter'])
          : appGuardDefaultAlertAfter,
      logLast: number(json['logLast']),
    );
  }
}

/// A page of the service's access log.
class AppGuardServiceLog {
  const AppGuardServiceLog({required this.entries, required this.last});

  /// Oldest first.
  final List<AppGuardLogEntry> entries;

  /// The newest entry's number, whether or not it was in this page.
  final int last;
}

/// Talks to the App Guard service (Phase 2A) over its named pipe.
///
/// The service owns the password hash and checks every password itself;
/// AMC only ever sends what the person typed. Changes carry a token the
/// service hands out for a right password, bound to this AMC process.
class AppGuardServiceClient {
  AppGuardServiceClient({AppGuardServiceTransport? transport, this.now})
    : _transport =
          transport ??
          ChannelAppGuardServiceTransport(pipe: pipeName, strict: strict);

  /// The installed service's pipe. `--app-guard-service-pipe=<name>` points
  /// AMC at a console service instead (and relaxes the server check to
  /// "this session or a service", since a console service is no service).
  static String pipeName = 'AmcAppGuard';
  static bool strict = true;

  static void configureFromArgs(List<String> args) {
    const flag = '--app-guard-service-pipe=';
    for (final arg in args) {
      if (arg.startsWith(flag) && arg.length > flag.length) {
        pipeName = arg.substring(flag.length);
        strict = false;
      }
    }
  }

  /// The protocol this AMC speaks.
  static const version = 1;

  static const _quick = Duration(seconds: 5);
  // A password check costs the service about a third of a second; a busy
  // machine gets more room.
  static const _slow = Duration(seconds: 20);

  final AppGuardServiceTransport _transport;
  final DateTime Function()? now;

  DateTime _now() => now?.call() ?? DateTime.now();

  Future<Map<String, Object?>?> _call(
    Map<String, Object?> request, {
    Duration timeout = _quick,
  }) async {
    final reply = await _transport.send(jsonEncode(request), timeout);
    final text = reply.reply;
    if (!reply.connected || text == null) return null;
    try {
      final decoded = jsonDecode(text);
      return decoded is Map ? Map<String, Object?>.from(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  Future<AppGuardServiceAnswer> _answer(
    Map<String, Object?> request, {
    Duration timeout = _quick,
  }) async {
    final raw = await _call(request, timeout: timeout);
    return raw == null
        ? AppGuardServiceAnswer.unreachable()
        : AppGuardServiceAnswer(raw, now: _now());
  }

  Future<AppGuardServiceState> state() => _transport.state();

  /// Null when no service answers. Saying hello also tells the service that
  /// this AMC's own children (git, PowerShell, Flutter) are not to be frozen.
  Future<AppGuardServiceHello?> hello() async {
    final raw = await _call({'op': 'hello'});
    if (raw == null || raw['ok'] != true) return null;
    return AppGuardServiceHello(
      version: (raw['version'] as num?)?.toInt() ?? 0,
      mode: raw['mode'] as String? ?? 'service',
      hasPassword: raw['hasPassword'] == true,
      enabled: raw['enabled'] == true,
    );
  }

  Future<AppGuardServiceStatus?> status({bool icons = false}) async {
    final raw = await _call({'op': 'status', 'icons': icons});
    return raw == null
        ? null
        : AppGuardServiceStatus.fromJson(raw, now: _now());
  }

  Future<AppGuardServiceAnswer> login(String password) =>
      _answer({'op': 'login', 'password': password}, timeout: _slow);

  Future<AppGuardServiceAnswer> verify(String password) =>
      _answer({'op': 'verify', 'password': password}, timeout: _slow);

  static Map<String, Object?> _settings({
    bool? enabled,
    List<GuardedApp>? apps,
    bool? relockOnScreenLock,
    int? maxUnlockMinutes,
    Set<String> trustRules = const {},
    List<AppGuardProcess> trustProcesses = const [],
    List<AppGuardPhone>? phones,
    AppGuardAlertMode? alertMode,
    int? alertAfter,
  }) => {
    'enabled': ?enabled,
    if (apps != null) 'apps': [for (final app in apps) app.toJson()],
    'relockOnScreenLock': ?relockOnScreenLock,
    'maxUnlockMinutes': ?maxUnlockMinutes,
    if (phones != null) 'phones': [for (final phone in phones) phone.toJson()],
    'alertMode': ?alertMode?.wire,
    'alertAfter': ?alertAfter,
    if (trustRules.isNotEmpty) 'trustRules': trustRules.toList(),
    if (trustProcesses.isNotEmpty)
      'trustProcesses': [for (final p in trustProcesses) p.toWire()],
  };

  /// First password on a service that has none, with the settings to start
  /// from. Answers with a token.
  Future<AppGuardServiceAnswer> setup({
    required String password,
    bool? enabled,
    List<GuardedApp>? apps,
    bool? relockOnScreenLock,
    int? maxUnlockMinutes,
    Set<String> trustRules = const {},
    List<AppGuardProcess> trustProcesses = const [],
  }) => _answer({
    'op': 'setup',
    'password': password,
    ..._settings(
      enabled: enabled,
      apps: apps,
      relockOnScreenLock: relockOnScreenLock,
      maxUnlockMinutes: maxUnlockMinutes,
      trustRules: trustRules,
      trustProcesses: trustProcesses,
    ),
  }, timeout: _slow);

  /// Replaces the settings named. [trustRules] and [trustProcesses] are the
  /// apps to treat as unlocked right now (an unlocked moment).
  Future<AppGuardServiceAnswer> configure({
    required String token,
    bool? enabled,
    List<GuardedApp>? apps,
    bool? relockOnScreenLock,
    int? maxUnlockMinutes,
    Set<String> trustRules = const {},
    List<AppGuardProcess> trustProcesses = const [],
    List<AppGuardPhone>? phones,
    AppGuardAlertMode? alertMode,
    int? alertAfter,
  }) => _answer({
    'op': 'configure',
    'token': token,
    ..._settings(
      enabled: enabled,
      apps: apps,
      relockOnScreenLock: relockOnScreenLock,
      maxUnlockMinutes: maxUnlockMinutes,
      trustRules: trustRules,
      trustProcesses: trustProcesses,
      phones: phones,
      alertMode: alertMode,
      alertAfter: alertAfter,
    ),
  });

  /// The access log after entry [after], at most [limit] of the newest.
  /// Needs no token: it holds no secret, and AMC reads it to alert phones
  /// while nobody has typed the password.
  Future<AppGuardServiceLog?> log({int after = 0, int limit = 100}) async {
    final raw = await _call({'op': 'log', 'after': after, 'limit': limit});
    if (raw == null || raw['ok'] != true) return null;
    return AppGuardServiceLog(
      entries: [
        for (final entry in raw['entries'] as List? ?? const [])
          ?AppGuardLogEntry.fromJson(entry),
      ],
      last: (raw['last'] as num?)?.toInt() ?? 0,
    );
  }

  /// Hands the service a phone's signed answer to one frozen app. The
  /// service checks the signature against the phones it was given with the
  /// password, the challenge it issued and the expiry, so AMC passing a
  /// forged answer along gets nowhere.
  Future<AppGuardServiceAnswer> phoneDecision(AppGuardPhoneDecision decision) =>
      _answer({
        'op': 'phoneDecision',
        'decision': decision.decision.wire,
        'holdId': decision.holdId,
        'challenge': decision.challenge,
        'exp': decision.expiresAt.toUtc().millisecondsSinceEpoch,
        'keyId': decision.keyId,
        'signature': decision.signature,
      });

  Future<AppGuardServiceAnswer> setPassword({
    required String token,
    required String newPassword,
  }) => _answer({
    'op': 'setPassword',
    'token': token,
    'newPassword': newPassword,
  }, timeout: _slow);

  Future<AppGuardServiceAnswer> unlock(int holdId, String password) => _answer({
    'op': 'unlock',
    'holdId': holdId,
    'password': password,
  }, timeout: _slow);

  Future<AppGuardServiceAnswer> cancel(int holdId) =>
      _answer({'op': 'cancel', 'holdId': holdId});

  Future<AppGuardServiceAnswer> relock(String token, Set<String> ruleIds) =>
      _answer({'op': 'relock', 'token': token, 'ruleIds': ruleIds.toList()});

  /// What the prompt shows for [holdId]; null when nothing answers.
  Future<AppGuardServiceAnswer> prompt(int holdId) =>
      _answer({'op': 'prompt', 'holdId': holdId});

  /// Lets uninstall_app_guard.ps1 remove the service in the next three
  /// minutes without asking for the password again.
  Future<AppGuardServiceAnswer> authorizeUninstall(String token) =>
      _answer({'op': 'authorizeUninstall', 'token': token});
}

class AppGuardServiceException implements Exception {
  const AppGuardServiceException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Runs the service's install, uninstall and password reset scripts through
/// UAC (the runner's `amc/windows` channel), waiting for them to finish.
class AppGuardServiceInstaller {
  AppGuardServiceInstaller({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('amc/windows');

  final MethodChannel _channel;

  Future<void> install() =>
      _run('installAppGuard', 'Chưa cài được dịch vụ bảo vệ');

  Future<void> uninstall() => _run(
    'uninstallAppGuard',
    'Chưa gỡ được dịch vụ bảo vệ',
    refused: 'Dịch vụ bảo vệ không nhận mật khẩu, nên chưa gỡ.',
  );

  Future<void> resetPassword() => _run(
    'resetAppGuardPassword',
    'Chưa đặt lại được mật khẩu trong dịch vụ bảo vệ',
  );

  Future<void> _run(String method, String failure, {String? refused}) async {
    final int? code;
    try {
      code = await _channel.invokeMethod<int>(method);
    } on MissingPluginException {
      throw const AppGuardServiceException(
        'Bản AMC này chưa có trình cài dịch vụ bảo vệ.',
      );
    } on PlatformException catch (e) {
      throw AppGuardServiceException(
        e.code == 'uac_cancelled'
            ? 'Bạn đã huỷ yêu cầu quyền quản trị.'
            : '$failure: ${e.message ?? e.code}',
      );
    }
    if (code == null || code == 0) return;
    if (code == 2 && refused != null) throw AppGuardServiceException(refused);
    throw AppGuardServiceException('$failure (mã lỗi $code).');
  }
}
