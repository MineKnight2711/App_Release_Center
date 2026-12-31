import 'dart:async';
import 'dart:io';

import 'package:amc_app_guard/amc_app_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:local_auth/local_auth.dart';
import 'package:uuid/uuid.dart';

import '../../../services/app_background_service.dart';
import '../../../services/mac_store_repository_access.dart';
import '../models/app_guard_models.dart';
import '../models/app_guard_remote.dart';
import 'app_guard_mac_watchdog.dart';
import 'app_guard_password.dart';
import 'app_guard_prompt_host.dart';
import 'app_guard_remote_crypto.dart';
import 'app_guard_service_client.dart';
import 'app_guard_store.dart';
import 'app_guard_uac.dart';

class AppGuardException implements Exception {
  const AppGuardException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Proves the person at the keyboard owns the computer: Windows Hello (PIN,
/// face, fingerprint or the account password) or Touch ID / the Mac login
/// password. The only way back in when the App Guard password is forgotten.
abstract class AppGuardSystemAuth {
  Future<bool> available();
  Future<bool> authenticate(String reason);
}

class LocalAuthAppGuardSystemAuth implements AppGuardSystemAuth {
  LocalAuthAppGuardSystemAuth({LocalAuthentication? auth})
    : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  Future<bool> available() async {
    try {
      return await _auth.isDeviceSupported();
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> authenticate(String reason) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: false,
      );
    } on PlatformException {
      return false;
    } on LocalAuthException {
      return false;
    }
  }
}

/// What App Guard asks of the rest of AMC while it is switched on.
abstract class AppGuardDesktopHooks {
  /// Keeps AMC alive in the tray when its window is closed; a guard that
  /// stops when the window closes guards nothing.
  Future<void> setBackground(bool enabled);

  /// Starts AMC at sign-in. Returns why it could not, or null.
  Future<String?> ensureAutoStart();

  /// Runs [save] before AMC quits.
  void onShutdown(Future<void> Function() save);
}

class DefaultAppGuardDesktopHooks implements AppGuardDesktopHooks {
  @override
  Future<void> setBackground(bool enabled) async {
    await AppBackgroundService.shared.reason('appGuard', enabled);
    // Turning the guard off hands start-at-login back to the login item.
    if (!enabled && Platform.isMacOS && !isMacStoreBuild) {
      await AppGuardMacWatchdog().remove();
    }
  }

  @override
  Future<String?> ensureAutoStart() async {
    if (isMacStoreBuild) return null;
    if (Platform.isMacOS) {
      // The watchdog both starts AMC at login and restarts it when killed;
      // the login item would only race it.
      try {
        final service = DesktopAutoStartService();
        if (await service.isEnabled()) await service.setEnabled(false);
      } catch (_) {}
      return AppGuardMacWatchdog().install();
    }
    final service = DesktopAutoStartService();
    if (!service.supported) return null;
    try {
      if (!await service.isEnabled()) await service.setEnabled(true);
      return null;
    } on PlatformException catch (e) {
      return e.message ?? e.code;
    } catch (e) {
      return '$e';
    }
  }

  @override
  void onShutdown(Future<void> Function() save) =>
      AppBackgroundService.shared.register('appGuard', shutdown: save);
}

/// App Guard: which apps are locked, the password, and the frozen apps
/// waiting for it.
///
/// The native watcher freezes a locked app as it starts and reports it here.
/// Holds are answered one at a time, oldest first: a right password lets the
/// app run, Cancel — or no answer within [promptTimeout] — ends it.
///
/// On Windows, when the App Guard service (Phase 2A) is installed and
/// answers, it does all of that itself as SYSTEM: AMC only changes settings
/// over its pipe, each change carrying a token the service gave for the
/// right password, and the in-process watcher stays off. Without the
/// service AMC falls back to guarding in-process, as before.
class AppGuardService extends ChangeNotifier {
  AppGuardService({
    required AppGuardPlatform platform,
    AppGuardStore? store,
    AppGuardPasswordHasher? hasher,
    AppGuardPromptHost? prompt,
    AppGuardSystemAuth? systemAuth,
    AppGuardDesktopHooks? hooks,
    AppGuardUac? uac,
    AppGuardServiceClient? serviceClient,
    AppGuardServiceInstaller? serviceInstaller,
    AppGuardChallenges? challenges,
    DateTime Function()? now,
    String Function()? newId,
    this.promptTimeout = const Duration(minutes: 2),
    this.serviceWaitStep = const Duration(milliseconds: 250),
  }) : _platform = platform,
       _challenges = challenges ?? AppGuardChallenges(),
       _store = store ?? AppGuardStore(),
       _hasher = hasher ?? AppGuardPasswordHasher(),
       _prompt = prompt ?? ChannelAppGuardPromptHost(),
       _systemAuth = systemAuth ?? LocalAuthAppGuardSystemAuth(),
       _hooks = hooks ?? DefaultAppGuardDesktopHooks(),
       _uac = uac ?? AppGuardUac(),
       _remote = serviceClient,
       _installer = serviceInstaller ?? AppGuardServiceInstaller(),
       _now = now ?? DateTime.now,
       _newId = newId ?? (() => const Uuid().v4());

  static AppGuardService? get current =>
      Get.isRegistered<AppGuardService>() ? Get.find<AppGuardService>() : null;

  final AppGuardPlatform _platform;
  final AppGuardStore _store;
  final AppGuardPasswordHasher _hasher;
  final AppGuardPromptHost _prompt;
  final AppGuardSystemAuth _systemAuth;
  final AppGuardDesktopHooks _hooks;
  final AppGuardUac _uac;
  final AppGuardServiceClient? _remote;
  final AppGuardServiceInstaller _installer;

  /// What a phone has to sign to answer an app AMC itself holds.
  final AppGuardChallenges _challenges;
  final DateTime Function() _now;
  final String Function() _newId;
  final Duration promptTimeout;

