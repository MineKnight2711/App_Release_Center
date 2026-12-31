import 'dart:io';

import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/controllers/home_controller.dart';
import 'package:app_management_center/app/data/release_center_connect.dart';
import 'package:app_management_center/app/models/auth_models.dart';
import 'package:app_management_center/app/models/ch_play_project.dart';
import 'package:app_management_center/app/models/release_fastlane_lane.dart';
import 'package:app_management_center/app/models/release_project.dart';
import 'package:app_management_center/app/models/release_script.dart';
import 'package:app_management_center/app/modules/git_manager/controllers/git_manager_controller.dart';
import 'package:app_management_center/app/modules/git_manager/services/git_catalog_store.dart';
import 'package:app_management_center/app/modules/git_manager/views/git_manager_view.dart';
import 'package:app_management_center/app/services/android_cicd_clone_service.dart';
import 'package:app_management_center/app/services/android_keystore_generation_service.dart';
import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/services/app_store_credential_store_service.dart';
import 'package:app_management_center/app/services/app_store_project_inspector_service.dart';
import 'package:app_management_center/app/services/app_store_version_check_service.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:app_management_center/app/services/ch_play_credential_store_service.dart';
import 'package:app_management_center/app/services/ch_play_project_inspector_service.dart';
import 'package:app_management_center/app/services/ch_play_version_check_service.dart';
import 'package:app_management_center/app/services/cicd_dependency_doctor_service.dart';
import 'package:app_management_center/app/services/cicd_dependency_installer_service.dart';
import 'package:app_management_center/app/services/command_notification_service.dart';
import 'package:app_management_center/app/services/gemini_env_service.dart';
import 'package:app_management_center/app/services/git_inspector_service.dart';
import 'package:app_management_center/app/services/google_drive_credential_store_service.dart';
import 'package:app_management_center/app/services/google_drive_release_upload_service.dart';
import 'package:app_management_center/app/services/ios_release_workflow_service.dart';
import 'package:app_management_center/app/services/mobile_control_credential_store_service.dart';
import 'package:app_management_center/app/services/notification_credential_store_service.dart';
import 'package:app_management_center/app/services/pro_subscription_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/release_apk_artifact_service.dart';
import 'package:app_management_center/app/services/release_installer_artifact_service.dart';
import 'package:app_management_center/app/services/release_note_generation_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/services/remote_control_service.dart';
import 'package:app_management_center/app/services/remote_ios_release_service.dart';
import 'package:app_management_center/app/services/resource_catalog_crypto_service.dart';
import 'package:app_management_center/app/services/resource_catalog_excel_service.dart';
import 'package:app_management_center/app/services/resource_catalog_password_store_service.dart';
import 'package:app_management_center/app/services/script_catalog_service.dart';
import 'package:app_management_center/app/services/telegram_credential_store_service.dart';
import 'package:app_management_center/app/services/telegram_release_notification_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/views/home_view.dart';
import 'package:app_management_center/app/views/mobile_control_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecureStore implements SecureKeyValueStore {
  final values = <String, String>{};
  @override
  Future<String?> read({required String key}) async => values[key];
  @override
  Future<void> write({required String key, required String value}) async =>
      values[key] = value;
  @override
  Future<void> delete({required String key}) async => values.remove(key);
}

class _NoopNotifClient implements NotificationHttpClient {
  @override
  Future<NotificationHttpResponse> deleteJson(
    String url, {
    Map<String, String> headers = const {},
  }) async => const NotificationHttpResponse(statusCode: 200, body: {});

  @override
  Future<NotificationHttpResponse> getJson(
    String url, {
    Map<String, String> headers = const {},
  }) async =>
      const NotificationHttpResponse(statusCode: 200, body: {'devices': []});

  @override
  Future<NotificationHttpResponse> postJson(
    String url,
    Map<String, Object?> body, {
    Map<String, String> headers = const {},
  }) async => const NotificationHttpResponse(statusCode: 200, body: {});
}

