import 'package:app_management_center/app/models/release_notification.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('serializes linked notification devices', () {
    final linkedAt = DateTime.utc(2026, 7, 1, 4, 5);
    final lastSeenAt = DateTime.utc(2026, 7, 1, 4, 6);
    final device = LinkedNotificationDevice(
      id: 'phone-1',
      displayName: 'Pixel',
      platform: 'Android',
      browser: 'Chrome',
      linkedAt: linkedAt,
      lastSeenAt: lastSeenAt,
    );

    final loaded = LinkedNotificationDevice.fromJson(device.toJson());

    expect(loaded.id, 'phone-1');
    expect(loaded.label, 'Pixel');
    expect(loaded.detail, 'Android / Chrome');
    expect(loaded.linkedAt.toUtc(), linkedAt);
    expect(loaded.lastSeenAt?.toUtc(), lastSeenAt);
  });

  test('serializes notification settings', () {
    const settings = ReleaseNotificationSettings(
      enabled: true,
      endpointBaseUrl: 'https://example.com/api',
      selectedDeviceIds: ['phone-1', 'phone-2'],
    );

    final loaded = ReleaseNotificationSettings.fromJson(settings.toJson());

    expect(loaded.enabled, isTrue);
    expect(loaded.endpointBaseUrl, 'https://example.com/api');
    expect(loaded.selectedDeviceIds, ['phone-1', 'phone-2']);
  });
}