  /// How often install and uninstall look for the service coming or going.
  final Duration serviceWaitStep;

  AppGuardConfig _config = const AppGuardConfig();
  final List<PendingHold> _pending = [];
  final Set<String> _unlocked = {};
  final List<UnprotectedLaunch> _unprotected = [];
  StreamSubscription<AppGuardEvent>? _events;
  Timer? _timeout;
  final Map<String, Timer> _unlockTimers = {};
  bool _sessionLocked = false;
  // A lockout set in this run is also timed on a monotonic clock, so moving
  // the wall clock forward does not end it early either.
  final Stopwatch _clock = Stopwatch()..start();
  Duration? _lockEndsAt;
  int? _presented;
  bool _ready = false;
  String? _lastError;
  String? _autoStartWarning;
  Future<void> _tail = Future.value();

  // Service mode (Windows, Phase 2A).
  bool _serviceMode = false;
  AppGuardServiceStatus? _remoteStatus;
  DateTime? _remoteLockedUntil;
  String? _token;
  AppGuardServiceState _serviceState = const AppGuardServiceState();
  String? _serviceWarning;

  // Phase 2C: the in-process log, and the service's as last read.
  AppGuardLog _log = AppGuardLog();
  AppGuardLog _remoteLog = AppGuardLog();
  bool _takingAlerts = false;

  bool get supported => _platform.supported;
  bool get ready => _ready;
  AppGuardConfig get config => _config;
  bool get enabled => _config.enabled;
  bool get hasPassword => _serviceMode
      ? _remoteStatus?.hasPassword ?? false
      : _config.credential != null;
  bool get active => _config.enabled && hasPassword;
  List<GuardedApp> get apps => List.unmodifiable(_config.apps);
  List<PendingHold> get pending => List.unmodifiable(
    _serviceMode ? _remoteStatus?.pending ?? const [] : _pending,
  );
  Set<String> get unlockedRules => Set.unmodifiable(
    _serviceMode ? _remoteStatus?.unlocked ?? const {} : _unlocked,
  );
  List<UnprotectedLaunch> get unprotected => List.unmodifiable(
    _serviceMode ? _remoteStatus?.unprotected ?? const [] : _unprotected,
  );
  String? get lastError => _lastError;
  String? get autoStartWarning => _autoStartWarning;

  /// The lock runs in the App Guard service, not in AMC.
  bool get serviceMode => _serviceMode;

  /// This AMC can install and use the service (Windows).
  bool get serviceSupported => _remote != null && Platform.isWindows;
  AppGuardServiceState get serviceState => _serviceState;
  AppGuardServiceStatus? get serviceStatus => _remoteStatus;

  /// Why AMC is guarding in-process although the service is installed, or
  /// why the service did not answer the last check.
  String? get serviceWarning => _serviceWarning;

  /// The newest access-log entries, newest first: the service's when it
  /// guards, AMC's own otherwise.
  List<AppGuardLogEntry> recentLog([int count = 50]) =>
      (_serviceMode ? _remoteLog : _log).recent(count);

  /// Wrong passwords in a row right now.
  int get failures =>
      _serviceMode ? _remoteStatus?.failures ?? 0 : _config.failures;

  AppGuardAlertMode get alertMode => _config.alertMode;
  int get alertAfter => _config.alertAfter;
  List<AppGuardPhone> get phones => List.unmodifiable(_config.phones);

  /// The later of now and the latest time a check has seen: turning the
  /// clock back does not shorten a lockout.
  DateTime get _wallNow {
    final now = _now();
    final seen = _config.lastSeen;
    return seen != null && seen.isAfter(now) ? seen : now;
  }

  DateTime? get lockedUntil {
    if (_serviceMode) {
      final until = _remoteLockedUntil;
      return until != null && until.isAfter(_now()) ? until : null;
    }
    final until = _config.lockedUntil;
    if (until == null) return null;
    final ends = _lockEndsAt;
    if (ends != null && _clock.elapsed < ends) {
      final byClock = _now().add(ends - _clock.elapsed);
      return byClock.isAfter(until) ? byClock : until;
    }
    return until.isAfter(_wallNow) ? until : null;
  }

  bool get sessionLocked => _sessionLocked;
  bool get uacSupported => _uac.supported;

  Future<T> _serial<T>(Future<T> Function() action) {
    final done = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        done.complete(await action());
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }

  Future<void> start() async {
    if (_ready) return;
    _config = await _store.load();
    _log = await _store.loadLog();
    _events = _platform.events.listen(_onEvent);
    _prompt.attach(onSubmit: _submit, onCancel: _cancel);
    _hooks.onShutdown(handOff);
    final handoff = _config.handoff;
    if (handoff.isNotEmpty) {
      _config = _config.copyWith(handoff: const []);
      await _store.save(_config);
    }
    if (await _connectService()) {
      // The service guards; the in-process watcher is never started.
      _serviceMode = true;
      _ready = true;
      await _refreshRemoteLog();
      notifyListeners();
      return;
    }
    _ready = true;
    await _apply(trustProcesses: handoff);
    if (active) await _guardDesktop(true);
    notifyListeners();
  }

  // ---- App Guard service (Windows, Phase 2A) ----------------------------

  Future<bool> _connectService() async {
    final remote = _remote;
    if (remote == null || !Platform.isWindows) return false;
    _serviceState = await remote.state();
    final hello = await remote.hello();
    if (hello == null) {
      _serviceWarning = _serviceState.installed
          ? 'Dịch vụ bảo vệ đã cài nhưng không phản hồi, nên AMC tự khoá trong '
                'lúc này (tắt AMC sẽ ngừng khoá).'
          : null;
      return false;
    }
    final status = await remote.status(icons: true);
    if (status == null) return false;
    _applyStatus(status, icons: true);
    _serviceWarning = null;
    return true;
  }

