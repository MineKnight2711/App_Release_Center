import 'dart:io';

import 'package:app_management_center/app/controllers/home_controller.dart';
import 'package:app_management_center/app/data/release_center_connect.dart';
import 'package:app_management_center/app/models/app_store_credentials.dart';
import 'package:app_management_center/app/models/app_store_project.dart';
import 'package:app_management_center/app/models/release_project.dart';
import 'package:app_management_center/app/services/android_cicd_clone_service.dart';
import 'package:app_management_center/app/services/android_keystore_generation_service.dart';
import 'package:app_management_center/app/services/app_store_credential_store_service.dart';
import 'package:app_management_center/app/services/app_store_project_inspector_service.dart';
import 'package:app_management_center/app/services/app_store_version_check_service.dart';
import 'package:app_management_center/app/services/ch_play_credential_store_service.dart';
import 'package:app_management_center/app/services/ch_play_project_inspector_service.dart';
import 'package:app_management_center/app/services/ch_play_version_check_service.dart';
import 'package:app_management_center/app/services/command_notification_service.dart';
import 'package:app_management_center/app/services/gemini_env_service.dart';
import 'package:app_management_center/app/services/google_drive_credential_store_service.dart';
import 'package:app_management_center/app/services/google_drive_release_upload_service.dart';
import 'package:app_management_center/app/services/notification_credential_store_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/release_apk_artifact_service.dart';
import 'package:app_management_center/app/services/release_installer_artifact_service.dart';
import 'package:app_management_center/app/services/release_note_generation_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/services/script_catalog_service.dart';
import 'package:app_management_center/app/services/telegram_credential_store_service.dart';
import 'package:app_management_center/app/services/telegram_release_notification_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

const _companyP8 = '''
-----BEGIN PRIVATE KEY-----
COMPANY_SHARED_P8_KEY_BODY
-----END PRIVATE KEY-----
''';

const _rotatedCompanyP8 = '''
-----BEGIN PRIVATE KEY-----
ROTATED_COMPANY_P8_KEY_BODY
-----END PRIVATE KEY-----
''';

const _independentP8 = '''
-----BEGIN PRIVATE KEY-----
INDEPENDENT_AUTOBIS_P8_KEY
-----END PRIVATE KEY-----
''';

