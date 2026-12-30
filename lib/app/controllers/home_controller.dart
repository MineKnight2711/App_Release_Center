import 'dart:async';
import 'dart:io';
import '../modules/analytics/feature_analytics_service.dart';

import 'package:app_management_center/app/data/release_center_connect.dart';
import 'package:app_management_center/app/models/app_store_credentials.dart';
import 'package:app_management_center/app/models/app_store_project.dart';
import 'package:app_management_center/app/models/app_store_version_snapshot.dart';
import 'package:app_management_center/app/models/ch_play_credentials.dart';
import 'package:app_management_center/app/models/ch_play_project.dart';
import 'package:app_management_center/app/models/ch_play_version_snapshot.dart';
import 'package:app_management_center/app/models/cicd_dependency.dart';
import 'package:app_management_center/app/models/google_drive_release_settings.dart';
import 'package:app_management_center/app/models/release_fastlane_lane.dart';
import 'package:app_management_center/app/models/release_notification.dart';
import 'package:app_management_center/app/models/release_project.dart';
import 'package:app_management_center/app/models/release_script.dart';
import 'package:app_management_center/app/models/release_workflow.dart';
import 'package:app_management_center/app/models/resource_catalog.dart';
import 'package:app_management_center/app/models/telegram_release_settings.dart';
import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_auto_healer_service.dart';
import 'package:app_management_center/app/services/android_cicd_clone_service.dart';
import 'package:app_management_center/app/services/android_keystore_generation_service.dart';
import 'package:app_management_center/app/services/app_store_credential_store_service.dart';
import 'package:app_management_center/app/services/app_store_project_inspector_service.dart';
import 'package:app_management_center/app/services/app_store_version_check_service.dart';
import 'package:app_management_center/app/services/ch_play_credential_store_service.dart';
import 'package:app_management_center/app/services/ch_play_project_inspector_service.dart';
import 'package:app_management_center/app/services/ch_play_version_check_service.dart';
import 'package:app_management_center/app/services/cicd_dependency_doctor_service.dart';
import 'package:app_management_center/app/services/cicd_dependency_installer_service.dart';
import 'package:app_management_center/app/services/command_notification_service.dart';
import 'package:app_management_center/app/services/gemini_env_service.dart';
import 'package:app_management_center/app/services/google_drive_release_upload_service.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:app_management_center/app/services/machine_power_service.dart';
import 'package:app_management_center/app/services/ios_export_compliance_service.dart';
import 'package:app_management_center/app/services/ios_release_workflow_service.dart';
import 'package:app_management_center/app/controllers/remote_release_bridge.dart';
import 'package:app_management_center/app/services/remote_control_service.dart';
import 'package:app_management_center/app/services/remote_ios_release_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/release_apk_artifact_service.dart';
import 'package:app_management_center/app/services/release_installer_artifact_service.dart';
import 'package:app_management_center/app/services/release_note_generation_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/services/release_workflow_service.dart';
import 'package:app_management_center/app/services/resource_catalog_crypto_service.dart';
import 'package:app_management_center/app/services/resource_catalog_excel_service.dart';
import 'package:app_management_center/app/services/resource_catalog_password_store_service.dart';
import 'package:app_management_center/app/services/script_catalog_service.dart';
import 'package:app_management_center/app/services/telegram_release_notification_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:file_selector/file_selector.dart' as file_selector;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

enum PlayUploadChoice { ask, upload, skip }

enum ConsoleLogChannel { main, arfIos }

class HomeController extends GetxController {
  HomeController({
    required this.store,
    required this.catalog,
    required this.androidCicdCloner,
    required this.androidKeystores,
    required this.runner,
    ReleaseRunnerService? arfRunner,
    required this.connect,
    required this.notifications,
    required this.geminiEnv,
    required this.releaseNotesGenerator,
    required this.releaseApkArtifacts,
    required this.releaseInstallerArtifacts,
    required this.telegramReleaseNotifications,
    required this.googleDriveReleaseUploads,
    required this.chPlayInspector,
    required this.chPlayCredentialStore,
    required this.chPlayVersionChecker,
    ReleaseWorkflowService? releaseWorkflow,
    ReleaseAutoHealerService? releaseHealer,
    required this.appStoreInspector,
    required this.appStoreCredentialStore,
    required this.appStoreVersionChecker,
    IosReleaseWorkflowService? iosRelease,
    RemoteIosReleaseService? remoteIosRelease,
    ResourceCatalogPasswordStoreService? resourceCatalogPasswords,
    ResourceCatalogExcelService? resourceCatalogExcel,
    CiCdDependencyDoctorService? cicdDoctor,
    CiCdDependencyInstallerService? cicdInstaller,
    Uuid? uuid,
    MachinePowerService? machineShutdown,
    Future<String?> Function()? resolveArfExecutable,
    this.iosExportCompliance = const IosExportComplianceService(),
  }) : _iosReleaseOverride = iosRelease,
       _remoteIosReleaseOverride = remoteIosRelease,
       _resolveArfExecutableOverride = resolveArfExecutable,
       arfRunner =
           arfRunner ?? ReleaseRunnerService(notificationService: notifications),
       releaseHealer =
           releaseHealer ??
           (Get.isRegistered<ReleaseAutoHealerService>()
               ? Get.find<ReleaseAutoHealerService>()
               : null),
       releaseWorkflow =
           releaseWorkflow ??
           ReleaseWorkflowService(
             runner: runner,
             catalog: catalog,
             chPlayInspector: chPlayInspector,
             chPlayVersionChecker: chPlayVersionChecker,
             releaseNotesGenerator: releaseNotesGenerator,
             autoHealer:
                 releaseHealer ??
                 (Get.isRegistered<ReleaseAutoHealerService>()
                     ? Get.find<ReleaseAutoHealerService>()
                     : null),
           ),
       cicdDoctor = cicdDoctor ?? CiCdDependencyDoctorService(),
       cicdInstaller = cicdInstaller ?? const CiCdDependencyInstallerService() {
    final passwordStore =
        resourceCatalogPasswords ?? ResourceCatalogPasswordStoreService();
    this.resourceCatalogPasswords = passwordStore;
    this.resourceCatalogExcel =
        resourceCatalogExcel ??
        ResourceCatalogExcelService(
          crypto: ResourceCatalogCryptoService(env: geminiEnv),
          passwordStore: passwordStore,
        );
    _uuid = uuid ?? const Uuid();
    this.machineShutdown = machineShutdown ?? MachinePowerService();
  }

  final ProjectStoreService store;
  final ScriptCatalogService catalog;
  final AndroidCicdCloneService androidCicdCloner;
  final AndroidKeystoreGenerationService androidKeystores;
  final ReleaseRunnerService runner;

  /// Dedicated independent runner for ARF local iOS builds so iOS builds can
  /// run concurrently alongside Android Release workflows without blocking or
  /// interleaving logs.
  final ReleaseRunnerService arfRunner;
  final activeLogChannel = ConsoleLogChannel.main.obs;
  final arfLocalBuildProjectPath = RxnString();

  ReleaseRunnerService get activeLogRunner =>
      activeLogChannel.value == ConsoleLogChannel.arfIos ? arfRunner : runner;

  void selectLogChannel(ConsoleLogChannel channel) {
    activeLogChannel.value = channel;
  }
  final ReleaseCenterConnect connect;
  final CommandNotificationService notifications;
  final GeminiEnvService geminiEnv;
  final ReleaseNoteGenerationService releaseNotesGenerator;
  final ReleaseApkArtifactService releaseApkArtifacts;
  final ReleaseInstallerArtifactService releaseInstallerArtifacts;
  final TelegramReleaseNotificationService telegramReleaseNotifications;
  final GoogleDriveReleaseUploadService googleDriveReleaseUploads;
  final ChPlayProjectInspectorService chPlayInspector;
  final ChPlayCredentialStoreService chPlayCredentialStore;
  final ChPlayVersionCheckService chPlayVersionChecker;
  final ReleaseWorkflowService releaseWorkflow;
  final ReleaseAutoHealerService? releaseHealer;
  final lastConsoleError = Rxn<ReleaseErrorRecord>();
  ReleaseFixApprovalCallback? onApproveFix;
  Future<void> Function()? _lastConsoleRetryAction;
  final AppStoreProjectInspectorService appStoreInspector;
  final AppStoreCredentialStoreService appStoreCredentialStore;
  final AppStoreVersionCheckService appStoreVersionChecker;
  final IosReleaseWorkflowService? _iosReleaseOverride;
  late final iosRelease =
      _iosReleaseOverride ??
      IosReleaseWorkflowService(
        runner: runner,
        credentials: readAppStoreCredentials,
        autoHealer: releaseHealer,
        onApproveFix: (diagnosis, proposal) async {
          final handler = onApproveFix;
          if (handler == null) return ReleaseFixApprovalDecision.reject;
          return handler(diagnosis, proposal);
        },
        analytics: Get.isRegistered<FeatureAnalyticsService>()
            ? Get.find<FeatureAnalyticsService>()
            : null,
      );

  final RemoteIosReleaseService? _remoteIosReleaseOverride;
  final Future<String?> Function()? _resolveArfExecutableOverride;

  static const arfLocalIosBuildActivePath = 'arf:ios-local-build';

  /// The same release, run on a paired Mac through the relay.
  late final remoteIosRelease =
      _remoteIosReleaseOverride ??
      RemoteIosReleaseService(
        store: store,
        connect: connect,
        credentials: readAppStoreCredentials,
      );
  final CiCdDependencyDoctorService cicdDoctor;
  final CiCdDependencyInstallerService cicdInstaller;
  late final ResourceCatalogPasswordStoreService resourceCatalogPasswords;
  late final ResourceCatalogExcelService resourceCatalogExcel;
  late final Uuid _uuid;
  late final MachinePowerService machineShutdown;
  final shutdownAfterDeploy = false.obs;

  Future<void> _shutdownAfterSuccessfulDeploy(bool succeeded) async {
    if (!succeeded ||
        !shutdownAfterDeploy.value ||
        runner.isBusy ||
        arfRunner.isBusy) {
      return;
    }
    shutdownAfterDeploy.value = false;
    try {
      runner.appendSystemLog('Deploy thành công. Đang shutdown máy...');
      await machineShutdown.shutdown();
    } catch (error) {
      runner.appendSystemLog('Không thể shutdown máy: $error');
    }
  }

  final project = Rxn<ReleaseProject>();
  final recentPaths = <String>[].obs;
  final chPlayProjects = <ChPlayProject>[].obs;
  final chPlaySnapshots = <String, ChPlayVersionSnapshot>{}.obs;
  final appStoreProjects = <AppStoreProject>[].obs;
  final appStoreSnapshots = <String, AppStoreVersionSnapshot>{}.obs;
  final IosExportComplianceService iosExportCompliance;
  final currentProjectIosCompliance = Rxn<IosExportComplianceInspection>();
  final isFixingIosCompliance = false.obs;
  final iosComplianceStatus = ''.obs;

  bool get currentProjectMissingIosCompliance =>
      currentProjectIosCompliance.value?.needsFix == true;

  final isRefreshingChPlay = false.obs;
  final isRefreshingAppStore = false.obs;
  final arfExecutablePath = RxnString();
  final isLoadingProject = false.obs;
  final projectError = ''.obs;
  final isGeneratingAndroidKeystore = false.obs;
  final playUploadChoice = PlayUploadChoice.ask.obs;
  final uploadPlayListingImages = false.obs;
  final validatePlayImages = true.obs;
  final notificationSettings = const ReleaseNotificationSettings().obs;
  final linkedNotificationDevices = <LinkedNotificationDevice>[].obs;
  final isLoadingNotificationDevices = false.obs;
  final notificationStatus = ''.obs;
  final isGeneratingReleaseNotes = false.obs;
  final hasGeminiApiKey = false.obs;
  final releaseNoteAiStatus = ''.obs;
  final telegramReleaseSettings = const TelegramReleaseSettings().obs;
  final isSendingTelegram = false.obs;
  final hasTelegramBotToken = false.obs;
  final hasTelegramChatId = false.obs;
  final hasReleaseNoteText = false.obs;
  final hasTelegramReleaseContext = false.obs;
  final telegramReleaseStatus = ''.obs;
  final isBuildingInstaller = false.obs;
  final installerDeliveryStatus = ''.obs;
  final googleDriveReleaseSettings = const GoogleDriveReleaseSettings().obs;
  final isConnectingGoogleDrive = false.obs;
  final isTestingGoogleDrive = false.obs;
  final isUploadingGoogleDriveApk = false.obs;
  final hasGoogleDriveOAuthClientId = false.obs;
  final hasGoogleDriveOAuthClientSecret = false.obs;
  final hasGoogleDriveCredentials = false.obs;
  final googleDriveReleaseStatus = ''.obs;
  final resourceCatalogItems = <ResourceCatalogItem>[].obs;
  final resourcePasswordEntries = <ResourcePasswordEntry>[].obs;
  final selectedResourceCatalogKind = Rxn<ResourceCatalogKind>();
  final resourceCatalogSearch = ''.obs;
  final revealedResourcePasswordIds = <String>{}.obs;
  final revealedResourcePasswords = <String, String>{}.obs;
  final isExportingResourceCatalog = false.obs;
  final isImportingResourceCatalog = false.obs;
  final resourceCatalogStatus = ''.obs;
  final cicdDependencySnapshot = Rxn<CiCdDependencySnapshot>();
  final selectedCiCdSetupOptionIds = CiCdSetupCatalog.defaultSelectedIds.obs;
  final cicdInstallSteps = <CiCdInstallStep>[].obs;
  final selectedCiCdInstallStep = Rxn<CiCdInstallStep>();
  final isCheckingCiCdDependencies = false.obs;
  final isRunningCiCdInstallStep = false.obs;
  final cicdSetupStatus = ''.obs;

  final releaseNotesController = TextEditingController();
  final geminiApiKeyController = TextEditingController();
  final releaseNotePromptController = TextEditingController(
    text: defaultReleaseNotePrompt,
  );
  final telegramBotTokenController = TextEditingController();
  final telegramChatIdController = TextEditingController();
  final googleDriveOAuthClientIdController = TextEditingController();
  final googleDriveOAuthClientSecretController = TextEditingController();
  final customArgsController = TextEditingController();
  final stdinController = TextEditingController();
  final notificationEndpointController = TextEditingController();
  final notificationTokenController = TextEditingController();
  final resourceCatalogSearchController = TextEditingController();
  final _sessionChPlayCredentials = <String, ChPlayCredentials>{};
  final _sessionAppStoreCredentials = <String, AppStoreCredentials>{};
  _GeneratedReleaseContext? _generatedReleaseContext;

  bool get _isGoogleDriveBusy =>
      isConnectingGoogleDrive.value ||
      isTestingGoogleDrive.value ||
      isUploadingGoogleDriveApk.value ||
      isSendingTelegram.value ||
      isBuildingInstaller.value ||
      isGeneratingReleaseNotes.value ||
      runner.isBusy;

  bool get hasArfScript => (arfExecutablePath.value ?? '').trim().isNotEmpty;

  bool get hasSelectedAppManagementCenterProject {
    final currentProject = project.value;
    if (currentProject == null) return false;
    return releaseInstallerArtifacts.isAppManagementCenterProject(
      currentProject,
    );
  }

  @override
  void onInit() {
    super.onInit();
    // The phone runs releases through the same calls this controller's
    // dialogs make; see RemoteReleaseBridge.
    if (Get.isRegistered<RemoteControlService>()) {
      Get.find<RemoteControlService>().releaseHandler = RemoteReleaseBridge(
        this,
        analytics: Get.isRegistered<FeatureAnalyticsService>()
            ? Get.find<FeatureAnalyticsService>()
            : null,
      );
    }
    geminiApiKeyController.addListener(_syncGeminiKeyState);
    telegramBotTokenController.addListener(_syncTelegramFormState);
    telegramChatIdController.addListener(_syncTelegramFormState);
    googleDriveOAuthClientIdController.addListener(_syncGoogleDriveFormState);
    googleDriveOAuthClientSecretController.addListener(
      _syncGoogleDriveFormState,
    );
    releaseNotesController.addListener(_syncReleaseNoteState);
    resourceCatalogSearchController.addListener(_syncResourceCatalogSearch);
    recentPaths.assignAll(_initialProjectPaths());
    _loadGeminiApiKey();
    _loadTelegramReleaseState();
    _loadGoogleDriveReleaseState();
    _loadNotificationState();
    _loadManagedStoreProjects();
    unawaited(refreshArfAvailability());
    final savedPath = store.lastProjectPath;
    if (savedPath != null && Directory(savedPath).existsSync()) {
      loadProject(savedPath);
    }
  }

  @override
  void onClose() {
    if (arfRunner.isRunning.value) {
      unawaited(arfRunner.stop());
    }
    geminiApiKeyController.removeListener(_syncGeminiKeyState);
    telegramBotTokenController.removeListener(_syncTelegramFormState);
    telegramChatIdController.removeListener(_syncTelegramFormState);
    googleDriveOAuthClientIdController.removeListener(
      _syncGoogleDriveFormState,
    );
    googleDriveOAuthClientSecretController.removeListener(
      _syncGoogleDriveFormState,
    );
    releaseNotesController.removeListener(_syncReleaseNoteState);
    resourceCatalogSearchController.removeListener(_syncResourceCatalogSearch);
    releaseNotesController.dispose();
    geminiApiKeyController.dispose();
    releaseNotePromptController.dispose();
    telegramBotTokenController.dispose();
    telegramChatIdController.dispose();
    googleDriveOAuthClientIdController.dispose();
    googleDriveOAuthClientSecretController.dispose();
    customArgsController.dispose();
    stdinController.dispose();
    notificationEndpointController.dispose();
    notificationTokenController.dispose();
    resourceCatalogSearchController.dispose();
    super.onClose();
  }