  /// Mirrors the service's settings here, so the page and a later fallback
  /// to in-process guarding see the same apps. Status without icons keeps
  /// the icons already known.
  void _applyStatus(AppGuardServiceStatus status, {bool icons = false}) {
    _remoteStatus = status;
    _remoteLockedUntil = status.lockedUntil;
    final known = {for (final app in _config.apps) app.id: app};
    final apps = [
      for (final app in status.apps)
        icons || app.iconBase64 != null || known[app.id]?.iconBase64 == null
            ? app
            : GuardedApp.fromJson({
                ...app.toJson(),
                'icon': known[app.id]!.iconBase64,
              })!,
    ];
    _config = _config.copyWith(
      enabled: status.enabled,
      apps: apps,
      relockOnScreenLock: status.relockOnScreenLock,
      maxUnlockMinutes: status.maxUnlockMinutes,
      phones: status.phones,
      alertMode: status.alertMode,
      alertAfter: status.alertAfter,
    );
  }

  /// Reads what the service logged since the last read.
  Future<AppGuardServiceLog?> _refreshRemoteLog() async {
    final remote = _remote;
    if (!_serviceMode || remote == null) return null;
    final page = await remote.log(after: _remoteLog.lastSeq);
    if (page == null) return null;
    if (page.last < _remoteLog.lastSeq) {
      // A reinstalled service numbers from the start again.
      _remoteLog = AppGuardLog();
      return _refreshRemoteLog();
    }
    _remoteLog = AppGuardLog(entries: [..._remoteLog.entries, ...page.entries]);
    return page;
  }

  /// Fetches the service's state again. The page calls this while it is
  /// open; nothing polls otherwise.
  Future<void> refresh() async {
    final remote = _remote;
    if (!_serviceMode || remote == null) return;
    final status = await remote.status();
    if (status == null) {
      _serviceWarning = 'Dịch vụ bảo vệ không phản hồi.';
    } else {
      _serviceWarning = null;
      _applyStatus(status);
      if (status.logLast != _remoteLog.lastSeq) await _refreshRemoteLog();
    }
    notifyListeners();
  }

  String _requireToken() {
    final token = _token;
    if (token == null) {
      throw const AppGuardException(
        'Nhập lại mật khẩu khoá ứng dụng để đổi cài đặt.',
      );
    }
    return token;
  }

  Future<void> _pushService({
    Set<String> trustRules = const {},
    List<AppGuardProcess> trustProcesses = const [],
  }) async {
    final answer = await _remote!.configure(
      token: _requireToken(),
      enabled: _config.enabled,
      apps: _config.apps,
      relockOnScreenLock: _config.relockOnScreenLock,
      maxUnlockMinutes: _config.maxUnlockMinutes,
      trustRules: trustRules,
      trustProcesses: trustProcesses,
      phones: _config.phones,
      alertMode: _config.alertMode,
      alertAfter: _config.alertAfter,
    );
    if (!answer.ok) {
      if (answer.error == 'auth') _token = null;
      // Show what the service actually has, not the change it refused.
      await refresh();
      await _store.save(_config);
      throw AppGuardException(answer.message ?? 'Dịch vụ bảo vệ từ chối.');
    }
    await refresh();
  }

  /// Installs the service through UAC and moves the lock into it. [password]
  /// is the App Guard password, checked here first and handed to the service,
  /// which keeps its own hash of it.
  Future<void> installService(String password) async {
    final remote = _remote;
    if (_serviceMode) return;
    if (remote == null || !Platform.isWindows) {
      throw const AppGuardException('Dịch vụ bảo vệ chỉ có trên Windows.');
    }
    final check = await checkPassword(password);
    if (!check.ok) throw AppGuardException(check.error ?? 'Sai mật khẩu.');
    try {
      await _installer.install();
    } on AppGuardServiceException catch (e) {
      throw AppGuardException(e.message);
    }
    final hello = await _waitForService(remote, present: true)
        ? await remote.hello()
        : null;
    if (hello == null) {
      throw const AppGuardException(
        'Đã chạy trình cài nhưng dịch vụ bảo vệ chưa phản hồi. Mở lại trang '
        'này sau ít phút.',
      );
    }
    // Apps already unlocked here stay unlocked in the service; apps AMC is
    // holding are frozen by the service too before AMC lets them go.
    var trust = const <AppGuardProcess>[];
    try {
      trust = (await _platform.status()).allowed;
    } catch (_) {}
    AppGuardServiceAnswer answer;
    if (!hello.hasPassword) {
      answer = await remote.setup(
        password: password,
        enabled: _config.enabled,
        apps: _config.apps,
        relockOnScreenLock: _config.relockOnScreenLock,
        maxUnlockMinutes: _config.maxUnlockMinutes,
        trustProcesses: trust,
      );
      final token = answer.token;
      if (answer.ok && token != null) {
        // setup takes the settings it was made for; the phones and alerts
        // follow with the token it just gave.
        await remote.configure(
          token: token,
          phones: _config.phones,
          alertMode: _config.alertMode,
          alertAfter: _config.alertAfter,
        );
      }
    } else {
      // A service that kept its settings (a reinstall): same password,
      // and this AMC's apps win.
      answer = await remote.login(password);
      final token = answer.token;
      if (answer.ok && token != null) {
        final configured = await remote.configure(
          token: token,
          enabled: _config.enabled,
          apps: _config.apps,
          relockOnScreenLock: _config.relockOnScreenLock,
          maxUnlockMinutes: _config.maxUnlockMinutes,
          trustProcesses: trust,
          phones: _config.phones,
          alertMode: _config.alertMode,
          alertAfter: _config.alertAfter,
        );
        if (!configured.ok) answer = configured;
      }
    }
    if (!answer.ok) {
      throw AppGuardException(
        answer.error == 'wrong'
            ? 'Dịch vụ bảo vệ đã có mật khẩu khác. Dùng mật khẩu đó, hoặc '
                  'đặt lại mật khẩu.'
            : answer.message ?? 'Dịch vụ bảo vệ từ chối.',
      );
    }
    _token = answer.token;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await _leaveInProcess();
    _serviceMode = true;
    _serviceState = await remote.state();
    final status = await remote.status(icons: true);
    if (status != null) _applyStatus(status, icons: true);
    notifyListeners();
  }

