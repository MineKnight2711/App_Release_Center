/// How a release run ended, which decides the sound and buzz on the phone.
enum ReleasePushOutcome { succeeded, failed }

class LinkedNotificationDevice {
  const LinkedNotificationDevice({
    required this.id,
    required this.displayName,
    required this.platform,
    required this.browser,
    required this.linkedAt,
    this.lastSeenAt,
  });

  final String id;
  final String displayName;
  final String platform;
  final String browser;
  final DateTime linkedAt;
  final DateTime? lastSeenAt;

  String get label =>
      displayName.trim().isEmpty ? 'Điện thoại đã liên kết' : displayName;

  String get detail {
    final parts = [
      if (platform.trim().isNotEmpty) platform.trim(),
      if (browser.trim().isNotEmpty) browser.trim(),
    ];
    return parts.isEmpty ? 'Thiết bị Web Push' : parts.join(' / ');
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'displayName': displayName,
      'platform': platform,
      'browser': browser,
      'linkedAt': linkedAt.toUtc().toIso8601String(),
      'lastSeenAt': lastSeenAt?.toUtc().toIso8601String(),
    };
  }

  factory LinkedNotificationDevice.fromJson(Map<String, Object?> json) {
    return LinkedNotificationDevice(
      id: _string(json['id']),
      displayName: _string(json['displayName']),
      platform: _string(json['platform']),
      browser: _string(json['browser']),
      linkedAt:
          _date(json['linkedAt']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      lastSeenAt: _date(json['lastSeenAt']),
    );
  }
}

class ReleaseNotificationSettings {
  const ReleaseNotificationSettings({
    this.enabled = false,
    this.endpointBaseUrl = '',
    this.selectedDeviceIds = const [],
  });

  final bool enabled;
  final String endpointBaseUrl;
  final List<String> selectedDeviceIds;

  bool get hasEndpoint => endpointBaseUrl.trim().isNotEmpty;
  bool get hasSelectedDevices => selectedDeviceIds.isNotEmpty;

  ReleaseNotificationSettings copyWith({
    bool? enabled,
    String? endpointBaseUrl,
    List<String>? selectedDeviceIds,
  }) {
    return ReleaseNotificationSettings(
      enabled: enabled ?? this.enabled,
      endpointBaseUrl: endpointBaseUrl ?? this.endpointBaseUrl,
      selectedDeviceIds: selectedDeviceIds ?? this.selectedDeviceIds,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'enabled': enabled,
      'endpointBaseUrl': endpointBaseUrl,
      'selectedDeviceIds': selectedDeviceIds,
    };
  }

  factory ReleaseNotificationSettings.fromJson(Map<String, Object?> json) {
    return ReleaseNotificationSettings(
      enabled: json['enabled'] == true,
      endpointBaseUrl: _string(json['endpointBaseUrl']),
      selectedDeviceIds: _stringList(json['selectedDeviceIds']),
    );
  }
}

class NotificationPairingSession {
  const NotificationPairingSession({
    required this.pairingId,
    required this.pairingCode,
    required this.pairingUrl,
    required this.expiresAt,
  });

  final String pairingId;
  final String pairingCode;
  final String pairingUrl;
  final DateTime expiresAt;

  factory NotificationPairingSession.fromJson(Map<String, Object?> json) {
    return NotificationPairingSession(
      pairingId: _string(json['pairingId']),
      pairingCode: _string(json['pairingCode']),
      pairingUrl: _string(json['pairingUrl']),
      expiresAt: _date(json['expiresAt']) ?? DateTime.now(),
    );
  }
}

enum NotificationPairingStatus { pending, linked, expired }

class NotificationPairingPollResult {
  const NotificationPairingPollResult({
    required this.status,
    this.device,
    this.expiresAt,
  });

  final NotificationPairingStatus status;
  final LinkedNotificationDevice? device;
  final DateTime? expiresAt;

  factory NotificationPairingPollResult.fromJson(Map<String, Object?> json) {
    return NotificationPairingPollResult(
      status: NotificationPairingStatus.values.firstWhere(
        (value) => value.name == json['status'],
        orElse: () => NotificationPairingStatus.pending,
      ),
      device: json['device'] is Map<String, Object?>
          ? LinkedNotificationDevice.fromJson(
              json['device']! as Map<String, Object?>,
            )
          : null,
      expiresAt: _date(json['expiresAt']),
    );
  }
}

String _string(Object? value) => value?.toString() ?? '';

String? _optionalString(Object? value) {
  final stringValue = value?.toString();
  return stringValue == null || stringValue.isEmpty ? null : stringValue;
}

List<String> _stringList(Object? value) {
  if (value is! List) return const [];
  return value.map((entry) => entry.toString()).toList();
}

DateTime? _date(Object? value) {
  if (value is DateTime) return value;
  final stringValue = value?.toString();
  if (stringValue == null || stringValue.isEmpty) return null;
  return DateTime.tryParse(stringValue);
}

int? _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}
