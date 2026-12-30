import 'dart:async';
import 'dart:io';
import 'package:app_management_center/app/modules/analytics/analytics_transport.dart';
import 'package:app_management_center/app/modules/analytics/feature_analytics_service.dart';
import 'package:app_management_center/app/modules/gold_price/fuel_controller.dart';
import 'package:app_management_center/app/modules/gold_price/gold_controller.dart';
import 'package:app_management_center/app/modules/gold_price/gold_dialog.dart';
import 'package:app_management_center/app/modules/gold_price/gold_widget_service.dart';
import 'package:http/http.dart' as http;
import 'package:app_management_center/app/services/app_background_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app_management_center/app/config/backend_config.dart';
import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/controllers/flowfin_controller.dart';
import 'package:app_management_center/app/controllers/home_controller.dart';
import 'package:app_management_center/app/data/amc_api_client.dart';
import 'package:app_management_center/app/data/release_center_connect.dart';
import 'package:app_management_center/app/modules/bundle_check/services/app_bundle_project_source.dart';
import 'package:app_management_center/app/modules/bundle_check/services/bundle_check_service.dart';
import 'package:app_management_center/app/modules/bundle_check/services/bundle_check_store.dart';
import 'package:app_management_center/app/modules/bundle_check/telegram/telegram_intake_service.dart';
import 'package:app_management_center/app/modules/bundle_check/telegram/telegram_intake_store.dart';
import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/cli_agent_release_fix_provider.dart';
import 'package:app_management_center/app/modules/release_healer/services/gemini_release_fix_provider.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_auto_healer_service.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_error_ledger_store.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_workspace_guard.dart';
import 'package:app_management_center/app/services/android_cicd_clone_service.dart';
import 'package:app_management_center/app/services/android_keystore_generation_service.dart';
import 'package:app_management_center/app/services/api_monitor_service.dart';
import 'package:app_management_center/app/services/api_tool_repository_service.dart';
import 'package:app_management_center/app/services/api_tool_service.dart';
import 'package:app_management_center/app/services/app_store_credential_store_service.dart';
import 'package:app_management_center/app/services/app_store_project_inspector_service.dart';
import 'package:app_management_center/app/services/app_store_version_check_service.dart';
import 'package:app_management_center/app/services/app_lock_service.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:app_management_center/app/services/auth_token_store_service.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:app_management_center/app/services/ch_play_credential_store_service.dart';
import 'package:app_management_center/app/services/ch_play_project_inspector_service.dart';
import 'package:app_management_center/app/services/ch_play_version_check_service.dart';
import 'package:app_management_center/app/services/cicd_dependency_doctor_service.dart';
import 'package:app_management_center/app/services/cicd_dependency_installer_service.dart';
import 'package:app_management_center/app/services/command_notification_service.dart';
import 'package:app_management_center/app/services/flowfin_api_client.dart';
import 'package:app_management_center/app/services/flowfin_credential_store_service.dart';
import 'package:app_management_center/app/services/gemini_env_service.dart';
import 'package:app_management_center/app/services/git_inspector_service.dart';
import 'package:app_management_center/app/services/google_drive_credential_store_service.dart';
import 'package:app_management_center/app/services/google_drive_release_upload_service.dart';
import 'package:app_management_center/app/services/machine_power_service.dart';
import 'package:app_management_center/app/services/mobile_control_credential_store_service.dart';
import 'package:app_management_center/app/services/notification_credential_store_service.dart';
import 'package:app_management_center/app/services/pro_subscription_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/release_apk_artifact_service.dart';
import 'package:app_management_center/app/services/release_installer_artifact_service.dart';
import 'package:app_management_center/app/services/release_note_generation_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/services/release_workflow_service.dart';
import 'package:app_management_center/app/services/resource_catalog_crypto_service.dart';
import 'package:app_management_center/app/services/resource_catalog_excel_service.dart';
import 'package:app_management_center/app/services/resource_catalog_password_store_service.dart';
import 'package:app_management_center/app/services/remote_control_service.dart';
import 'package:app_management_center/app/services/script_catalog_service.dart';
import 'package:app_management_center/app/services/app_locale_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/services/window_chrome_service.dart';
import 'package:app_management_center/app/services/telegram_credential_store_service.dart';
import 'package:app_management_center/app/services/telegram_release_notification_service.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