  /// Stops the in-process watcher once the service guards instead.
  Future<void> _leaveInProcess() async {
    try {
      await _platform.configure(enabled: false, rules: const []);
    } on PlatformException catch (e) {
      debugPrint('App Guard could not stop the in-process watcher: $e');
    } on MissingPluginException {
      // Nothing was running.
    }
    for (final hold in _pending) {
      _challenges.close(hold.holdId);
    }
    _pending.clear();
    _presented = null;
    _timeout?.cancel();
    for (final timer in _unlockTimers.values) {
      timer.cancel();
    }
    _unlockTimers.clear();
    _unlocked.clear();
    await _safely(_prompt.hide);
    await _guardDesktop(false);
  }

  /// Waits up to ten seconds for the service to answer ([present]) or to
  /// be gone.
  Future<bool> _waitForService(
    AppGuardServiceClient remote, {
    required bool present,
  }) async {
    for (var attempt = 0; attempt < 40; attempt++) {
      if ((await remote.hello() != null) == present) return true;
      await Future<void>.delayed(serviceWaitStep);
    }
    return false;
  }

  /// Removes the service through UAC (after the password was typed on the
  /// page) and goes back to guarding in-process.
  Future<void> uninstallService() async {
    final remote = _remote;
    if (!_serviceMode || remote == null) return;
    final answer = await remote.authorizeUninstall(_requireToken());
    if (!answer.ok) {
      if (answer.error == 'auth') _token = null;
      throw AppGuardException(answer.message ?? 'Dịch vụ bảo vệ từ chối.');
    }
    try {
      await _installer.uninstall();
    } on AppGuardServiceException catch (e) {
      throw AppGuardException(e.message);
    }
    if (!await _waitForService(remote, present: false)) {
      throw const AppGuardException('Dịch vụ bảo vệ vẫn đang chạy.');
    }
    _serviceMode = false;
    _token = null;
    _remoteStatus = null;
    _remoteLockedUntil = null;
    _serviceState = await remote.state();
    await _store.save(_config);
    // The person just typed the password: apps open now stay open.
    await _apply(trustRules: {for (final app in _config.apps) app.id});
    if (active) await _guardDesktop(true);
    notifyListeners();
  }

  /// Forgotten password with the service installed: an administrator (UAC)
  /// clears it in the service, which also switches the guard off.
  Future<void> resetServicePassword() async {
    try {
      await _installer.resetPassword();
    } on AppGuardServiceException catch (e) {
      throw AppGuardException(e.message);
    }
    final remote = _remote;
    if (remote != null) await _waitForService(remote, present: true);
    _token = null;
    await refresh();
  }

  @override
  void dispose() {
    _timeout?.cancel();
    unawaited(_events?.cancel());
    super.dispose();
  }

  // ---- Native watcher -------------------------------------------------

  Future<void> _apply({
    Set<String> trustRules = const {},
    List<AppGuardProcess> trustProcesses = const [],
  }) async {
    if (_serviceMode) {
      await _pushService(
        trustRules: trustRules,
        trustProcesses: trustProcesses,
      );
      return;
    }
    final rules = [
      for (final app in _config.apps)
        if (app.enabled) app.toRule(),
    ];
    try {
      await _platform.configure(
        enabled: active,
        rules: rules,
        trustRules: trustRules,
        trustProcesses: trustProcesses,
      );
      _lastError = null;
    } on PlatformException catch (e) {
      _lastError = 'Không khởi động được bộ theo dõi: ${e.message ?? e.code}';
    } on MissingPluginException {
      _lastError = 'Bản AMC này chưa có phần native của Khoá ứng dụng.';
    }
    // Native resumes every hold whose rule went away, so those prompts are
    // moot.
    final live = {for (final rule in rules) rule.id};
    final dropped = !active
        ? _pending.toList()
        : _pending.where((h) => !live.contains(h.ruleId)).toList();
    if (dropped.isNotEmpty) {
      for (final hold in dropped) {
        _challenges.close(hold.holdId);
      }
      _pending.removeWhere(dropped.contains);
      if (dropped.any((h) => h.holdId == _presented)) {
        _presented = null;
        await _presentNext();
      }
    }
    if (!active) {
      _unlocked.clear();
      for (final timer in _unlockTimers.values) {
        timer.cancel();
      }
      _unlockTimers.clear();
    }
    _unlocked.removeWhere((id) => !live.contains(id));
  }

  Future<void> _guardDesktop(bool on) async {
    // The service guards whether AMC runs or not.
    if (_serviceMode) on = false;
    try {
      await _hooks.setBackground(on);
    } catch (e) {
      debugPrint('App Guard could not keep AMC in the background: $e');
    }
    if (on) _autoStartWarning = await _hooks.ensureAutoStart();
  }

  void _onEvent(AppGuardEvent event) {
    switch (event) {
      case AppGuardHeld():
        if (_pending.any((h) => h.holdId == event.holdId)) return;
        final hold = PendingHold(
          holdId: event.holdId,
          ruleId: event.ruleId,
          pid: event.pid,
          name: event.name,
          path: event.path,
          relock: event.relock,
        );
        _pending.add(hold);
        _challenges.open(event.holdId);
        _record(AppGuardLogKind.held, hold: hold);
        _unlocked.remove(event.ruleId);
        if (_presented == null) unawaited(_presentNext());
      case AppGuardHoldEnded():
        _challenges.close(event.holdId);
        _pending.removeWhere((h) => h.holdId == event.holdId);
        if (_presented == event.holdId) {
          _presented = null;
          unawaited(_presentNext());
        }
      case AppGuardRelocked():
        _unlocked.remove(event.ruleId);
        _unlockTimers.remove(event.ruleId)?.cancel();
      case AppGuardSession():
        unawaited(_onSession(event.locked));
      case AppGuardUnprotected():
        _unprotected.insert(
          0,
          UnprotectedLaunch(
            ruleId: event.ruleId,
            path: event.path,
            reason: event.reason,
            at: _now(),
          ),
        );
        if (_unprotected.length > 20) _unprotected.removeLast();
    }
    notifyListeners();
  }