void main() {
  group('AppStoreProject shared credential model & resolver', () {
    test('JSON round-trips sharedCredentialsProjectId and stays backward compatible', () {
      final legacy = AppStoreProject.fromJson({
        'id': 'aps_vnetrip',
        'path': '/work/vnetrip',
        'displayName': 'VNeTrip',
        'bundleId': 'vn.vnetrip.app',
        'hasSavedP8PrivateKey': true,
        'hasSavedKeyId': true,
        'hasSavedIssuerId': true,
      });
      expect(legacy.sharedCredentialsProjectId, isNull);
      expect(legacy.usesSharedCredentials, isFalse);
      expect(legacy.toJson().containsKey('sharedCredentialsProjectId'), isFalse);

      final linked = legacy.copyWith(
        id: 'aps_autobis',
        displayName: 'Autobis',
        sharedCredentialsProjectId: 'aps_vnetrip',
      );
      expect(linked.usesSharedCredentials, isTrue);
      expect(linked.toJson()['sharedCredentialsProjectId'], 'aps_vnetrip');

      final parsed = AppStoreProject.fromJson(linked.toJson());
      expect(parsed.sharedCredentialsProjectId, 'aps_vnetrip');
      expect(parsed.usesSharedCredentials, isTrue);

      final cleared = parsed.copyWith(clearSharedCredentialsProjectId: true);
      expect(cleared.sharedCredentialsProjectId, isNull);
      expect(cleared.usesSharedCredentials, isFalse);
    });

    test('resolveAppStoreCredentialOwnerId resolves links, flattens chains, and guards cycles/dangling links', () {
      const a = AppStoreProject(
        id: 'a',
        path: '/a',
        displayName: 'A',
        bundleId: 'com.a',
      );
      const b = AppStoreProject(
        id: 'b',
        path: '/b',
        displayName: 'B',
        bundleId: 'com.b',
        sharedCredentialsProjectId: 'a',
      );
      const c = AppStoreProject(
        id: 'c',
        path: '/c',
        displayName: 'C',
        bundleId: 'com.c',
        sharedCredentialsProjectId: 'b',
      );
      const dangling = AppStoreProject(
        id: 'd',
        path: '/d',
        displayName: 'D',
        bundleId: 'com.d',
        sharedCredentialsProjectId: 'missing',
      );
      const cyc1 = AppStoreProject(
        id: 'x',
        path: '/x',
        displayName: 'X',
        bundleId: 'com.x',
        sharedCredentialsProjectId: 'y',
      );
      const cyc2 = AppStoreProject(
        id: 'y',
        path: '/y',
        displayName: 'Y',
        bundleId: 'com.y',
        sharedCredentialsProjectId: 'x',
      );

      final all = [a, b, c, dangling, cyc1, cyc2];
      expect(resolveAppStoreCredentialOwnerId('a', all), 'a');
      expect(resolveAppStoreCredentialOwnerId('b', all), 'a');
      expect(resolveAppStoreCredentialOwnerId('c', all), 'a');
      expect(resolveAppStoreCredentialOwnerId('d', all), 'd');
      // Cycle terminates deterministically without infinite loop.
      expect(resolveAppStoreCredentialOwnerId('x', all), 'y');
    });
  });

  group('HomeController shared App Store P8 lifecycle', () {
    late Directory root;
    late _MemorySecureStore secureStore;
    late ProjectStoreService projectStore;
    late HomeController controller;
    late AppStoreProject vnetrip;
    late AppStoreProject autobis;
    late AppStoreProject appC;

    Future<HomeController> createController() async {
      final runner = ReleaseRunnerService();
      final notifications = CommandNotificationService(
        store: projectStore,
        credentialStore: NotificationCredentialStoreService(
          secureStore: _MemorySecureStore(),
        ),
        httpClient: _UnusedNotificationHttpClient(),
      );
      final appStoreInspector = AppStoreProjectInspectorService();
      final chPlayInspector = ChPlayProjectInspectorService();
      return HomeController(
        store: projectStore,
        catalog: ScriptCatalogService(),
        androidCicdCloner: AndroidCicdCloneService(),
        androidKeystores: AndroidKeystoreGenerationService(),
        runner: runner,
        connect: ReleaseCenterConnect(),
        notifications: notifications,
        geminiEnv: GeminiEnvService(rootDirectory: root),
        releaseNotesGenerator: ReleaseNoteGenerationService(),
        releaseApkArtifacts: ReleaseApkArtifactService(
          buildExecutor: RunnerReleaseApkBuildExecutor(runner),
        ),
        releaseInstallerArtifacts: ReleaseInstallerArtifactService(
          buildExecutor: _NoopInstallerBuildExecutor(),
        ),
        telegramReleaseNotifications: TelegramReleaseNotificationService(
          store: projectStore,
          credentialStore: TelegramCredentialStoreService(
            secureStore: _MemorySecureStore(),
          ),
          httpClient: _UnusedTelegramHttpClient(),
        ),
        googleDriveReleaseUploads: GoogleDriveReleaseUploadService(
          store: projectStore,
          credentialStore: GoogleDriveCredentialStoreService(
            secureStore: _MemorySecureStore(),
          ),
        ),
        chPlayInspector: chPlayInspector,
        chPlayCredentialStore: ChPlayCredentialStoreService(
          secureStore: _MemorySecureStore(),
        ),
        chPlayVersionChecker: ChPlayVersionCheckService(
          inspector: chPlayInspector,
          runner: runner,
        ),
        appStoreInspector: appStoreInspector,
        appStoreCredentialStore: AppStoreCredentialStoreService(
          secureStore: secureStore,
        ),
        appStoreVersionChecker: AppStoreVersionCheckService(
          inspector: appStoreInspector,
          runner: runner,
        ),
      );
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      root = await Directory.systemTemp.createTemp('amc_shared_p8_');
      secureStore = _MemorySecureStore();
      projectStore = ProjectStoreService();
      await projectStore.init();

      Future<String> makeProject(String name) async {
        final dir = await Directory(p.join(root.path, name)).create();
        await File(
          p.join(dir.path, 'pubspec.yaml'),
        ).writeAsString('name: $name\nversion: 1.0.0+1\n');
        return dir.path;
      }

      vnetrip = AppStoreProject(
        id: 'aps_vnetrip',
        path: await makeProject('vnetrip'),
        displayName: 'VNeTrip',
        bundleId: 'vn.vnetrip.app',
      );
      autobis = AppStoreProject(
        id: 'aps_autobis',
        path: await makeProject('autobis'),
        displayName: 'Autobis',
        bundleId: 'vn.autobis.app',
      );
      appC = AppStoreProject(
        id: 'aps_appc',
        path: await makeProject('appc'),
        displayName: 'App C',
        bundleId: 'vn.appc.app',
      );

      controller = await createController();
      await controller.saveAppStoreProject(vnetrip);
      await controller.saveAppStoreProject(autobis);
      await controller.saveAppStoreProject(appC);

      await controller.saveAppStoreCredentials(
        project: vnetrip,
        credentials: const AppStoreCredentials(
          p8PrivateKey: _companyP8,
          keyId: 'KEYVNETRIP',
          issuerId: 'issuer-company-1',
          teamId: 'TEAMCORP99',
          inHouse: false,
        ),
        saveSecurely: true,
      );
      vnetrip = controller.findAppStoreProjectById('aps_vnetrip')!;
    });

    tearDown(() async {
      controller.onClose();
      if (root.existsSync()) {
        await root.delete(recursive: true);
      }
    });

    test('1-click share links Autobis to VNeTrip without duplicating P8 and propagates live key updates', () async {
      final sources = controller.shareableAppStoreCredentialSourcesFor(autobis);
      expect(sources.map((p) => p.id), ['aps_vnetrip']);

      final linked = await controller.shareAppStoreCredentials(
        target: autobis,
        source: vnetrip,
        refreshAfterLink: false,
      );
      expect(linked.usesSharedCredentials, isTrue);
      expect(linked.sharedCredentialsProjectId, 'aps_vnetrip');
      expect(linked.hasSavedRequiredCredentials, isTrue);
      expect(linked.hasSavedTeamId, isTrue);
      expect(
        controller.sharedCredentialSourceFor(linked)?.id,
        'aps_vnetrip',
      );
      expect(
        controller.sharedCredentialDependentsOf('aps_vnetrip').map((p) => p.id),
        ['aps_autobis'],
      );
      // No duplicate private key stored under aps_autobis.
      expect(
        secureStore.values.keys.any((k) => k.contains('aps_autobis')),
        isFalse,
      );

      final autobisCreds = await controller.readAppStoreCredentials(
        'aps_autobis',
      );
      expect(autobisCreds.p8PrivateKey, _companyP8.trim());
      expect(autobisCreds.keyId, 'KEYVNETRIP');
      expect(autobisCreds.issuerId, 'issuer-company-1');
      expect(autobisCreds.teamId, 'TEAMCORP99');

      // Rotate key on VNeTrip -> Autobis receives updated key & metadata immediately.
      await controller.saveAppStoreCredentials(
        project: vnetrip,
        credentials: const AppStoreCredentials(
          p8PrivateKey: _rotatedCompanyP8,
          keyId: 'KEYNEW2026',
          issuerId: 'issuer-company-1',
          teamId: 'TEAMNEW88',
          inHouse: true,
        ),
        saveSecurely: true,
      );

      final updatedAutobisCreds = await controller.readAppStoreCredentials(
        'aps_autobis',
      );
      expect(updatedAutobisCreds.p8PrivateKey, _rotatedCompanyP8.trim());
      expect(updatedAutobisCreds.keyId, 'KEYNEW2026');
      expect(updatedAutobisCreds.teamId, 'TEAMNEW88');
      expect(updatedAutobisCreds.inHouse, isTrue);
      expect(
        controller.findAppStoreProjectById('aps_autobis')!.inHouse,
        isTrue,
      );
    });

    test('detaching or saving independent credentials on Autobis never mutates VNeTrip', () async {
      await controller.shareAppStoreCredentials(
        target: autobis,
        source: vnetrip,
        refreshAfterLink: false,
      );

      // Detach with copy keeps credentials independently on Autobis.
      final copied = await controller.detachSharedAppStoreCredentials(
        controller.findAppStoreProjectById('aps_autobis')!,
        keepCopy: true,
      );
      expect(copied.usesSharedCredentials, isFalse);
      expect(copied.hasSavedRequiredCredentials, isTrue);
      expect(
        (await controller.readAppStoreCredentials('aps_autobis')).keyId,
        'KEYVNETRIP',
      );

      // Re-link then save an independent key directly on Autobis.
      await controller.shareAppStoreCredentials(
        target: copied,
        source: vnetrip,
        refreshAfterLink: false,
      );
      await controller.saveAppStoreCredentials(
        project: controller.findAppStoreProjectById('aps_autobis')!,
        credentials: const AppStoreCredentials(
          p8PrivateKey: _independentP8,
          keyId: 'KEYAUTO01',
          issuerId: 'issuer-auto',
          teamId: 'TEAMAUTO',
        ),
        saveSecurely: true,
      );

      expect(
        controller.findAppStoreProjectById('aps_autobis')!.usesSharedCredentials,
        isFalse,
      );
      expect(
        (await controller.readAppStoreCredentials('aps_autobis')).keyId,
        'KEYAUTO01',
      );
      // VNeTrip remains completely untouched.
      expect(
        (await controller.readAppStoreCredentials('aps_vnetrip')).keyId,
        'KEYVNETRIP',
      );
      expect(
        (await controller.readAppStoreCredentials('aps_vnetrip')).p8PrivateKey,
        _companyP8.trim(),
      );
    });

    test('deleting VNeTrip promotes first dependent to new P8 owner and repoints other dependents', () async {
      await controller.shareAppStoreCredentials(
        target: autobis,
        source: vnetrip,
        refreshAfterLink: false,
      );
      await controller.shareAppStoreCredentials(
        target: appC,
        source: vnetrip,
        refreshAfterLink: false,
      );

      await controller.deleteAppStoreProject(
        controller.findAppStoreProjectById('aps_vnetrip')!,
      );

      expect(controller.findAppStoreProjectById('aps_vnetrip'), isNull);
      expect(
        secureStore.values.keys.any((k) => k.contains('aps_vnetrip')),
        isFalse,
      );

      // App C sorts before Autobis alphabetically ("App C" < "Autobis"), so App C is promoted!
      final promoted = controller.findAppStoreProjectById('aps_appc')!;
      final remaining = controller.findAppStoreProjectById('aps_autobis')!;
      expect(promoted.usesSharedCredentials, isFalse);
      expect(promoted.hasSavedRequiredCredentials, isTrue);
      expect(remaining.sharedCredentialsProjectId, 'aps_appc');
      expect(remaining.hasSavedRequiredCredentials, isTrue);

      // Both surviving apps still read the original company P8 credentials.
      expect(
        (await controller.readAppStoreCredentials('aps_appc')).keyId,
        'KEYVNETRIP',
      );
      expect(
        (await controller.readAppStoreCredentials('aps_autobis')).keyId,
        'KEYVNETRIP',
      );
      expect(
        (await controller.readAppStoreCredentials('aps_autobis')).p8PrivateKey,
        _companyP8.trim(),
      );
    });

    test('reloading persisted projects restores shared metadata and cleans dangling links', () async {
      await controller.shareAppStoreCredentials(
        target: autobis,
        source: vnetrip,
        refreshAfterLink: false,
      );
      // Inject a dangling link into persisted store.
      await projectStore.saveAppStoreProjects([
        ...projectStore.appStoreProjects,
        AppStoreProject(
          id: 'aps_dangling',
          path: p.join(root.path, 'dangling'),
          displayName: 'Dangling',
          bundleId: 'vn.dangling.app',
          sharedCredentialsProjectId: 'aps_gone',
        ),
      ]);

      final reloaded = await createController();
      addTearDown(reloaded.onClose);
      // Trigger onInit load via store read helper: wait for onInit or invoke directly.
      reloaded.onInit();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final reloadedAutobis = reloaded.findAppStoreProjectById('aps_autobis')!;
      expect(reloadedAutobis.sharedCredentialsProjectId, 'aps_vnetrip');
      expect(reloadedAutobis.hasSavedRequiredCredentials, isTrue);
      expect(
        (await reloaded.readAppStoreCredentials('aps_autobis')).keyId,
        'KEYVNETRIP',
      );

      final reloadedDangling = reloaded.findAppStoreProjectById(
        'aps_dangling',
      )!;
      expect(reloadedDangling.sharedCredentialsProjectId, isNull);
      expect(reloadedDangling.hasSavedRequiredCredentials, isFalse);
    });
  });
}

