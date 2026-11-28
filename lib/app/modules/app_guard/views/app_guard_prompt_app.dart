import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../theme/cyber_theme.dart';
import '../services/app_guard_service_client.dart';

/// Where the prompt gets its frozen app and sends the password.
abstract class AppGuardPromptLink {
  void listen({
    required void Function(Object? snapshot) onSnapshot,
    required VoidCallback onFocus,
    required VoidCallback onCloseRequested,
  });

  /// The app to show, as a snapshot map (holdId, appName, icon...).
  Future<Object?> ready();
  Future<void> rendered(int holdId);

  /// Answers `{ok, error?, lockedUntilMs?}`.
  Future<Map<Object?, Object?>?> submit(int holdId, String password);
  Future<void> cancel(int holdId);
}

/// Inside AMC: a second, plugin-free engine the runner opens; the runner
/// passes the password to the main engine, which checks it.
class ChannelPromptLink implements AppGuardPromptLink {
  ChannelPromptLink(this.channel);

  final MethodChannel channel;

  @override
  void listen({
    required void Function(Object? snapshot) onSnapshot,
    required VoidCallback onFocus,
    required VoidCallback onCloseRequested,
  }) {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'snapshot') onSnapshot(call.arguments);
      // Sent once the runner has made this window the foreground window; a
      // focus request before that is lost when the window activates.
      if (call.method == 'focus') onFocus();
      if (call.method == 'closeRequested') onCloseRequested();
      return null;
    });
  }

  @override
  Future<Object?> ready() => channel.invokeMethod<Object?>('ready');

  @override
  Future<void> rendered(int holdId) =>
      channel.invokeMethod<void>('rendered', holdId);

  @override
  Future<Map<Object?, Object?>?> submit(int holdId, String password) =>
      channel.invokeMapMethod<Object?, Object?>('submit', {
        'holdId': holdId,
        'password': password,
      });

  @override
  Future<void> cancel(int holdId) =>
      channel.invokeMethod<void>('cancel', {'holdId': holdId});
}

/// The App Guard service's prompt, its own process in the person's session
/// (`--app-guard-prompt-standalone --app-guard-hold=<id>`): it asks the
/// service over the pipe, which checks the password itself. [window] is the
/// runner's side: show the window, and close it.
class ServicePromptLink implements AppGuardPromptLink {
  ServicePromptLink({
    required this.client,
    required this.holdId,
    MethodChannel? window,
  }) : _window = window ?? const MethodChannel('amc/app_guard_prompt');

  final AppGuardServiceClient client;
  final int holdId;
  final MethodChannel _window;

  Future<void> _close() async {
    try {
      await _window.invokeMethod<void>('close');
    } on MissingPluginException {
      // Tests have no runner.
    }
  }

  @override
  void listen({
    required void Function(Object? snapshot) onSnapshot,
    required VoidCallback onFocus,
    required VoidCallback onCloseRequested,
  }) {
    _window.setMethodCallHandler((call) async {
      if (call.method == 'focus') onFocus();
      if (call.method == 'closeRequested') onCloseRequested();
      return null;
    });
  }

  @override
  Future<Object?> ready() async {
    final answer = await client.prompt(holdId);
    if (!answer.ok) {
      // Answered elsewhere, or the app is gone: say so and go.
      unawaited(Future<void>.delayed(const Duration(seconds: 3), _close));
      return {'holdId': 0, 'appName': 'Ứng dụng', 'error': answer.message};
    }
    final raw = answer.raw;
    final icon = raw['icon'];
    Uint8List? bytes;
    if (icon is String && icon.isNotEmpty) {
      try {
        bytes = base64Decode(icon);
      } on FormatException {
        bytes = null;
      }
    }
    final lockedUntil = answer.lockedUntil;
    return {
      'holdId': holdId,
      'appName': raw['appName'] as String? ?? 'Ứng dụng',
      'appPath': raw['appPath'] as String? ?? '',
      'timeoutSeconds': (raw['timeoutSeconds'] as num?)?.toInt() ?? 0,
      'icon': ?bytes,
      if (lockedUntil != null)
        'lockedUntilMs': lockedUntil.millisecondsSinceEpoch,
    };
  }

  @override
  Future<void> rendered(int holdId) async {
    try {
      await _window.invokeMethod<void>('rendered', holdId);
    } on MissingPluginException {
      // Tests have no runner.
    }
  }

  @override
  Future<Map<Object?, Object?>?> submit(int holdId, String password) async {
    final answer = await client.unlock(holdId, password);
    if (answer.ok) {
      await _close();
      return {'ok': true};
    }
    if (answer.error == 'not_found') {
      unawaited(Future<void>.delayed(const Duration(seconds: 2), _close));
    }
    final lockedUntil = answer.lockedUntil;
    return {
      'ok': false,
      'error': answer.message,
      if (lockedUntil != null)
        'lockedUntilMs': lockedUntil.millisecondsSinceEpoch,
    };
  }

  @override
  Future<void> cancel(int holdId) async {
    if (holdId != 0) await client.cancel(holdId);
    await _close();
  }
}

/// The Windows password prompt.
///
/// It only collects the password: inside AMC the main engine checks it
/// ([ChannelPromptLink]), as the service's prompt the service does
/// ([ServicePromptLink]); this window shows the answer.
class AppGuardPromptApp extends StatelessWidget {
  const AppGuardPromptApp({super.key, this.channel, this.link});

  /// Injected by the tests.
  final MethodChannel? channel;