class _NoopTelegramClient implements TelegramHttpClient {
  @override
  Future<TelegramHttpResponse> postJson(
    Uri url,
    Map<String, Object?> body,
  ) async => const TelegramHttpResponse(statusCode: 200, body: {'ok': true});

  @override
  Future<TelegramHttpResponse> postMultipartFile(
    Uri url, {
    required Map<String, String> fields,
    required String fileField,
    required File file,
    required String fileName,
    required String contentType,
  }) async => const TelegramHttpResponse(statusCode: 200, body: {'ok': true});
}

class _NoopInstallerExecutor implements ReleaseInstallerBuildExecutor {
  @override
  Future<int> buildWindowsRelease(ReleaseProject project) async => 0;

  @override
  Future<int> packageWindowsInstaller({
    required ReleaseProject project,
    required String versionName,
  }) async => 0;
}

CurrentUserProfile _userProfile(String email) {
  return CurrentUserProfile(
    uid: 'uid-$email',
    email: email,
    displayName: email.split('@').first,
    teamId: 'team-1',
    teamName: 'AMC',
    role: TeamRole.admin,
    sessionExpiresAt: DateTime.utc(2030, 1, 1),
  );
}

Future<
  ({
    HomeController home,
    ThemeService theme,
    AppShellController shell,
    Directory root,
    Directory projectDir,
  })