class _NoopInstallerBuildExecutor implements ReleaseInstallerBuildExecutor {
  @override
  Future<int> buildWindowsRelease(ReleaseProject project) async => 0;

  @override
  Future<int> packageWindowsInstaller({
    required ReleaseProject project,
    required String versionName,
  }) async => 0;
}

class _MemorySecureStore implements SecureKeyValueStore {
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

class _UnusedNotificationHttpClient implements NotificationHttpClient {
  @override
  Future<NotificationHttpResponse> deleteJson(
    String url, {
    Map<String, String> headers = const {},
  }) => throw UnimplementedError();

  @override
  Future<NotificationHttpResponse> getJson(
    String url, {
    Map<String, String> headers = const {},
  }) => throw UnimplementedError();

  @override
  Future<NotificationHttpResponse> postJson(
    String url,
    Map<String, Object?> body, {
    Map<String, String> headers = const {},
  }) => throw UnimplementedError();
}

class _UnusedTelegramHttpClient implements TelegramHttpClient {
  @override
  Future<TelegramHttpResponse> postJson(Uri url, Map<String, Object?> body) =>
      throw UnimplementedError();

  @override
  Future<TelegramHttpResponse> postMultipartFile(
    Uri url, {
    required Map<String, String> fields,
    required String fileField,
    required File file,
    required String fileName,
    required String contentType,
  }) => throw UnimplementedError();
}
