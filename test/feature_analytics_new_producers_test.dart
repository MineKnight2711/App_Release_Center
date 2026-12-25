import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/controllers/flowfin_controller.dart';
import 'package:app_management_center/app/controllers/home_controller.dart';
import 'package:app_management_center/app/controllers/remote_release_bridge.dart';
import 'package:app_management_center/app/models/app_store_project.dart';
import 'package:app_management_center/app/models/ch_play_project.dart';
import 'package:app_management_center/app/models/flowfin_models.dart';
import 'package:app_management_center/app/models/ios_release.dart';
import 'package:app_management_center/app/models/release_workflow.dart';
import 'package:app_management_center/app/modules/mail_cleaner/controllers/mail_cleaner_controller.dart';
import 'package:app_management_center/app/modules/mail_cleaner/models/mail_item.dart';
import 'package:app_management_center/app/modules/mail_cleaner/services/mail_cleaner_settings_store.dart';
import 'package:app_management_center/app/modules/mail_cleaner/services/mail_imap_service.dart';
import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/safe/controllers/safe_controller.dart';
import 'package:app_management_center/app/modules/safe/models/safe_item.dart';
import 'package:app_management_center/app/modules/safe/services/safe_vault.dart';
import 'package:app_management_center/app/services/ch_play_credential_store_service.dart';
import 'package:app_management_center/app/services/flowfin_api_client.dart';
import 'package:app_management_center/app/services/flowfin_credential_store_service.dart';
import 'package:app_management_center/app/services/ios_release_workflow_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/release_workflow_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'analytics_test_recorder.dart';

const _fastKdf = SafeKdfParams(memoryKiB: 64, iterations: 1, parallelism: 1);

class _MemorySecureStore implements SecureKeyValueStore {
  final values = <String, String>{};
  @override
  Future<String?> read({required String key}) async => values[key];
  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> delete({required String key}) async => values.remove(key);
}

class _FailingSaveVault extends SafeVault {
  _FailingSaveVault({required super.locate})
    : super(kdfParams: _fastKdf, deriveKey: deriveSafeKey);
  bool failOnSave = false;

  @override
  Future<void> save(SafeSession session, SafeContents contents) async {
    if (failOnSave) throw const SafeException('disk full');
    return super.save(session, contents);
  }
}

class _FakeMailImap extends MailImapService {
  Future<List<MailItem>> Function()? onScan;

  @override
  Future<void> disconnect() async {}

  @override
  Future<List<MailItem>> scanFolder({MailProgressCallback? onProgress}) async {
    if (onScan != null) return onScan!();
    return [MailItem(uid: 1, subject: 'Invoice', size: 1024)];
  }
}

class _StubIosReleaseService extends Fake implements IosReleaseWorkflowService {
  @override
  bool get canBuildHere => true;
  @override
  bool get usesLocalRunner => true;
  @override
  final current = Rxn<IosReleaseRun>();
  @override
  final history = <IosReleaseRun>[].obs;
  @override
  final busy = false.obs;
  @override
  final liveLog = <String>[].obs;

  IosReleaseStatus nextContinueStatus = IosReleaseStatus.processing;
  bool throwOnContinue = false;
  bool cancelTriggered = false;

  @override
  Future<IosReleaseSettings> readSettings(AppStoreProject project) async =>
      const IosReleaseSettings();

  @override
  Future<void> load([AppStoreProject? project]) async {}

  @override
  Future<IosReleaseRun> prepare({
    required AppStoreProject project,
    required IosReleaseSettings settings,
    String? version,
    IosStoreBuild? existingBuild,
  }) async {
    final run = IosReleaseRun(
      id: 'ios-run-1',
      project: project,
      settings: settings,
      version: version ?? '1.0.0',
      buildNumber: 1,
      directory: '/tmp/ios-run-1',
      commit: 'abc1234',
      dirty: false,
      status: IosReleaseStatus.ready,
      createdAt: DateTime(2026, 1, 1),
    );
    history.assignAll([run]);
    current.value = run;
    return run;
  }

  @override
  Future<void> continueToTestFlight(IosReleaseRun run) async {
    if (throwOnContinue) throw StateError('xcode failed');
    run.status = nextContinueStatus;
    history.assignAll([run]);
    current.value = run;
  }