  // ---- Prompt ----------------------------------------------------------

  GuardedApp? appById(String id) =>
      _config.apps.where((a) => a.id == id).firstOrNull;

  AppGuardPromptRequest _request(PendingHold hold, {String? error}) {
    final app = appById(hold.ruleId);
    return AppGuardPromptRequest(
      holdId: hold.holdId,
      appName: app?.name ?? hold.name,
      appPath: hold.path.isNotEmpty ? hold.path : app?.path ?? '',
      icon: app?.icon,
      error: error,
      lockedUntil: lockedUntil,
      timeoutSeconds: promptTimeout.inSeconds,
    );
  }

  Future<void> _presentNext() async {
    _timeout?.cancel();
    if (_pending.isEmpty) {
      _presented = null;
      await _safely(_prompt.hide);
      return;
    }
    final hold = _pending.first;
    _presented = hold.holdId;
    _armTimeout(hold.holdId);
    await _safely(() => _prompt.show(_request(hold)));
  }

  Future<void> _safely(Future<void> Function() action) async {
    try {
      await action();
    } on PlatformException catch (e) {
      debugPrint('App Guard prompt failed: ${e.message ?? e.code}');
    } on MissingPluginException {
      debugPrint('App Guard prompt host is missing.');
    }
  }

  void _armTimeout(int holdId) {
    _timeout?.cancel();
    final hold = _pending.where((h) => h.holdId == holdId).firstOrNull;
    // Nobody can answer behind a locked screen, and an app frozen again
    // while open may hold the person's work: neither times out into a kill.
    if (_sessionLocked || (hold?.relock ?? false)) return;
    _timeout = Timer(
      promptTimeout,
      () => unawaited(_cancel(holdId, timedOut: true)),
    );
  }

  Future<void> _onSession(bool locked) async {
    _sessionLocked = locked;
    if (locked) {
      _timeout?.cancel();
      if (active && _config.relockOnScreenLock && _unlocked.isNotEmpty) {
        await _relock(const {});
      }
    } else if (_presented != null) {
      _armTimeout(_presented!);
    }
    notifyListeners();
  }

  Future<void> _relock(Set<String> ruleIds) async {
    try {
      await _platform.relock(ruleIds);
    } on PlatformException catch (e) {
      debugPrint('App Guard could not relock: ${e.message ?? e.code}');
    } on MissingPluginException {
      debugPrint('App Guard relock is not available here.');
    }
  }

  void _startUnlockLimit(String ruleId) {
    _unlockTimers.remove(ruleId)?.cancel();
    final minutes = _config.maxUnlockMinutes;
    if (minutes <= 0) return;
    _unlockTimers[ruleId] = Timer(Duration(minutes: minutes), () {
      _unlockTimers.remove(ruleId);
      if (active && _unlocked.contains(ruleId)) unawaited(_relock({ruleId}));
    });
  }

  Future<AppGuardPromptReply> _submit(int holdId, String password) async {
    if (holdId != _presented) {
      return const AppGuardPromptReply(
        ok: false,
        error: 'Yêu cầu mở khoá này đã hết hạn.',
      );
    }
    _armTimeout(holdId);
    final check = await checkPassword(
      password,
      source: AppGuardLogSource.prompt,
      hold: _pending.where((h) => h.holdId == holdId).firstOrNull,
    );
    if (!check.ok) {
      return AppGuardPromptReply(
        ok: false,
        error: check.error,
        lockedUntil: check.lockedUntil,
      );
    }
    final hold = _pending.where((h) => h.holdId == holdId).firstOrNull;
    await _platform.release(holdId);
    _challenges.close(holdId);
    _pending.removeWhere((h) => h.holdId == holdId);
    if (hold != null) {
      _unlocked.add(hold.ruleId);
      _startUnlockLimit(hold.ruleId);
    }
    if (_presented == holdId) await _presentNext();
    notifyListeners();
    return const AppGuardPromptReply(ok: true);
  }

  /// Cancel, closing the prompt, or no answer in time: the app is ended.
  Future<void> _cancel(int holdId, {bool timedOut = false}) async {
    final hold = _pending.where((h) => h.holdId == holdId).firstOrNull;
    await _platform.kill(holdId);
    _challenges.close(holdId);
    _pending.removeWhere((h) => h.holdId == holdId);
    if (hold != null) {
      _record(
        timedOut ? AppGuardLogKind.timedOut : AppGuardLogKind.cancelled,
        hold: hold,
      );
    }
    if (_presented == holdId) await _presentNext();
    notifyListeners();
  }

  // ---- Access log and phones (Phase 2C) --------------------------------

  /// Adds one line to AMC's own log. With the service installed the
  /// service writes the log, so this is the in-process half only.
  void _record(
    AppGuardLogKind kind, {
    PendingHold? hold,
    AppGuardLogSource source = AppGuardLogSource.prompt,
    int failures = 0,
    String by = '',
  }) {
    if (_serviceMode) return;
    _log.add(
      AppGuardLogEntry(
        seq: 0,
        at: _now(),
        kind: kind,
        app: hold == null ? '' : appById(hold.ruleId)?.name ?? hold.name,
        ruleId: hold?.ruleId ?? '',
        failures: failures,
        by: by,
        relock: hold?.relock ?? false,
        source: source,
      ),
    );
    unawaited(
      _store.saveLog(_log).catchError((Object e) {
        debugPrint('App Guard could not save its log: $e');
      }),
    );
  }