  /// The service's prompt passes [ServicePromptLink].
  final AppGuardPromptLink? link;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppCyberTheme.themeData(),
    home: AppGuardPromptView(
      link:
          link ??
          ChannelPromptLink(
            channel ?? const MethodChannel('amc/app_guard_prompt'),
          ),
    ),
  );
}

class AppGuardPromptView extends StatefulWidget {
  const AppGuardPromptView({super.key, required this.link});

  final AppGuardPromptLink link;

  @override
  State<AppGuardPromptView> createState() => _AppGuardPromptViewState();
}

class _AppGuardPromptViewState extends State<AppGuardPromptView> {
  final _password = TextEditingController();
  final _focus = FocusNode();
  int _holdId = 0;
  String _appName = '';
  Uint8List? _icon;
  String? _error;
  DateTime? _lockedUntil;
  bool _busy = false;
  Timer? _ticker;

  AppGuardPromptLink get _link => widget.link;

  @override
  void initState() {
    super.initState();
    _link.listen(
      onSnapshot: _apply,
      onFocus: _focus.requestFocus,
      // The window's close box is Cancel too.
      onCloseRequested: () =>
          unawaited(_holdId == 0 ? _link.cancel(0) : _cancel()),
    );
    unawaited(_ready());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _password.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _ready() async {
    try {
      _apply(await _link.ready());
    } catch (_) {}
  }

  void _apply(Object? raw) {
    if (!mounted || raw is! Map) return;
    final holdId = (raw['holdId'] as num?)?.toInt() ?? 0;
    final fresh = holdId != _holdId;
    final lockedMs = (raw['lockedUntilMs'] as num?)?.toInt();
    setState(() {
      _holdId = holdId;
      _appName = raw['appName'] as String? ?? 'Ứng dụng';
      final icon = raw['icon'];
      _icon = icon is Uint8List && icon.isNotEmpty ? icon : null;
      _error = raw['error'] as String?;
      _lockedUntil = lockedMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lockedMs);
      _busy = false;
      if (fresh) _password.clear();
    });
    _tick();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_link.rendered(holdId));
      _focus.requestFocus();
    });
  }

  bool get _locked =>
      _lockedUntil != null && _lockedUntil!.isAfter(DateTime.now());

  void _tick() {
    _ticker?.cancel();
    if (!_locked) return;
    // One rebuild a second while locked out, nothing otherwise.
    _ticker = Timer(const Duration(seconds: 1), () {
      if (!mounted) return;
      setState(() {
        if (!_locked) {
          _lockedUntil = null;
          _error = null;
        }
      });
      _tick();
      if (!_locked) _focus.requestFocus();
    });
  }

  Future<void> _submit() async {
    if (_busy || _locked || _password.text.isEmpty || _holdId == 0) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final reply = await _link.submit(_holdId, _password.text);
      if (!mounted) return;
      if (reply?['ok'] == true) {
        // The runner hides this window once the main engine says so.
        _password.clear();
        setState(() => _busy = false);
        return;
      }
      final lockedMs = (reply?['lockedUntilMs'] as num?)?.toInt();
      _password.clear();
      setState(() {
        _busy = false;
        _error = reply?['error'] as String? ?? 'Không kiểm tra được mật khẩu.';
        if (lockedMs != null) {
          _lockedUntil = DateTime.fromMillisecondsSinceEpoch(lockedMs);
        }
      });
      _tick();
      _focus.requestFocus();
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message ?? 'Không kiểm tra được mật khẩu.';
        });
      }
    }
  }

  Future<void> _cancel() async {
    if (_holdId == 0) return;
    final id = _holdId;
    setState(() => _holdId = 0);
    await _link.cancel(id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final remaining = _locked
        ? _lockedUntil!.difference(DateTime.now()).inSeconds + 1
        : 0;
    final message = _locked
        ? 'Sai quá nhiều lần. Thử lại sau $remaining giây.'
        : _error;
    return Scaffold(
      body: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  SizedBox.square(
                    dimension: 48,
                    child: _icon == null
                        ? Icon(
                            Icons.lock,
                            size: 40,
                            color: theme.colorScheme.primary,
                          )
                        : Image.memory(
                            _icon!,
                            filterQuality: FilterQuality.medium,
                          ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$_appName đang bị khoá',
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Nhập mật khẩu để mở. Huỷ sẽ đóng ứng dụng.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              TextField(
                key: const Key('app-guard-prompt-password'),
                controller: _password,
                focusNode: _focus,
                autofocus: true,
                obscureText: true,
                // Read-only rather than disabled: a disabled field gives up
                // focus, and the person would have to click before typing.
                readOnly: _busy || _locked || _holdId == 0,
                decoration: const InputDecoration(
                  labelText: 'Mật khẩu khoá ứng dụng',
                ),
                onSubmitted: (_) => _submit(),
              ),
              SizedBox(
                height: 34,
                child: message == null
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          message,
                          style: TextStyle(color: theme.colorScheme.error),
                          maxLines: 2,
                        ),
                      ),
              ),
              const Spacer(),
              Row(
                children: [
                  TextButton(
                    key: const Key('app-guard-prompt-cancel'),
                    onPressed: _holdId == 0 ? null : _cancel,
                    child: const Text('Huỷ và đóng app'),
                  ),
                  const Spacer(),
                  FilledButton(
                    key: const Key('app-guard-prompt-unlock'),
                    onPressed: _busy || _locked || _holdId == 0
                        ? null
                        : _submit,
                    child: _busy
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Mở khoá'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