  @override
  Future<void> upload(
    IosReleaseRun run, {
    bool retryAfterVerification = false,
  }) async {
    run.status = IosReleaseStatus.verificationRequired;
    history.assignAll([run]);
    current.value = run;
  }

  @override
  Future<void> refresh(IosReleaseRun run) async {}

  @override
  Future<void> cancel() async {
    cancelTriggered = true;
  }
}

class _StubReleaseWorkflowService extends Fake
    implements ReleaseWorkflowService {
  @override
  final currentRun = Rxn<ReleaseWorkflowRun>();
  @override
  final isPreparing = false.obs;
  @override
  bool get isRunning => false;
}

class _StubHomeController extends Fake implements HomeController {
  _StubHomeController({
    required this.chPlayList,
    required this.appStoreList,
    required this.stubIos,
  });

  final List<ChPlayProject> chPlayList;
  final List<AppStoreProject> appStoreList;
  final _StubIosReleaseService stubIos;
  final _workflow = _StubReleaseWorkflowService();

  late ReleaseWorkflowRun nextAndroidRun;
  bool throwOnStart = false;
  bool? lastTrackUsage;

  @override
  RxList<ChPlayProject> get chPlayProjects => chPlayList.obs;

  @override
  RxList<AppStoreProject> get appStoreProjects => appStoreList.obs;

  @override
  ReleaseWorkflowService get releaseWorkflow => _workflow;

  @override
  IosReleaseWorkflowService get iosRelease => stubIos;

  @override
  Future<ReleaseWorkflowRun> prepareAutomatedRelease(
    String track, {
    String? versionName,
    int? versionCode,
    bool? enableAutoHeal,
    ReleaseFixApprovalCallback? onApproveFixOverride,
  }) async {
    _workflow.currentRun.value = nextAndroidRun;
    return nextAndroidRun;
  }

  @override
  Future<ReleaseWorkflowRun> startAutomatedRelease({
    bool trackUsage = true,
  }) async {
    lastTrackUsage = trackUsage;
    if (throwOnStart) throw StateError('build crashed');
    _workflow.currentRun.value = nextAndroidRun;
    return nextAndroidRun;
  }

  @override
  Future<ReleaseWorkflowRun> retryAutomatedRelease({
    bool trackUsage = true,
  }) async {
    lastTrackUsage = trackUsage;
    _workflow.currentRun.value = nextAndroidRun;
    return nextAndroidRun;
  }

  @override
  Future<void> cancelAutomatedRelease() async {}
}