  /// The frozen apps a trusted phone may answer, each with the challenge
  /// its owner — the service, or AMC — will accept now.
  List<AppGuardHoldOffer> holdOffers() {
    if (_serviceMode) {
      return [
        for (final hold in _remoteStatus?.pending ?? const <PendingHold>[])
          if (hold.challenge.isNotEmpty)
            AppGuardHoldOffer(
              holdId: hold.holdId,
              app: appById(hold.ruleId)?.name ?? hold.name,
              ruleId: hold.ruleId,
              relock: hold.relock,
              challenge: hold.challenge,
              challengeExpiresIn: hold.challengeExpiresIn,
              waiting: hold.waiting,
            ),
      ];
    }
    return [
      for (final hold in _pending)
        if (_challenges.current(hold.holdId) case final issued?)
          AppGuardHoldOffer(
            holdId: hold.holdId,
            app: appById(hold.ruleId)?.name ?? hold.name,
            ruleId: hold.ruleId,
            relock: hold.relock,
            challenge: issued.challenge,
            challengeExpiresIn: issued.expiresIn,
            waiting: issued.waiting,
          ),
    ];
  }

  /// Opens or ends a frozen app on a trusted phone's signed answer.
  ///
  /// Whoever holds the app checks it: the service when it guards (AMC only
  /// passes the answer along), AMC otherwise. Returns the phone that
  /// answered; throws [AppGuardDecisionException] when the answer is
  /// refused — a stranger's key, a bad signature, a spent or stale
  /// challenge, or an expired answer.
  Future<AppGuardPhone> applyPhoneDecision(
    AppGuardPhoneDecision decision,
  ) async {
    final remote = _remote;
    if (_serviceMode && remote != null) {
      final answer = await remote.phoneDecision(decision);
      await refresh();
      if (!answer.ok) {
        throw AppGuardDecisionException(
          AppGuardDecisionError.fromCode(answer.error),
        );
      }
      return _config.phones.firstWhere(
        (p) => p.keyId == decision.keyId,
        orElse: () => AppGuardPhone(
          deviceId: '',
          name: '',
          signPublicKey: '',
          boxPublicKey: '',
          keyId: decision.keyId,
          addedAt: _now(),
        ),
      );
    }
    if (!active) {
      throw const AppGuardDecisionException(AppGuardDecisionError.unavailable);
    }
    final hold = _pending.where((h) => h.holdId == decision.holdId).firstOrNull;
    if (hold == null) {
      throw const AppGuardDecisionException(AppGuardDecisionError.notFound);
    }
    // Checked and spent with no await in between: two answers to the same
    // hold cannot both get through.
    final phone = verifyAppGuardDecision(
      decision: decision,
      phones: _config.phones,
      challenges: _challenges,
      wallNow: _now(),
    );
    _pending.removeWhere((h) => h.holdId == hold.holdId);
    if (decision.decision == AppGuardDecisionKind.approve) {
      await _platform.release(hold.holdId);
      _unlocked.add(hold.ruleId);
      _startUnlockLimit(hold.ruleId);
      _record(AppGuardLogKind.phoneApproved, hold: hold, by: phone.name);
    } else {
      await _platform.kill(hold.holdId);
      _record(AppGuardLogKind.phoneDenied, hold: hold, by: phone.name);
    }
    if (_presented == hold.holdId) await _presentNext();
    notifyListeners();
    return phone;
  }

  /// Log entries since the last call that the alert settings say the
  /// phones should hear about.
  ///
  /// The first call — and the first after the lock moves between AMC and
  /// the service, whose logs count separately — only notes where the log
  /// is, so history never turns into a burst of alerts. Entries older than
  /// [maxAge] are skipped for the same reason.
  Future<List<AppGuardLogEntry>> takeAlerts({
    Duration maxAge = const Duration(minutes: 15),
  }) async {
    if (_takingAlerts) return const [];
    _takingAlerts = true;
    try {
      final source = _serviceMode ? 'service' : 'local';
      if (_serviceMode && await _refreshRemoteLog() == null) return const [];
      final log = _serviceMode ? _remoteLog : _log;
      final last = log.lastSeq;
      final known =
          _config.alertCursorSource == source && _config.alertCursor <= last;
      final cursor = known ? _config.alertCursor : last;
      if (known && cursor == last) return const [];
      _config = _config.copyWith(alertCursor: last, alertCursorSource: source);
      await _store.save(_config);
      if (!known) return const [];
      final now = _now();
      return [
        for (final entry in log.after(cursor))
          if (now.difference(entry.at) <= maxAge &&
              appGuardShouldAlert(
                entry,
                mode: _config.alertMode,
                alertAfter: _config.alertAfter,
              ))
            entry,
      ];
    } finally {
      _takingAlerts = false;
    }
  }

  /// Trusts [phone]: its signed answers open frozen apps, and alerts are
  /// sealed to it. The caller has the password (the page is open).
  Future<void> trustPhone(AppGuardPhone phone) => _serial(() async {
    _config = _config.copyWith(
      phones: [
        for (final known in _config.phones)
          if (known.deviceId != phone.deviceId) known,
        phone,
      ],
    );
    await _store.save(_config);
    if (_serviceMode) await _pushService();
    notifyListeners();
  });

  Future<void> removePhone(String deviceId) => _serial(() async {
    _config = _config.copyWith(
      phones: [
        for (final known in _config.phones)
          if (known.deviceId != deviceId) known,
      ],
    );
    await _store.save(_config);
    if (_serviceMode) await _pushService();
    notifyListeners();
  });

  Future<void> setAlertMode(AppGuardAlertMode mode) => _serial(() async {
    _config = _config.copyWith(alertMode: mode);
    await _store.save(_config);
    if (_serviceMode) await _pushService();
    notifyListeners();
  });

