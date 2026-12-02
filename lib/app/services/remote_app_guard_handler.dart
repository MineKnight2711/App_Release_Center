import 'package:app_management_center/app/models/remote_control.dart';

/// App Guard (Phase 2C) as the desktop agent reaches it: what the heartbeat
/// carries to trusted phones, and the phones' signed answers coming back.
///
/// Implemented by AppGuardRemoteBridge, registered once App Guard has
/// started. Null on a phone, and on a desktop without App Guard.
abstract interface class RemoteAppGuardHandler {
  /// The `appGuard` part of the heartbeat: the desktop's public key in the
  /// clear, everything else sealed per trusted phone. Null when App Guard
  /// has nothing to say.
  Future<Map<String, Object?>?> heartbeatState(String desktopId);

  /// Runs one `appGuard` command from the control lane. Returns the lines to
  /// log, or throws with the reason the phone should see.
  Future<List<String>> handleCommand(RemoteCommand command);
}

/// A phone the relay knows, with the App Guard keys it published.
class RelayAppGuardPhone {
  const RelayAppGuardPhone({
    required this.deviceId,
    required this.name,
    required this.signPublicKey,
    required this.boxPublicKey,
    required this.push,
  });

  final String deviceId;
  final String name;
  final String signPublicKey;
  final String boxPublicKey;

  /// The phone asked to be buzzed for alerts.
  final bool push;

  static RelayAppGuardPhone? fromDeviceJson(Map<String, Object?> json) {
    final guard = json['appGuard'];
    if (guard is! Map) return null;
    String text(Object? value) => value is String ? value.trim() : '';
    final phone = RelayAppGuardPhone(
      deviceId: text(json['id']),
      name: text(json['displayName']).isEmpty
          ? 'Điện thoại'
          : text(json['displayName']),
      signPublicKey: text(guard['signPublicKey']),
      boxPublicKey: text(guard['boxPublicKey']),
      push: guard['push'] == true,
    );
    if (phone.deviceId.isEmpty ||
        phone.signPublicKey.isEmpty ||
        phone.boxPublicKey.isEmpty) {
      return null;
    }
    return phone;
  }
}

/// One sealed alert for one phone, as the relay's push endpoint takes it.
class AppGuardRelayAlert {
  const AppGuardRelayAlert({
    required this.deviceId,
    required this.envelope,
    required this.tag,
  });

  final String deviceId;
  final String envelope;

  /// One notification per frozen app: a later alert replaces the earlier.
  final String tag;

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    'envelope': envelope,
    'tag': tag,
  };
}