ReleaseWorkflowRun _androidRun({required ReleaseStepStatus status}) =>
    ReleaseWorkflowRun(
      id: 'run-1',
      projectPath: '/tmp/app',
      projectName: 'Demo',
      track: 'internal',
      currentBranch: 'main',
      currentVersion: '1.0.0+1',
      proposedVersion: '1.0.1+2',
      changedFiles: const [],
      supportsSplitBuildDeploy: true,
      createdAt: DateTime(2026, 1, 1),
      steps: [
        ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.deploy,
          label: 'Upload',
          status: status,
        ),
      ],
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
  });

  tearDown(Get.reset);

  group('Safe analytics tracking (safe.item_save)', () {
    test(
      'tracks editor save, bulk save, storage failure, and ignores locked writes',
      () async {
        final dir = await Directory.systemTemp.createTemp('amc-safe-analytics');
        addTearDown(() async {
          if (await dir.exists()) await dir.delete(recursive: true);
        });
        final vault = _FailingSaveVault(
          locate: () async => File(p.join(dir.path, 'safe.vault')),
        );
        final recorder = AnalyticsRecorder();
        final controller = SafeController(vault: vault, analytics: recorder);
        await controller.load();

        // Locked / uncreated safe produces no save events
        expect(
          await controller.put(controller.draft(SafeItemKind.note)),
          isFalse,
        );
        expect(recorder.events, isEmpty);

        // Create & open safe
        expect(
          await controller.create('secret-code-123', 'secret-code-123'),
          isTrue,
        );

        // Single item save -> editor / saved
        final item = controller
            .draft(SafeItemKind.password)
            .copyWith(title: 'DB');
        expect(await controller.put(item), isTrue);

        // Bulk import -> bulk / saved (single operation for multiple items)
        final b1 = controller.draft(SafeItemKind.apiKey).copyWith(title: 'K1');
        final b2 = controller.draft(SafeItemKind.apiKey).copyWith(title: 'K2');
        expect(await controller.putAll([b1, b2]), isTrue);

        // Storage failure -> failed / storage
        vault.failOnSave = true;
        expect(await controller.put(item.copyWith(title: 'DB2')), isFalse);

        expect(recorder.events, [
          {'name': 'started', 'feature': 'safe.item_save', 'source': 'editor'},
          {'name': 'completed', 'feature': 'safe.item_save', 'result': 'saved'},
          {'name': 'started', 'feature': 'safe.item_save', 'source': 'bulk'},
          {'name': 'completed', 'feature': 'safe.item_save', 'result': 'saved'},
          {'name': 'started', 'feature': 'safe.item_save', 'source': 'editor'},
          {'name': 'failed', 'feature': 'safe.item_save', 'result': 'storage'},
        ]);
        controller.dispose();
      },
    );
  });

  group('Mail Cleaner analytics tracking (mail.scan)', () {
    test(
      'tracks scan success, network failure, and cancellation on disconnect',
      () async {
        final imap = _FakeMailImap();
        final recorder = AnalyticsRecorder();
        final controller = MailCleanerController(
          imap: imap,
          settingsStore: MailCleanerSettingsStore(
            secureStore: _MemorySecureStore(),
          ),
          analytics: recorder,
        );

        // Success
        await controller.scan();

        // Network failure
        imap.onScan = () async => throw const SocketException('offline');
        await controller.scan();

        // Cancelled while scanning
        final pending = Completer<List<MailItem>>();
        imap.onScan = () => pending.future;
        final scanFuture = controller.scan();
        await controller.disconnect();
        pending.complete(const []);
        await scanFuture;

        expect(recorder.events, [
          {'name': 'started', 'feature': 'mail.scan', 'source': 'module'},
          {'name': 'completed', 'feature': 'mail.scan', 'result': 'succeeded'},
          {'name': 'started', 'feature': 'mail.scan', 'source': 'module'},
          {'name': 'failed', 'feature': 'mail.scan', 'result': 'network'},
          {'name': 'started', 'feature': 'mail.scan', 'source': 'module'},
          {'name': 'cancelled', 'feature': 'mail.scan', 'result': ''},
        ]);
        controller.dispose();
      },
    );
  });

  group('FlowFin analytics tracking (flowfin.import)', () {
    test(
      'tracks confirmImport success and failure without tracking missing batch',
      () async {
        var failConfirm = false;
        final httpClient = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/confirm')) {
            if (failConfirm) {
              return http.Response(
                jsonEncode({
                  'error': {'code': 'server_error', 'message': 'boom'},
                }),
                500,
                headers: {'content-type': 'application/json'},
              );
            }
            return http.Response(
              jsonEncode({'createdCount': 1}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({'items': []}),
            200,
            headers: {'content-type': 'application/json'},
          );
        });
        final credentials = FlowFinCredentialStoreService(
          secureStore: _MemorySecureStore(),
        );
        final api = FlowFinApiClient(
          credentialStore: credentials,
          httpClient: httpClient,
        );
        await credentials.saveSession(
          api.environment,
          FlowFinSession(
            accessToken: 'tok',
            accessTokenExpiresAt: DateTime.now().toUtc().add(
              const Duration(hours: 1),
            ),
            refreshToken: 'ref',
            refreshTokenExpiresAt: DateTime.now().toUtc().add(
              const Duration(days: 7),
            ),
            user: const FlowFinUser(
              id: 'u1',
              email: 'dat@flowfin.app',
              displayName: 'Dat',
              currency: 'VND',
              timezone: 'Asia/Ho_Chi_Minh',
              locale: 'vi',
            ),
          ),
        );
        await api.restoreSession();
        final store = await ProjectStoreService().init();
        final recorder = AnalyticsRecorder();
        final controller = FlowFinController(
          client: api,
          store: store,
          analytics: recorder,
        );

        const entry = FlowFinImportConfirmEntry(
          itemId: 'i1',
          transactionId: 'tx1',
          walletId: 'w1',
        );
        const batch = FlowFinImportBatch(
          id: 'b1',
          source: 'momo',
          status: 'ready',
          itemCount: 1,
          createdAt: '2026-01-01',
          lastError: '',
          items: [],
        );

        // No active batch -> no event
        expect(await controller.confirmImport([entry]), isNotNull);
        expect(recorder.events, isEmpty);

        // Success
        controller.activeImportBatch.value = batch;
        expect(await controller.confirmImport([entry]), isNull);

        // Network/API failure
        failConfirm = true;
        controller.activeImportBatch.value = batch;
        expect(await controller.confirmImport([entry]), isNotNull);

        expect(recorder.events, [
          {'name': 'started', 'feature': 'flowfin.import', 'source': 'bulk'},
          {'name': 'completed', 'feature': 'flowfin.import', 'result': 'saved'},
          {'name': 'started', 'feature': 'flowfin.import', 'source': 'bulk'},
          {'name': 'failed', 'feature': 'flowfin.import', 'result': 'network'},
        ]);
      },
    );
  });

  group('Remote Release analytics tracking (remote.release)', () {
    test(
      'tracks Android and iOS remote releases with outcomes and skips inspection polling',
      () async {
        const iosProject = AppStoreProject(
          id: 'ios-1',
          displayName: 'Demo iOS',
          path: '/tmp/app',
          bundleId: 'com.demo.ios',
        );
        final stubIos = _StubIosReleaseService();
        final home = _StubHomeController(
          chPlayList: const [],
          appStoreList: const [iosProject],
          stubIos: stubIos,
        );
        final recorder = AnalyticsRecorder();
        final bridge = RemoteReleaseBridge(home, analytics: recorder);

        // Android start -> warning
        home.nextAndroidRun = _androidRun(status: ReleaseStepStatus.warning);
        home.releaseWorkflow.currentRun.value = home.nextAndroidRun;
        await bridge.run({'platform': 'android', 'action': 'start'});
        expect(home.lastTrackUsage, isFalse);

        // Android retry -> failed
        home.nextAndroidRun = _androidRun(status: ReleaseStepStatus.failed);
        await bridge.run({'platform': 'android', 'action': 'retry'});

        // iOS prepare -> opened only (no action.started)
        await bridge.run({
          'platform': 'ios',
          'action': 'prepare',
          'projectId': 'ios-1',
        });
        expect(recorder.openedFeatures, ['remote.release']);

        // iOS refresh -> polling only (no action.started)
        await bridge.run({
          'platform': 'ios',
          'action': 'refresh',
          'projectId': 'ios-1',
          'runId': 'ios-run-1',
        });

        // iOS continue -> succeeded
        await bridge.run({
          'platform': 'ios',
          'action': 'continue',
          'projectId': 'ios-1',
          'runId': 'ios-run-1',
        });

        // iOS retryUpload -> verification_required
        await bridge.run({
          'platform': 'ios',
          'action': 'retryUpload',
          'projectId': 'ios-1',
          'runId': 'ios-run-1',
        });

        // iOS continue -> failed on exception
        stubIos.throwOnContinue = true;
        await expectLater(
          bridge.run({
            'platform': 'ios',
            'action': 'continue',
            'projectId': 'ios-1',
            'runId': 'ios-run-1',
          }),
          throwsStateError,
        );

        expect(recorder.events, [
          {'name': 'started', 'feature': 'remote.release', 'source': 'module'},
          {
            'name': 'completed',
            'feature': 'remote.release',
            'result': 'warning',
          },
          {'name': 'started', 'feature': 'remote.release', 'source': 'retry'},
          {
            'name': 'failed',
            'feature': 'remote.release',
            'result': 'workflow',
          },
          {'name': 'started', 'feature': 'remote.release', 'source': 'module'},
          {
            'name': 'completed',
            'feature': 'remote.release',
            'result': 'succeeded',
          },
          {'name': 'started', 'feature': 'remote.release', 'source': 'retry'},
          {
            'name': 'completed',
            'feature': 'remote.release',
            'result': 'verification_required',
          },
          {'name': 'started', 'feature': 'remote.release', 'source': 'module'},
          {
            'name': 'failed',
            'feature': 'remote.release',
            'result': 'workflow',
          },
        ]);
      },
    );
  });
}