  Future<void> setAlertAfter(int failures) => _serial(() async {
    if (failures < 1 || failures > 20) {
      throw const AppGuardException('Số lần sai không hợp lệ.');
    }
    _config = _config.copyWith(alertAfter: failures);
    await _store.save(_config);
    if (_serviceMode) await _pushService();
    notifyListeners();
  });

  // ---- Password --------------------------------------------------------

  /// Checks [password] and counts the miss. One check at a time, so two
  /// prompts cannot race the failure counter.
  ///
  /// [source] and [hold] say what to write in the access log: the page
  /// unless a prompt says otherwise. The service logs its own checks.
  Future<AppGuardCheck> checkPassword(
    String password, {
    AppGuardLogSource source = AppGuardLogSource.settings,
    PendingHold? hold,
  }) => _serial(() async {
    final remote = _remote;
    if (_serviceMode && remote != null) {
      final answer = await remote.login(password);
      if (answer.ok) {
        _token = answer.token;
        _remoteLockedUntil = null;
        return const AppGuardCheck.ok();
      }
      _remoteLockedUntil = answer.lockedUntil ?? _remoteLockedUntil;
      notifyListeners();
      return AppGuardCheck.rejected(
        answer.message ?? 'Sai mật khẩu.',
        lockedUntil: answer.lockedUntil,
      );
    }
    final credential = _config.credential;
    if (credential == null) {
      return const AppGuardCheck.rejected('Chưa đặt mật khẩu khoá ứng dụng.');
    }
    final locked = lockedUntil;
    if (locked != null) {
      _record(AppGuardLogKind.blocked, hold: hold, source: source);
      return AppGuardCheck.rejected(
        'Sai quá nhiều lần. Thử lại sau ${_wait(locked)}.',
        lockedUntil: locked,
      );
    }
    if (await _hasher.verify(credential, password)) {
      _lockEndsAt = null;
      _config = _config.copyWith(
        failures: 0,
        clearLockedUntil: true,
        lastSeen: _wallNow,
      );
      await _store.save(_config);
      _record(AppGuardLogKind.unlocked, hold: hold, source: source);
      return const AppGuardCheck.ok();
    }
    final failures = _config.failures + 1;
    final wait = appGuardLockout(failures);
    final until = wait == Duration.zero ? null : _wallNow.add(wait);
    _lockEndsAt = until == null ? null : _clock.elapsed + wait;
    _config = _config.copyWith(
      failures: failures,
      lockedUntil: until,
      clearLockedUntil: until == null,
      lastSeen: _wallNow,
    );
    await _store.save(_config);
    _record(
      AppGuardLogKind.wrong,
      hold: hold,
      source: source,
      failures: failures,
    );
    notifyListeners();
    return AppGuardCheck.rejected(
      until == null
          ? 'Sai mật khẩu. Còn ${appGuardTriesLeft(failures)} lần thử.'
          : 'Sai mật khẩu. Thử lại sau ${_wait(until)}.',
      lockedUntil: until,
    );
  });

  String _wait(DateTime until) {
    final seconds = until.difference(_wallNow).inSeconds.clamp(1, 24 * 3600);
    if (seconds < 60) return '$seconds giây';
    return '${(seconds / 60).ceil()} phút';
  }

  /// Sets a new password. Callers prove who they are first: the old password,
  /// or the system owner check for a forgotten one.
  Future<void> setPassword(String password) => _serial(() async {
    if (password.length < AppGuardPasswordHasher.minLength) {
      throw const AppGuardException(
        'Mật khẩu cần ít nhất ${AppGuardPasswordHasher.minLength} ký tự.',
      );
    }
    final remote = _remote;
    if (_serviceMode && remote != null) {
      final answer = _remoteStatus?.hasPassword ?? false
          ? await remote.setPassword(
              token: _requireToken(),
              newPassword: password,
            )
          : await remote.setup(
              password: password,
              enabled: _config.enabled,
              apps: _config.apps,
              relockOnScreenLock: _config.relockOnScreenLock,
              maxUnlockMinutes: _config.maxUnlockMinutes,
            );
      if (!answer.ok) {
        if (answer.error == 'auth') _token = null;
        throw AppGuardException(answer.message ?? 'Dịch vụ bảo vệ từ chối.');
      }
      _token = answer.token ?? _token;
    }
    // Kept here too, so AMC can guard with the same password without the
    // service. This is AMC's own hash; the service never hands its out.
    final credential = await _hasher.create(password);
    _config = _config.copyWith(
      credential: credential,
      failures: 0,
      clearLockedUntil: true,
    );
    await _store.save(_config);
    if (_serviceMode) await refresh();
    notifyListeners();
  });

  Future<bool> systemAuthAvailable() => _systemAuth.available();

  Future<bool> confirmSystemOwner() => _systemAuth.authenticate(
    Platform.isMacOS
        ? 'Xác thực chủ máy để đặt lại mật khẩu Khoá ứng dụng'
        : 'Xác thực Windows để đặt lại mật khẩu Khoá ứng dụng',
  );

  // ---- Settings --------------------------------------------------------

  Future<void> setEnabled(bool enabled) => _serial(() async {
    if (enabled && !hasPassword) {
      throw const AppGuardException('Đặt mật khẩu trước khi bật.');
    }
    _config = _config.copyWith(enabled: enabled);
    await _store.save(_config);
    // Turning the guard on from inside AMC is an unlocked moment: apps open
    // right now stay open, and the next launch after they close asks.
    await _apply(
      trustRules: enabled ? {for (final app in _config.apps) app.id} : const {},
    );
    await _guardDesktop(enabled);
    notifyListeners();
  });

