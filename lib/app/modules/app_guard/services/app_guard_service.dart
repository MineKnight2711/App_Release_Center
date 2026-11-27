import 'dart:async';
import 'dart:io';

import 'package:amc_app_guard/amc_app_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:local_auth/local_auth.dart';
import 'package:uuid/uuid.dart';

import '../../../services/app_background_service.dart';
import '../models/app_guard_models.dart';
import 'app_guard_password.dart';
import 'app_guard_prompt_host.dart';
import 'app_guard_store.dart';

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
  Future<void> setBackground(bool enabled) =>
      AppBackgroundService.shared.reason('appGuard', enabled);

  @override
  Future<String?> ensureAutoStart() async {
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
class AppGuardService extends ChangeNotifier {
  AppGuardService({
    required AppGuardPlatform platform,
    AppGuardStore? store,
    AppGuardPasswordHasher? hasher,
    AppGuardPromptHost? prompt,
    AppGuardSystemAuth? systemAuth,
    AppGuardDesktopHooks? hooks,
    DateTime Function()? now,
    String Function()? newId,
    this.promptTimeout = const Duration(minutes: 2),
  }) : _platform = platform,
       _store = store ?? AppGuardStore(),
       _hasher = hasher ?? AppGuardPasswordHasher(),
       _prompt = prompt ?? ChannelAppGuardPromptHost(),
       _systemAuth = systemAuth ?? LocalAuthAppGuardSystemAuth(),
       _hooks = hooks ?? DefaultAppGuardDesktopHooks(),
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
  final DateTime Function() _now;
  final String Function() _newId;
  final Duration promptTimeout;

  AppGuardConfig _config = const AppGuardConfig();
  final List<PendingHold> _pending = [];
  final Set<String> _unlocked = {};
  final List<UnprotectedLaunch> _unprotected = [];
  StreamSubscription<AppGuardEvent>? _events;
  Timer? _timeout;
  int? _presented;
  bool _ready = false;
  String? _lastError;
  String? _autoStartWarning;
  Future<void> _tail = Future.value();

  bool get supported => _platform.supported;
  bool get ready => _ready;
  AppGuardConfig get config => _config;
  bool get enabled => _config.enabled;
  bool get hasPassword => _config.credential != null;
  bool get active => _config.enabled && _config.credential != null;
  List<GuardedApp> get apps => List.unmodifiable(_config.apps);
  List<PendingHold> get pending => List.unmodifiable(_pending);
  Set<String> get unlockedRules => Set.unmodifiable(_unlocked);
  List<UnprotectedLaunch> get unprotected => List.unmodifiable(_unprotected);
  String? get lastError => _lastError;
  String? get autoStartWarning => _autoStartWarning;

  DateTime? get lockedUntil {
    final until = _config.lockedUntil;
    return until != null && until.isAfter(_now()) ? until : null;
  }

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
    _events = _platform.events.listen(_onEvent);
    _prompt.attach(onSubmit: _submit, onCancel: _cancel);
    _hooks.onShutdown(handOff);
    final handoff = _config.handoff;
    if (handoff.isNotEmpty) {
      _config = _config.copyWith(handoff: const []);
      await _store.save(_config);
    }
    _ready = true;
    await _apply(trustProcesses: handoff);
    if (active) await _guardDesktop(true);
    notifyListeners();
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
      _pending.removeWhere(dropped.contains);
      if (dropped.any((h) => h.holdId == _presented)) {
        _presented = null;
        await _presentNext();
      }
    }
    if (!active) _unlocked.clear();
    _unlocked.removeWhere((id) => !live.contains(id));
  }

  Future<void> _guardDesktop(bool on) async {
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
        _pending.add(
          PendingHold(
            holdId: event.holdId,
            ruleId: event.ruleId,
            pid: event.pid,
            name: event.name,
            path: event.path,
          ),
        );
        if (_presented == null) unawaited(_presentNext());
      case AppGuardHoldEnded():
        _pending.removeWhere((h) => h.holdId == event.holdId);
        if (_presented == event.holdId) {
          _presented = null;
          unawaited(_presentNext());
        }
      case AppGuardRelocked():
        _unlocked.remove(event.ruleId);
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
    _timeout = Timer(promptTimeout, () => unawaited(_cancel(holdId)));
  }

  Future<AppGuardPromptReply> _submit(int holdId, String password) async {
    if (holdId != _presented) {
      return const AppGuardPromptReply(
        ok: false,
        error: 'Yêu cầu mở khoá này đã hết hạn.',
      );
    }
    _armTimeout(holdId);
    final check = await checkPassword(password);
    if (!check.ok) {
      return AppGuardPromptReply(
        ok: false,
        error: check.error,
        lockedUntil: check.lockedUntil,
      );
    }
    final hold = _pending.where((h) => h.holdId == holdId).firstOrNull;
    await _platform.release(holdId);
    _pending.removeWhere((h) => h.holdId == holdId);
    if (hold != null) _unlocked.add(hold.ruleId);
    if (_presented == holdId) await _presentNext();
    notifyListeners();
    return const AppGuardPromptReply(ok: true);
  }

  Future<void> _cancel(int holdId) async {
    await _platform.kill(holdId);
    _pending.removeWhere((h) => h.holdId == holdId);
    if (_presented == holdId) await _presentNext();
    notifyListeners();
  }

  // ---- Password --------------------------------------------------------

  /// Checks [password] and counts the miss. One check at a time, so two
  /// prompts cannot race the failure counter.
  Future<AppGuardCheck> checkPassword(String password) => _serial(() async {
    final credential = _config.credential;
    if (credential == null) {
      return const AppGuardCheck.rejected('Chưa đặt mật khẩu khoá ứng dụng.');
    }
    final locked = lockedUntil;
    if (locked != null) {
      return AppGuardCheck.rejected(
        'Sai quá nhiều lần. Thử lại sau ${_wait(locked)}.',
        lockedUntil: locked,
      );
    }
    if (await _hasher.verify(credential, password)) {
      if (_config.failures != 0 || _config.lockedUntil != null) {
        _config = _config.copyWith(failures: 0, clearLockedUntil: true);
        await _store.save(_config);
      }
      return const AppGuardCheck.ok();
    }
    final failures = _config.failures + 1;
    final wait = appGuardLockout(failures);
    final until = wait == Duration.zero ? null : _now().add(wait);
    _config = _config.copyWith(
      failures: failures,
      lockedUntil: until,
      clearLockedUntil: until == null,
    );
    await _store.save(_config);
    notifyListeners();
    return AppGuardCheck.rejected(
      until == null
          ? 'Sai mật khẩu. Còn ${appGuardTriesLeft(failures)} lần thử.'
          : 'Sai mật khẩu. Thử lại sau ${_wait(until)}.',
      lockedUntil: until,
    );
  });

  String _wait(DateTime until) {
    final seconds = until.difference(_now()).inSeconds.clamp(1, 24 * 3600);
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
    final credential = await _hasher.create(password);
    _config = _config.copyWith(
      credential: credential,
      failures: 0,
      clearLockedUntil: true,
    );
    await _store.save(_config);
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

  /// Saves the processes the person already unlocked, so the next AMC start
  /// does not freeze them again.
  Future<void> handOff() async {
    if (!active) return;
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