>
_mountHomeHarness() async {
  final root = await Directory.systemTemp.createTemp('amc_pro_basic_');
  final projectDir = await Directory(
    '${root.path}${Platform.pathSeparator}demo_app',
  ).create();
  final secure = _MemSecureStore();
  final store = Get.put(await ProjectStoreService().init());
  final theme = Get.put(await ThemeService().init());
  Get.put(await AppSettingsService().init());
  final catalog = Get.put(ScriptCatalogService());
  final cloner = Get.put(AndroidCicdCloneService());
  final keystores = Get.put(AndroidKeystoreGenerationService());
  final doctor = Get.put(CiCdDependencyDoctorService());
  final installer = Get.put(CiCdDependencyInstallerService());
  final connect = Get.put(ReleaseCenterConnect());
  final geminiEnv = Get.put(GeminiEnvService(rootDirectory: root));
  final notifCreds = Get.put(
    NotificationCredentialStoreService(secureStore: secure),
  );
  final notifications = Get.put(
    CommandNotificationService(
      store: store,
      credentialStore: notifCreds,
      httpClient: _NoopNotifClient(),
    ),
  );
  final runner = Get.put(
    ReleaseRunnerService(notificationService: notifications),
  );
  final tgCreds = Get.put(TelegramCredentialStoreService(secureStore: secure));
  final tgNotifs = Get.put(
    TelegramReleaseNotificationService(
      store: store,
      credentialStore: tgCreds,
      httpClient: _NoopTelegramClient(),
    ),
  );
  final gdriveCreds = Get.put(
    GoogleDriveCredentialStoreService(secureStore: secure),
  );
  final gdriveUploads = Get.put(
    GoogleDriveReleaseUploadService(store: store, credentialStore: gdriveCreds),
  );
  final apkArtifacts = Get.put(
    ReleaseApkArtifactService(
      buildExecutor: RunnerReleaseApkBuildExecutor(runner),
    ),
  );
  final installerArtifacts = Get.put(
    ReleaseInstallerArtifactService(
      buildExecutor: _NoopInstallerExecutor(),
      isWindows: () => true,
    ),
  );
  Get.put(
    await RemoteControlService(
      store: store,
      catalog: catalog,
      runner: runner,
      connect: connect,
      credentialStore: notifCreds,
      mobileCredentialStore: MobileControlCredentialStoreService(
        secureStore: secure,
      ),
    ).init(),
  );
  final chPlayInspector = Get.put(ChPlayProjectInspectorService());
  final chPlayCreds = Get.put(
    ChPlayCredentialStoreService(secureStore: secure),
  );
  final chPlayCheck = Get.put(
    ChPlayVersionCheckService(inspector: chPlayInspector, runner: runner),
  );
  final appStoreInspector = Get.put(AppStoreProjectInspectorService());
  final appStoreCreds = Get.put(
    AppStoreCredentialStoreService(secureStore: secure),
  );
  final appStoreCheck = Get.put(
    AppStoreVersionCheckService(inspector: appStoreInspector, runner: runner),
  );
  final resPasswords = Get.put(
    ResourceCatalogPasswordStoreService(secureStore: secure),
  );
  final resCrypto = Get.put(ResourceCatalogCryptoService(env: geminiEnv));
  final resExcel = Get.put(
    ResourceCatalogExcelService(
      crypto: resCrypto,
      passwordStore: resPasswords,
    ),
  );
  Get.put(GitInspectorService());
  final auth = Get.put(AuthService(sessionStore: store));
  auth.profile.value = _userProfile('dattommy@vipmail.com');
  Get.put(await ProSubscriptionService(auth: auth, theme: theme).init());

  final shell = Get.put(AppShellController(store: store));
  final home = Get.put(
    HomeController(
      store: store,
      catalog: catalog,
      androidCicdCloner: cloner,
      androidKeystores: keystores,
      runner: runner,
      connect: connect,
      notifications: notifications,
      geminiEnv: geminiEnv,
      releaseNotesGenerator: ReleaseNoteGenerationService(),
      releaseApkArtifacts: apkArtifacts,
      releaseInstallerArtifacts: installerArtifacts,
      telegramReleaseNotifications: tgNotifs,
      googleDriveReleaseUploads: gdriveUploads,
      chPlayInspector: chPlayInspector,
      chPlayCredentialStore: chPlayCreds,
      chPlayVersionChecker: chPlayCheck,
      appStoreInspector: appStoreInspector,
      appStoreCredentialStore: appStoreCreds,
      appStoreVersionChecker: appStoreCheck,
      iosRelease: IosReleaseWorkflowService(
        runner: runner,
        credentials: appStoreCreds.read,
        root: Directory('${root.path}/ios_history'),
        isMacOS: () => false,
      ),
      remoteIosRelease: RemoteIosReleaseService(
        store: store,
        connect: connect,
        credentials: appStoreCreds.read,
        secureStore: secure,
      ),
      resourceCatalogPasswords: resPasswords,
      resourceCatalogExcel: resExcel,
      cicdDoctor: doctor,
      cicdInstaller: installer,
    ),
  );
  return (
    home: home,
    theme: theme,
    shell: shell,
    root: root,
    projectDir: projectDir,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
  });

  tearDown(() {
    Get.reset();
    AppCyberTheme.activate(AppThemeChoice.console);
  });

  group('Pro Basic Pro Gating & Preview', () {
    test(
      'gates both Pro Basic variants for Free users, supports 30s preview, and unlocks for Pro',
      () async {
        final store = await ProjectStoreService().init();
        final theme = await ThemeService().init();
        final auth = AuthService(sessionStore: store);
        auth.profile.value = _userProfile('free.user@test.invalid');
        final pro = await ProSubscriptionService(
          auth: auth,
          theme: theme,
        ).init();

        expect(AppThemeChoice.proBasicLight.isPro, isTrue);
        expect(AppThemeChoice.proBasicDark.isPro, isTrue);
        expect(pro.canUseTheme(AppThemeChoice.proBasicLight), isFalse);
        expect(pro.canUseTheme(AppThemeChoice.proBasicDark), isFalse);

        await pro.startPreview(AppThemeChoice.proBasicLight);
        expect(theme.choice.value, AppThemeChoice.proBasicLight);
        expect(pro.canUseTheme(AppThemeChoice.proBasicLight), isTrue);
        expect(AppCyberTheme.isProBasic, isTrue);

        pro.stopPreview();
        await Future<void>.delayed(Duration.zero);
        expect(theme.choice.value, AppThemeChoice.console);
        expect(AppCyberTheme.isProBasic, isFalse);

        // Founder unlocks both Light & Dark directly
        auth.profile.value = _userProfile('dattommy@vipmail.com');
        expect(pro.isPro, isTrue);
        expect(pro.canUseTheme(AppThemeChoice.proBasicLight), isTrue);
        expect(pro.canUseTheme(AppThemeChoice.proBasicDark), isTrue);
      },
    );
  });

  group('Pro Basic Main Workspace, Tools Hub & Settings', () {
    testWidgets(
      'switches cleanly between Console, Pro Basic Light and Pro Basic Dark without breaking old UI',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final ctx = (await tester.runAsync(_mountHomeHarness))!;
        addTearDown(() async {
          if (ctx.root.existsSync()) {
            ctx.root.deleteSync(recursive: true);
          }
        });

        ctx.home.project.value = ReleaseProject(
          path: ctx.projectDir.path,
          pubspecVersion: '1.4.2+42',
          hasLegacyDistributionPrompt: false,
          hasPlayReleaseTools: true,
          scripts: [
            ReleaseScript(
              path: '${ctx.projectDir.path}/auto/deploy.sh',
              kind: ReleaseScriptKind.deploy,
            ),
          ],
          fastlaneLanes: const [
            ReleaseFastlaneLane(
              name: 'beta',
              platform: 'android',
              description: 'Upload beta build',
            ),
          ],
        );
        ctx.home.chPlayProjects.assignAll([
          ChPlayProject(
            id: 'play-1',
            path: ctx.projectDir.path,
            displayName: 'Demo App',
            applicationId: 'com.demo.app',
            track: 'production',
          ),
        ]);

        await tester.pumpWidget(
          Obx(() {
            final choice = ctx.theme.choice.value;
            return GetMaterialApp(
              theme: AppCyberTheme.themeData(choice),
              home: const HomeView(),
            );
          }),
        );
        await tester.pumpAndSettle();

        // Default theme (Console): classic top bar + battery progress bar present
        expect(find.byKey(const Key('shell-top-bar')), findsOneWidget);
        expect(find.byKey(const Key('global-command-progress')), findsOneWidget);
        expect(find.byKey(const Key('pro-basic-top-bar')), findsNothing);

        // Switch to Pro Basic Light
        await tester.runAsync(
          () => ctx.theme.setChoice(AppThemeChoice.proBasicLight),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pro-basic-top-bar')), findsOneWidget);
        expect(find.byKey(const Key('pro-basic-rail')), findsOneWidget);
        expect(
          find.byKey(const Key('pro-basic-projects-workspace')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('pro-basic-slim-console')), findsOneWidget);
        expect(find.byKey(const Key('global-command-progress')), findsNothing);
        expect(find.text('demo_app'), findsOneWidget);
        expect(find.text('com.demo.app'), findsOneWidget);
        expect(find.text('Deploy'), findsOneWidget);

        // Switch action tabs (Lanes & Tasks)
        await tester.tap(find.byKey(const Key('pro-basic-tab-lanes')));
        await tester.pumpAndSettle();
        expect(find.text('Beta'), findsOneWidget);

        await tester.tap(find.byKey(const Key('pro-basic-tab-tasks')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('tasks-open-git-manager')), findsOneWidget);

        // Open and close Slide-over Options Drawer
        expect(find.byKey(const Key('pro-basic-options-drawer')), findsNothing);
        await tester.tap(find.byKey(const Key('pro-basic-toggle-options')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('pro-basic-options-drawer')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('pro-basic-close-options')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pro-basic-options-drawer')), findsNothing);

        // Expand slim console drawer
        await tester.tap(find.byKey(const Key('pro-basic-console-toggle')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('clear-home-log')), findsOneWidget);

        // Switch to Tools Hub (Flat Directory)
        await tester.tap(find.byKey(const Key('rail-workspace-tools')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('tools-hub-view')), findsOneWidget);
        expect(
          find.byKey(const Key('tools-hub-card-gitManager')),
          findsOneWidget,
        );

        // Switch to Settings -> verifies auto-hidden Glass/Wallpaper & BASIC badges
        await tester.tap(find.byKey(const Key('rail-workspace-settings')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('app-settings-view')), findsOneWidget);
        expect(find.text('BASIC'), findsNWidgets(2));
        expect(find.byKey(const Key('quick-switch-glass-dark')), findsNothing);

        // Switch to Pro Basic Dark directly from Settings preview card
        await tester.tap(find.byKey(const Key('settings-theme-proBasicDark')));
        await tester.pumpAndSettle();
        expect(ctx.theme.choice.value, AppThemeChoice.proBasicDark);
        expect(AppCyberTheme.palette.brightness, Brightness.dark);
        expect(tester.takeException(), isNull);

        // Check narrow viewport (960x640) has zero overflow
        tester.view.physicalSize = const Size(960, 640);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Switch back to Console -> original UI restored 100%
        await tester.runAsync(
          () => ctx.theme.setChoice(AppThemeChoice.console),
        );
        await tester.pumpAndSettle();
        ctx.shell.showWorkspace(ShellWorkspace.projects);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('shell-top-bar')), findsOneWidget);
        expect(find.byKey(const Key('global-command-progress')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Pro Basic Git Manager & Mobile Control', () {
    testWidgets(
      'GitManagerView renders ultra-minimal flat layout in Pro Basic Light & Dark',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final store = GitCatalogStore(
          sourceRoot: '/nonexistent/source',
          readRemoteOrigin: (_) async => null,
        );
        final controller = GitManagerController(store: store);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppCyberTheme.themeData(AppThemeChoice.proBasicDark),
            home: GitManagerView(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('git-manager-view')), findsOneWidget);
        expect(find.byKey(const Key('git-pro-basic-workspace')), findsOneWidget);
        expect(
          find.byKey(const Key('git-pro-basic-filter-toggle')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('git-pro-basic-more-menu')), findsOneWidget);
        // Filter chips hidden by default in Pro Basic until toggled
        expect(find.byKey(const Key('git-filter-deployed')), findsNothing);
        await tester.tap(find.byKey(const Key('git-pro-basic-filter-toggle')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('git-filter-deployed')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'MobileControlView renders concise Pro Basic chrome without losing pairing controls',
      (tester) async {
        final theme = (await tester.runAsync(() async {
          final secure = _MemSecureStore();
          final store = Get.put(await ProjectStoreService().init());
          final theme = Get.put(await ThemeService().init());
          Get.put(await AppSettingsService().init());
          final catalog = Get.put(ScriptCatalogService());
          final runner = Get.put(ReleaseRunnerService());
          final connect = Get.put(ReleaseCenterConnect());
          final creds = Get.put(
            NotificationCredentialStoreService(secureStore: secure),
          );
          Get.put(
            await RemoteControlService(
              store: store,
              catalog: catalog,
              runner: runner,
              connect: connect,
              credentialStore: creds,
              mobileCredentialStore: MobileControlCredentialStoreService(
                secureStore: secure,
              ),
            ).init(),
          );
          await theme.setChoice(AppThemeChoice.proBasicLight);
          return theme;
        }))!;

        await tester.pumpWidget(
          Obx(() {
            final choice = theme.choice.value;
            return GetMaterialApp(
              theme: AppCyberTheme.themeData(choice),
              home: const MobileControlView(),
            );
          }),
        );
        await tester.pumpAndSettle();

        expect(find.text('AMC'), findsOneWidget);
        expect(find.text('Điều khiển release'), findsNothing);
        expect(find.text('Ghép điện thoại'), findsOneWidget);
        expect(find.text('Liên kết'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
