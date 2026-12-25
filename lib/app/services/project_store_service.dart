import 'dart:convert';

import 'package:app_management_center/app/models/api_tool.dart';
import 'package:app_management_center/app/models/app_lock.dart';
import 'package:app_management_center/app/models/remote_unlock_session.dart';
import 'package:app_management_center/app/models/auth_models.dart';
import 'package:app_management_center/app/models/app_store_project.dart';
import 'package:app_management_center/app/models/ch_play_project.dart';
import 'package:app_management_center/app/models/flowfin_settings.dart';
import 'package:app_management_center/app/models/google_drive_release_settings.dart';
import 'package:app_management_center/app/models/ios_build_host.dart';
import 'package:app_management_center/app/models/release_notification.dart';
import 'package:app_management_center/app/models/resource_catalog.dart';
import 'package:app_management_center/app/models/remote_control.dart';
import 'package:app_management_center/app/models/telegram_release_settings.dart';
import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class ProjectStoreService extends GetxService implements AuthSessionStore {
  static const _lastProjectKey = 'last_project_path';
  static const _recentProjectsKey = 'recent_project_paths';
  static const _dismissedRecentProjectsKey = 'dismissed_recent_project_paths';
  static const _authSessionKey = 'auth_session';
  static const _chPlayProjectsKey = 'ch_play_projects';
  static const _appStoreProjectsKey = 'app_store_projects';
  static const _notificationSettingsKey = 'release_notification_settings';
  static const _linkedNotificationDevicesKey = 'linked_notification_devices';
  static const _remoteControlSettingsKey = 'remote_control_settings';
  static const _mobileControlSettingsKey = 'mobile_control_settings';
  static const _appLockSettingsKey = 'app_lock_settings';
  static const _remoteUnlockSessionKey = 'remote_unlock_session';
  static const _telegramReleaseSettingsKey = 'telegram_release_settings';
  static const _googleDriveReleaseSettingsKey = 'google_drive_release_settings';
  static const _flowFinSettingsKey = 'flowfin_settings';

  /// Settings of the resource collector, which the safe's folder scan
  /// replaced. Removed on start so it does not linger in preferences.
  static const _retiredResourceCollectionSettingsKey =
      'resource_collection_settings';
  static const _resourceCatalogsKey = 'resource_catalogs';
  static const _apiToolCollectionsKey = 'api_tool_collections';
  static const _apiToolFoldersKey = 'api_tool_folders';
  static const _apiToolRequestsKey = 'api_tool_requests';
  static const _apiToolQuickRequestsKey = 'api_tool_quick_requests';
  static const _apiToolHistoryKey = 'api_tool_history';
  static const _apiToolTimeoutSecondsKey = 'api_tool_timeout_seconds';
  static const _recentCommandIdsKey = 'recent_command_ids';
  static const _shellPinnedToolIdsKey = 'shell_pinned_tool_ids';
  static const _shellProjectPanelVisibleKey = 'shell_project_panel_visible';
  static const _shellOptionsPanelVisibleKey = 'shell_options_panel_visible';
  static const _shellSidebarExpandedKey = 'shell_sidebar_expanded';
  static const _iosBuildHostLinkKey = 'ios_build_host_link';
  static const _iosBuildHostActiveStepKey = 'ios_build_host_active_step';
  static const _releaseHealerSettingsKey = 'release_healer_settings';
  static const _apiToolHistoryLimit = 50;
  static const _recentCommandIdsLimit = 12;
  static const _defaultApiToolTimeoutSeconds = 30;

  late final SharedPreferences _preferences;

  Future<ProjectStoreService> init() async {
    _preferences = await SharedPreferences.getInstance();
    if (_preferences.containsKey(_retiredResourceCollectionSettingsKey)) {
      await _preferences.remove(_retiredResourceCollectionSettingsKey);
    }
    return this;
  }

  String? get lastProjectPath => _preferences.getString(_lastProjectKey);

  List<String> get recentProjectPaths {
    return _preferences.getStringList(_recentProjectsKey) ?? const [];
  }

  List<String> get dismissedRecentProjectPaths {
    return _preferences.getStringList(_dismissedRecentProjectsKey) ?? const [];
  }

  /// Command palette entries the user ran most recently, newest first.
  List<String> get recentCommandIds {
    final stored = _preferences.getStringList(_recentCommandIdsKey);
    if (stored == null) return const [];
    return stored.take(_recentCommandIdsLimit).toList();
  }

  /// Null until the user customizes their pinned Activity Rail tools.
  List<String>? get shellPinnedToolIds =>
      _preferences.getStringList(_shellPinnedToolIdsKey);

  bool get shellProjectPanelVisible =>
      _preferences.getBool(_shellProjectPanelVisibleKey) ?? true;

  bool get shellOptionsPanelVisible =>
      _preferences.getBool(_shellOptionsPanelVisibleKey) ?? true;

  bool get shellSidebarExpanded =>
      _preferences.getBool(_shellSidebarExpandedKey) ?? false;

  @override
  AuthSessionMetadata? get authSession {
    final entry = _preferences.getString(_authSessionKey);
    if (entry == null || entry.trim().isEmpty) return null;

    try {
      final json = jsonDecode(entry);
      if (json is Map<String, Object?>) {
        final session = AuthSessionMetadata.fromJson(json);
        if (session.uid.isNotEmpty) return session;
      }
    } catch (_) {
      // Ignore invalid legacy entries and ask the user to sign in again.
    }

    return null;
  }

  List<ChPlayProject> get chPlayProjects {
    final entries = _preferences.getStringList(_chPlayProjectsKey) ?? const [];
    final projects = <ChPlayProject>[];

    for (final entry in entries) {
      try {
        final json = jsonDecode(entry);
        if (json is Map<String, Object?>) {
          final project = ChPlayProject.fromJson(json);
          if (project.id.isNotEmpty && project.path.isNotEmpty) {
            projects.add(project);
          }
        }
      } catch (_) {
        // Ignore invalid legacy entries and keep loading the rest.
      }
    }

    return projects;
  }

  List<AppStoreProject> get appStoreProjects {
    final entries =
        _preferences.getStringList(_appStoreProjectsKey) ?? const [];
    final projects = <AppStoreProject>[];

    for (final entry in entries) {
      try {
        final json = jsonDecode(entry);
        if (json is Map<String, Object?>) {
          final project = AppStoreProject.fromJson(json);
          if (project.id.isNotEmpty && project.path.isNotEmpty) {
            projects.add(project);
          }
        }
      } catch (_) {
        // Ignore invalid entries and keep loading the rest.
      }
    }

    return projects;
  }

  ReleaseNotificationSettings get notificationSettings {
    final entry = _preferences.getString(_notificationSettingsKey);
    if (entry == null || entry.trim().isEmpty) {
      return const ReleaseNotificationSettings();
    }

    try {
      final json = jsonDecode(entry);
      if (json is Map<String, Object?>) {
        return ReleaseNotificationSettings.fromJson(json);
      }
    } catch (_) {
      // Ignore invalid legacy entries and fall back to defaults.
    }

    return const ReleaseNotificationSettings();
  }

  TelegramReleaseSettings get telegramReleaseSettings {
    final entry = _preferences.getString(_telegramReleaseSettingsKey);
    if (entry == null || entry.trim().isEmpty) {
      return const TelegramReleaseSettings();
    }

    try {
      final json = jsonDecode(entry);
      if (json is Map<String, Object?>) {
        return TelegramReleaseSettings.fromJson(json);
      }
    } catch (_) {
      // Ignore invalid or legacy entries and fall back to safe defaults.
    }

    return const TelegramReleaseSettings();
  }

  FlowFinSettings get flowFinSettings {
    final entry = _preferences.getString(_flowFinSettingsKey);
    if (entry == null || entry.trim().isEmpty) {
      return const FlowFinSettings();
    }

    try {
      final json = jsonDecode(entry);
      if (json is Map<String, Object?>) {
        return FlowFinSettings.fromJson(json);
      }
    } catch (_) {
      // Ignore invalid or legacy entries and fall back to safe defaults.
    }

    return const FlowFinSettings();
  }

  GoogleDriveReleaseSettings get googleDriveReleaseSettings {
    final entry = _preferences.getString(_googleDriveReleaseSettingsKey);
    if (entry == null || entry.trim().isEmpty) {
      return const GoogleDriveReleaseSettings();
    }

    try {
      final json = jsonDecode(entry);
      if (json is Map<String, Object?>) {
        return GoogleDriveReleaseSettings.fromJson(json);
      }
    } catch (_) {
      // Ignore invalid or legacy entries and fall back to safe defaults.
    }

    return const GoogleDriveReleaseSettings();
  }

  List<ResourceCatalogBundle> get resourceCatalogs {
    final entries =
        _preferences.getStringList(_resourceCatalogsKey) ?? const [];
    final catalogs = <ResourceCatalogBundle>[];

    for (final entry in entries) {
      try {
        final json = jsonDecode(entry);
        if (json is Map<String, Object?>) {
          final catalog = ResourceCatalogBundle.fromJson(json);
          if (catalog.projectPath.isNotEmpty) {
            catalogs.add(catalog);
          }
        }
      } catch (_) {
        // Ignore invalid entries and keep loading the rest.
      }
    }

    return catalogs;
  }

  List<ApiToolRequest> get apiToolRequests {
    final entries = _preferences.getStringList(_apiToolRequestsKey) ?? const [];
    final requests = <ApiToolRequest>[];

    for (final entry in entries) {
      try {
        final json = jsonDecode(entry);
        if (json is Map<String, Object?>) {
          final request = ApiToolRequest.fromJson(json);
          if (request.id.isNotEmpty) {
            requests.add(request);
          }
        }
      } catch (_) {
        // Ignore invalid entries and keep loading the rest.
      }
    }

    requests.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return requests;
  }

  List<ApiToolQuickRequest> get apiToolQuickRequests {
    final entries =
        _preferences.getStringList(_apiToolQuickRequestsKey) ?? const [];
    final requests = <ApiToolQuickRequest>[];

    for (final entry in entries) {
      try {
        final json = jsonDecode(entry);
        if (json is Map<String, Object?>) {
          final request = ApiToolQuickRequest.fromJson(json);
          if (request.id.isNotEmpty) requests.add(request);
        }
      } catch (_) {
        // Ignore invalid entries and keep loading the rest.
      }
    }

    requests.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return requests;
  }

  List<ApiToolCollectionRoot> get apiToolCollections {
    final entries =
        _preferences.getStringList(_apiToolCollectionsKey) ?? const [];
    final collections = <ApiToolCollectionRoot>[];

    for (final entry in entries) {
      try {
        final json = jsonDecode(entry);
        if (json is Map<String, Object?>) {
          final collection = ApiToolCollectionRoot.fromJson(json);
          if (collection.id.isNotEmpty) {
            collections.add(collection);
          }
        }
      } catch (_) {
        // Ignore invalid entries and keep loading the rest.
      }
    }

    collections.sort((a, b) => a.displayName.compareTo(b.displayName));
    return collections;
  }

  List<ApiToolCollectionFolder> get apiToolFolders {
    final entries = _preferences.getStringList(_apiToolFoldersKey) ?? const [];
    final folders = <ApiToolCollectionFolder>[];

    for (final entry in entries) {
      try {
        final json = jsonDecode(entry);
        if (json is Map<String, Object?>) {
          final folder = ApiToolCollectionFolder.fromJson(json);
          if (folder.id.isNotEmpty && folder.collectionId.isNotEmpty) {
            folders.add(folder);
          }
        }
      } catch (_) {
        // Ignore invalid entries and keep loading the rest.
      }
    }

    folders.sort((a, b) => a.displayName.compareTo(b.displayName));
    return folders;
  }

  List<ApiToolHistoryEntry> get apiToolHistory {
    final entries = _preferences.getStringList(_apiToolHistoryKey) ?? const [];
    final history = <ApiToolHistoryEntry>[];

    for (final entry in entries) {
      try {
        final json = jsonDecode(entry);
        if (json is Map<String, Object?>) {
          final historyEntry = ApiToolHistoryEntry.fromJson(json);
          if (historyEntry.id.isNotEmpty) {
            history.add(historyEntry);
          }
        }
      } catch (_) {
        // Ignore invalid entries and keep loading the rest.
      }
    }

    history.sort((a, b) => b.sentAt.compareTo(a.sentAt));
    return history.take(_apiToolHistoryLimit).toList();
  }

  int get apiToolTimeoutSeconds {
    final seconds =
        _preferences.getInt(_apiToolTimeoutSecondsKey) ??
        _defaultApiToolTimeoutSeconds;
    return seconds.clamp(1, 3600).toInt();
  }

  ResourceCatalogBundle resourceCatalogForProject(String projectPath) {
    final normalizedPath = p.normalize(projectPath);
    final lowerPath = normalizedPath.toLowerCase();
    for (final catalog in resourceCatalogs) {
      if (p.normalize(catalog.projectPath).toLowerCase() == lowerPath) {
        return catalog.copyWith(projectPath: normalizedPath);
      }
    }

    return ResourceCatalogBundle(projectPath: normalizedPath);
  }

  List<LinkedNotificationDevice> get linkedNotificationDevices {
    final entries =
        _preferences.getStringList(_linkedNotificationDevicesKey) ?? const [];
    final devices = <LinkedNotificationDevice>[];

    for (final entry in entries) {
      try {
        final json = jsonDecode(entry);
        if (json is Map<String, Object?>) {
          final device = LinkedNotificationDevice.fromJson(json);
          if (device.id.isNotEmpty) {
            devices.add(device);
          }
        }
      } catch (_) {
        // Ignore invalid entries and keep loading the rest.
      }
    }

    return devices;
  }

  RemoteControlSettings get remoteControlSettings {
    final entry = _preferences.getString(_remoteControlSettingsKey);
    if (entry == null || entry.trim().isEmpty) {
      return const RemoteControlSettings();
    }

    try {
      final json = jsonDecode(entry);
      if (json is Map<String, Object?>) {
        return RemoteControlSettings.fromJson(json);
      }
    } catch (_) {
      // Ignore invalid entries and fall back to defaults.
    }

    return const RemoteControlSettings();
  }

  MobileControlSettings get mobileControlSettings {
    final entry = _preferences.getString(_mobileControlSettingsKey);
    if (entry == null || entry.trim().isEmpty) {
      return const MobileControlSettings();
    }

    try {
      final json = jsonDecode(entry);
      if (json is Map<String, Object?>) {
        return MobileControlSettings.fromJson(json);
      }
    } catch (_) {
      // Ignore invalid entries and fall back to defaults.
    }

    return const MobileControlSettings();
  }

  AppLockSettings get appLockSettings {
    final entry = _preferences.getString(_appLockSettingsKey);
    if (entry == null || entry.trim().isEmpty) {
      return const AppLockSettings();
    }

    try {
      final json = jsonDecode(entry);
      if (json is Map<String, Object?>) {
        return AppLockSettings.fromJson(json);
      }
    } catch (_) {
      // Ignore invalid entries and fall back to defaults.
    }

    return const AppLockSettings();
  }

  /// The marker for a saved Windows password. Never the password itself —
  /// that is in secure storage, and preferences are a plain file on disk.
  RemoteUnlockSession get remoteUnlockSession {
    final entry = _preferences.getString(_remoteUnlockSessionKey);
    if (entry == null || entry.trim().isEmpty) {
      return const RemoteUnlockSession.none();
    }

    try {
      final json = jsonDecode(entry);
      if (json is Map<String, Object?>) {
        return RemoteUnlockSession.fromJson(json);
      }
    } catch (_) {
      // Ignore invalid entries and fall back to defaults.
    }

    return const RemoteUnlockSession.none();
  }

  Future<void> saveProjectPath(String path) async {
    final normalizedPath = p.normalize(path);
    final lowerPath = normalizedPath.toLowerCase();
    final paths = <String>[
      normalizedPath,
      ...recentProjectPaths.where(
        (existingPath) => existingPath.toLowerCase() != lowerPath,
      ),
    ].take(8).toList();
    final dismissedPaths = dismissedRecentProjectPaths
        .where((existingPath) => existingPath.toLowerCase() != lowerPath)
        .toList();

    await _preferences.setString(_lastProjectKey, normalizedPath);
    await _preferences.setStringList(_recentProjectsKey, paths);
    await _preferences.setStringList(
      _dismissedRecentProjectsKey,
      dismissedPaths,
    );
  }

  Future<void> removeRecentProjectPath(String path) async {
    final normalizedPath = p.normalize(path);
    final lowerPath = normalizedPath.toLowerCase();
    final paths = recentProjectPaths
        .where((existingPath) => existingPath.toLowerCase() != lowerPath)
        .toList();
    final dismissedPaths = <String>[
      normalizedPath,
      ...dismissedRecentProjectPaths.where(
        (existingPath) => existingPath.toLowerCase() != lowerPath,
      ),
    ].take(32).toList();

    await _preferences.setStringList(_recentProjectsKey, paths);
    await _preferences.setStringList(
      _dismissedRecentProjectsKey,
      dismissedPaths,
    );

    final lastPath = lastProjectPath;
    if (lastPath != null && p.normalize(lastPath).toLowerCase() == lowerPath) {
      await _preferences.remove(_lastProjectKey);
    }
  }

  @override
  Future<void> saveAuthSession(AuthSessionMetadata session) async {
    await _preferences.setString(_authSessionKey, jsonEncode(session.toJson()));
  }

  @override
  Future<void> clearAuthSession() async {
    await _preferences.remove(_authSessionKey);
  }

  Future<void> saveChPlayProjects(List<ChPlayProject> projects) async {
    final entries = projects
        .map((project) => jsonEncode(project.toJson()))
        .toList();
    await _preferences.setStringList(_chPlayProjectsKey, entries);
  }

  Future<void> saveAppStoreProjects(List<AppStoreProject> projects) async {
    final entries = projects
        .map((project) => jsonEncode(project.toJson()))
        .toList();
    await _preferences.setStringList(_appStoreProjectsKey, entries);
  }

  Future<void> saveNotificationSettings(
    ReleaseNotificationSettings settings,
  ) async {
    await _preferences.setString(
      _notificationSettingsKey,
      jsonEncode(settings.toJson()),
    );
  }

  Future<void> saveTelegramReleaseSettings(
    TelegramReleaseSettings settings,
  ) async {
    await _preferences.setString(
      _telegramReleaseSettingsKey,
      jsonEncode(settings.toJson()),
    );
  }

  Future<void> saveFlowFinSettings(FlowFinSettings settings) async {
    await _preferences.setString(
      _flowFinSettingsKey,
      jsonEncode(settings.toJson()),
    );
  }

  Future<void> saveGoogleDriveReleaseSettings(
    GoogleDriveReleaseSettings settings,
  ) async {
    await _preferences.setString(
      _googleDriveReleaseSettingsKey,
      jsonEncode(settings.toJson()),
    );
  }

  Future<void> saveResourceCatalog(ResourceCatalogBundle catalog) async {
    final normalizedPath = p.normalize(catalog.projectPath);
    final lowerPath = normalizedPath.toLowerCase();
    final catalogs = resourceCatalogs
        .where(
          (entry) => p.normalize(entry.projectPath).toLowerCase() != lowerPath,
        )
        .toList();
    final normalizedCatalog = catalog.copyWith(projectPath: normalizedPath);
    if (!normalizedCatalog.isEmpty) {
      catalogs.add(normalizedCatalog);
    }
    catalogs.sort((a, b) => a.projectPath.compareTo(b.projectPath));

    await _preferences.setStringList(
      _resourceCatalogsKey,
      catalogs.map((entry) => jsonEncode(entry.toJson())).toList(),
    );
  }

  Future<void> saveApiToolRequests(List<ApiToolRequest> requests) async {
    final normalized = requests.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    await _preferences.setStringList(
      _apiToolRequestsKey,
      normalized.map((entry) => jsonEncode(entry.toJson())).toList(),
    );
  }

  Future<void> saveApiToolQuickRequests(
    List<ApiToolQuickRequest> requests,
  ) async {
    final normalized = requests.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    await _preferences.setStringList(
      _apiToolQuickRequestsKey,
      normalized.map((entry) => jsonEncode(entry.toJson())).toList(),
    );
  }

  Future<void> saveApiToolCollections(
    List<ApiToolCollectionRoot> collections,
  ) async {
    final normalized = collections.toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));

    await _preferences.setStringList(
      _apiToolCollectionsKey,
      normalized.map((entry) => jsonEncode(entry.toJson())).toList(),
    );
  }

  Future<void> saveApiToolFolders(List<ApiToolCollectionFolder> folders) async {
    final normalized = folders.toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));

    await _preferences.setStringList(
      _apiToolFoldersKey,
      normalized.map((entry) => jsonEncode(entry.toJson())).toList(),
    );
  }

  Future<void> saveApiToolHistory(List<ApiToolHistoryEntry> history) async {
    final normalized =
        (history.toList()..sort((a, b) => b.sentAt.compareTo(a.sentAt)))
            .take(_apiToolHistoryLimit)
            .toList();

    await _preferences.setStringList(
      _apiToolHistoryKey,
      normalized.map((entry) => jsonEncode(entry.toJson())).toList(),
    );
  }

  Future<void> saveRecentCommandIds(List<String> ids) async {
    await _preferences.setStringList(
      _recentCommandIdsKey,
      ids.take(_recentCommandIdsLimit).toList(),
    );
  }

  Future<void> saveShellPinnedToolIds(List<String> ids) async {
    await _preferences.setStringList(_shellPinnedToolIdsKey, ids);
  }

  Future<void> saveShellProjectPanelVisible(bool visible) async {
    await _preferences.setBool(_shellProjectPanelVisibleKey, visible);
  }

  Future<void> saveShellOptionsPanelVisible(bool visible) async {
    await _preferences.setBool(_shellOptionsPanelVisibleKey, visible);
  }

  Future<void> saveShellSidebarExpanded(bool expanded) async {
    await _preferences.setBool(_shellSidebarExpandedKey, expanded);
  }

  Future<void> saveApiToolTimeoutSeconds(int seconds) async {
    await _preferences.setInt(
      _apiToolTimeoutSecondsKey,
      seconds.clamp(1, 3600).toInt(),
    );
  }

  Future<void> saveLinkedNotificationDevices(
    List<LinkedNotificationDevice> devices,
  ) async {
    final entries = devices
        .map((device) => jsonEncode(device.toJson()))
        .toList();
    await _preferences.setStringList(_linkedNotificationDevicesKey, entries);
  }

  Future<void> saveRemoteControlSettings(RemoteControlSettings settings) async {
    await _preferences.setString(
      _remoteControlSettingsKey,
      jsonEncode(settings.toJson()),
    );
  }

  Future<void> saveMobileControlSettings(MobileControlSettings settings) async {
    await _preferences.setString(
      _mobileControlSettingsKey,
      jsonEncode(settings.toJson()),
    );
  }

  Future<void> saveAppLockSettings(AppLockSettings settings) async {
    await _preferences.setString(
      _appLockSettingsKey,
      jsonEncode(settings.toJson()),
    );
  }

  Future<void> saveRemoteUnlockSession(RemoteUnlockSession session) async {
    await _preferences.setString(
      _remoteUnlockSessionKey,
      jsonEncode(session.toJson()),
    );
  }

  Future<void> clearRemoteUnlockSession() async {
    await _preferences.remove(_remoteUnlockSessionKey);
  }

  /// The Mac this desktop sends iOS builds to. The control token is not in
  /// here; it lives in secure storage.
  IosBuildHostLink get iosBuildHostLink {
    final json = _jsonMap(_iosBuildHostLinkKey);
    return json == null
        ? const IosBuildHostLink()
        : IosBuildHostLink.fromJson(json);
  }

  Future<void> saveIosBuildHostLink(IosBuildHostLink? link) async {
    if (link == null) {
      await _preferences.remove(_iosBuildHostLinkKey);
      return;
    }
    await _preferences.setString(
      _iosBuildHostLinkKey,
      jsonEncode(link.toJson()),
    );
  }

  /// A remote iOS step this desktop sent and has not yet seen finish, so a
  /// restart can pick its progress back up instead of losing track of it.
  Map<String, Object?>? get iosBuildHostActiveStep =>
      _jsonMap(_iosBuildHostActiveStepKey);

  Future<void> saveIosBuildHostActiveStep(Map<String, Object?>? step) async {
    if (step == null) {
      await _preferences.remove(_iosBuildHostActiveStepKey);
      return;
    }
    await _preferences.setString(_iosBuildHostActiveStepKey, jsonEncode(step));
  }

  ReleaseHealerSettings get releaseHealerSettings {
    final json = _jsonMap(_releaseHealerSettingsKey);
    return json == null
        ? const ReleaseHealerSettings()
        : ReleaseHealerSettings.fromJson(json);
  }

  Future<void> saveReleaseHealerSettings(ReleaseHealerSettings settings) async {
    await _preferences.setString(
      _releaseHealerSettingsKey,
      jsonEncode(settings.toJson()),
    );
  }

  Map<String, Object?>? _jsonMap(String key) {
    final entry = _preferences.getString(key);
    if (entry == null || entry.trim().isEmpty) return null;
    try {
      final json = jsonDecode(entry);
      if (json is Map) return Map<String, Object?>.from(json);
    } catch (_) {
      // Ignore invalid entries and fall back to defaults.
    }
    return null;
  }
}
