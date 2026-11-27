import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../theme/cyber_theme.dart';

/// The Windows password prompt: a second, plugin-free Flutter engine the
/// runner opens beside the frozen app (`--app-guard-prompt`).
///
/// It only collects the password. The runner forwards it to the main engine,
/// which checks it and answers; this window shows the answer.
class AppGuardPromptApp extends StatelessWidget {
  const AppGuardPromptApp({super.key, this.channel});

  /// Injected by the tests.
  final MethodChannel? channel;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppCyberTheme.themeData(),
    home: AppGuardPromptView(
      channel: channel ?? const MethodChannel('amc/app_guard_prompt'),
    ),
  );
}

class AppGuardPromptView extends StatefulWidget {
  const AppGuardPromptView({super.key, required this.channel});

  final MethodChannel channel;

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

  MethodChannel get _channel => widget.channel;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'snapshot') _apply(call.arguments);
      // Sent once the runner has made this window the foreground window; a
      // focus request before that is lost when the window activates.
      if (call.method == 'focus') _focus.requestFocus();
      return null;
    });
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
      _apply(await _channel.invokeMethod<Object?>('ready'));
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
      unawaited(_channel.invokeMethod<void>('rendered', holdId));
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
      final reply = await _channel.invokeMapMethod<Object?, Object?>('submit', {
        'holdId': _holdId,
        'password': _password.text,
      });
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
    await _channel.invokeMethod<void>('cancel', {'holdId': id});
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