  Future<bool> pickProjectDirectory() async {
    final selectedPath = await _pickDirectoryPath(
      dialogTitle: 'Chọn thư mục dự án',
      initialDirectory: _initialDirectory(),
    );

    if (selectedPath == null) return false;
    await loadProject(selectedPath);
    final currentProject = project.value;
    return currentProject != null &&
        p.equals(currentProject.path, p.normalize(selectedPath));
  }

  Future<ChPlayProject?> pickChPlayProjectDraft() async {
    final selectedPath = await _pickDirectoryPath(
      dialogTitle: 'Chọn thư mục dự án CH Play',
      initialDirectory: _initialDirectory(),
    );

    if (selectedPath == null) return null;

    return createChPlayProjectDraftForPath(selectedPath);
  }

  Future<ChPlayProject?> createChPlayProjectDraftForCurrentProject() async {
    final currentProject = project.value;
    if (currentProject == null) return null;
    return createChPlayProjectDraftForPath(currentProject.path);
  }

  Future<ChPlayProject> createChPlayProjectDraftForPath(String path) async {
    final normalizedPath = p.normalize(path);
    final existingProject = _chPlayProjectByPath(normalizedPath);
    final inspection = await chPlayInspector.inspect(normalizedPath);

    return ChPlayProject(
      id: existingProject?.id ?? _newChPlayProjectId(),
      path: inspection.path,
      displayName: existingProject?.displayName ?? inspection.displayName,
      applicationId:
          existingProject?.applicationId ?? inspection.applicationId ?? '',
      track: existingProject?.track ?? 'production',
      hasSavedGooglePlayJson: existingProject?.hasSavedGooglePlayJson ?? false,
      hasSavedJksPath: existingProject?.hasSavedJksPath ?? false,
      hasSavedKeyAlias: existingProject?.hasSavedKeyAlias ?? false,
      hasSavedStorePassword: existingProject?.hasSavedStorePassword ?? false,
      hasSavedKeyPassword: existingProject?.hasSavedKeyPassword ?? false,
    );
  }

  Future<void> saveChPlayProject(ChPlayProject project) async {
    final normalizedProject = project.copyWith(
      path: p.normalize(project.path),
      displayName: project.displayName.trim(),
      applicationId: project.applicationId.trim(),
      track: project.track.trim().isEmpty ? 'production' : project.track.trim(),
    );

    final projects =
        chPlayProjects
            .where(
              (existing) =>
                  existing.id != normalizedProject.id &&
                  existing.path.toLowerCase() !=
                      normalizedProject.path.toLowerCase(),
            )
            .toList()
          ..add(normalizedProject);
    projects.sort((a, b) => a.name.compareTo(b.name));

    await store.saveChPlayProjects(projects);
    chPlayProjects.assignAll(projects);
    await _loadChPlayLocalSnapshot(normalizedProject);
  }

  Future<void> deleteChPlayProject(ChPlayProject project) async {
    final projects = chPlayProjects
        .where((existing) => existing.id != project.id)
        .toList();
    await store.saveChPlayProjects(projects);
    await chPlayCredentialStore.delete(project.id);
    _sessionChPlayCredentials.remove(project.id);
    chPlayProjects.assignAll(projects);
    chPlaySnapshots.remove(project.id);
    chPlaySnapshots.refresh();
  }

  Future<AppStoreProject?> pickAppStoreProjectDraft() async {
    final selectedPath = await _pickDirectoryPath(
      dialogTitle: 'Chọn thư mục dự án App Store',
      initialDirectory: _initialDirectory(),
    );

    if (selectedPath == null) return null;

    return createAppStoreProjectDraftForPath(selectedPath);
  }

  Future<AppStoreProject?> createAppStoreProjectDraftForCurrentProject() async {
    final currentProject = project.value;
    if (currentProject == null) return null;
    return createAppStoreProjectDraftForPath(currentProject.path);
  }

  Future<AppStoreProject> createAppStoreProjectDraftForPath(String path) async {
    await MacStoreRepositoryAccess.restore(path);
    final normalizedPath = p.normalize(path);
    final existingProject = _appStoreProjectByPath(normalizedPath);
    final inspection = await appStoreInspector.inspect(normalizedPath);

    return AppStoreProject(
      id: existingProject?.id ?? _newAppStoreProjectId(),
      path: inspection.path,
      displayName: existingProject?.displayName ?? inspection.displayName,
      bundleId: existingProject?.bundleId ?? inspection.bundleId ?? '',
      hasSavedP8PrivateKey: existingProject?.hasSavedP8PrivateKey ?? false,
      hasSavedKeyId: existingProject?.hasSavedKeyId ?? false,
      hasSavedIssuerId: existingProject?.hasSavedIssuerId ?? false,
      hasSavedTeamId: existingProject?.hasSavedTeamId ?? false,
      inHouse: existingProject?.inHouse ?? false,
    );
  }

  ChPlayProject? findChPlayProjectById(String id) {
    for (final project in chPlayProjects) {
      if (project.id == id) return project;
    }
    return null;
  }

  AppStoreProject? findAppStoreProjectById(String id) {
    for (final project in appStoreProjects) {
      if (project.id == id) return project;
    }
    return null;
  }

  Future<void> saveAppStoreProject(AppStoreProject project) async {
    final normalizedProject = project.copyWith(
      path: p.normalize(project.path),
      displayName: project.displayName.trim(),
      bundleId: project.bundleId.trim(),
      platform: 'ios',
    );

    final projects =
        appStoreProjects
            .where(
              (existing) =>
                  existing.id != normalizedProject.id &&
                  existing.path.toLowerCase() !=
                      normalizedProject.path.toLowerCase(),
            )
            .toList()
          ..add(normalizedProject);
    projects.sort((a, b) => a.name.compareTo(b.name));

    await store.saveAppStoreProjects(projects);
    appStoreProjects.assignAll(projects);
    await _loadAppStoreLocalSnapshot(normalizedProject);
  }

  Future<void> deleteAppStoreProject(AppStoreProject project) async {
    final dependents = sharedCredentialDependentsOf(project.id);
    var projects = appStoreProjects
        .where((existing) => existing.id != project.id)
        .toList();

    if (dependents.isNotEmpty) {
      final ownerCredentials = await readAppStoreCredentials(project.id);
      final storedMetadata = await appStoreCredentialStore.metadata(project.id);
      final newOwner = dependents.first;

      if (storedMetadata.hasRequiredCredentials) {
        await appStoreCredentialStore.save(newOwner.id, ownerCredentials);
        _sessionAppStoreCredentials.remove(newOwner.id);
      } else if (_sessionAppStoreCredentials.containsKey(project.id)) {
        _sessionAppStoreCredentials[newOwner.id] =
            _sessionAppStoreCredentials[project.id]!;
      }

      final promotedMetadata = storedMetadata.hasRequiredCredentials
          ? await appStoreCredentialStore.metadata(newOwner.id)
          : const AppStoreCredentialMetadata();

      projects = projects
          .map((item) {
            if (item.id == newOwner.id) {
              return item
                  .copyWith(clearSharedCredentialsProjectId: true)
                  .withCredentialMetadata(promotedMetadata);
            }
            if (item.sharedCredentialsProjectId?.trim() == project.id) {
              return item
                  .copyWith(sharedCredentialsProjectId: newOwner.id)
                  .withCredentialMetadata(promotedMetadata);
            }
            return item;
          })
          .toList();
      runner.appendSystemLog(
        'Đã chuyển quyền lưu trữ P8 từ ${project.name} sang ${newOwner.name} trước khi xoá.',
      );
    }

    await store.saveAppStoreProjects(projects);
    await appStoreCredentialStore.delete(project.id);
    _sessionAppStoreCredentials.remove(project.id);
    appStoreProjects.assignAll(projects);
    appStoreSnapshots.remove(project.id);
    appStoreSnapshots.refresh();
  }

  Future<String?> pickGooglePlayJsonContent() async {
    final path = await _pickFilePath(
      dialogTitle: 'Chọn file JSON service-account của Google Play',
      extensions: const ['json'],
    );
    if (path == null) return null;

    return File(path).readAsString();
  }

  Future<String?> pickAppStoreP8Content() async {
    // macOS filters custom extensions through UTType, which can disable .p8
    // keys. Allow selection there and validate the file ourselves.
    final String? path;
    if (Platform.isMacOS) {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: 'Chọn key .p8 của App Store Connect',
        type: FileType.any,
      );
      path = result?.files.single.path;
    } else {
      path = await _pickFilePath(
        dialogTitle: 'Chọn key .p8 của App Store Connect',
        extensions: const ['p8', 'txt'],
      );
    }
    if (path == null) return null;
    final filename = p.basename(path).toLowerCase();
    if (!filename.endsWith('.p8') && !filename.endsWith('.p8.txt')) {
      throw const FormatException(
        'Hãy chọn file private key .p8 hoặc .p8.txt.',
      );
    }

