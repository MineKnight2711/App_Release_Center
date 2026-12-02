import 'package:app_management_center/app/data/release_center_connect.dart';
import 'package:app_management_center/app/models/release_notification.dart';
import 'package:app_management_center/app/models/remote_control.dart';
import 'package:app_management_center/app/services/mobile_control_credential_store_service.dart';
import 'package:app_management_center/app/services/notification_credential_store_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/services/remote_control_service.dart';
import 'package:app_management_center/app/services/script_catalog_service.dart';
import 'package:get/get.dart';

import 'ios_build_host_fakes.dart';

/// Answers one `appGuard` command the way the desktop's control lane would:
/// null for done, or the reason it failed.
typedef FakeRelayCommandHandler =
    Future<String?> Function(RemoteCommand command);

/// The relay's App Guard endpoints, in memory: what the Worker stores, what
/// the phone reads back, and what passes through it in either direction.
class FakeAppGuardRelay extends ReleaseCenterConnect {
  FakeAppGuardRelay({this.phoneId = 'phone-1', this.phoneName = 'Pixel'});

  final String phoneId;
  final String phoneName;

  /// What `POST mobile/app-guard` stored for the phone (keys, FCM token).
  Map<String, Object?>? appGuardKeys;

  /// The desktop as `GET mobile/desktop-state` returns it.
  Map<String, Object?>? desktop;

  /// Every body the relay was handed, to check nothing readable went by.
  final traffic = <Object?>[];
  final commands = <Map<String, Object?>>[];
  final alerts = <Map<String, Object?>>[];
  final _results = <String, Map<String, Object?>>{};

  FakeRelayCommandHandler? onCommand;

  /// The device id the relay stamps on queued commands.
  String commandDevice = 'phone-1';

  Response<T> _ok<T>(Map<String, Object?> body, [int status = 200]) =>
      Response<T>(statusCode: status, body: body as T);

  @override
  Future<Response<T>> post<T>(
    String? url,
    dynamic body, {
    String? contentType,
    Map<String, String>? headers,
    Map<String, dynamic>? query,
    Decoder<T>? decoder,
    Progress? uploadProgress,
  }) async {
    final map = Map<String, Object?>.from(body as Map);
    traffic.add(map);
    final path = url!;
    if (path.endsWith('/mobile/app-guard')) {
      final sign = map['signPublicKey'] as String? ?? '';
      appGuardKeys = sign.isEmpty ? null : map;
      return _ok({'appGuard': sign.isNotEmpty});
    }
    if (path.endsWith('/app-guard-alerts')) {
      final list = [
        for (final alert in map['alerts'] as List)
          Map<String, Object?>.from(alert as Map),
      ];
      alerts.addAll(list);
      return _ok({'sent': list.length});
    }
    if (path.endsWith('/mobile/commands')) {
      final id = 'c${commands.length + 1}';
      final command = {
        'commandId': id,
        'type': map['type'],
        'targetDesktopId': map['targetDesktopId'],
        'createdByDeviceId': commandDevice,
        'status': 'queued',
        'payload': map['payload'],
      };
      commands.add(command);
      final handler = onCommand;
      if (handler != null) {
        final error = await handler(RemoteCommand.fromJson(command));
        _results[id] = {
          ...command,
          'status': error == null ? 'completed' : 'failed',
          'error': ?error,
        };
      } else {
        _results[id] = command;
      }
      return _ok({'command': command}, 201);
    }
    return _ok({'error': 'unexpected $path'}, 404);
  }

  @override
  Future<Response<T>> get<T>(
    String url, {
    Map<String, String>? headers,
    String? contentType,
    Map<String, dynamic>? query,
    Decoder<T>? decoder,
  }) async {
    if (url.endsWith('/devices')) {
      return _ok({
        'devices': [
          {
            'id': phoneId,
            'displayName': phoneName,
            'scopes': ['run'],
            if (appGuardKeys != null)
              'appGuard': {
                'signPublicKey': appGuardKeys!['signPublicKey'],
                'boxPublicKey': appGuardKeys!['boxPublicKey'],
                'push': (appGuardKeys!['pushToken'] as String? ?? '')
                    .isNotEmpty,
              },
          },
        ],
      });
    }
    if (url.endsWith('/mobile/desktop-state')) {
      return _ok({'desktop': desktop});
    }
    final match = RegExp(r'/mobile/commands/([^/?]+)$').firstMatch(url);
    if (match != null) {
      return _ok({'command': _results[match.group(1)]});
    }
    return _ok({'error': 'unexpected $url'}, 404);
  }

  /// Publishes a heartbeat's `appGuard` part as the phone will read it.
  void heartbeat(String desktopId, Map<String, Object?>? appGuard) {
    traffic.add(appGuard);
    desktop = {
      'desktopId': desktopId,
      'displayName': 'PC',
      'online': true,
      'state': {'appGuard': ?appGuard},
    };
  }
}

/// A desktop agent and a linked phone on [relay], sharing one preferences
/// store as two apps on two machines would not, which costs nothing here:
/// each reads its own keys.
Future<({RemoteControlService desktop, RemoteControlService phone})>
appGuardRemotes(
  FakeAppGuardRelay relay,
  ProjectStoreService store, {
  String desktopId = 'pc',
}) async {
  await store.saveNotificationSettings(
    const ReleaseNotificationSettings(
      endpointBaseUrl: 'https://relay.test/api',
    ),
  );
  await store.saveRemoteControlSettings(
    RemoteControlSettings(enabled: true, desktopId: desktopId),
  );
  await store.saveMobileControlSettings(
    MobileControlSettings(
      endpointBaseUrl: 'https://relay.test/api',
      deviceId: relay.phoneId,
    ),
  );
  final tokens = MobileControlCredentialStoreService(
    secureStore: MemorySecureStore(),
  );
  await tokens.saveControlToken('phone-token');
  RemoteControlService make() => RemoteControlService(
    store: store,
    catalog: ScriptCatalogService(),
    runner: ReleaseRunnerService(),
    connect: relay,
    credentialStore: NotificationCredentialStoreService(
      secureStore: MemorySecureStore(),
    ),
    mobileCredentialStore: tokens,
  );
  return (desktop: await make().init(), phone: await make().init());
}
