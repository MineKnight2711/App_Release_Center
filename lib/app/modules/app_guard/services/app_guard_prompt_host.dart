import 'package:flutter/services.dart';

/// What the prompt shows for one frozen app.
class AppGuardPromptRequest {
  const AppGuardPromptRequest({
    required this.holdId,
    required this.appName,
    required this.appPath,
    required this.timeoutSeconds,
    this.icon,
    this.error,
    this.lockedUntil,
  });

  final int holdId;
  final String appName;
  final String appPath;
  final int timeoutSeconds;
  final Uint8List? icon;
  final String? error;
  final DateTime? lockedUntil;

  Map<String, Object?> toWire() => {
    'holdId': holdId,
    'appName': appName,
    'appPath': appPath,
    'timeoutSeconds': timeoutSeconds,
    if (icon != null) 'icon': icon,
    if (error != null) 'error': error,
    if (lockedUntil != null)
      'lockedUntilMs': lockedUntil!.millisecondsSinceEpoch,
  };
}

/// The answer to one typed password, sent back to the prompt.
class AppGuardPromptReply {
  const AppGuardPromptReply({required this.ok, this.error, this.lockedUntil});

  final bool ok;
  final String? error;
  final DateTime? lockedUntil;

  Map<String, Object?> toWire() => {
    'ok': ok,
    if (error != null) 'error': error,
    if (lockedUntil != null)
      'lockedUntilMs': lockedUntil!.millisecondsSinceEpoch,
  };
}

typedef AppGuardSubmit =
    Future<AppGuardPromptReply> Function(int holdId, String password);
typedef AppGuardCancel = Future<void> Function(int holdId);

/// Where the password prompt lives: a small Flutter window the Windows runner
/// opens, or a native panel on macOS. Both speak `amc/app_guard_prompt`.
abstract class AppGuardPromptHost {
  void attach({
    required AppGuardSubmit onSubmit,
    required AppGuardCancel onCancel,
  });
  Future<void> show(AppGuardPromptRequest request);
  Future<void> hide();
}

class ChannelAppGuardPromptHost implements AppGuardPromptHost {
  ChannelAppGuardPromptHost({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'amc/app_guard_prompt';

  final MethodChannel _channel;

  @override
  void attach({
    required AppGuardSubmit onSubmit,
    required AppGuardCancel onCancel,
  }) {
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments is Map
          ? Map<Object?, Object?>.from(call.arguments as Map)
          : const <Object?, Object?>{};
      final holdId = (args['holdId'] as num?)?.toInt() ?? 0;
      switch (call.method) {
        case 'submit':
          final reply = await onSubmit(
            holdId,
            args['password'] as String? ?? '',
          );
          return reply.toWire();
        case 'cancel':
          await onCancel(holdId);
          return null;
      }
      throw MissingPluginException(call.method);
    });
  }

  @override
  Future<void> show(AppGuardPromptRequest request) =>
      _channel.invokeMethod<void>('show', request.toWire());

  @override
  Future<void> hide() => _channel.invokeMethod<void>('hide');
}