  static const _protectedExe = {
    'explorer.exe',
    'dwm.exe',
    'csrss.exe',
    'winlogon.exe',
    'svchost.exe',
    'lsass.exe',
    'services.exe',
    'smss.exe',
    'wininit.exe',
    'logonui.exe',
    'sihost.exe',
    'conhost.exe',
    'taskhostw.exe',
    'runtimebroker.exe',
    'startmenuexperiencehost.exe',
    'shellexperiencehost.exe',
    'searchhost.exe',
    'textinputhost.exe',
    'ctfmon.exe',
    'fontdrvhost.exe',
    'dllhost.exe',
    'applicationframehost.exe',
    'consent.exe',
    'audiodg.exe',
    'securityhealthsystray.exe',
    'lockapp.exe',
    'userinit.exe',
    'werfault.exe',
    'app_management_center.exe',
  };

  static String? refusal(AppDescriptor app) {
    if (Platform.isMacOS || app.bundleId.isNotEmpty) {
      return app.bundleId.isEmpty
          ? 'Chỉ khoá được ứng dụng .app có bundle identifier.'
          : null;
    }
    final exe = app.exeName.toLowerCase();
    if (exe.isEmpty || !exe.endsWith('.exe')) {
      return 'Chỉ khoá được file .exe.';
    }
    if (_protectedExe.contains(exe)) {
      return '$exe là thành phần của Windows hoặc của AMC, khoá nó sẽ treo máy.';
    }
    return null;
  }

  /// Locks [app]. A copy already running is left running.
  Future<GuardedApp> addApp(AppDescriptor app) => _serial(() async {
    final existing = _config.apps.where((a) => a.sameAppAs(app)).firstOrNull;
    if (existing != null) return existing;
    final refused = refusal(app);
    if (refused != null) throw AppGuardException(refused);
    final guarded = GuardedApp.fromDescriptor(
      app,
      id: _newId(),
      addedAt: _now(),
    );
    _config = _config.copyWith(apps: [..._config.apps, guarded]);
    await _store.save(_config);
    await _apply(trustRules: {guarded.id});
    notifyListeners();
    return guarded;
  });

  Future<void> removeApp(String id) => _serial(() async {
    _config = _config.copyWith(
      apps: _config.apps.where((a) => a.id != id).toList(),
    );
    await _store.save(_config);
    await _apply();
    notifyListeners();
  });

  Future<void> setAppEnabled(String id, bool enabled) => _serial(() async {
    _config = _config.copyWith(
      apps: [
        for (final app in _config.apps)
          app.id == id ? app.copyWith(enabled: enabled) : app,
      ],
    );
    await _store.save(_config);
    await _apply(trustRules: enabled ? {id} : const {});
    notifyListeners();
  });

  Future<void> setRelockOnScreenLock(bool value) => _serial(() async {
    _config = _config.copyWith(relockOnScreenLock: value);
    await _store.save(_config);
    // The service relocks on screen lock itself.
    if (_serviceMode) await _pushService();
    notifyListeners();
  });

  /// Applies to unlocks from now on; apps open now keep their unlock.
  Future<void> setMaxUnlockMinutes(int minutes) => _serial(() async {
    if (!AppGuardConfig.unlockLimits.contains(minutes)) {
      throw const AppGuardException('Thời gian mở khoá không hợp lệ.');
    }
    _config = _config.copyWith(maxUnlockMinutes: minutes);
    await _store.save(_config);
    if (_serviceMode) await _pushService();
    notifyListeners();
  });

  Future<bool> uacRequiresPassword() => _uac.requiresPassword();

  Future<void> setUacRequiresPassword(bool value) async {
    try {
      await _uac.setRequiresPassword(value);
    } on AppGuardUacException catch (e) {
      throw AppGuardException(e.message);
    }
  }

  /// Browsers are interchangeable: locking one and leaving another open
  /// locks nothing. Matched by file name on Windows, bundle id on macOS.
  static const browserExe = {
    'chrome.exe',
    'msedge.exe',
    'firefox.exe',
    'brave.exe',
    'opera.exe',
    'vivaldi.exe',
    'iexplore.exe',
  };
  static const browserBundles = {
    'com.google.Chrome',
    'com.apple.Safari',
    'org.mozilla.firefox',
    'com.microsoft.edgemac',
    'com.brave.Browser',
    'com.operasoftware.Opera',
    'com.vivaldi.Vivaldi',
    'com.coccoc.Coccoc',
  };

  static bool isBrowser(AppDescriptor app) {
    final exe = app.exeName.toLowerCase();
    if (browserExe.contains(exe) || browserBundles.contains(app.bundleId)) {
      return true;
    }
    // Coc Coc and Yandex both ship a generic browser.exe.
    final product = app.productName.toLowerCase();
    return exe == 'browser.exe' &&
        (product.contains('cốc cốc') ||
            product.contains('coc coc') ||
            product.contains('yandex'));
  }

  /// Locks every browser installed or running. Returns how many were added.
  Future<int> lockAllBrowsers() async {
    final found = [
      ...await _platform.installedApps(),
      ...await _platform.runningApps(),
    ].where(isBrowser);
    var added = 0;
    for (final app in found) {
      if (_config.apps.any((a) => a.sameAppAs(app))) continue;
      await addApp(app);
      added++;
    }
    return added;
  }

  /// Saves the processes the person already unlocked, so the next AMC start
  /// does not freeze them again.
  Future<void> handOff() async {
    // The service keeps its own list across AMC restarts.
    if (!active || _serviceMode) return;
    try {
      final status = await _platform.status();
      _config = _config.copyWith(handoff: status.allowed);
      await _store.save(_config);
    } catch (e) {
      debugPrint('App Guard could not save unlocked apps: $e');
    }
  }

  Future<List<AppDescriptor>> installedApps() => _platform.installedApps();
  Future<List<AppDescriptor>> runningApps() => _platform.runningApps();
  Future<AppDescriptor?> describe(String path) => _platform.describe(path);
}