    final content = await File(path).readAsString();
    final pem = content.trim();
    if (!RegExp(
      r'^-----BEGIN PRIVATE KEY-----\s+[A-Za-z0-9+/=\s]+-----END PRIVATE KEY-----$',
    ).hasMatch(pem)) {
      throw const FormatException(
        'File không chứa private key PEM hợp lệ của App Store Connect.',
      );
    }
    return content;
  }

  Future<String?> pickJksPath() async {
    return _pickFilePath(
      dialogTitle: 'Chọn Android keystore',
      extensions: const ['jks', 'keystore'],
    );
  }

  bool get canUseResourceCatalog => project.value != null;

  bool get isResourceCatalogBusy {
    return isExportingResourceCatalog.value || isImportingResourceCatalog.value;
  }

  List<ResourceCatalogItem> get filteredResourceCatalogItems {
    final query = resourceCatalogSearch.value.trim().toLowerCase();
    final kind = selectedResourceCatalogKind.value;
    return resourceCatalogItems
        .where((entry) => kind == null || entry.kind == kind)
        .where((entry) => _matchesResourceCatalogItem(entry, query))
        .toList();
  }

  List<ResourcePasswordEntry> get filteredResourcePasswordEntries {
    final query = resourceCatalogSearch.value.trim().toLowerCase();
    return resourcePasswordEntries
        .where((entry) => _matchesResourcePasswordEntry(entry, query))
        .toList();
  }

  void setResourceCatalogKindFilter(ResourceCatalogKind? kind) {
    selectedResourceCatalogKind.value = kind;
  }

  Future<void> upsertResourceCatalogItem(ResourceCatalogItem item) async {
    final currentProject = project.value;
    if (currentProject == null) {
      resourceCatalogStatus.value = 'Chọn dự án trước khi lưu tài nguyên.';
      return;
    }

    final title = item.title.trim();
    final url = item.url.trim();
    final localPath = item.localPath.trim();
    if (title.isEmpty && url.isEmpty && localPath.isEmpty) {
      resourceCatalogStatus.value = 'Nhập tiêu đề, link hoặc đường dẫn.';
      return;
    }

    final now = DateTime.now().toUtc();
    final updated = item.copyWith(
      id: item.id.trim().isEmpty ? _uuid.v4() : item.id.trim(),
      title: title.isEmpty
          ? url.isEmpty
                ? localPath
                : url
          : title,
      url: url,
      localPath: localPath,
      environment: item.environment.trim(),
      owner: item.owner.trim(),
      notes: item.notes.trim(),
      tags: _normalizedTags(item.tags),
      updatedAt: now,
    );

    final entries = resourceCatalogItems.toList();
    final index = entries.indexWhere((entry) => entry.id == updated.id);
    if (index >= 0) {
      entries[index] = updated;
    } else {
      entries.add(updated);
    }
    entries.sort(_compareResourceCatalogItems);
    resourceCatalogItems.assignAll(entries);
    await _saveResourceCatalogForProject(currentProject.path);
    resourceCatalogStatus.value = 'Đã lưu tài nguyên.';
  }

  Future<void> deleteResourceCatalogItem(ResourceCatalogItem item) async {
    final currentProject = project.value;
    if (currentProject == null) return;
    resourceCatalogItems.removeWhere((entry) => entry.id == item.id);
    await _saveResourceCatalogForProject(currentProject.path);
    resourceCatalogStatus.value = 'Đã xoá tài nguyên.';
  }

  Future<void> upsertResourcePasswordEntry(
    ResourcePasswordEntry entry, {
    String? password,
  }) async {
    final currentProject = project.value;
    if (currentProject == null) {
      resourceCatalogStatus.value = 'Chọn dự án trước khi lưu mật khẩu.';
      return;
    }

    final site = entry.site.trim();
    final loginUrl = entry.loginUrl.trim();
    final username = entry.username.trim();
    if (site.isEmpty && loginUrl.isEmpty && username.isEmpty) {
      resourceCatalogStatus.value = 'Nhập trang, URL đăng nhập hoặc tài khoản.';
      return;
    }

    final secretKey = entry.secretKey.trim().isEmpty
        ? _uuid.v4()
        : entry.secretKey.trim();
    final updated = entry.copyWith(
      id: entry.id.trim().isEmpty ? _uuid.v4() : entry.id.trim(),
      secretKey: secretKey,
      site: site.isEmpty ? loginUrl : site,
      loginUrl: loginUrl,
      username: username,
      environment: entry.environment.trim(),
      owner: entry.owner.trim(),
      twoFactorLocation: entry.twoFactorLocation.trim(),
      notes: entry.notes.trim(),
      tags: _normalizedTags(entry.tags),
      updatedAt: DateTime.now().toUtc(),
    );

    if (password != null) {
      await resourceCatalogPasswords.save(secretKey, password);
      if (revealedResourcePasswordIds.contains(updated.id)) {
        if (password.isEmpty) {
          hideResourcePassword(updated.id);
        } else {
          revealedResourcePasswords[updated.id] = password;
        }
      }
    }

    final entries = resourcePasswordEntries.toList();
    final index = entries.indexWhere((entry) => entry.id == updated.id);
    if (index >= 0) {
      final previous = entries[index];
      if (previous.secretKey != updated.secretKey) {
        await resourceCatalogPasswords.delete(previous.secretKey);
      }
      entries[index] = updated;
    } else {
      entries.add(updated);
    }
    entries.sort(_compareResourcePasswordEntries);
    resourcePasswordEntries.assignAll(entries);
    await _saveResourceCatalogForProject(currentProject.path);
    resourceCatalogStatus.value = 'Đã lưu mật khẩu.';
  }

  Future<void> deleteResourcePasswordEntry(ResourcePasswordEntry entry) async {
    final currentProject = project.value;
    if (currentProject == null) return;
    resourcePasswordEntries.removeWhere(
      (candidate) => candidate.id == entry.id,
    );
    hideResourcePassword(entry.id);
    await resourceCatalogPasswords.delete(entry.secretKey);
    await _saveResourceCatalogForProject(currentProject.path);
    resourceCatalogStatus.value = 'Đã xoá mật khẩu.';
  }

  Future<String?> revealResourcePassword(ResourcePasswordEntry entry) async {
    final password = await resourceCatalogPasswords.read(entry.secretKey);
    if (password == null || password.isEmpty) {
      hideResourcePassword(entry.id);
      resourceCatalogStatus.value = 'Mục này chưa lưu mật khẩu.';
      return null;
    }

    revealedResourcePasswordIds.add(entry.id);
    revealedResourcePasswords[entry.id] = password;
    return password;
  }

  void hideResourcePassword(String entryId) {
    revealedResourcePasswordIds.remove(entryId);
    revealedResourcePasswords.remove(entryId);
  }

  Future<void> copyResourcePassword(ResourcePasswordEntry entry) async {
    final password = await resourceCatalogPasswords.read(entry.secretKey);
    if (password == null || password.isEmpty) {
      resourceCatalogStatus.value = 'Mục này chưa lưu mật khẩu.';
      return;
    }

    await Clipboard.setData(ClipboardData(text: password));
    resourceCatalogStatus.value = 'Đã sao chép mật khẩu.';
  }

  Future<void> copyResourceCatalogValue(String value) async {
    final text = value.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    resourceCatalogStatus.value = 'Đã sao chép.';
  }

  Future<void> openResourceCatalogItem(ResourceCatalogItem item) async {
    if (item.hasUrl) {
      final launched = await _launchUrlText(item.url);
      resourceCatalogStatus.value = launched
          ? 'Đã mở tài nguyên.'
          : 'Không mở được URL tài nguyên.';
      return;
    }

    if (item.hasLocalPath) {
      final opened = await _openLocalPath(item.localPath);
      resourceCatalogStatus.value = opened
          ? 'Đã mở đường dẫn tài nguyên.'
          : 'Không mở được đường dẫn tài nguyên.';
    }
  }

  Future<void> openResourcePasswordLogin(ResourcePasswordEntry entry) async {
    if (!entry.hasLoginUrl) return;
    final launched = await _launchUrlText(entry.loginUrl);
    resourceCatalogStatus.value = launched
        ? 'Đã mở trang đăng nhập.'
        : 'Không mở được URL đăng nhập.';
  }

  Future<ResourceCatalogExcelExportResult?> exportResourceCatalogExcel() async {
    final currentProject = project.value;
    if (currentProject == null) {
      resourceCatalogStatus.value = 'Chọn dự án trước khi xuất.';
      return null;
    }
    if (resourceCatalogItems.isEmpty && resourcePasswordEntries.isEmpty) {
      resourceCatalogStatus.value = 'Thêm ít nhất một mục vào danh mục.';
      return null;
    }

    final outputPath = await _pickSaveFilePath(
      dialogTitle: 'Xuất danh mục tài nguyên',
      suggestedName: '${_safeFileName(currentProject.name)}_resources.xlsx',
      extensions: const ['xlsx'],
    );
    if (outputPath == null) return null;

    isExportingResourceCatalog.value = true;
    resourceCatalogStatus.value = 'Đang xuất danh mục tài nguyên...';
    try {
      final result = await resourceCatalogExcel.exportCatalog(
        outputPath: _withExtension(outputPath, '.xlsx'),
        resources: resourceCatalogItems.toList(),
        passwords: resourcePasswordEntries.toList(),
      );
      resourceCatalogStatus.value =
          'Đã xuất ${result.resourceCount} tài nguyên và ${result.passwordCount} mật khẩu.';
      return result;
    } catch (error) {
      resourceCatalogStatus.value = 'Xuất danh mục tài nguyên lỗi: $error';
      return null;
    } finally {
      isExportingResourceCatalog.value = false;
    }
  }

  Future<ResourceCatalogExcelImportResult?> importResourceCatalogExcel() async {
    final currentProject = project.value;
    if (currentProject == null) {
      resourceCatalogStatus.value = 'Chọn dự án trước khi nhập.';
      return null;
    }

    final inputPath = await _pickFilePath(
      dialogTitle: 'Nhập danh mục tài nguyên',
      extensions: const ['xlsx'],
    );
    if (inputPath == null) return null;

    isImportingResourceCatalog.value = true;
    resourceCatalogStatus.value = 'Đang nhập danh mục tài nguyên...';
    try {
      final previousSecrets = resourcePasswordEntries
          .map((entry) => entry.secretKey)
          .toSet();
      final result = await resourceCatalogExcel.importCatalog(
        projectPath: currentProject.path,
        inputPath: inputPath,
      );
      resourceCatalogItems.assignAll(result.bundle.resources);
      resourcePasswordEntries.assignAll(result.bundle.passwords);
      final importedSecrets = result.bundle.passwords
          .map((entry) => entry.secretKey)
          .toSet();
      for (final secretKey in previousSecrets.difference(importedSecrets)) {
        await resourceCatalogPasswords.delete(secretKey);
      }
      revealedResourcePasswordIds.clear();
      revealedResourcePasswords.clear();
      await _saveResourceCatalogForProject(currentProject.path);
      resourceCatalogStatus.value =
          'Đã nhập ${result.resourceCount} tài nguyên và ${result.passwordCount} mật khẩu.';
      return result;
    } catch (error) {
      resourceCatalogStatus.value = 'Nhập danh mục tài nguyên lỗi: $error';
      return null;
    } finally {
      isImportingResourceCatalog.value = false;
    }
  }

  Future<ChPlayCredentials> readChPlayCredentials(String projectId) async {
    return _sessionChPlayCredentials[projectId] ??
        await chPlayCredentialStore.read(projectId);
  }

  void cacheChPlayCredentialsForSession({
    required String projectId,
    required ChPlayCredentials credentials,
  }) {
    _sessionChPlayCredentials[projectId] = credentials;
  }

  Future<void> saveChPlayCredentials({
    required ChPlayProject project,
    required ChPlayCredentials credentials,
    required bool saveSecurely,
  }) async {
    ChPlayProject updatedProject;
    if (saveSecurely) {
      await chPlayCredentialStore.save(project.id, credentials);
      _sessionChPlayCredentials.remove(project.id);
      final metadata = await chPlayCredentialStore.metadata(project.id);
      updatedProject = project.withCredentialMetadata(metadata);
    } else {
      await chPlayCredentialStore.delete(project.id);
      _sessionChPlayCredentials[project.id] = credentials;
      updatedProject = project.withCredentialMetadata(
        const ChPlayCredentialMetadata(),
      );
    }

    await saveChPlayProject(updatedProject);
  }

  /// Canonical root owners with securely saved `.p8` credentials that [target]
  /// can share with a single click.
  List<AppStoreProject> shareableAppStoreCredentialSourcesFor(
    AppStoreProject target,
  ) {
    final sources = appStoreProjects
        .where(
          (candidate) =>
              candidate.id != target.id &&
              candidate.hasSavedRequiredCredentials &&
              !candidate.usesSharedCredentials,
        )
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return sources;
  }

  /// Resolves the root owner [AppStoreProject] that [project] shares `.p8`
  /// credentials from, or null when [project] owns independent credentials.
  AppStoreProject? sharedCredentialSourceFor(AppStoreProject project) {
    if (!project.usesSharedCredentials) return null;
    final ownerId = resolveAppStoreCredentialOwnerId(
      project.id,
      appStoreProjects,
    );
    if (ownerId == project.id) return null;
    return findAppStoreProjectById(ownerId);
  }

  /// Projects currently sharing `.p8` credentials from [ownerProjectId].
  List<AppStoreProject> sharedCredentialDependentsOf(String ownerProjectId) {
    final dependents = appStoreProjects
        .where(
          (project) =>
              project.id != ownerProjectId &&
              project.sharedCredentialsProjectId?.trim() == ownerProjectId,
        )
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return dependents;
  }

  Future<AppStoreCredentials> readAppStoreCredentials(String projectId) async {
    final ownerId = resolveAppStoreCredentialOwnerId(
      projectId,
      appStoreProjects,
    );
    return _sessionAppStoreCredentials[ownerId] ??
        await appStoreCredentialStore.read(ownerId);
  }

  Future<void> saveAppStoreCredentials({
    required AppStoreProject project,
    required AppStoreCredentials credentials,
    required bool saveSecurely,
  }) async {
    AppStoreProject updatedProject;
    AppStoreCredentialMetadata effectiveMetadata;
    if (saveSecurely) {
      await appStoreCredentialStore.save(project.id, credentials);
      _sessionAppStoreCredentials.remove(project.id);
      effectiveMetadata = await appStoreCredentialStore.metadata(project.id);
      updatedProject = project
          .copyWith(clearSharedCredentialsProjectId: true)
          .withCredentialMetadata(effectiveMetadata);
    } else {
      await appStoreCredentialStore.delete(project.id);
      _sessionAppStoreCredentials[project.id] = credentials;
      effectiveMetadata = AppStoreCredentialMetadata(
        inHouse: credentials.inHouse,
      );
      updatedProject = project
          .copyWith(clearSharedCredentialsProjectId: true)
          .withCredentialMetadata(effectiveMetadata);
    }

    final dependents = sharedCredentialDependentsOf(project.id);
    if (dependents.isEmpty) {
      await saveAppStoreProject(updatedProject);
      return;
    }

    final normalizedUpdated = updatedProject.copyWith(
      path: p.normalize(updatedProject.path),
      displayName: updatedProject.displayName.trim(),
      bundleId: updatedProject.bundleId.trim(),
      platform: 'ios',
    );
    final projects = appStoreProjects
        .where(
          (existing) =>
              existing.id != normalizedUpdated.id &&
              existing.path.toLowerCase() !=
                  normalizedUpdated.path.toLowerCase(),
        )
        .map((existing) {
          if (existing.sharedCredentialsProjectId?.trim() ==
              normalizedUpdated.id) {
            return existing.withCredentialMetadata(effectiveMetadata);
          }
          return existing;
        })
        .toList()
      ..add(normalizedUpdated);
    projects.sort((a, b) => a.name.compareTo(b.name));

    await store.saveAppStoreProjects(projects);
    appStoreProjects.assignAll(projects);
    await _loadAppStoreLocalSnapshot(normalizedUpdated);
  }

  Future<AppStoreProject> shareAppStoreCredentials({
    required AppStoreProject target,
    required AppStoreProject source,
    bool refreshAfterLink = true,
  }) async {
    final ownerId = resolveAppStoreCredentialOwnerId(
      source.id,
      appStoreProjects,
    );
    final owner = findAppStoreProjectById(ownerId) ?? source;
    if (owner.id == target.id) {
      throw StateError('Không thể dùng chung P8 với chính dự án này.');
    }

    final ownerMetadata = await appStoreCredentialStore.metadata(owner.id);
    if (!ownerMetadata.hasRequiredCredentials) {
      throw StateError(
        'Dự án ${owner.name} chưa lưu an toàn đầy đủ cấu hình P8 App Store.',
      );
    }

    // Remove any obsolete per-project key on target before linking.
    await appStoreCredentialStore.delete(target.id);
    _sessionAppStoreCredentials.remove(target.id);

    final updatedTarget = target
        .copyWith(
          path: p.normalize(target.path),
          displayName: target.displayName.trim(),
          bundleId: target.bundleId.trim(),
          platform: 'ios',
          sharedCredentialsProjectId: owner.id,
        )
        .withCredentialMetadata(ownerMetadata);

    final projects = appStoreProjects
        .where(
          (existing) =>
              existing.id != updatedTarget.id &&
              existing.path.toLowerCase() != updatedTarget.path.toLowerCase(),
        )
        .map((existing) {
          if (existing.id == owner.id) {
            return existing
                .copyWith(clearSharedCredentialsProjectId: true)
                .withCredentialMetadata(ownerMetadata);
          }
          // Flatten any project that previously pointed to target so link depth stays 1.
          if (existing.sharedCredentialsProjectId?.trim() == updatedTarget.id) {
            return existing
                .copyWith(sharedCredentialsProjectId: owner.id)
                .withCredentialMetadata(ownerMetadata);
          }
          return existing;
        })
        .toList()
      ..add(updatedTarget);
    projects.sort((a, b) => a.name.compareTo(b.name));

    await store.saveAppStoreProjects(projects);
    appStoreProjects.assignAll(projects);
    runner.appendSystemLog(
      '${updatedTarget.name} đang dùng chung cấu hình P8 App Store với ${owner.name}.',
    );
    await _loadAppStoreLocalSnapshot(updatedTarget);
    if (refreshAfterLink && !runner.isBusy) {
      await _refreshAppStoreProject(updatedTarget);
    }
    return findAppStoreProjectById(updatedTarget.id) ?? updatedTarget;
  }

  Future<AppStoreProject> detachSharedAppStoreCredentials(
    AppStoreProject project, {
    bool keepCopy = false,
  }) async {
    final current = findAppStoreProjectById(project.id) ?? project;
    if (!current.usesSharedCredentials) return current;

    final sourceName = sharedCredentialSourceFor(current)?.name;
    AppStoreCredentialMetadata nextMetadata;
    if (keepCopy) {
      final inherited = await readAppStoreCredentials(current.id);
      if (inherited.hasRequiredCredentials) {
        await appStoreCredentialStore.save(current.id, inherited);
        _sessionAppStoreCredentials.remove(current.id);
        nextMetadata = await appStoreCredentialStore.metadata(current.id);
      } else {
        nextMetadata = const AppStoreCredentialMetadata();
      }
    } else {
      await appStoreCredentialStore.delete(current.id);
      _sessionAppStoreCredentials.remove(current.id);
      nextMetadata = const AppStoreCredentialMetadata();
    }

    final updated = current
        .copyWith(clearSharedCredentialsProjectId: true)
        .withCredentialMetadata(nextMetadata);
    await saveAppStoreProject(updated);
    runner.appendSystemLog(
      keepCopy
          ? 'Đã tách ${updated.name} khỏi ${sourceName ?? 'dự án dùng chung'} và giữ bản sao P8 riêng.'
          : 'Đã tách ${updated.name} khỏi cấu hình P8 dùng chung${sourceName == null ? '' : ' với $sourceName'}.',
    );
    return findAppStoreProjectById(updated.id) ?? updated;
  }

  Future<void> refreshAllChPlayProjects() async {
    if (runner.isBusy) {
      runner.appendSystemLog('Đợi lệnh đang chạy xong rồi làm mới.');
      return;
    }

    isRefreshingChPlay.value = true;
    try {
      for (final project in chPlayProjects.toList()) {
        await _refreshChPlayProject(project);
      }
    } finally {
      isRefreshingChPlay.value = false;
    }
  }

  Future<void> refreshAllStoreProjects() async {
    if (runner.isBusy) {
      runner.appendSystemLog('Đợi lệnh đang chạy xong rồi làm mới.');
      return;
    }

    isRefreshingChPlay.value = chPlayProjects.isNotEmpty;
    isRefreshingAppStore.value = appStoreProjects.isNotEmpty;
    try {
      for (final project in chPlayProjects.toList()) {
        await _refreshChPlayProject(project);
      }
      for (final project in appStoreProjects.toList()) {
        await _refreshAppStoreProject(project);
      }
    } finally {
      isRefreshingChPlay.value = false;
      isRefreshingAppStore.value = false;
    }
  }

  Future<void> refreshChPlayProject(ChPlayProject project) async {
    if (runner.isBusy) {
      runner.appendSystemLog('Đợi lệnh đang chạy xong rồi làm mới.');
      return;
    }

    await _refreshChPlayProject(project);
  }

  Future<void> refreshAppStoreProject(AppStoreProject project) async {
    if (runner.isBusy) {
      runner.appendSystemLog('Đợi lệnh đang chạy xong rồi làm mới.');
      return;
    }

    await _refreshAppStoreProject(project);
  }

  Future<void> loadProject(String path) async {
    isLoadingProject.value = true;
    projectError.value = '';

    try {
      await MacStoreRepositoryAccess.restore(path);
      final loadedProject = await catalog.inspect(path);
      if (_generatedReleaseContext != null &&
          !p.equals(
            _generatedReleaseContext!.projectPath,
            loadedProject.path,
          )) {
        _clearGeneratedReleaseContext(clearReleaseNotes: true);
      }
      project.value = loadedProject;
      _loadResourceCatalogForProject(loadedProject.path);
      playUploadChoice.value = loadedProject.hasPlayReleaseTools
          ? PlayUploadChoice.ask
          : PlayUploadChoice.skip;
      uploadPlayListingImages.value = false;
      validatePlayImages.value = loadedProject.imageValidator != null;
      await store.saveProjectPath(loadedProject.path);
      recentPaths.assignAll(_initialProjectPaths());
      _refreshCiCdInstallPlan();
      unawaited(refreshArfAvailability());
      unawaited(refreshCurrentProjectIosCompliance());
    } on FileSystemException catch (error) {
      _clearGeneratedReleaseContext(clearReleaseNotes: true);
      project.value = null;
      _clearResourceCatalogState();
      projectError.value = error.message;
      _refreshCiCdInstallPlan();
    } catch (error) {
      _clearGeneratedReleaseContext(clearReleaseNotes: true);
      project.value = null;
      _clearResourceCatalogState();
      projectError.value = error.toString();
      _refreshCiCdInstallPlan();
    } finally {
      isLoadingProject.value = false;
    }
  }

  Future<void> checkCiCdDependencies() async {
    if (isCheckingCiCdDependencies.value) return;

    isCheckingCiCdDependencies.value = true;
    cicdSetupStatus.value = 'Đang kiểm tra dependency CI/CD...';
    try {
      final snapshot = await cicdDoctor.checkAll(
        projectPath: project.value?.path,
      );
      cicdDependencySnapshot.value = snapshot;
      _refreshCiCdInstallPlan();
      final actionableCount = snapshot.checks
          .where((check) => check.isActionable)
          .length;
      cicdSetupStatus.value = actionableCount == 0
          ? 'Mọi dependency đã kiểm tra đều sẵn sàng.'
          : '$actionableCount mục cần xử lý.';
    } catch (error) {
      cicdSetupStatus.value = 'Doctor lỗi: $error';
      runner.appendSystemLog('CI/CD doctor lỗi: $error');
    } finally {
      isCheckingCiCdDependencies.value = false;
    }
  }

  void toggleCiCdSetupOption(String optionId, bool selected) {
    if (selected) {
      selectedCiCdSetupOptionIds.add(optionId);
    } else {
      selectedCiCdSetupOptionIds.remove(optionId);
    }
    _refreshCiCdInstallPlan();
  }

  void setCiCdSetupGroupSelected(CiCdSetupGroup group, bool selected) {
    final optionIds = CiCdSetupCatalog.optionsForGroup(
      group,
    ).map((option) => option.id);
    if (selected) {
      selectedCiCdSetupOptionIds.addAll(optionIds);
    } else {
      selectedCiCdSetupOptionIds.removeWhere(optionIds.toSet().contains);
    }
    _refreshCiCdInstallPlan();
  }

  void selectCiCdInstallStep(CiCdInstallStep step) {
    selectedCiCdInstallStep.value = step;
  }

  Future<int> runCiCdInstallStep(CiCdInstallStep step) async {
    if (runner.isBusy || isRunningCiCdInstallStep.value) {
      runner.appendSystemLog('Đợi lệnh đang chạy xong rồi thiết lập.');
      return -1;
    }

    isRunningCiCdInstallStep.value = true;
    cicdSetupStatus.value = 'Đang chạy ${step.label}...';
    try {
      final exitCode = await cicdInstaller.runInstallStep(
        step: step,
        runner: runner,
      );
      if (exitCode == 0) {
        cicdSetupStatus.value = 'Xong ${step.label}. Đang kiểm tra lại...';
        await checkCiCdDependencies();
      } else {
        cicdSetupStatus.value = '${step.label} lỗi, exit code $exitCode.';
      }
      return exitCode;
    } catch (error) {
      cicdSetupStatus.value = '${step.label} failed: $error';
      runner.appendSystemLog('Bước thiết lập CI/CD lỗi: $error');
      return -1;
    } finally {
      isRunningCiCdInstallStep.value = false;
    }
  }

  Future<void> openCiCdInstallFallback(CiCdInstallStep step) async {
    final fallbackUrl = step.fallbackUrl.trim();
    if (fallbackUrl.isEmpty) {
      cicdSetupStatus.value = 'Bước thủ công: ${step.description}';
      return;
    }

    final opened = await launchUrl(
      Uri.parse(fallbackUrl),
      mode: LaunchMode.externalApplication,
    );
    cicdSetupStatus.value = opened
        ? 'Đã mở hướng dẫn cho ${step.label}.'
        : 'Không mở được hướng dẫn cho ${step.label}.';
  }

  void _refreshCiCdInstallPlan() {
    final snapshot = cicdDependencySnapshot.value;
    if (isMacStoreBuild || snapshot == null) {
      cicdInstallSteps.clear();
      selectedCiCdInstallStep.value = null;
      return;
    }

    final selectedOptionIds = selectedCiCdSetupOptionIds.toSet();
    final selectedGroups = CiCdSetupCatalog.groupsForOptionIds(
      selectedOptionIds,
    );
    final selectedCheckIds = CiCdSetupCatalog.checkIdsForOptionIds(
      selectedOptionIds,
    );

    final steps = cicdInstaller.buildInstallPlan(
      snapshot: snapshot,
      selectedGroups: selectedGroups,
      selectedCheckIds: selectedCheckIds,
      projectPath: project.value?.path ?? snapshot.projectPath,
    );
    cicdInstallSteps.assignAll(steps);
    final selected = selectedCiCdInstallStep.value;
    if (selected == null) return;
    final stillExists = steps.any((step) => step.id == selected.id);
    if (!stillExists) selectedCiCdInstallStep.value = null;
  }

  Future<void> removeRecentProject(String path) async {
    await store.removeRecentProjectPath(path);
    recentPaths.assignAll(_initialProjectPaths());
    runner.appendSystemLog('Đã bỏ ${p.basename(path)} khỏi danh sách gần đây.');
  }

  Future<void> runScript(ReleaseScript script) async {
    final currentProject = project.value;
    if (currentProject == null || runner.isBusy) return;
    if (!arfRunner.isBusy) {
      activeLogChannel.value = ConsoleLogChannel.main;
    }

    final environment = {
      'FASTLANE_SKIP_SCREEN': '1',
      'TTY_SCREEN_WIDTH': '120',
      'TTY_SCREEN_HEIGHT': '40',
    };

    if (script.kind == ReleaseScriptKind.deploy) {
      await _runDeploy(currentProject, script, environment);
      return;
    }

    lastConsoleError.value = null;
    _lastConsoleRetryAction = () => runScript(script);
    final customArgs = _customArgs();
    final healer = releaseHealer;
    if (healer == null) {
      await runner.run(
        project: currentProject,
        script: script,
        args: customArgs,
        environment: environment,
        clearLog: true,
      );
      await _refreshProjectSnapshot(currentProject.path);
      return;
    }

    final isUpload =
        script.kind == ReleaseScriptKind.release ||
        script.kind == ReleaseScriptKind.deploy;
    final healed = await healer.runWithHealing<CommandRunResult>(
      context: ReleaseHealContext(
        projectPath: currentProject.path,
        projectName: currentProject.name,
        platform: ReleaseHealPlatform.android,
        flowSource: ReleaseHealFlowSource.script,
        stepLabel: script.fileName,
        commandLabel: './${script.fileName} ${customArgs.join(' ')}'.trim(),
        isUploadStep: isUpload,
        geminiApiKeyOverride: geminiApiKeyController.text,
      ),
      requestApproval: onApproveFix,
      execute: (attempt, state) async {
        final res = await runner.runWithOutput(
          project: currentProject,
          script: script,
          args: customArgs,
          environment: environment,
          clearLog: attempt == 1,
        );
        return HealedAttemptOutput<CommandRunResult>(
          succeeded: res.exitCode == 0,
          value: res,
          output: res.output,
          exitCode: res.exitCode,
          errorMessage: res.exitCode == 0
              ? null
              : '${script.fileName} lỗi, exit code ${res.exitCode}.',
        );
      },
    );
    if (!healed.succeeded) {
      lastConsoleError.value = healed.errorRecord;
    }

    await _refreshProjectSnapshot(currentProject.path);
  }

  Future<ReleaseWorkflowRun> prepareAutomatedRelease(
    String track, {
    String? versionName,
    int? versionCode,
    bool? enableAutoHeal,
    ReleaseFixApprovalCallback? onApproveFixOverride,
  }) async {
    final currentProject = project.value;
    if (currentProject == null) {
      throw const ReleaseWorkflowException(
        'Chọn dự án trước khi chuẩn bị release.',
      );
    }
    final managedProject = _chPlayProjectByPath(currentProject.path);
    if (managedProject == null) {
      throw const ReleaseWorkflowException(
        'Thêm dự án này ở Bản trên store > CH Play trước khi release.',
      );
    }
    final credentials = await readChPlayCredentials(managedProject.id);
    var resolvedGeminiKey = geminiApiKeyController.text.trim();
    if (resolvedGeminiKey.isEmpty) {
      try {
        resolvedGeminiKey = (await geminiEnv.readApiKey())?.trim() ?? '';
        if (resolvedGeminiKey.isNotEmpty) {
          geminiApiKeyController.text = resolvedGeminiKey;
          _syncGeminiKeyState();
        }
      } catch (_) {
        // Ignore env read errors; release workflow will use Workers AI or safe fallback.
      }
    }
    final shouldDeliver =
        telegramReleaseSettings.value.autoSendEnabled ||
        googleDriveReleaseSettings.value.sendApkLinkToTelegramEnabled;
    return releaseWorkflow.prepare(
      ReleaseWorkflowConfig(
        project: currentProject,
        playProject: managedProject,
        credentials: credentials,
        track: track,
        geminiApiKey: resolvedGeminiKey,
        releaseNotePrompt: releaseNotePromptController.text,
        uploadListingImages: uploadPlayListingImages.value,
        validateListingImages: validatePlayImages.value,
        postReleaseStepCount: 1 + (shouldDeliver ? 1 : 0),
        versionName: versionName,
        versionCode: versionCode,
        enableAutoHeal: enableAutoHeal,
        onApproveFix: onApproveFixOverride ?? onApproveFix,
      ),
    );
  }

  Future<ReleaseWorkflowRun> startAutomatedRelease({
    bool trackUsage = true,
  }) async {
    if (!arfRunner.isBusy) {
      activeLogChannel.value = ConsoleLogChannel.main;
    }
    final result = await releaseWorkflow.start(
      postProcessor: _runAutomatedReleasePostProcessing,
      trackUsage: trackUsage,
    );
    final currentProject = project.value;
    if (currentProject != null) {
      await _refreshProjectSnapshot(currentProject.path);
    }
    await _shutdownAfterSuccessfulDeploy(
      result.isCompleted && !result.hasWarning,
    );
    return result;
  }

  Future<ReleaseWorkflowRun> retryAutomatedRelease({
    bool trackUsage = true,
  }) async {
    final result = await releaseWorkflow.retryFailedStep(
      trackUsage: trackUsage,
    );
    final currentProject = project.value;
    if (currentProject != null) {
      await _refreshProjectSnapshot(currentProject.path);
    }
    await _shutdownAfterSuccessfulDeploy(
      result.isCompleted && !result.hasWarning,
    );
    return result;
  }

  Future<void> cancelAutomatedRelease() {
    shutdownAfterDeploy.value = false;
    return releaseWorkflow.cancel();
  }

  Future<void> openReleaseArtifact(String path) async {
    final file = File(path);
    if (!file.existsSync()) {
      runner.appendSystemLog('Artifact của bản release không còn: $path');
      return;
    }
    try {
      if (Platform.isWindows) {
        await Process.start('explorer.exe', ['/select,', file.path]);
      } else if (Platform.isMacOS) {
        await Process.start('open', ['-R', file.path]);
      } else {
        await Process.start('xdg-open', [file.parent.path]);
      }
    } on ProcessException catch (error) {
      runner.appendSystemLog(
        'Không mở được artifact release: ${error.message}',
      );
    }
  }

  Future<void> runFastlaneLane(ReleaseFastlaneLane lane) async {
    final currentProject = project.value;
    if (currentProject == null || runner.isBusy) return;
    if (!arfRunner.isBusy) {
      activeLogChannel.value = ConsoleLogChannel.main;
    }

    lastConsoleError.value = null;
    _lastConsoleRetryAction = () => runFastlaneLane(lane);
    final customArgs = _customArgs();
    final flavor =
        lane.platform != 'ios' &&
            (lane.name == 'build_aab' || lane.name == 'upload_to_chplay')
        ? AndroidCicdCloneService.resolveReleaseFlavor(currentProject.path)
        : null;
    final environment = {
      'FASTLANE_SKIP_SCREEN': '1',
      'TTY_SCREEN_WIDTH': '120',
      'TTY_SCREEN_HEIGHT': '40',
      'ANDROID_FLAVOR': ?flavor,
    };
    final healer = releaseHealer;
    if (healer == null) {
      await runner.runFastlaneLane(
        project: currentProject,
        lane: lane,
        args: customArgs,
        environment: environment,
        clearLog: true,
      );
      await _refreshProjectSnapshot(currentProject.path);
      return;
    }

    final platform = lane.platform == 'ios'
        ? ReleaseHealPlatform.ios
        : lane.platform == 'android'
        ? ReleaseHealPlatform.android
        : ReleaseHealPlatform.unknown;
    final lowerName = lane.name.toLowerCase();
    final isUpload =
        lowerName.contains('upload') ||
        lowerName.contains('deploy') ||
        lowerName.contains('release') ||
        lowerName.contains('submit');

    final healed = await healer.runWithHealing<CommandRunResult>(
      context: ReleaseHealContext(
        projectPath: currentProject.path,
        projectName: currentProject.name,
        platform: platform,
        flowSource: ReleaseHealFlowSource.fastlaneLane,
        stepLabel: lane.label,
        commandLabel: lane.command,
        isUploadStep: isUpload,
        geminiApiKeyOverride: geminiApiKeyController.text,
      ),
      requestApproval: onApproveFix,
      execute: (attempt, state) async {
        final res = await runner.runFastlaneLaneWithOutput(
          project: currentProject,
          lane: lane,
          args: customArgs,
          environment: environment,
          clearLog: attempt == 1,
        );
        return HealedAttemptOutput<CommandRunResult>(
          succeeded: res.exitCode == 0,
          value: res,
          output: res.output,
          exitCode: res.exitCode,
          errorMessage: res.exitCode == 0
              ? null
              : 'Lane ${lane.name} lỗi, exit code ${res.exitCode}.',
        );
      },
    );
    if (!healed.succeeded) {
      lastConsoleError.value = healed.errorRecord;
    }

    await _refreshProjectSnapshot(currentProject.path);
  }

  Future<void> retryLastConsoleAction() async {
    final action = _lastConsoleRetryAction;
    if (action == null || runner.isBusy) return;
    await action();
  }

  bool get canRetryLastConsoleAction => _lastConsoleRetryAction != null;

  Future<void> pullBranchFromRemote({
    required String remote,
    required String branch,
  }) async {
    final currentProject = project.value;
    if (currentProject == null) {
      runner.appendSystemLog('Chọn dự án trước khi pull từ remote.');
      return;
    }
    if (runner.isBusy) return;

    final remoteName = remote.trim();
    final branchName = branch.trim();
    if (remoteName.isEmpty || branchName.isEmpty) {
      runner.appendSystemLog('Phải có remote và branch để pull.');
      return;
    }

    await runner.runCommand(
      workingDirectory: currentProject.path,
      statusLabel: 'git pull $remoteName/$branchName',
      activePath: 'extended:git-pull',
      executable: 'git',
      arguments: ['pull', remoteName, branchName],
      clearLog: true,
    );

    await _refreshProjectSnapshot(currentProject.path);
  }

  Future<void> checkFastlaneVersionAndUpdate() async {
    final currentProject = project.value;
    if (currentProject == null) {
      runner.appendSystemLog('Chọn dự án trước khi cập nhật Fastlane.');
      return;
    }
    if (runner.isBusy) return;

    final workingDirectory = currentProject.androidDirectory.existsSync()
        ? currentProject.androidDirectory.path
        : currentProject.path;

    runner.beginWorkflow(totalSteps: 2, label: 'Cập nhật Fastlane');
    var succeeded = false;
    try {
      final versionExitCode = await runner.runCommand(
        workingDirectory: workingDirectory,
        statusLabel: 'fastlane --version',
        activePath: 'extended:fastlane-version',
        executable: runner.resolveFastlaneExecutable(),
        arguments: const ['--version'],
        clearLog: true,
        allowDuringWorkflow: true,
      );
      if (versionExitCode != 0) return;

      final updateArguments = _fastlaneGemUpdateArguments();
      final updateExitCode = await runner.runCommand(
        workingDirectory: workingDirectory,
        statusLabel: 'gem update fastlane --user-install',
        activePath: 'extended:fastlane-update',
        executable: runner.resolveGemExecutable(),
        arguments: updateArguments,
        clearLog: false,
        allowDuringWorkflow: true,
      );
      succeeded = updateExitCode == 0;
    } finally {
      runner.finishWorkflow(success: succeeded);
      await _refreshProjectSnapshot(currentProject.path);
    }
  }

  Future<void> runFlutterClean() async {
    await _runFlutterCommand(
      statusLabel: 'flutter clean',
      activePath: 'extended:flutter-clean',
      arguments: const ['clean'],
    );
  }

  Future<void> runFlutterPubGet() async {
    await _runFlutterCommand(
      statusLabel: 'flutter pub get',
      activePath: 'extended:flutter-pub-get',
      arguments: const ['pub', 'get'],
    );
  }

  Future<String?> refreshArfAvailability() async {
    try {
      final resolver =
          _resolveArfExecutableOverride ?? runner.resolveArfExecutable;
      final resolved = (await resolver())?.trim();
      final next = (resolved == null || resolved.isEmpty) ? null : resolved;
      arfExecutablePath.value = next;
      return next;
    } catch (_) {
      arfExecutablePath.value = null;
      return null;
    }
  }

  Future<void> runArfLocalIosBuildStop() => arfRunner.stop();

  Future<int> runArfLocalIosBuild() async {
    final currentProject = project.value;
    if (currentProject == null) {
      arfRunner.appendSystemLog('Chọn dự án trước khi build iOS bằng ARF.');
      return -1;
    }
    if (arfRunner.isBusy) return -1;

    final executable = await refreshArfAvailability();
    if (executable == null) {
      arfRunner.appendSystemLog('Tính năng cần ARF build script.');
      return -1;
    }

    final pubspec = File(p.join(currentProject.path, 'pubspec.yaml'));
    if (!pubspec.existsSync()) {
      arfRunner.appendSystemLog('Dự án đang chọn không có file pubspec.yaml.');
      return -1;
    }
    if (!currentProject.hasIosDirectory) {
      arfRunner.appendSystemLog('Dự án đang chọn không có thư mục ios.');
      return -1;
    }

    // Switch main log viewer to ARF automatically when the main runner is idle;
    // when Android Release is running in parallel, keep the active view intact
    // and let the user toggle between Release & ARF iOS tabs freely.
    if (!runner.isBusy) {
      activeLogChannel.value = ConsoleLogChannel.arfIos;
    }

    arfLocalBuildProjectPath.value = currentProject.path;
    final activeAndroidRun = releaseWorkflow.currentRun.value;
    final sameProjectAndroidRunning =
        releaseWorkflow.isRunning &&
        activeAndroidRun != null &&
        p.equals(
          p.normalize(activeAndroidRun.projectPath),
          p.normalize(currentProject.path),
        );
    final androidMutatingStep = activeAndroidRun?.activeStep?.kind;
    final clearBeforeStart = true;

    try {
      if (clearBeforeStart) {
        arfRunner.clearLog();
      }
      if (sameProjectAndroidRunning &&
          (androidMutatingStep == ReleaseWorkflowStepKind.versionCode ||
              androidMutatingStep == ReleaseWorkflowStepKind.versionName ||
              androidMutatingStep == ReleaseWorkflowStepKind.commit)) {
        arfRunner.appendSystemLog(
          '[Song song] Android Release đang ở bước ${activeAndroidRun.activeStep?.label} trên cùng dự án — ARF iOS vẫn chạy song song.',
        );
      }

      // Automatically declare ITSAppUsesNonExemptEncryption=false if missing
      // so the archived IPA does not trigger TestFlight "Missing Compliance".
      final complianceFix = await iosExportCompliance.fixProject(
        currentProject.path,
      );
      if (complianceFix.changed) {
        arfRunner.appendSystemLog(
          '[Export Compliance] ${complianceFix.message} '
          '(tự động tránh lỗi Missing Compliance trên TestFlight).',
        );
        unawaited(refreshCurrentProjectIosCompliance());
      }

      final exitCode = await arfRunner.runCommand(
        workingDirectory: currentProject.path,
        statusLabel: 'ARF local build iOS (${currentProject.name})',
        activePath: arfLocalIosBuildActivePath,
        executable: executable,
        arguments: [
          'release',
          currentProject.path,
          '--build-only',
          '--ios-only',
          '--no-smoke',
          '--open',
          '-v',
        ],
        clearLog: false,
        projectName: currentProject.name,
      );
      if (exitCode == 0) {
        arfRunner.appendSystemLog(
          'Đã build iOS local xong và mở Xcode Organizer để upload thủ công.',
        );
      } else if (releaseHealer != null) {
        final record = await releaseHealer!.recordFailure(
          ReleaseFailureInput(
            context: ReleaseHealContext(
              projectPath: currentProject.path,
              projectName: currentProject.name,
              platform: ReleaseHealPlatform.ios,
              flowSource: ReleaseHealFlowSource.script,
              stepLabel: 'ARF local build iOS',
              commandLabel:
                  'arf release ${currentProject.path} --build-only --ios-only --no-smoke --open -v',
            ),
            output: arfRunner.logLines.join('\n'),
            exitCode: exitCode,
            errorMessage: 'ARF local build iOS lỗi, exit code $exitCode.',
          ),
        );
        if (!runner.isBusy) {
          lastConsoleError.value = record;
        }
      }
      if (!runner.isBusy) {
        await _refreshProjectSnapshot(currentProject.path);
      }
      return exitCode;
    } finally {
      arfLocalBuildProjectPath.value = null;
    }
  }

  Future<IosExportComplianceInspection?>
  refreshCurrentProjectIosCompliance() async {
    final currentProject = project.value;
    if (currentProject == null) {
      currentProjectIosCompliance.value = null;
      return null;
    }
    try {
      final inspection = await iosExportCompliance.inspectProject(
        currentProject.path,
      );
      if (project.value?.path == currentProject.path) {
        currentProjectIosCompliance.value = inspection;
      }
      return inspection;
    } catch (_) {
      return null;
    }
  }

  Future<IosExportComplianceFixResult?>
  fixCurrentProjectIosMissingCompliance() async {
    final currentProject = project.value;
    if (currentProject == null) {
      iosComplianceStatus.value = 'Chọn dự án trước khi fix Missing Compliance.';
      runner.appendSystemLog(iosComplianceStatus.value);
      return null;
    }
    if (isFixingIosCompliance.value) return null;

    isFixingIosCompliance.value = true;
    try {
      final result = await iosExportCompliance.fixProject(currentProject.path);
      iosComplianceStatus.value = '${currentProject.name}: ${result.message}';
      runner.appendSystemLog('[Export Compliance] ${iosComplianceStatus.value}');
      await refreshCurrentProjectIosCompliance();
      return result;
    } catch (error) {
      iosComplianceStatus.value = 'Fix Missing Compliance lỗi: $error';
      runner.appendSystemLog('[Export Compliance] ${iosComplianceStatus.value}');
      return null;
    } finally {
      isFixingIosCompliance.value = false;
    }
  }

  Future<IosExportComplianceBatchResult?>
  fixAllProjectsIosMissingCompliance() async {
    if (isFixingIosCompliance.value) return null;
    isFixingIosCompliance.value = true;
    try {
      final paths = <String>[
        if (project.value != null) project.value!.path,
        ...recentPaths,
        ...chPlayProjects.map((item) => item.path),
        ...appStoreProjects.map((item) => item.path),
      ];
      final batch = await iosExportCompliance.fixProjects(paths);
      final summary =
          'Quét ${batch.results.length} dự án: đã fix ${batch.fixedCount}, '
          'đã khai báo ${batch.alreadyDeclaredCount}, '
          'bỏ qua (không có iOS) ${batch.skippedCount}'
          '${batch.failedCount > 0 ? ', lỗi ${batch.failedCount}' : ''}.';
      iosComplianceStatus.value = summary;
      runner.appendSystemLog('[Export Compliance] $summary');
      for (final item in batch.results) {
        if (item.changed || item.status == IosExportComplianceFixStatus.failed) {
          runner.appendSystemLog(
            '  • ${p.basename(item.projectPath)}: ${item.message}',
          );
        }
      }
      await refreshCurrentProjectIosCompliance();
      return batch;
    } catch (error) {
      iosComplianceStatus.value = 'Quét & fix Missing Compliance lỗi: $error';
      runner.appendSystemLog('[Export Compliance] ${iosComplianceStatus.value}');
      return null;
    } finally {
      isFixingIosCompliance.value = false;
    }
  }

  Future<AndroidCicdClonePreview?> previewAndroidCicdClone({
    AndroidCicdCloneMode mode = AndroidCicdCloneMode.adaptive,
    bool overwriteExisting = true,
  }) async {
    final currentProject = project.value;
    if (currentProject == null) {
      runner.appendSystemLog('Chọn dự án trước khi clone Android CI/CD.');
      return null;
    }
    if (runner.isBusy) return null;

    try {
      return await androidCicdCloner.preview(
        currentProject.path,
        mode: mode,
        overwriteExisting: overwriteExisting,
      );
    } on FileSystemException catch (error) {
      runner.appendSystemLog(error.message);
      return null;
    } catch (error) {
      runner.appendSystemLog('Chuẩn bị clone Android CI/CD lỗi: $error');
      return null;
    }
  }

  Future<void> applyAndroidCicdClone(AndroidCicdClonePreview preview) async {
    if (runner.isBusy) return;

    try {
      runner.clearLog();
      runner.appendSystemLog(
        'Đang clone Android CI/CD vào ${preview.projectPath}',
      );
      final result = await androidCicdCloner.apply(preview);

      runner.appendSystemLog(
        'Clone Android CI/CD xong: ghi ${result.writtenFiles.length} file, '
        'bỏ qua ${result.skippedFiles.length}.',
      );
      for (final file in result.writtenFiles) {
        runner.appendSystemLog('Đã ghi $file');
      }
      for (final file in result.skippedFiles) {
        runner.appendSystemLog('Bỏ qua $file');
      }
      for (final warning in preview.warnings) {
        runner.appendSystemLog('Cảnh báo: $warning');
      }

      await _refreshProjectSnapshot(preview.projectPath);
    } on FileSystemException catch (error) {
      runner.appendSystemLog(error.message);
    } catch (error) {
      runner.appendSystemLog('Clone Android CI/CD lỗi: $error');
    }
  }

  Future<AndroidKeystoreGenerationResult?> generateAndroidKeystore({
    String? projectPath,
    String keyAlias = defaultAndroidKeyAlias,
    String? storePassword,
    bool forceRecreate = false,
  }) async {
    if (runner.isBusy || isGeneratingAndroidKeystore.value) return null;

    final targetPath = projectPath ?? project.value?.path;
    if (targetPath == null || targetPath.trim().isEmpty) {
      runner.appendSystemLog('Chọn dự án trước khi tạo Android JKS.');
      return null;
    }

    isGeneratingAndroidKeystore.value = true;
    runner.runState.value = ReleaseRunnerState.running;
    runner.status.value = 'Đang tạo Android JKS';
    runner.clearLog();
    runner.appendSystemLog(
      'Đang tạo Android upload keystore cho ${p.basename(targetPath)}...',
    );

    try {
      final result = await androidKeystores.generate(
        projectPath: targetPath,
        keyAlias: keyAlias,
        storePassword: storePassword,
        forceRecreate: forceRecreate,
      );
      runner.appendSystemLog('Đã tạo Android upload keystore.');
      runner.appendSystemLog('Keystore: ${result.keystorePath}');
      runner.appendSystemLog('Đã cập nhật android/env.properties.');
      runner.appendSystemLog('Đã cập nhật android/key.properties.');
      runner.runState.value = ReleaseRunnerState.completed;
      runner.status.value = 'Xong';

      final currentProject = project.value;
      if (currentProject != null && p.equals(currentProject.path, targetPath)) {
        await _refreshProjectSnapshot(targetPath);
      }
      return result;
    } on FileSystemException catch (error) {
      runner.appendSystemLog(error.message);
      runner.runState.value = ReleaseRunnerState.failed;
      runner.status.value = 'Lỗi';
      return null;
    } catch (error) {
      runner.appendSystemLog('Tạo Android JKS lỗi: $error');
      runner.runState.value = ReleaseRunnerState.failed;
      runner.status.value = 'Lỗi';
      return null;
    } finally {
      isGeneratingAndroidKeystore.value = false;
    }
  }

  Future<void> validateImages() async {
    final currentProject = project.value;
    final validator = currentProject?.imageValidator;
    if (currentProject == null || validator == null || runner.isBusy) {
      return;
    }

    await runner.run(
      project: currentProject,
      script: validator,
      clearLog: true,
    );
  }

  void sendInput() {
    final target = activeLogRunner;
    if (target.yesNoPrompt.value != null) return;

    final value = stdinController.text;

    target.sendInput(value);
    stdinController.clear();
  }

  void sendYesNoInput(bool yes) {
    final target = activeLogRunner;
    if (!target.isRunning.value || target.yesNoPrompt.value == null) return;

    target.sendInput(yes ? 'y' : 'n');
  }

  void clearLog() {
    activeLogRunner.clearLog();
  }

  Future<void> saveGeminiApiKey() async {
    final apiKey = geminiApiKeyController.text.trim();
    if (apiKey.isEmpty) {
      releaseNoteAiStatus.value = 'Phải có Gemini API key.';
      return;
    }

    try {
      await geminiEnv.saveApiKey(apiKey);
      releaseNoteAiStatus.value = 'Đã lưu Gemini API key vào .env.';
    } catch (error) {
      releaseNoteAiStatus.value = 'Lưu Gemini API key lỗi: $error';
      runner.appendSystemLog('Lưu Gemini API key lỗi: $error');
    }
  }

  Future<void> generateReleaseNotes() async {
    final currentProject = project.value;
    if (currentProject == null) {
      releaseNoteAiStatus.value = 'Chọn dự án trước khi tạo note.';
      return;
    }
    if (runner.isBusy ||
        isGeneratingReleaseNotes.value ||
        isSendingTelegram.value) {
      return;
    }

    var apiKey = geminiApiKeyController.text.trim();
    if (apiKey.isEmpty) {
      try {
        apiKey = (await geminiEnv.readApiKey())?.trim() ?? '';
        if (apiKey.isNotEmpty) {
          geminiApiKeyController.text = apiKey;
          _syncGeminiKeyState();
        }
      } catch (_) {
        // Fall through to Workers AI if configured.
      }
    }
    if (apiKey.isEmpty && !releaseNotesGenerator.hasFallbackModel) {
      releaseNoteAiStatus.value = 'Phải có Gemini API key.';
      return;
    }

    isGeneratingReleaseNotes.value = true;
    _clearGeneratedReleaseContext();
    releaseNoteAiStatus.value = apiKey.isEmpty
        ? 'Đang tạo release note bằng Workers AI từ lịch sử git...'
        : 'Đang tạo release note từ lịch sử git...';

    try {
      if (apiKey.isNotEmpty) {
        await geminiEnv.saveApiKey(apiKey);
      }
      final result = await releaseNotesGenerator.generate(
        project: currentProject,
        apiKey: apiKey,
        customPrompt: releaseNotePromptController.text,
        releaseVersionName: normalizeReleaseVersionName(
          currentProject.pubspecVersion,
        ),
      );
      releaseNotesController.text = result.notes;
      _generatedReleaseContext = _GeneratedReleaseContext(
        projectPath: currentProject.path,
        appDisplayName: result.appDisplayName,
        version: result.version,
      );
      hasTelegramReleaseContext.value = true;

      final noteLength = result.notes.runes.length;
      final fallbackLabel = result.usedFallbackRange
          ? ' using fallback range'
          : '';
      final modelLabel = result.usedQuotaFallback
          ? (apiKey.isEmpty
                ? ' Workers AI đã viết (chưa có Gemini key).'
                : ' Gemini hết quota nên Workers AI đã viết.')
          : '';
      releaseNoteAiStatus.value = noteLength > _playReleaseNoteCharacterLimit
          ? 'Đã tạo $noteLength ký tự$fallbackLabel. Xem lại trước khi upload.'
                '$modelLabel'
          : 'Tạo từ ${result.gitRangeLabel} (${result.commitCount} commit).'
                '$modelLabel';
      runner.appendSystemLog(
        'Đã tạo release note từ ${result.gitRangeLabel} '
        '(${result.commitCount} commit).$modelLabel',
      );
      if (noteLength > _playReleaseNoteCharacterLimit) {
        runner.appendSystemLog(
          'Release note dài $noteLength ký tự; Google Play chỉ cho '
          '$_playReleaseNoteCharacterLimit ký tự mỗi ngôn ngữ.',
        );
      }
      if (result.version == null) {
        runner.appendSystemLog(
          'Project version is unavailable; Telegram will use "không xác định".',
        );
      }
      if (telegramReleaseSettings.value.autoSendEnabled) {
        await _sendTelegramRelease(
          context: _generatedReleaseContext!,
          releaseNotes: result.notes,
          automatic: true,
        );
      }
    } catch (error) {
      releaseNoteAiStatus.value = 'Tạo release note lỗi: $error';
      runner.appendSystemLog('Tạo release note lỗi: $error');
    } finally {
      isGeneratingReleaseNotes.value = false;
    }
  }

  Future<void> saveTelegramConfiguration() async {
    final saved = await _persistTelegramConfiguration(requireComplete: false);
    if (saved) {
      telegramReleaseStatus.value = 'Đã lưu cài đặt Telegram.';
    }
  }

  Future<void> setTelegramAutoSendEnabled(bool enabled) async {
    final saved = await _persistTelegramConfiguration(
      requireComplete: enabled,
      autoSendEnabled: enabled,
    );
    if (saved) {
      telegramReleaseStatus.value = enabled
          ? 'Đã bật tự động gửi Telegram.'
          : 'Đã tắt tự động gửi Telegram.';
    }
  }

  Future<void> testTelegramConfiguration() async {
    if (isSendingTelegram.value || isGeneratingReleaseNotes.value) return;
    isSendingTelegram.value = true;
    telegramReleaseStatus.value = 'Đang gửi tin nhắn thử Telegram...';
    try {
      final saved = await _persistTelegramConfiguration(requireComplete: true);
      if (!saved) return;
      await telegramReleaseNotifications.sendTestMessage();
      telegramReleaseStatus.value = 'Đã gửi tin nhắn thử Telegram.';
      runner.appendSystemLog('Đã gửi tin nhắn thử Telegram.');
    } catch (error) {
      telegramReleaseStatus.value = 'Thử Telegram lỗi: $error';
      runner.appendSystemLog('Thử Telegram lỗi: $error');
    } finally {
      isSendingTelegram.value = false;
    }
  }

  Future<void> sendCurrentReleaseNoteToTelegram() async {
    if (isSendingTelegram.value || isGeneratingReleaseNotes.value) return;
    final context = _generatedReleaseContext;
    final currentProject = project.value;
    if (context == null ||
        currentProject == null ||
        !p.equals(context.projectPath, currentProject.path)) {
      telegramReleaseStatus.value =
          'Tạo release note cho dự án đang chọn trước khi gửi.';
      return;
    }

    final notes = releaseNotesController.text.trim();
    if (notes.isEmpty) {
      telegramReleaseStatus.value = 'Phải có release note.';
      return;
    }

    await _sendTelegramRelease(
      context: context,
      releaseNotes: notes,
      automatic: false,
    );
  }

  Future<void> buildAndSendWindowsInstallerToTelegram() async {
    if (isBuildingInstaller.value || isSendingTelegram.value || runner.isBusy) {
      return;
    }

    final currentProject = project.value;
    if (currentProject == null) {
      installerDeliveryStatus.value =
          'Chọn dự án App Management Center trước khi build bộ cài.';
      return;
    }

    final telegramSaved = await _persistTelegramConfiguration(
      requireComplete: true,
    );
    if (!telegramSaved) {
      installerDeliveryStatus.value = telegramReleaseStatus.value;
      return;
    }

    isBuildingInstaller.value = true;
    installerDeliveryStatus.value = 'Đang build bộ cài Windows...';
    var workflowStarted = false;
    try {
      runner.beginWorkflow(totalSteps: 3, label: 'Build và gửi bộ cài Windows');
      workflowStarted = true;

      final artifact = await releaseInstallerArtifacts.build(
        project: currentProject,
      );
      runner.appendSystemLog(
        'Bộ cài Windows đã sẵn sàng: ${artifact.file.path}',
      );

      await _deliverReleaseInstaller(artifact);
      installerDeliveryStatus.value = 'Đã gửi bộ cài Windows qua Telegram.';
      runner.finishWorkflow(success: true);
    } catch (error) {
      installerDeliveryStatus.value = 'Luồng bộ cài Windows lỗi: $error';
      runner.appendSystemLog('Luồng bộ cài Windows lỗi: $error');
      if (workflowStarted) {
        runner.finishWorkflow(success: false);
      }
    } finally {
      isBuildingInstaller.value = false;
      await _refreshProjectSnapshot(currentProject.path);
    }
  }

  Future<bool> _sendTelegramRelease({
    required _GeneratedReleaseContext context,
    required String releaseNotes,
    required bool automatic,
  }) async {
    if (isSendingTelegram.value) return false;
    isSendingTelegram.value = true;
    telegramReleaseStatus.value = automatic
        ? 'Đang gửi release note vừa tạo qua Telegram...'
        : 'Đang gửi release note qua Telegram...';
    try {
      final saved = await _persistTelegramConfiguration(requireComplete: true);
      if (!saved) return false;
      await telegramReleaseNotifications.sendReleaseNote(
        appDisplayName: context.appDisplayName,
        version: context.version,
        releaseNotes: releaseNotes,
      );
      telegramReleaseStatus.value = 'Đã gửi release note qua Telegram.';
      runner.appendSystemLog(
        'Đã gửi release note qua Telegram cho ${context.appDisplayName} '
        '${context.version ?? 'không xác định'}.',
      );
      return true;
    } catch (error) {
      telegramReleaseStatus.value =
          'Đã tạo release note nhưng gửi Telegram lỗi: $error';
      runner.appendSystemLog('Gửi release note qua Telegram lỗi: $error');
      return false;
    } finally {
      isSendingTelegram.value = false;
    }
  }

  Future<bool> _persistTelegramConfiguration({
    required bool requireComplete,
    bool? autoSendEnabled,
  }) async {
    final token = telegramBotTokenController.text.trim();
    final chatId = telegramChatIdController.text.trim();
    final targetAutoSend =
        autoSendEnabled ?? telegramReleaseSettings.value.autoSendEnabled;
    if ((requireComplete || targetAutoSend) && token.isEmpty) {
      telegramReleaseStatus.value = 'Phải có Telegram bot token.';
      return false;
    }
    if ((requireComplete || targetAutoSend) && chatId.isEmpty) {
      telegramReleaseStatus.value = 'Phải có Telegram chat ID.';
      return false;
    }

    try {
      await telegramReleaseNotifications.saveBotToken(token);
      // copyWith keeps settings owned elsewhere, such as the Bot API server
      // the AAB checker moved the bot to.
      await telegramReleaseNotifications.saveSettings(
        telegramReleaseNotifications.settings.copyWith(
          autoSendEnabled: targetAutoSend,
          chatId: chatId,
        ),
      );
      _syncTelegramStateFromStore();
      return true;
    } catch (error) {
      telegramReleaseStatus.value = 'Lưu cài đặt Telegram lỗi: $error';
      runner.appendSystemLog('Lưu cài đặt Telegram lỗi: $error');
      return false;
    }
  }

  Future<void> saveGoogleDriveConfiguration() async {
    final saved = await _persistGoogleDriveConfiguration(
      requireClientId: false,
    );
    if (saved) {
      googleDriveReleaseStatus.value = 'Đã lưu cài đặt Google Drive.';
    }
  }

  Future<void> connectGoogleDrive() async {
    if (_isGoogleDriveBusy) return;
    isConnectingGoogleDrive.value = true;
    googleDriveReleaseStatus.value = 'Đang mở trang cấp quyền Google Drive...';
    try {
      final clientId = googleDriveOAuthClientIdController.text.trim();
      if (clientId.isEmpty) {
        googleDriveReleaseStatus.value = 'Phải có Google OAuth Client ID.';
        return;
      }

      await googleDriveReleaseUploads.connect(
        oauthClientId: clientId,
        oauthClientSecret: googleDriveOAuthClientSecretController.text,
      );
      await _loadGoogleDriveReleaseState();
      googleDriveReleaseStatus.value = 'Đã kết nối Google Drive.';
      runner.appendSystemLog('Đã kết nối Google Drive để dự phòng gửi APK.');
    } catch (error) {
      googleDriveReleaseStatus.value = 'Kết nối Google Drive lỗi: $error';
      runner.appendSystemLog('Kết nối Google Drive lỗi: $error');
    } finally {
      isConnectingGoogleDrive.value = false;
    }
  }

  Future<void> disconnectGoogleDrive() async {
    if (_isGoogleDriveBusy) return;
    isConnectingGoogleDrive.value = true;
    try {
      await googleDriveReleaseUploads.disconnect();
      await _loadGoogleDriveReleaseState();
      googleDriveReleaseStatus.value = 'Đã ngắt kết nối Google Drive.';
      runner.appendSystemLog('Đã ngắt kết nối Google Drive.');
    } catch (error) {
      googleDriveReleaseStatus.value = 'Ngắt kết nối Google Drive lỗi: $error';
      runner.appendSystemLog('Ngắt kết nối Google Drive lỗi: $error');
    } finally {
      isConnectingGoogleDrive.value = false;
    }
  }

  Future<void> testGoogleDriveConnection() async {
    if (_isGoogleDriveBusy) return;
    isTestingGoogleDrive.value = true;
    googleDriveReleaseStatus.value =
        'Đang thử thư mục upload trên Google Drive...';
    try {
      final saved = await _persistGoogleDriveConfiguration(
        requireClientId: true,
        requireCredentials: true,
      );
      if (!saved) return;

      final folder = await googleDriveReleaseUploads.testConnection();
      await _loadGoogleDriveReleaseState();
      googleDriveReleaseStatus.value =
          'Google Drive sẵn sàng: ${folder.name.isEmpty ? folder.id : folder.name}.';
      runner.appendSystemLog(
        'Thư mục APK trên Google Drive sẵn sàng: ${folder.id}',
      );
    } catch (error) {
      googleDriveReleaseStatus.value = 'Thử Google Drive lỗi: $error';
      runner.appendSystemLog('Thử Google Drive lỗi: $error');
    } finally {
      isTestingGoogleDrive.value = false;
    }
  }

  Future<void> buildOrUploadReleaseApkToGoogleDrive() async {
    if (_isGoogleDriveBusy) return;

    final currentProject = project.value;
    if (currentProject == null) {
      googleDriveReleaseStatus.value =
          'Chọn dự án trước khi upload APK lên Google Drive.';
      return;
    }

    isUploadingGoogleDriveApk.value = true;
    googleDriveReleaseStatus.value =
        'Đang chuẩn bị APK release cho Google Drive...';
    var workflowStarted = false;
    try {
      final saved = await _persistGoogleDriveConfiguration(
        requireClientId: true,
        requireCredentials: true,
      );
      if (!saved) return;

      final sendDriveLinkToTelegram =
          googleDriveReleaseSettings.value.sendApkLinkToTelegramEnabled;
      final appDisplayName = await _deployAppDisplayName(currentProject);
      final flavor = AndroidCicdCloneService.resolveReleaseFlavor(
        currentProject.path,
      );
      final existingArtifact = await releaseApkArtifacts.findExistingAndRename(
        project: currentProject,
        appDisplayName: appDisplayName,
        flavor: flavor,
      );
      final needsBuild = existingArtifact == null;
      runner.beginWorkflow(
        totalSteps: (needsBuild ? 2 : 1) + (sendDriveLinkToTelegram ? 1 : 0),
        label: needsBuild
            ? 'Build và upload APK lên Drive'
            : 'Upload APK lên Drive',
      );
      workflowStarted = true;

      final artifact =
          existingArtifact ??
          await _buildReleaseApkArtifactForDrive(
            project: currentProject,
            appDisplayName: appDisplayName,
            flavor: flavor,
          );
      if (existingArtifact == null) {
        runner.appendSystemLog('Đã build APK release: ${artifact.file.path}');
      } else {
        runner.appendSystemLog('Đã có sẵn APK release: ${artifact.file.path}');
      }

      final upload = await _uploadReleaseApkToGoogleDrive(artifact);
      if (sendDriveLinkToTelegram) {
        await _sendGoogleDriveApkLinkToTelegram(
          artifact: artifact,
          upload: upload,
          oversized: false,
          trackWorkflowStep: true,
        );
      }
      runner.finishWorkflow(success: true);
    } catch (error) {
      googleDriveReleaseStatus.value = 'Luồng APK qua Google Drive lỗi: $error';
      runner.appendSystemLog('Luồng APK qua Google Drive lỗi: $error');
      if (workflowStarted) {
        runner.finishWorkflow(success: false);
      }
    } finally {
      isUploadingGoogleDriveApk.value = false;
      await _refreshProjectSnapshot(currentProject.path);
    }
  }

  Future<void> setGoogleDriveFallbackEnabled(bool enabled) async {
    if (enabled) {
      final telegramSaved = await _persistTelegramConfiguration(
        requireComplete: true,
      );
      if (!telegramSaved) {
        googleDriveReleaseStatus.value = telegramReleaseStatus.value;
        return;
      }
    }

    final saved = await _persistGoogleDriveConfiguration(
      requireClientId: enabled,
      requireCredentials: enabled,
      useDriveFallbackEnabled: enabled,
    );
    if (saved) {
      googleDriveReleaseStatus.value = enabled
          ? 'Đã bật dự phòng gửi APK qua Google Drive.'
          : 'Đã tắt dự phòng gửi APK qua Google Drive.';
    }
  }

  Future<void> setGoogleDriveApkLinkTelegramEnabled(bool enabled) async {
    if (enabled) {
      final telegramSaved = await _persistTelegramConfiguration(
        requireComplete: true,
      );
      if (!telegramSaved) {
        googleDriveReleaseStatus.value = telegramReleaseStatus.value;
        return;
      }
    }

    final saved = await _persistGoogleDriveConfiguration(
      requireClientId: enabled,
      requireCredentials: enabled,
      sendApkLinkToTelegramEnabled: enabled,
    );
    if (saved) {
      googleDriveReleaseStatus.value = enabled
          ? 'Đã bật tự động gửi link APK trên Drive.'
          : 'Đã tắt tự động gửi link APK trên Drive.';
    }
  }

  Future<void> setGoogleDriveLinkReleaseNotesIncluded(bool enabled) async {
    final saved = await _persistGoogleDriveConfiguration(
      requireClientId: false,
      includeReleaseNotesInTelegramLink: enabled,
    );
    if (saved) {
      googleDriveReleaseStatus.value = enabled
          ? 'Link Drive sẽ kèm release note.'
          : 'Link Drive sẽ không kèm release note.';
    }
  }

  Future<bool> _persistGoogleDriveConfiguration({
    required bool requireClientId,
    bool requireCredentials = false,
    bool? useDriveFallbackEnabled,
    bool? sendApkLinkToTelegramEnabled,
    bool? includeReleaseNotesInTelegramLink,
  }) async {
    final clientId = googleDriveOAuthClientIdController.text.trim();
    final clientSecret = googleDriveOAuthClientSecretController.text.trim();
    final currentSettings = googleDriveReleaseSettings.value;
    final targetFallback =
        useDriveFallbackEnabled ?? currentSettings.useDriveFallbackEnabled;
    final targetSendLink =
        sendApkLinkToTelegramEnabled ??
        currentSettings.sendApkLinkToTelegramEnabled;
    final targetIncludeReleaseNotes =
        includeReleaseNotesInTelegramLink ??
        currentSettings.includeReleaseNotesInTelegramLink;
    final requiresTelegram = targetFallback || targetSendLink;
    final requiresDrive = requireClientId || targetFallback || targetSendLink;
    final requiresStoredCredentials =
        requireCredentials || targetFallback || targetSendLink;

    if (requiresDrive && clientId.isEmpty) {
      googleDriveReleaseStatus.value = 'Phải có Google OAuth Client ID.';
      return false;
    }
    if (requiresTelegram &&
        (!hasTelegramBotToken.value || !hasTelegramChatId.value)) {
      googleDriveReleaseStatus.value =
          'Phải có Telegram bot token và chat ID trước khi bật gửi link Drive qua Telegram.';
      return false;
    }

    final hasCredentials = await googleDriveReleaseUploads.hasCredentials();
    hasGoogleDriveCredentials.value = hasCredentials;
    if (requiresStoredCredentials && !hasCredentials) {
      googleDriveReleaseStatus.value =
          'Kết nối Google Drive trước khi bật gửi link APK.';
      return false;
    }

    try {
      await googleDriveReleaseUploads.saveOAuthClientSecret(clientSecret);
      await googleDriveReleaseUploads.saveSettings(
        GoogleDriveReleaseSettings(
          useDriveFallbackEnabled: targetFallback,
          sendApkLinkToTelegramEnabled: targetSendLink,
          includeReleaseNotesInTelegramLink: targetIncludeReleaseNotes,
          oauthClientId: clientId,
          folderId: currentSettings.folderId,
        ),
      );
      _syncGoogleDriveStateFromStore();
      return true;
    } catch (error) {
      googleDriveReleaseStatus.value = 'Lưu cài đặt Google Drive lỗi: $error';
      runner.appendSystemLog('Lưu cài đặt Google Drive lỗi: $error');
      return false;
    }
  }

  Future<void> saveNotificationConfiguration() async {
    final updated = notificationSettings.value.copyWith(
      endpointBaseUrl: notificationEndpointController.text.trim(),
    );
    await notifications.saveSettings(updated);
    await notifications.saveApiToken(notificationTokenController.text);
    _syncNotificationStateFromStore();
    notificationStatus.value = 'Đã lưu cài đặt thông báo.';
  }

  Future<void> setNotificationsEnabled(bool enabled) async {
    final updated = notificationSettings.value.copyWith(enabled: enabled);
    await notifications.saveSettings(updated);
    _syncNotificationStateFromStore();
  }

  Future<void> refreshLinkedNotificationDevices() async {
    isLoadingNotificationDevices.value = true;
    notificationStatus.value = 'Đang tải danh sách điện thoại...';
    final previousSelectedIds = notificationSettings.value.selectedDeviceIds
        .toSet();
    try {
      final devices = await notifications.fetchDevices();
      linkedNotificationDevices.assignAll(devices);
      _syncNotificationStateFromStore();
      final currentSelectedIds = notificationSettings.value.selectedDeviceIds
          .toSet();
      final removedSelectedCount = previousSelectedIds
          .difference(currentSelectedIds)
          .length;
      notificationStatus.value = devices.isEmpty
          ? 'Chưa liên kết điện thoại nào.'
          : removedSelectedCount > 0
          ? 'Đã làm mới danh sách điện thoại. Bỏ $removedSelectedCount lựa chọn không còn dùng được.'
          : 'Đã làm mới danh sách điện thoại.';
    } catch (error) {
      notificationStatus.value = error.toString();
      runner.appendSystemLog('Làm mới thiết bị nhận thông báo lỗi: $error');
    } finally {
      isLoadingNotificationDevices.value = false;
    }
  }

  Future<void> toggleNotificationDevice(String deviceId, bool selected) async {
    final ids = notificationSettings.value.selectedDeviceIds.toSet();
    if (selected) {
      ids.add(deviceId);
    } else {
      ids.remove(deviceId);
    }

    await notifications.saveSettings(
      notificationSettings.value.copyWith(selectedDeviceIds: ids.toList()),
    );
    _syncNotificationStateFromStore();
  }

  Future<NotificationPairingSession?> createPhonePairing({
    List<String> scopes = const ['run'],
    String desktopId = '',
  }) async {
    await saveNotificationConfiguration();
    try {
      final session = await notifications.createPairingSession(
        scopes: scopes,
        desktopId: desktopId,
      );
      notificationStatus.value = 'Mã ghép đã sẵn sàng.';
      return session;
    } catch (error) {
      notificationStatus.value = error.toString();
      runner.appendSystemLog('Ghép điện thoại lỗi: $error');
      return null;
    }
  }

  Future<NotificationPairingPollResult?> pollPhonePairing(
    String pairingId,
  ) async {
    try {
      final result = await notifications.pollPairing(pairingId);
      final device = result.device;
      if (result.status == NotificationPairingStatus.linked && device != null) {
        await notifications.saveLinkedDevice(device);
        _syncNotificationStateFromStore();
        notificationStatus.value = 'Đã liên kết ${device.label}.';
      } else if (result.status == NotificationPairingStatus.expired) {
        notificationStatus.value = 'Mã ghép đã hết hạn.';
      }
      return result;
    } catch (error) {
      notificationStatus.value = error.toString();
      runner.appendSystemLog('Kiểm tra trạng thái ghép điện thoại lỗi: $error');
      return null;
    }
  }

  Future<void> unlinkNotificationDevice(LinkedNotificationDevice device) async {
    try {
      await notifications.unlinkDevice(device.id);
      _syncNotificationStateFromStore();
      notificationStatus.value = 'Đã bỏ liên kết ${device.label}.';
    } catch (error) {
      notificationStatus.value = error.toString();
      runner.appendSystemLog('Bỏ liên kết điện thoại lỗi: $error');
    }
  }

  Future<void> sendTestNotification() async {
    await saveNotificationConfiguration();
    try {
      await notifications.sendTestNotification();
      notificationStatus.value = 'Đã gửi thông báo thử.';
    } catch (error) {
      notificationStatus.value = error.toString();
      runner.appendSystemLog('Gửi thông báo thử lỗi: $error');
    }
  }

  /// Sends a "release finished" push to every Android phone that turned
  /// release notifications on, end to end through the relay and FCM.
  Future<void> sendTestReleasePush() async {
    await saveNotificationConfiguration();
    try {
      final result = await notifications.sendReleasePush(
        const ReleasePushEvent(
          outcome: ReleasePushOutcome.succeeded,
          title: 'Thử thông báo release',
          body:
              'Máy tính gửi tới điện thoại được. Release thật sẽ báo xong '
              'hoặc lỗi như thế này.',
          tag: 'release-push-test',
        ),
      );
      notificationStatus.value = result.devices == 0
          ? 'Chưa có điện thoại nào bật thông báo release. Trong app Android: '
                'Máy tính → Thông báo release.'
          : result.failed == 0
          ? 'Đã gửi thông báo release tới ${result.sent} điện thoại Android.'
          : 'Gửi được ${result.sent}/${result.devices}: '
                '${result.failures.join('; ')}';
    } catch (error) {
      notificationStatus.value = error.toString();
      runner.appendSystemLog('Gửi thử thông báo release lỗi: $error');
    }
  }

  List<String> _fastlaneGemUpdateArguments() {
    final arguments = <String>[
      'update',
      'fastlane',
      '--user-install',
      '--no-document',
      '--conservative',
      '--minimal-deps',
    ];

    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    if (Platform.isWindows && localAppData != null && localAppData.isNotEmpty) {
      arguments.addAll([
        '--bindir',
        p.join(localAppData, 'Microsoft', 'WindowsApps'),
      ]);
    }

    return arguments;
  }

  Future<void> _runFlutterCommand({
    required String statusLabel,
    required String activePath,
    required List<String> arguments,
  }) async {
    final currentProject = project.value;
    if (currentProject == null) {
      runner.appendSystemLog('Chọn dự án trước khi chạy công cụ Flutter.');
      return;
    }
    if (runner.isBusy) return;

    final pubspec = File(p.join(currentProject.path, 'pubspec.yaml'));
    if (!pubspec.existsSync()) {
      runner.appendSystemLog('Dự án đang chọn không có file pubspec.yaml.');
      return;
    }

    await runner.runCommand(
      workingDirectory: currentProject.path,
      statusLabel: statusLabel,
      activePath: activePath,
      executable: runner.resolveFlutterExecutable(),
      arguments: arguments,
      clearLog: true,
    );

    await _refreshProjectSnapshot(currentProject.path);
  }

  Future<void> stopRun() async {
    shutdownAfterDeploy.value = false;
    await runner.stop();
  }

  Future<ReleaseWorkflowPostResult> _runAutomatedReleasePostProcessing(
    ReleaseWorkflowPostContext context,
  ) async {
    final warnings = <String>[];
    releaseNotesController.text = context.releaseNotes;
    _generatedReleaseContext = _GeneratedReleaseContext(
      projectPath: context.project.path,
      appDisplayName: context.appDisplayName,
      version: context.fullVersion,
    );
    hasTelegramReleaseContext.value = true;

    if (telegramReleaseSettings.value.autoSendEnabled &&
        context.releaseNotes.trim().isNotEmpty) {
      try {
        await telegramReleaseNotifications.sendReleaseNote(
          appDisplayName: context.appDisplayName,
          version: context.fullVersion,
          releaseNotes: context.releaseNotes,
        );
        runner.appendSystemLog('Đã gửi release note qua Telegram.');
      } catch (error) {
        final warning = 'Gửi release note qua Telegram lỗi: $error';
        warnings.add(warning);
        runner.appendSystemLog(warning);
      }
    }

    ReleaseApkArtifact artifact;
    try {
      artifact = await releaseApkArtifacts.buildAndRename(
        project: context.project,
        appDisplayName: context.appDisplayName,
        flavor: context.androidFlavor,
      );
      runner.appendSystemLog('APK release đã sẵn sàng: ${artifact.file.path}');
    } catch (error) {
      final warning =
          'Release lên CH Play thành công nhưng build APK lỗi: $error';
      warnings.add(warning);
      runner.appendSystemLog(warning);
      return ReleaseWorkflowPostResult(warning: warnings.join('\n'));
    }

    final shouldDeliver =
        telegramReleaseSettings.value.autoSendEnabled ||
        googleDriveReleaseSettings.value.sendApkLinkToTelegramEnabled;
    if (shouldDeliver) {
      final delivered = await _deliverReleaseApk(artifact);
      if (!delivered) {
        warnings.add(telegramReleaseStatus.value);
      }
    } else {
      runner.appendSystemLog('Tự động gửi APK đang tắt; APK giữ lại ở máy.');
    }

    return ReleaseWorkflowPostResult(
      artifactPath: artifact.file.path,
      warning: warnings.isEmpty ? null : warnings.join('\n'),
    );
  }

  Future<ReleaseApkArtifact> _buildReleaseApkArtifactForDrive({
    required ReleaseProject project,
    required String appDisplayName,
    required String? flavor,
  }) async {
    googleDriveReleaseStatus.value =
        'Chưa có APK release; đang build APK mới...';
    return releaseApkArtifacts.buildAndRename(
      project: project,
      appDisplayName: appDisplayName,
      flavor: flavor,
    );
  }

  Future<GoogleDriveReleaseUploadResult> _uploadReleaseApkToGoogleDrive(
    ReleaseApkArtifact artifact,
  ) async {
    runner.beginWorkflowStep('Upload APK lên Drive');
    googleDriveReleaseStatus.value =
        'Đang upload APK release lên Google Drive...';
    var succeeded = false;
    try {
      final upload = await googleDriveReleaseUploads.uploadReleaseApk(
        apkFile: artifact.file,
        appDisplayName: artifact.appDisplayName,
        version: artifact.fullVersion,
        buildDate: artifact.buildDate,
      );
      succeeded = true;
      final sizeLabel = formatGoogleDriveReleaseMegabytes(upload.fileSizeBytes);
      googleDriveReleaseStatus.value =
          'Đã upload APK release lên Google Drive: ${upload.downloadUrl}';
      runner.appendSystemLog(
        'Đã upload APK release lên Google Drive '
        '(${upload.fileName}, $sizeLabel MB): ${upload.downloadUrl}',
      );
      return upload;
    } finally {
      runner.completeWorkflowStep(success: succeeded);
    }
  }

  Future<void> _sendGoogleDriveApkLinkToTelegram({
    required ReleaseApkArtifact artifact,
    required GoogleDriveReleaseUploadResult upload,
    required bool oversized,
    bool trackWorkflowStep = false,
  }) async {
    if (trackWorkflowStep) {
      runner.beginWorkflowStep('Gửi link Drive qua Telegram');
    }
    isSendingTelegram.value = true;
    telegramReleaseStatus.value =
        'Đang gửi link APK trên Google Drive qua Telegram...';
    var succeeded = false;
    try {
      final driveSettings = googleDriveReleaseSettings.value;
      await telegramReleaseNotifications.sendReleaseApkLink(
        appDisplayName: artifact.appDisplayName,
        version: artifact.fullVersion,
        fileName: upload.fileName,
        fileSizeBytes: upload.fileSizeBytes,
        downloadUrl: upload.downloadUrl,
        releaseNotes: driveSettings.includeReleaseNotesInTelegramLink
            ? releaseNotesController.text
            : null,
        oversized: oversized,
      );
      succeeded = true;
      telegramReleaseStatus.value =
          'Đã gửi link Drive của APK release qua Telegram.';
      runner.appendSystemLog(
        'Đã gửi link Drive của APK release qua Telegram: ${upload.downloadUrl}',
      );
    } catch (error) {
      telegramReleaseStatus.value =
          'Gửi link APK trên Google Drive qua Telegram lỗi: $error';
      runner.appendSystemLog(
        'Gửi link APK trên Google Drive qua Telegram lỗi: $error',
      );
      rethrow;
    } finally {
      if (trackWorkflowStep) {
        runner.completeWorkflowStep(success: succeeded);
      }
      isSendingTelegram.value = false;
    }
  }

  Future<void> _runDeploy(
    ReleaseProject currentProject,
    ReleaseScript script,
    Map<String, String> environment,
  ) async {
    var playChoice = currentProject.hasPlayReleaseTools
        ? playUploadChoice.value
        : PlayUploadChoice.skip;

    if (playChoice == PlayUploadChoice.ask) {
      final selectedChoice = await _confirmPlayUploadChoice();
      if (selectedChoice == null) {
        runner.appendSystemLog('Đã huỷ deploy trước khi chọn CH Play.');
        return;
      }
      playChoice = selectedChoice;
    }

    final shouldUpload = playChoice == PlayUploadChoice.upload;
    final shouldValidateImages =
        shouldUpload &&
        uploadPlayListingImages.value &&
        validatePlayImages.value &&
        currentProject.imageValidator != null;
    final shouldSendApk =
        shouldUpload &&
        (telegramReleaseSettings.value.autoSendEnabled ||
            googleDriveReleaseSettings.value.sendApkLinkToTelegramEnabled);
    final args = _deployArgs(currentProject, playChoice);
    final deployEnvironment = Map<String, String>.from(environment);
    final flavor = shouldUpload
        ? deployEnvironment['ANDROID_FLAVOR'] ??
              AndroidCicdCloneService.resolveReleaseFlavor(currentProject.path)
        : null;
    if (flavor != null) deployEnvironment['ANDROID_FLAVOR'] = flavor;
    if (currentProject.hasPlayReleaseTools) {
      deployEnvironment['UPLOAD_PLAY_IMAGES'] = uploadPlayListingImages.value
          ? '1'
          : '0';
    }

    final totalSteps =
        1 +
        (shouldValidateImages ? 1 : 0) +
        (shouldUpload ? 1 : 0) +
        (shouldSendApk ? 1 : 0);
    final appDisplayName = await _deployAppDisplayName(currentProject);
    runner.beginWorkflow(
      totalSteps: totalSteps,
      label: 'Deploy $appDisplayName',
    );
    var succeeded = false;
    try {
      if (shouldValidateImages) {
        final validationCode = await runner.run(
          project: currentProject,
          script: currentProject.imageValidator!,
          environment: deployEnvironment,
          clearLog: true,
          allowDuringWorkflow: true,
        );
        if (validationCode != 0) return;
      }

      final healer = releaseHealer;
      final int deployCode;
      if (healer == null) {
        deployCode = await runner.run(
          project: currentProject,
          script: script,
          args: args,
          environment: deployEnvironment,
          clearLog: !shouldValidateImages,
          allowDuringWorkflow: true,
        );
      } else {
        lastConsoleError.value = null;
        _lastConsoleRetryAction = () => runScript(script);
        final healed = await healer.runWithHealing<CommandRunResult>(
          context: ReleaseHealContext(
            projectPath: currentProject.path,
            projectName: currentProject.name,
            platform: ReleaseHealPlatform.android,
            flowSource: ReleaseHealFlowSource.script,
            stepLabel: 'Deploy (${script.fileName})',
            commandLabel: './${script.fileName} ${args.join(' ')}'.trim(),
            isUploadStep: shouldUpload,
            geminiApiKeyOverride: geminiApiKeyController.text,
          ),
          requestApproval: onApproveFix,
          execute: (attempt, state) async {
            final res = await runner.runWithOutput(
              project: currentProject,
              script: script,
              args: args,
              environment: deployEnvironment,
              clearLog: attempt == 1 && !shouldValidateImages,
              allowDuringWorkflow: true,
              trackWorkflowStep: attempt == 1,
            );
            return HealedAttemptOutput<CommandRunResult>(
              succeeded: res.exitCode == 0,
              value: res,
              output: res.output,
              exitCode: res.exitCode,
              errorMessage: res.exitCode == 0
                  ? null
                  : 'Deploy lỗi, exit code ${res.exitCode}.',
            );
          },
        );
        deployCode = healed.succeeded ? 0 : (healed.lastExitCode ?? -1);
        if (!healed.succeeded) {
          lastConsoleError.value = healed.errorRecord;
        }
      }
      if (deployCode != 0) return;

      if (shouldUpload) {
        final artifact = await releaseApkArtifacts.buildAndRename(
          project: currentProject,
          appDisplayName: appDisplayName,
          flavor: flavor,
        );
        runner.appendSystemLog(
          'APK release đã sẵn sàng: ${artifact.file.path}',
        );

        if (shouldSendApk) {
          final sent = await _deliverReleaseApk(artifact);
          if (!sent) return;
        } else {
          runner.appendSystemLog(
            'Tự động gửi Telegram đang tắt; APK giữ lại ở máy.',
          );
        }
      }
      succeeded = true;
    } catch (error) {
      runner.appendSystemLog('Bước gửi APK sau deploy lỗi: $error');
      if (shouldSendApk) {
        telegramReleaseStatus.value =
            'Deploy CH Play xong nhưng gửi APK lỗi: $error';
      }
    } finally {
      runner.finishWorkflow(success: succeeded);
      await _refreshProjectSnapshot(currentProject.path);
    }
    await _shutdownAfterSuccessfulDeploy(succeeded);
  }

  Future<void> _deliverReleaseInstaller(
    ReleaseInstallerArtifact artifact,
  ) async {
    runner.beginWorkflowStep('Gửi bộ cài');
    isSendingTelegram.value = true;
    installerDeliveryStatus.value = 'Đang gửi bộ cài Windows...';
    var succeeded = false;
    var usingDriveLink = false;
    try {
      final fileSize = await artifact.file.length();
      final oversized = fileSize > telegramDocumentMaxBytes;
      usingDriveLink = oversized;

      if (oversized) {
        final hasDriveClientId = googleDriveReleaseSettings.value.oauthClientId
            .trim()
            .isNotEmpty;
        final hasDriveCredentials = await googleDriveReleaseUploads
            .hasCredentials();
        hasGoogleDriveCredentials.value = hasDriveCredentials;
        if (!hasDriveClientId || !hasDriveCredentials) {
          throw TelegramReleaseNotificationException(
            'Bộ cài nặng ${formatGoogleDriveReleaseMegabytes(fileSize)} MB; '
            'hãy kết nối Google Drive trước khi gửi bộ cài quá lớn. '
            'Bộ cài giữ ở ${artifact.file.path}.',
          );
        }

        installerDeliveryStatus.value =
            'Bộ cài quá lớn, đang upload lên Google Drive...';
        final upload = await googleDriveReleaseUploads.uploadReleaseArtifact(
          file: artifact.file,
          contentType: windowsInstallerContentType,
          appDisplayName: artifact.appDisplayName,
          version: artifact.fullVersion,
          buildDate: artifact.buildDate,
          missingFileMessage: 'File bộ cài Windows không tồn tại.',
        );
        await telegramReleaseNotifications.sendReleaseInstallerLink(
          appDisplayName: artifact.appDisplayName,
          version: artifact.fullVersion,
          fileName: upload.fileName,
          fileSizeBytes: upload.fileSizeBytes,
          downloadUrl: upload.downloadUrl,
          oversized: true,
        );
        installerDeliveryStatus.value =
            'Đã gửi link Drive của bộ cài Windows qua Telegram.';
        runner.appendSystemLog(
          'Đã upload bộ cài Windows lên Google Drive và gửi link qua Telegram: '
          '${upload.downloadUrl}',
        );
      } else {
        installerDeliveryStatus.value =
            'Đang gửi bộ cài Windows qua Telegram...';
        await telegramReleaseNotifications.sendReleaseInstaller(
          installerFile: artifact.file,
          appDisplayName: artifact.appDisplayName,
          version: artifact.fullVersion,
          buildDate: artifact.buildDate,
        );
        installerDeliveryStatus.value = 'Đã gửi bộ cài Windows qua Telegram.';
        runner.appendSystemLog(
          'Đã gửi bộ cài Windows qua Telegram: ${artifact.file.path}',
        );
      }

      succeeded = true;
    } catch (error) {
      final channel = usingDriveLink
          ? 'gửi bộ cài qua Google Drive'
          : 'gửi bộ cài qua Telegram';
      installerDeliveryStatus.value = 'Lỗi khi $channel: $error';
      runner.appendSystemLog('Lỗi khi $channel: $error');
      rethrow;
    } finally {
      runner.completeWorkflowStep(success: succeeded);
      isSendingTelegram.value = false;
    }
  }

  Future<bool> _deliverReleaseApk(ReleaseApkArtifact artifact) async {
    runner.beginWorkflowStep('Gửi APK');
    isSendingTelegram.value = true;
    telegramReleaseStatus.value = 'Đang gửi APK release...';
    var succeeded = false;
    var usingDriveLink = false;
    try {
      final fileSize = await artifact.file.length();
      final driveSettings = googleDriveReleaseSettings.value;
      final oversized = fileSize > telegramDocumentMaxBytes;
      usingDriveLink =
          driveSettings.sendApkLinkToTelegramEnabled ||
          (oversized && driveSettings.useDriveFallbackEnabled);

      if (usingDriveLink) {
        telegramReleaseStatus.value = oversized
            ? 'APK quá lớn, đang upload lên Google Drive...'
            : 'Đang upload APK release lên Google Drive...';
        final upload = await googleDriveReleaseUploads.uploadReleaseApk(
          apkFile: artifact.file,
          appDisplayName: artifact.appDisplayName,
          version: artifact.fullVersion,
          buildDate: artifact.buildDate,
        );
        await _sendGoogleDriveApkLinkToTelegram(
          artifact: artifact,
          upload: upload,
          oversized: oversized,
        );
        runner.appendSystemLog(
          'Đã upload APK release lên Google Drive và gửi link qua Telegram: '
          '${upload.downloadUrl}',
        );
      } else {
        telegramReleaseStatus.value = 'Đang gửi APK release qua Telegram...';
        await telegramReleaseNotifications.sendReleaseApk(
          apkFile: artifact.file,
          appDisplayName: artifact.appDisplayName,
          version: artifact.fullVersion,
          buildDate: artifact.buildDate,
        );
        runner.appendSystemLog(
          'Đã gửi APK release qua Telegram: ${artifact.file.path}',
        );
      }
      succeeded = true;
      telegramReleaseStatus.value = usingDriveLink
          ? 'Đã gửi link Drive của APK release qua Telegram.'
          : 'Đã gửi APK release qua Telegram.';
      return true;
    } catch (error) {
      final channel = usingDriveLink
          ? 'gửi APK qua Google Drive'
          : 'gửi APK qua Telegram';
      telegramReleaseStatus.value =
          'Deploy CH Play xong nhưng lỗi khi $channel: $error';
      runner.appendSystemLog('Lỗi khi $channel: $error');
      return false;
    } finally {
      runner.completeWorkflowStep(success: succeeded);
      isSendingTelegram.value = false;
    }
  }

  Future<String> _deployAppDisplayName(ReleaseProject currentProject) async {
    final managedProject = _chPlayProjectByPath(currentProject.path);
    if (managedProject != null) return managedProject.name;

    final generatedContext = _generatedReleaseContext;
    if (generatedContext != null &&
        p.equals(generatedContext.projectPath, currentProject.path) &&
        generatedContext.appDisplayName.trim().isNotEmpty) {
      return generatedContext.appDisplayName.trim();
    }
    return resolveReleaseNoteAppName(currentProject);
  }

  List<String> _deployArgs(
    ReleaseProject currentProject,
    PlayUploadChoice playChoice,
  ) {
    final releaseNotes = releaseNotesController.text.trim();
    final shouldUpload = playChoice == PlayUploadChoice.upload;

    return [
      if (currentProject.hasLegacyDistributionPrompt) 'no',
      if (currentProject.hasPlayReleaseTools) shouldUpload ? 'yes' : 'no',
      if (shouldUpload && releaseNotes.isNotEmpty) releaseNotes,
    ];
  }

  Future<PlayUploadChoice?> _confirmPlayUploadChoice() {
    return Get.dialog<PlayUploadChoice>(
      AlertDialog(
        title: const Text('Upload CH Play'),
        content: const Text(
          'Bạn có muốn upload bản deploy này lên CH Play không?',
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back<PlayUploadChoice>(),
            child: const Text('Huỷ'),
          ),
          OutlinedButton(
            onPressed: () => Get.back(result: PlayUploadChoice.skip),
            child: const Text('Bỏ qua'),
          ),
          FilledButton(
            onPressed: () => Get.back(result: PlayUploadChoice.upload),
            child: const Text('Upload'),
          ),
        ],
      ),
    );
  }

  Future<String?> _pickDirectoryPath({
    required String dialogTitle,
    String? initialDirectory,
  }) async {
    if (isMacStoreBuild) {
      return MacStoreRepositoryAccess.pick(
        title: dialogTitle,
        initialDirectory: initialDirectory,
      );
    }
    if (Platform.isWindows) {
      return file_selector.getDirectoryPath(
        initialDirectory: _existingDirectoryOrNull(initialDirectory),
        confirmButtonText: 'Chọn',
      );
    }

    return FilePicker.platform.getDirectoryPath(
      dialogTitle: dialogTitle,
      initialDirectory: initialDirectory,
    );
  }

  Future<String?> _pickFilePath({
    required String dialogTitle,
    required List<String> extensions,
  }) async {
    if (Platform.isWindows) {
      final file = await file_selector.openFile(
        acceptedTypeGroups: [file_selector.XTypeGroup(extensions: extensions)],
        initialDirectory: _existingDirectoryOrNull(_initialDirectory()),
        confirmButtonText: 'Mở',
      );
      return file?.path;
    }

    final result = await FilePicker.platform.pickFiles(
      dialogTitle: dialogTitle,
      type: FileType.custom,
      allowedExtensions: extensions,
    );
    return result?.files.single.path;
  }

  Future<String?> _pickSaveFilePath({
    required String dialogTitle,
    required String suggestedName,
    required List<String> extensions,
  }) async {
    if (Platform.isWindows) {
      final location = await file_selector.getSaveLocation(
        acceptedTypeGroups: [file_selector.XTypeGroup(extensions: extensions)],
        initialDirectory: _existingDirectoryOrNull(_initialDirectory()),
        suggestedName: suggestedName,
        confirmButtonText: 'Lưu',
      );
      return location?.path;
    }

    return FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: suggestedName,
      initialDirectory: _initialDirectory(),
      type: FileType.custom,
      allowedExtensions: extensions,
    );
  }

  String? _existingDirectoryOrNull(String? path) {
    if (path == null || path.trim().isEmpty) return null;
    final normalizedPath = p.normalize(path);
    return Directory(normalizedPath).existsSync() ? normalizedPath : null;
  }

  List<String> _initialProjectPaths() {
    final dismissedPaths = store.dismissedRecentProjectPaths
        .map((path) => p.normalize(path).toLowerCase())
        .toSet();
    final paths = <String>[
      ...store.recentProjectPaths,
      ..._sampleProjectPaths(),
    ];
    final seen = <String>{};
    return paths
        .map(p.normalize)
        .where((path) => Directory(path).existsSync())
        .where((path) => !dismissedPaths.contains(path.toLowerCase()))
        .where((path) => seen.add(path.toLowerCase()))
        .toList();
  }

  List<String> _sampleProjectPaths() {
    final parent = Directory.current.parent;
    return ['VNetrip_4_0', 'vnetrip_shop']
        .map((name) => p.join(parent.path, name))
        .where((path) => Directory(path).existsSync())
        .toList();
  }

  String? _initialDirectory() {
    final currentProject = project.value;
    if (currentProject != null) return currentProject.path;
    if (recentPaths.isNotEmpty) return recentPaths.first;

    return Directory.current.parent.path;
  }

  List<String> _customArgs() {
    return _splitArguments(customArgsController.text.trim());
  }

  Future<void> _loadGeminiApiKey() async {
    try {
      final apiKey = await geminiEnv.readApiKey();
      if (apiKey == null || apiKey.isEmpty) return;
      geminiApiKeyController.text = apiKey;
      _syncGeminiKeyState();
    } catch (error) {
      releaseNoteAiStatus.value = 'Tải Gemini API key lỗi: $error';
    }
  }

  void _syncGeminiKeyState() {
    hasGeminiApiKey.value = geminiApiKeyController.text.trim().isNotEmpty;
  }

  Future<void> _loadTelegramReleaseState() async {
    try {
      _syncTelegramStateFromStore();
      telegramBotTokenController.text =
          await telegramReleaseNotifications.readBotToken() ?? '';
      _syncTelegramFormState();
    } catch (error) {
      telegramReleaseStatus.value = 'Tải cài đặt Telegram lỗi: $error';
    }
  }

  void _syncTelegramStateFromStore() {
    final settings = telegramReleaseNotifications.settings;
    telegramReleaseSettings.value = settings;
    if (telegramChatIdController.text != settings.chatId) {
      telegramChatIdController.text = settings.chatId;
    }
    _syncTelegramFormState();
  }

  void _syncTelegramFormState() {
    hasTelegramBotToken.value = telegramBotTokenController.text
        .trim()
        .isNotEmpty;
    hasTelegramChatId.value = telegramChatIdController.text.trim().isNotEmpty;
  }

  Future<void> _loadGoogleDriveReleaseState() async {
    try {
      _syncGoogleDriveStateFromStore();
      googleDriveOAuthClientSecretController.text =
          await googleDriveReleaseUploads.readOAuthClientSecret() ?? '';
      hasGoogleDriveCredentials.value = await googleDriveReleaseUploads
          .hasCredentials();
      hasGoogleDriveOAuthClientSecret.value = await googleDriveReleaseUploads
          .hasOAuthClientSecret();
    } catch (error) {
      googleDriveReleaseStatus.value = 'Tải cài đặt Google Drive lỗi: $error';
    }
  }

  void _syncGoogleDriveStateFromStore() {
    final settings = googleDriveReleaseUploads.settings;
    googleDriveReleaseSettings.value = settings;
    if (googleDriveOAuthClientIdController.text != settings.oauthClientId) {
      googleDriveOAuthClientIdController.text = settings.oauthClientId;
    }
    _syncGoogleDriveFormState();
  }

  void _syncGoogleDriveFormState() {
    hasGoogleDriveOAuthClientId.value = googleDriveOAuthClientIdController.text
        .trim()
        .isNotEmpty;
    hasGoogleDriveOAuthClientSecret.value =
        googleDriveOAuthClientSecretController.text.trim().isNotEmpty;
  }

  void _syncReleaseNoteState() {
    hasReleaseNoteText.value = releaseNotesController.text.trim().isNotEmpty;
  }

  void _syncResourceCatalogSearch() {
    resourceCatalogSearch.value = resourceCatalogSearchController.text.trim();
  }

  void _loadResourceCatalogForProject(String projectPath) {
    final catalog = store.resourceCatalogForProject(projectPath);
    resourceCatalogItems.assignAll(
      catalog.resources.toList()..sort(_compareResourceCatalogItems),
    );
    resourcePasswordEntries.assignAll(
      catalog.passwords.toList()..sort(_compareResourcePasswordEntries),
    );
    revealedResourcePasswordIds.clear();
    revealedResourcePasswords.clear();
    resourceCatalogStatus.value = '';
  }

  void _clearResourceCatalogState() {
    resourceCatalogItems.clear();
    resourcePasswordEntries.clear();
    revealedResourcePasswordIds.clear();
    revealedResourcePasswords.clear();
    selectedResourceCatalogKind.value = null;
    resourceCatalogStatus.value = '';
  }

  Future<void> _saveResourceCatalogForProject(String projectPath) async {
    await store.saveResourceCatalog(
      ResourceCatalogBundle(
        projectPath: projectPath,
        resources: resourceCatalogItems.toList(),
        passwords: resourcePasswordEntries.toList(),
      ),
    );
  }

  bool _matchesResourceCatalogItem(ResourceCatalogItem entry, String query) {
    if (query.isEmpty) return true;
    return _searchSource([
      entry.kind.label,
      entry.title,
      entry.url,
      entry.localPath,
      entry.environment,
      entry.owner,
      entry.notes,
      ...entry.tags,
    ]).contains(query);
  }

  bool _matchesResourcePasswordEntry(
    ResourcePasswordEntry entry,
    String query,
  ) {
    if (query.isEmpty) return true;
    return _searchSource([
      entry.site,
      entry.loginUrl,
      entry.username,
      entry.environment,
      entry.owner,
      entry.twoFactorLocation,
      entry.notes,
      ...entry.tags,
    ]).contains(query);
  }

  String _searchSource(Iterable<String> values) {
    return values.join(' ').toLowerCase();
  }

  List<String> _normalizedTags(Iterable<String> tags) {
    final seen = <String>{};
    return tags
        .expand((entry) => entry.split(','))
        .map((entry) => entry.trim())
        .where((entry) => entry.isNotEmpty)
        .where((entry) => seen.add(entry.toLowerCase()))
        .toList();
  }

  int _compareResourceCatalogItems(
    ResourceCatalogItem a,
    ResourceCatalogItem b,
  ) {
    final byKind = a.kind.index.compareTo(b.kind.index);
    if (byKind != 0) return byKind;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  int _compareResourcePasswordEntries(
    ResourcePasswordEntry a,
    ResourcePasswordEntry b,
  ) {
    return a.site.toLowerCase().compareTo(b.site.toLowerCase());
  }

  Future<bool> _launchUrlText(String value) async {
    final uri = _urlFromInput(value);
    if (uri == null) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Uri? _urlFromInput(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null &&
        parsed.hasScheme &&
        (parsed.scheme == 'http' || parsed.scheme == 'https')) {
      return parsed;
    }
    return Uri.tryParse('https://$trimmed');
  }

  Future<bool> _openLocalPath(String value) async {
    final resolvedPath = _resolvedCatalogPath(value);
    if (!File(resolvedPath).existsSync() &&
        !Directory(resolvedPath).existsSync()) {
      return false;
    }

    if (Platform.isWindows) {
      await Process.start('explorer.exe', [resolvedPath]);
      return true;
    }

    return launchUrl(
      Uri.file(resolvedPath),
      mode: LaunchMode.externalApplication,
    );
  }

  String _resolvedCatalogPath(String value) {
    final trimmed = value.trim();
    if (p.isAbsolute(trimmed)) return p.normalize(trimmed);
    final currentProject = project.value;
    if (currentProject == null) return p.normalize(trimmed);
    return p.normalize(p.join(currentProject.path, trimmed));
  }

  String _safeFileName(String value) {
    final sanitized = value.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_');
    return sanitized.trim().isEmpty ? 'resources' : sanitized.trim();
  }

  String _withExtension(String path, String extension) {
    final normalized = p.normalize(path);
    if (p.extension(normalized).toLowerCase() == extension.toLowerCase()) {
      return normalized;
    }
    return '$normalized$extension';
  }

  void _clearGeneratedReleaseContext({bool clearReleaseNotes = false}) {
    _generatedReleaseContext = null;
    hasTelegramReleaseContext.value = false;
    if (clearReleaseNotes) {
      releaseNotesController.clear();
    }
  }

  Future<void> _loadNotificationState() async {
    _syncNotificationStateFromStore();
    notificationTokenController.text = await notifications.readApiToken() ?? '';
    if (notificationSettings.value.hasEndpoint) {
      await refreshLinkedNotificationDevices();
    }
  }

  void _syncNotificationStateFromStore() {
    final settings = notifications.settings;
    notificationSettings.value = settings;
    linkedNotificationDevices.assignAll(notifications.linkedDevices);
    if (notificationEndpointController.text != settings.endpointBaseUrl) {
      notificationEndpointController.text = settings.endpointBaseUrl;
    }
  }

  Future<void> _loadManagedStoreProjects() async {
    await _loadManagedChPlayProjects(refreshAfterLoad: false);
    await _loadManagedAppStoreProjects(refreshAfterLoad: false);
  }

  Future<void> _loadManagedChPlayProjects({
    bool refreshAfterLoad = true,
  }) async {
    final projects = <ChPlayProject>[];
    for (final project in store.chPlayProjects) {
      final metadata = await chPlayCredentialStore.metadata(project.id);
      projects.add(project.withCredentialMetadata(metadata));
    }

    await store.saveChPlayProjects(projects);
    chPlayProjects.assignAll(projects);

    for (final project in projects) {
      await _loadChPlayLocalSnapshot(project);
    }

    if (refreshAfterLoad && projects.isNotEmpty) {
      await refreshAllChPlayProjects();
    }
  }

  Future<void> _loadManagedAppStoreProjects({
    bool refreshAfterLoad = true,
  }) async {
    final stored = store.appStoreProjects;
    final validIds = {for (final project in stored) project.id};
    final projects = <AppStoreProject>[];
    for (final project in stored) {
      final ownerId = resolveAppStoreCredentialOwnerId(project.id, stored);
      final hasValidSharedOwner =
          ownerId != project.id && validIds.contains(ownerId);
      final metadata = await appStoreCredentialStore.metadata(ownerId);
      projects.add(
        project
            .copyWith(
              sharedCredentialsProjectId: hasValidSharedOwner ? ownerId : null,
              clearSharedCredentialsProjectId: !hasValidSharedOwner,
            )
            .withCredentialMetadata(metadata),
      );
    }

    await store.saveAppStoreProjects(projects);
    appStoreProjects.assignAll(projects);

    for (final project in projects) {
      await _loadAppStoreLocalSnapshot(project);
    }

    if (refreshAfterLoad && projects.isNotEmpty) {
      for (final project in projects) {
        await _refreshAppStoreProject(project);
      }
    }
  }

  Future<void> _loadChPlayLocalSnapshot(ChPlayProject project) async {
    try {
      _setChPlaySnapshot(
        project.id,
        await chPlayVersionChecker.readLocalSnapshot(project),
      );
    } catch (error) {
      _setChPlaySnapshot(
        project.id,
        ChPlayVersionSnapshot(
          status: ChPlayComparisonStatus.failed,
          message: error.toString(),
        ),
      );
    }
  }

  Future<void> _loadAppStoreLocalSnapshot(AppStoreProject project) async {
    try {
      _setAppStoreSnapshot(
        project.id,
        await appStoreVersionChecker.readLocalSnapshot(project),
      );
    } catch (error) {
      _setAppStoreSnapshot(
        project.id,
        AppStoreVersionSnapshot(
          status: AppStoreComparisonStatus.failed,
          message: error.toString(),
        ),
      );
    }
  }

  Future<void> _refreshChPlayProject(ChPlayProject project) async {
    final currentSnapshot =
        chPlaySnapshots[project.id] ?? const ChPlayVersionSnapshot();
    _setChPlaySnapshot(
      project.id,
      currentSnapshot.copyWith(isRefreshing: true),
    );

    try {
      final credentials = await readChPlayCredentials(project.id);
      final snapshot = await chPlayVersionChecker.refreshProject(
        project: project,
        credentials: credentials,
      );
      _setChPlaySnapshot(project.id, snapshot);
    } catch (error) {
      _setChPlaySnapshot(
        project.id,
        currentSnapshot.copyWith(
          status: ChPlayComparisonStatus.failed,
          message: error.toString(),
          lastCheckedAt: DateTime.now(),
          isRefreshing: false,
        ),
      );
    }
  }

  Future<void> _refreshAppStoreProject(AppStoreProject project) async {
    final currentSnapshot =
        appStoreSnapshots[project.id] ?? const AppStoreVersionSnapshot();
    _setAppStoreSnapshot(
      project.id,
      currentSnapshot.copyWith(isRefreshing: true),
    );

    try {
      await MacStoreRepositoryAccess.restore(project.path);
      final credentials = await readAppStoreCredentials(project.id);
      final snapshot = await appStoreVersionChecker.refreshProject(
        project: project,
        credentials: credentials,
      );
      _setAppStoreSnapshot(project.id, snapshot);
    } catch (error) {
      _setAppStoreSnapshot(
        project.id,
        currentSnapshot.copyWith(
          status: AppStoreComparisonStatus.failed,
          message: error.toString(),
          lastCheckedAt: DateTime.now(),
          isRefreshing: false,
        ),
      );
    }
  }

  void _setChPlaySnapshot(String projectId, ChPlayVersionSnapshot snapshot) {
    chPlaySnapshots[projectId] = snapshot;
    chPlaySnapshots.refresh();
  }

  void _setAppStoreSnapshot(
    String projectId,
    AppStoreVersionSnapshot snapshot,
  ) {
    appStoreSnapshots[projectId] = snapshot;
    appStoreSnapshots.refresh();
  }

  ChPlayProject? _chPlayProjectByPath(String path) {
    final lowerPath = p.normalize(path).toLowerCase();
    for (final project in chPlayProjects) {
      if (project.path.toLowerCase() == lowerPath) return project;
    }
    return null;
  }

  AppStoreProject? _appStoreProjectByPath(String path) {
    final lowerPath = p.normalize(path).toLowerCase();
    for (final project in appStoreProjects) {
      if (project.path.toLowerCase() == lowerPath) return project;
    }
    return null;
  }

  String _newChPlayProjectId() {
    return 'chp_${DateTime.now().microsecondsSinceEpoch}';
  }

  String _newAppStoreProjectId() {
    return 'aps_${DateTime.now().microsecondsSinceEpoch}';
  }

  Future<void> _refreshProjectSnapshot(String path) async {
    try {
      final refreshedProject = await catalog.inspect(path);
      final keepPlayChoice = playUploadChoice.value;
      final keepUploadPlayListingImages = uploadPlayListingImages.value;
      final keepImageValidation = validatePlayImages.value;

      project.value = refreshedProject;
      projectError.value = '';

      playUploadChoice.value = refreshedProject.hasPlayReleaseTools
          ? keepPlayChoice
          : PlayUploadChoice.skip;
      uploadPlayListingImages.value = refreshedProject.hasPlayReleaseTools
          ? keepUploadPlayListingImages
          : false;
      validatePlayImages.value = refreshedProject.imageValidator != null
          ? keepImageValidation
          : false;
      unawaited(refreshCurrentProjectIosCompliance());
    } catch (error) {
      projectError.value = 'Làm mới thông tin dự án lỗi: $error';
    }
  }

  List<String> _splitArguments(String input) {
    if (input.isEmpty) return const [];

    final args = <String>[];
    final buffer = StringBuffer();
    String? quote;

    for (var i = 0; i < input.length; i++) {
      final char = input[i];
      if (quote != null) {
        if (char == quote) {
          quote = null;
        } else {
          buffer.write(char);
        }
        continue;
      }

      if (char == '"' || char == "'") {
        quote = char;
      } else if (char.trim().isEmpty) {
        if (buffer.isNotEmpty) {
          args.add(buffer.toString());
          buffer.clear();
        }
      } else {
        buffer.write(char);
      }
    }

    if (buffer.isNotEmpty) {
      args.add(buffer.toString());
    }

    return args;
  }
}

const _playReleaseNoteCharacterLimit = 500;

class _GeneratedReleaseContext {
  const _GeneratedReleaseContext({
    required this.projectPath,
    required this.appDisplayName,
    required this.version,
  });

  final String projectPath;
  final String appDisplayName;
  final String? version;
}