class AppBinding extends Bindings {
  static Future<void> initServices({BackendConfig? backendConfig}) async {
    await Get.putAsync<ProjectStoreService>(
      () => ProjectStoreService().init(),
      permanent: true,
    );
    await Get.putAsync<ThemeService>(
      () => ThemeService().init(),
      permanent: true,
    );
    await Get.putAsync<AppSettingsService>(
      () => AppSettingsService().init(),
      permanent: true,
    );
    await Get.putAsync<AppLocaleService>(
      () => AppLocaleService().init(),
      permanent: true,
    );
    await Get.putAsync<WindowChromeService>(
      () => WindowChromeService(
        theme: Get.find<ThemeService>(),
        settings: Get.find<AppSettingsService>(),
      ).init(),
      permanent: true,
    );
    final tokenStore = Get.put<AuthTokenStoreService>(
      AuthTokenStoreService(),
      permanent: true,
    );
    final api = backendConfig == null
        ? null
        : Get.put<AmcApiClient>(
            AmcApiClient(
              baseUrl: backendConfig.apiBaseUrl,
              readToken: tokenStore.readToken,
            ),
            permanent: true,
          );
    final auth = await Get.putAsync<AuthService>(
      () => AuthService(
        sessionStore: Get.find<ProjectStoreService>(),
        backend: api == null
            ? null
            : AmcAuthBackend(api: api, tokenStore: tokenStore),
        teamDataSource: api == null ? null : AmcTeamDataSource(api),
      ).init(backendConfigured: api != null),
      permanent: true,
    );
    api?.onUnauthorized = () => unawaited(auth.handleSessionRejected());
    if (!isMacStoreBuild) {
      await Get.putAsync<ProSubscriptionService>(
        () => ProSubscriptionService(
          auth: auth,
          theme: Get.find<ThemeService>(),
          dataSource: api == null ? null : AmcProBillingDataSource(api),
        ).init(),
        permanent: true,
      );
    }
    if (api != null && (Platform.isWindows || Platform.isMacOS)) {
      final prefs = await SharedPreferences.getInstance();
      final fallbackHttp = http.Client();
      final goldRepository = Get.put<GoldRepository>(
        GoldRepository(api, prefs, directFallbackClient: fallbackHttp),
        permanent: true,
      );
      final fuelRepository = Get.put<FuelRepository>(
        FuelRepository(api, prefs, directFallbackClient: fallbackHttp),
        permanent: true,
      );
      Get.put<GoldWidgetService>(
        GoldWidgetService(
          repository: goldRepository,
          fuelRepository: fuelRepository,
          background: AppBackgroundService.shared,
          theme: Get.find<ThemeService>(),
          auth: auth,
          onOpenAssetDialog: (asset) {
            final context = Get.key.currentContext;
            if (context != null) {
              unawaited(showGoldPrices(context, initialAsset: asset));
            }
          },
        ),
        permanent: true,
      );
    }
    if (backendConfig != null &&
        (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      Get.put<FeatureAnalyticsService>(
        FeatureAnalyticsService(
          settings: Get.find<AppSettingsService>(),
          auth: auth,
          transport: AnalyticsTransport(
            baseUrl: backendConfig.apiBaseUrl,
            readToken: tokenStore.readToken,
          ),
        ).start(),
        permanent: true,
      );
    }
    Get.put<ScriptCatalogService>(ScriptCatalogService(), permanent: true);
    Get.put<ApiToolService>(
      ApiToolService(
        analytics: Get.isRegistered<FeatureAnalyticsService>()
            ? Get.find<FeatureAnalyticsService>()
            : null,
      ),
      permanent: true,
    );
    Get.put<ApiMonitorService>(ApiMonitorService(), permanent: true);
    await Get.putAsync<ApiToolRepositoryService>(
      () => ApiToolRepositoryService(
        localStore: Get.find<ProjectStoreService>(),
        auth: auth,
        teamDataSource: api == null ? null : AmcTeamApiToolDataSource(api),
      ).init(),
      permanent: true,
    );
    // FlowFin talks to its own Worker; it deliberately does not go through
    // this app's amc-api Worker or its notification relay.
    Get.put<FlowFinCredentialStoreService>(
      FlowFinCredentialStoreService(),
      permanent: true,
    );
    Get.put<FlowFinApiClient>(
      FlowFinApiClient(
        credentialStore: Get.find<FlowFinCredentialStoreService>(),
      )..settings = Get.find<ProjectStoreService>().flowFinSettings,
      permanent: true,
    );
    Get.put<AndroidCicdCloneService>(
      AndroidCicdCloneService(),
      permanent: true,
    );
    Get.put<AndroidKeystoreGenerationService>(
      AndroidKeystoreGenerationService(),
      permanent: true,
    );
    Get.put<GitInspectorService>(GitInspectorService(), permanent: true);
    Get.put<ReleaseCenterConnect>(ReleaseCenterConnect(), permanent: true);
    Get.put<GeminiEnvService>(GeminiEnvService(), permanent: true);
    Get.put<ReleaseNoteGenerationService>(
      ReleaseNoteGenerationService(
        quotaFallback: api == null ? null : WorkersAiReleaseNoteModel(api),
      ),
      permanent: true,
    );
    Get.put<TelegramCredentialStoreService>(
      TelegramCredentialStoreService(),
      permanent: true,
    );
    Get.put<TelegramReleaseNotificationService>(
      TelegramReleaseNotificationService(
        store: Get.find<ProjectStoreService>(),
        credentialStore: Get.find<TelegramCredentialStoreService>(),
        httpClient: DartTelegramHttpClient(),
      ),
      permanent: true,
    );
    Get.put<GoogleDriveCredentialStoreService>(
      GoogleDriveCredentialStoreService(),
      permanent: true,
    );
    Get.put<GoogleDriveReleaseUploadService>(
      GoogleDriveReleaseUploadService(
        store: Get.find<ProjectStoreService>(),
        credentialStore: Get.find<GoogleDriveCredentialStoreService>(),
      ),
      permanent: true,
    );
    Get.put<NotificationCredentialStoreService>(
      NotificationCredentialStoreService(),
      permanent: true,
    );
    Get.put<CommandNotificationService>(
      CommandNotificationService(
        store: Get.find<ProjectStoreService>(),
        credentialStore: Get.find<NotificationCredentialStoreService>(),
        httpClient: ReleaseCenterNotificationHttpClient(
          Get.find<ReleaseCenterConnect>(),
        ),
      ),
      permanent: true,
    );
    Get.put<ReleaseRunnerService>(
      ReleaseRunnerService(
        notificationService: Get.find<CommandNotificationService>(),
      ),
      permanent: true,
    );
    final ledgerStore = Get.put<ReleaseErrorLedgerStore>(
      ReleaseErrorLedgerStore(),
      permanent: true,
    );
    unawaited(ledgerStore.ensureLoaded());
    final workspaceGuard = ReleaseWorkspaceGuard();
    Get.put<ReleaseAutoHealerService>(
      ReleaseAutoHealerService(
        runner: Get.find<ReleaseRunnerService>(),
        ledger: ledgerStore,
        store: Get.find<ProjectStoreService>(),
        workspaceGuard: workspaceGuard,
        aiProviders: [
          GeminiReleaseFixProvider(geminiEnv: Get.find<GeminiEnvService>()),
          CliAgentReleaseFixProvider(
            kind: ReleaseAiFixProviderKind.claudeCli,
            workspaceGuard: workspaceGuard,
          ),
          CliAgentReleaseFixProvider(
            kind: ReleaseAiFixProviderKind.geminiCli,
            workspaceGuard: workspaceGuard,
          ),
          CliAgentReleaseFixProvider(
            kind: ReleaseAiFixProviderKind.codexCli,
            workspaceGuard: workspaceGuard,
          ),
        ],
      ),
      permanent: true,
    );
    Get.put<CiCdDependencyDoctorService>(
      CiCdDependencyDoctorService(),
      permanent: true,
    );
    Get.put<CiCdDependencyInstallerService>(
      const CiCdDependencyInstallerService(),
      permanent: true,
    );
    Get.put<ReleaseApkArtifactService>(
      ReleaseApkArtifactService(
        buildExecutor: RunnerReleaseApkBuildExecutor(
          Get.find<ReleaseRunnerService>(),
          autoHealer: Get.find<ReleaseAutoHealerService>(),
        ),
      ),
      permanent: true,
    );
    Get.put<ReleaseInstallerArtifactService>(
      ReleaseInstallerArtifactService(
        buildExecutor: RunnerReleaseInstallerBuildExecutor(
          Get.find<ReleaseRunnerService>(),
        ),
      ),
      permanent: true,
    );
    Get.put<ResourceCatalogPasswordStoreService>(
      ResourceCatalogPasswordStoreService(),
      permanent: true,
    );
    Get.put<ResourceCatalogCryptoService>(
      ResourceCatalogCryptoService(env: Get.find<GeminiEnvService>()),
      permanent: true,
    );
    Get.put<ResourceCatalogExcelService>(
      ResourceCatalogExcelService(
        crypto: Get.find<ResourceCatalogCryptoService>(),
        passwordStore: Get.find<ResourceCatalogPasswordStoreService>(),
      ),
      permanent: true,
    );
    Get.put<MachinePowerService>(MachinePowerService(), permanent: true);
    Get.put<MobileControlCredentialStoreService>(
      MobileControlCredentialStoreService(),
      permanent: true,
    );
    // Async because the control token now comes from secure storage, and the
    // phone decides between the pairing form and the console from it.
    await Get.putAsync<RemoteControlService>(
      () => RemoteControlService(
        store: Get.find<ProjectStoreService>(),
        catalog: Get.find<ScriptCatalogService>(),
        runner: Get.find<ReleaseRunnerService>(),
        connect: Get.find<ReleaseCenterConnect>(),
        credentialStore: Get.find<NotificationCredentialStoreService>(),
        mobileCredentialStore: Get.find<MobileControlCredentialStoreService>(),
        releaseHealer: Get.find<ReleaseAutoHealerService>(),
      ).init(),
      permanent: true,
    );
    // Phone only. The desktop sits behind the Windows sign-in and the team
    // sign-in gate already, so a second biometric prompt there would guard nothing
    // that is not guarded; the phone has no gate of its own at all.
    if (Platform.isAndroid || Platform.isIOS) {
      await Get.putAsync<AppLockService>(
        () => AppLockService(
          store: Get.find<ProjectStoreService>(),
          authenticator: LocalAuthBiometricAuthenticator(),
        ).init(),
        permanent: true,
      );
      try {
        await SecureKeyValueStore.platform().delete(
          key: 'remote_unlock.saved_windows_password',
        );
        await Get.find<ProjectStoreService>().clearRetiredRemoteUnlockSession();
      } catch (_) {
        // Secure storage may be unavailable until the phone has been unlocked.
        // Retry at the next launch without blocking release features.
      }
    }
    Get.put<ChPlayProjectInspectorService>(
      ChPlayProjectInspectorService(),
      permanent: true,
    );
    Get.put<ChPlayCredentialStoreService>(
      ChPlayCredentialStoreService(),
      permanent: true,
    );
    Get.put<ChPlayVersionCheckService>(
      ChPlayVersionCheckService(
        inspector: Get.find<ChPlayProjectInspectorService>(),
        runner: Get.find<ReleaseRunnerService>(),
      ),
      permanent: true,
    );
    Get.put<ReleaseWorkflowService>(
      ReleaseWorkflowService(
        analytics: Get.isRegistered<FeatureAnalyticsService>()
            ? Get.find<FeatureAnalyticsService>()
            : null,
        runner: Get.find<ReleaseRunnerService>(),
        catalog: Get.find<ScriptCatalogService>(),
        chPlayInspector: Get.find<ChPlayProjectInspectorService>(),
        chPlayVersionChecker: Get.find<ChPlayVersionCheckService>(),
        releaseNotesGenerator: Get.find<ReleaseNoteGenerationService>(),
        autoHealer: Get.find<ReleaseAutoHealerService>(),
      ),
      permanent: true,
    );
    Get.put<AppStoreProjectInspectorService>(
      AppStoreProjectInspectorService(),
      permanent: true,
    );
    Get.put<AppStoreCredentialStoreService>(
      AppStoreCredentialStoreService(),
      permanent: true,
    );
    Get.put<AppStoreVersionCheckService>(
      AppStoreVersionCheckService(
        inspector: Get.find<AppStoreProjectInspectorService>(),
        runner: Get.find<ReleaseRunnerService>(),
      ),
      permanent: true,
    );
    if (!Platform.isAndroid && !Platform.isIOS) {
      await _registerAabBot();
    }
  }

  /// The Telegram AAB bot lives for the whole app, not the checker page: it
  /// answers the group whether or not that page is open.
  static Future<void> _registerAabBot() async {
    final bundleStore = await BundleCheckStore.forApp();
    final root = await bundleStore.root;
    final telegram = Get.find<TelegramReleaseNotificationService>();
    final credentials = Get.find<TelegramCredentialStoreService>();
    final intake = TelegramIntakeService(
      store: TelegramIntakeStore(
        root: Directory(p.join(root.path, 'telegram')),
      ),
      checker: BundleCheckService(
        store: bundleStore,
        projects: AppBundleProjectSource(),
      ),
      readToken: telegram.readBotToken,
      releaseSettings: () => telegram.settings,
      saveReleaseSettings: telegram.saveSettings,
      readServerCredentials: credentials.readLocalServerCredentials,
    );
    Get.put<TelegramIntakeService>(intake, permanent: true);
    // Not awaited: starting a local server can take seconds, and nothing at
    // startup waits on the bot.
    unawaited(intake.init());
  }

  @override
  void dependencies() {
    Get.put<AppShellController>(
      AppShellController(store: Get.find<ProjectStoreService>()),
      permanent: true,
    );
    Get.lazyPut<FlowFinController>(
      () => FlowFinController(
        client: Get.find<FlowFinApiClient>(),
        store: Get.find<ProjectStoreService>(),
        analytics: Get.isRegistered<FeatureAnalyticsService>()
            ? Get.find<FeatureAnalyticsService>()
            : null,
      ),
      fenix: true,
    );
    Get.lazyPut<HomeController>(
      () => HomeController(
        store: Get.find<ProjectStoreService>(),
        catalog: Get.find<ScriptCatalogService>(),
        androidCicdCloner: Get.find<AndroidCicdCloneService>(),
        androidKeystores: Get.find<AndroidKeystoreGenerationService>(),
        runner: Get.find<ReleaseRunnerService>(),
        connect: Get.find<ReleaseCenterConnect>(),
        notifications: Get.find<CommandNotificationService>(),
        geminiEnv: Get.find<GeminiEnvService>(),
        releaseNotesGenerator: Get.find<ReleaseNoteGenerationService>(),
        releaseApkArtifacts: Get.find<ReleaseApkArtifactService>(),
        releaseInstallerArtifacts: Get.find<ReleaseInstallerArtifactService>(),
        telegramReleaseNotifications:
            Get.find<TelegramReleaseNotificationService>(),
        googleDriveReleaseUploads: Get.find<GoogleDriveReleaseUploadService>(),
        chPlayInspector: Get.find<ChPlayProjectInspectorService>(),
        chPlayCredentialStore: Get.find<ChPlayCredentialStoreService>(),
        chPlayVersionChecker: Get.find<ChPlayVersionCheckService>(),
        releaseWorkflow: Get.find<ReleaseWorkflowService>(),
        releaseHealer: Get.find<ReleaseAutoHealerService>(),
        appStoreInspector: Get.find<AppStoreProjectInspectorService>(),
        appStoreCredentialStore: Get.find<AppStoreCredentialStoreService>(),
        appStoreVersionChecker: Get.find<AppStoreVersionCheckService>(),
        resourceCatalogPasswords:
            Get.find<ResourceCatalogPasswordStoreService>(),
        resourceCatalogExcel: Get.find<ResourceCatalogExcelService>(),
        cicdDoctor: Get.find<CiCdDependencyDoctorService>(),
        cicdInstaller: Get.find<CiCdDependencyInstallerService>(),
        machineShutdown: Get.find<MachinePowerService>(),
      ),
    );
  }
}
