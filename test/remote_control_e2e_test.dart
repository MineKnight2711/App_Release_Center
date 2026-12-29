@Tags(['e2e'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/data/release_center_connect.dart';
import 'package:app_management_center/app/models/release_notification.dart';
import 'package:app_management_center/app/models/remote_control.dart';
import 'package:app_management_center/app/services/ch_play_credential_store_service.dart';
import 'package:app_management_center/app/services/mobile_control_credential_store_service.dart';
import 'package:app_management_center/app/services/notification_credential_store_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/services/remote_control_service.dart';
import 'package:app_management_center/app/services/remote_release_handler.dart';
import 'package:app_management_center/app/services/script_catalog_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app_management_center/app/modules/arf/catalog.dart';
import 'package:app_management_center/app/modules/arf/host.dart';
import 'relay_process.dart';

/// Drives the desktop agent and the phone against a real relay process.
///
/// Every other test in this repo stubs one side of the wire. This one runs the
/// actual Node relay, so a mismatch between what the phone sends and what the
/// relay accepts — a missing scope, a renamed field, a command landing in the
/// wrong lane — fails here and nowhere else.
void main() {
  const desktopToken = 'e2e-secret';
  RelayProcess? relay;

  // The relay is a separate Node project with its own dependencies. Where it
  // is not installed these tests have nothing to talk to, and skipping is
  // better than a red suite that says nothing about this code.
  final relayAvailable = RelayProcess.isAvailable();

  setUpAll(() async {
    if (!relayAvailable) return;
    relay = await RelayProcess.start(desktopToken: desktopToken);
  });

  tearDownAll(() async {
    await relay?.stop();
  });

  tearDown(Get.reset);

  final skipReason = relayAvailable
      ? null
      : 'Wrangler not installed: run npm install in serverless/notifications.';

  test(
    'release-only pairing routes catalog, preview and batch to the paired Mac',
    () async {
      final harness = await _Harness.create(relay!, scopes: ['arf']);
      await harness.desktop.setEnabled(true);
      await harness.waitForDesktopOnline();
      final send = harness.phone.arfControl;
      final apps = await send({'action': 'catalog'});
      final app = (apps['apps'] as List).single;
      expect(app['path'], isNull);
      final store = await send({
        'action': 'storeStatus',
        'appId': app['id'],
        'platform': 'android',
      });
      expect((store['tracks'] as List).single['track'], 'production');
      await harness.desktop.configureArf(gitApps: [app['id'] as String]);
      final review = await send({'action': 'gitInspect', 'appId': app['id']});
      expect(review['branch'], 'feature/demo');
      expect(review.containsKey('fingerprint'), false);
      final result = await send({
        'action': 'gitApply',
        'operation': 'prSwitch',
        'previewId': review['previewId'],
        'files': [0],
        'confirmGit': true,
        'stash': false,
      });
      expect(result['prUrl'], 'https://github.com/org/demo/pull/1');
      final preview = await send({
        'action': 'preview',
        'appId': app['id'],
        'platform': 'both',
      });
      expect(preview['next'], '1.0.1+2');
      final request = {
        'action': 'enqueue',
        'batchId': 'trial',
        'previews': [preview['id']],
        'uploadOnly': [preview['id']],
        'mode': 'test',
        'parallel': 1,
      };
      await send(request);
      await send(request);
      await harness.desktop.arf.drain();
      final history = await send({'action': 'history'});
      final job = (history['jobs'] as List).single;
      expect(job['status'], 'done');
      expect(job['version'], '1.0.1+2');
      expect(job['uploadOnly'], true);
      expect(job.containsKey('path'), false);
      await expectLater(
        harness.phone.enqueueShellCommand(
          command: 'echo no',
          workingDirectory: '/tmp',
        ),
        throwsA(isA<RemoteControlException>()),
      );
    },
    skip: skipReason,
  );

  test('a legacy phone cannot run retired machine commands', () async {
    final harness = await _Harness.create(
      relay!,
      scopes: ['run', 'power', 'unlock'],
    );
    final token = harness.phone.mobileSettings.value.deviceControlToken;
    for (final type in ['power', 'unlock']) {
      final response = await http.post(
        Uri.parse('${relay!.baseUrl}/mobile/commands'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'type': type,
          'targetDesktopId': harness.desktopId,
          'payload': {'action': 'lock', 'envelope': 'test'},
        }),
      );
      expect(response.statusCode, 400, reason: type);
    }
  }, skip: skipReason);

  test(
    'a queued machine action cannot reach a desktop after retirement',
    () async {
      final host = relay!;
      final harness = await _Harness.create(host, scopes: ['run']);
      final device = harness.phone.mobileSettings.value;
      const id = 'legacy-unlock-for-retirement-test';
      const createdAt = '2026-09-21T00:00:00.000Z';
      final document = jsonEncode({
        'commandId': id,
        'type': 'unlock',
        'lane': 'control',
        'status': 'queued',
        'createdByDeviceId': device.deviceId,
        'targetDesktopId': harness.desktopId,
        'createdAt': createdAt,
        'payload': {'envelope': 'legacy-test-data'},
      });
      String quote(String value) => "'${value.replaceAll("'", "''")}'";
      await host.executeLocalSql('''
      INSERT INTO remote_commands (command_id, status, lane, target_desktop_id, created_at, doc)
      VALUES ('$id', 'queued', 'control', ${quote(harness.desktopId)}, '$createdAt', ${quote(document)});
    ''');

      final queued = await _getJson(
        '${host.baseUrl}/desktop/control-commands?desktopId=${harness.desktopId}&waitMs=0',
        host.desktopToken,
      );
      expect(queued['commands'], isEmpty);
      final claim = await http.post(
        Uri.parse('${host.baseUrl}/desktop/commands/$id/claim'),
        headers: host.desktopHeaders,
        body: jsonEncode({'desktopId': harness.desktopId}),
      );
      expect(claim.statusCode, 409);
      final command = await harness.phone.fetchMobileCommand(id);
      expect(command.status, 'canceled');
      expect(command.payload, isEmpty);
    },
    skip: skipReason,
  );

  test('a phone runs a desktop release step and watches it land', () async {
    final harness = await _Harness.create(relay!, scopes: ['run']);
    final releases = _FakeReleases();
    harness.desktop.releaseHandler = releases;
    await harness.desktop.setEnabled(true);
    await harness.waitForDesktopOnline();
    await harness.phone.refreshMobileDesktopState();

    final overview = await harness.phone.releaseControl({'action': 'overview'});
    expect((overview['android']! as List).single, containsPair('path', 'C:/p'));

    final queued = await harness.phone.enqueueRelease({
      'platform': 'android',
      'action': 'prepare',
      'projectPath': 'C:/p',
      'track': 'internal',
    });
    releases.finish.complete();
    final finished = await harness.waitForCommand(
      queued.commandId,
      'completed',
    );

    expect(releases.calls.single, {
      'platform': 'android',
      'action': 'prepare',
      'projectPath': 'C:/p',
      'track': 'internal',
    });
    final run = (finished['result']! as Map)['androidRun'] as Map;
    expect(run['proposedVersion'], '1.0.1+2');
    // The Run tab keeps whatever it was showing.
    expect(harness.phone.activeMobileCommand.value, isNull);
  }, skip: skipReason);

  test('a phone stops a release and reads it while it runs', () async {
    final harness = await _Harness.create(relay!, scopes: ['run']);
    final releases = _FakeReleases();
    harness.desktop.releaseHandler = releases;
    await harness.desktop.setEnabled(true);
    await harness.waitForDesktopOnline();
    await harness.phone.refreshMobileDesktopState();

    final queued = await harness.phone.enqueueRelease({
      'platform': 'android',
      'action': 'start',
      'confirmProduction': true,
    });
    await harness.waitForCommand(queued.commandId, 'running');

    // The control lane answers while the release holds the release lane.
    final overview = await harness.phone.releaseControl({'action': 'overview'});
    expect(overview['androidBusy'], isTrue);

    await harness.phone.stopMobileCommand(queued.commandId);
    final stopped = await harness.waitForCommand(queued.commandId, 'canceled');
    expect(releases.canceled, ['android']);
    expect(stopped['status'], 'canceled');
  }, skip: skipReason);
}

class _Harness {
  _Harness({
    required this.desktop,
    required this.phone,
    required this.runner,
    required this.relay,
    required this.desktopId,
  });

  final RemoteControlService desktop;
  final RemoteControlService phone;
  final ReleaseRunnerService runner;
  final RelayProcess relay;
  final String desktopId;

  static var _sequence = 0;

  static Future<_Harness> create(
    RelayProcess relay, {
    required List<String> scopes,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final store = await ProjectStoreService().init();
    // A desktop id per test. Agents from earlier tests can still be inside a
    // long poll when the next one starts, and sharing an id would let them
    // claim each other's commands.
    final desktopId = 'e2e-desktop-${++_sequence}';
    await store.saveRemoteControlSettings(
      RemoteControlSettings(
        desktopId: desktopId,
        allowArf: scopes.contains('arf'),
      ),
    );
    await store.saveNotificationSettings(
      const ReleaseNotificationSettings().copyWith(
        endpointBaseUrl: relay.baseUrl,
      ),
    );

    final desktopCredentials = NotificationCredentialStoreService(
      secureStore: _MemorySecureKeyValueStore(),
    );
    await desktopCredentials.saveApiToken(relay.desktopToken);

    final runner = ReleaseRunnerService();

    ArfHost? host;
    if (scopes.contains('arf')) {
      final dir = await Directory.systemTemp.createTemp('amc-arf-e2e');
      addTearDown(() => dir.delete(recursive: true));
      host = ArfHost(
        storage: File('${dir.path}/jobs.json'),
        runner: runner,
        settings: () => store.remoteControlSettings,
        catalog: () => [
          ArfApp(dir.path, 'Demo', package: 'demo.android', bundle: 'demo.ios'),
        ],
        execute: (input) async* {
          if (input['action'] == 'storeStatus') {
            yield {
              'store': {
                'tracks': [
                  {'track': 'production', 'releases': []},
                ],
              },
            };
          } else if (input['action'] == 'gitInspect') {
            yield {
              'git': {
                'branch': 'feature/demo',
                'fingerprint': 'secret',
                'files': [
                  {'file': 'example', 'status': 'M', 'selectable': true},
                ],
              },
            };
          } else if (input['action'] == 'gitApply') {
            expect(input['fingerprint'], 'secret');
            expect(input['operation'], 'prSwitch');
            yield {
              'steps': ['PR'],
              'prUrl': 'https://github.com/org/demo/pull/1',
            };
          } else if (input['action'] == 'preview') {
            yield {
              'preview': {
                'next': '1.0.1+2',
                'canUploadOnly': true,
                'testIssue': 'Chọn nhóm nội bộ.',
                'local': '1.0.0+1',
                'locks': ['demo'],
                'problems': [],
                'checkedAt': DateTime.now().toIso8601String(),
              },
            };
          } else {
            for (final job in input['jobs']) {
              yield {'id': job['id'], 'status': 'done'};
            }
          }
        },
      );
    }
    final desktop = await RemoteControlService(
      arfOverride: host,
      store: store,
      catalog: ScriptCatalogService(),
      runner: runner,
      connect: ReleaseCenterConnect(),
      credentialStore: desktopCredentials,
      mobileCredentialStore: MobileControlCredentialStoreService(
        secureStore: _MemorySecureKeyValueStore(),
      ),
    ).init();

    // Pair a phone the way the desktop's Options screen does.
    final pairing = await _postJson('${relay.baseUrl}/pairings', {
      'source': 'desktop',
      'scopes': scopes,
      'desktopId': desktopId,
    }, relay.desktopHeaders);

    final phone = await RemoteControlService(
      store: store,
      catalog: ScriptCatalogService(),
      runner: ReleaseRunnerService(),
      connect: ReleaseCenterConnect(),
      credentialStore: NotificationCredentialStoreService(
        secureStore: _MemorySecureKeyValueStore(),
      ),
      mobileCredentialStore: MobileControlCredentialStoreService(
        secureStore: _MemorySecureKeyValueStore(),
      ),
    ).init();

    await phone.linkMobileDevice(
      endpointBaseUrl: relay.baseUrl,
      pairingCode: '${pairing['pairingCode']}',
      pairingId: '${pairing['pairingId']}',
      deviceName: 'E2E phone',
    );

    final harness = _Harness(
      desktop: desktop,
      phone: phone,
      runner: runner,
      relay: relay,
      desktopId: desktopId,
    );
    addTearDown(harness.dispose);
    return harness;
  }

  Future<void> dispose() async {
    await desktop.setEnabled(false);
    desktop.onClose();
    phone.onClose();
  }

  Future<void> waitForDesktopOnline() async {
    await _until(() async {
      final body = await _getJson(
        '${relay.baseUrl}/mobile/desktop-state',
        phone.mobileSettings.value.deviceControlToken,
      );
      final desktop = body['desktop'];
      return desktop is Map &&
          desktop['online'] == true &&
          desktop['desktopId'] == desktopId;
    }, what: 'desktop to report online');
  }

  /// Waits for the agent to pick the command up and finish it.
  Future<Map<String, Object?>> waitForCommand(
    String commandId,
    String status,
  ) async {
    Map<String, Object?>? command;
    await _until(() async {
      final body = await _getJson(
        '${relay.baseUrl}/mobile/commands/$commandId',
        phone.mobileSettings.value.deviceControlToken,
      );
      command = Map<String, Object?>.from(body['command'] as Map);
      return command!['status'] == status;
    }, what: 'command $commandId to reach $status');
    return command!;
  }

  Future<void> _until(
    Future<bool> Function() condition, {
    required String what,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw StateError('Timed out waiting for $what.');
  }
}

Future<Map<String, Object?>> _postJson(
  String url,
  Map<String, Object?> body,
  Map<String, String> headers,
) async {
  final response = await http.post(
    Uri.parse(url),
    headers: headers,
    body: jsonEncode(body),
  );
  if (response.statusCode >= 300) {
    throw StateError(
      'POST $url failed: ${response.statusCode} ${response.body}',
    );
  }
  return Map<String, Object?>.from(jsonDecode(response.body) as Map);
}

Future<Map<String, Object?>> _getJson(String url, String token) async {
  final response = await http.get(
    Uri.parse(url),
    headers: {'Authorization': 'Bearer $token'},
  );
  if (response.statusCode >= 300) {
    throw StateError(
      'GET $url failed: ${response.statusCode} ${response.body}',
    );
  }
  return Map<String, Object?>.from(jsonDecode(response.body) as Map);
}

class _MemorySecureKeyValueStore implements SecureKeyValueStore {
  final values = <String, String>{};

  @override
  Future<String?> read({required String key}) async => values[key];

  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

/// The desktop's release flows, standing in for the home controller.
class _FakeReleases implements RemoteReleaseHandler {
  final calls = <Map<String, Object?>>[];
  final canceled = <String>[];
  final finish = Completer<void>();
  bool _running = false;

  Map<String, Object?> get _run => {
    'id': 'r1',
    'projectPath': 'C:/p',
    'projectName': 'Demo',
    'track': 'internal',
    'currentVersion': '1.0.0+1',
    'proposedVersion': '1.0.1+2',
    'steps': const [],
    'createdAt': DateTime.now().toUtc().toIso8601String(),
  };

  @override
  Future<Map<String, Object?>> overview() async => {
    'android': [
      {
        'path': 'C:/p',
        'name': 'Demo',
        'applicationId': 'demo',
        'track': 'internal',
      },
    ],
    'ios': const [],
    'androidBusy': _running,
  };

  @override
  Future<Map<String, Object?>> iosProject(String projectId) async => const {};

  @override
  Future<Map<String, Object?>> run(Map<String, Object?> payload) async {
    calls.add(payload);
    _running = true;
    try {
      await finish.future;
    } finally {
      _running = false;
    }
    return {'androidRun': _run};
  }

  @override
  Map<String, Object?>? get live => _running ? {'androidRun': _run} : null;

  @override
  List<String>? get liveLog => null;

  @override
  Future<void> cancel(String platform) async {
    canceled.add(platform);
    if (!finish.isCompleted) finish.completeError(StateError('Đã hủy.'));
  }
}
