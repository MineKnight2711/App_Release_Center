import 'dart:async';

import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:get/get.dart';

/// Top-level workspace shown inside the main frame beside the Activity Rail.
enum ShellWorkspace { projects, tools, tool, settings }

/// Sections shown in the 2-column Master–Detail Desktop Settings view.
enum ShellSettingsSection {
  appearance,
  billing,
  workspace,
  security,
  analytics;

  static Iterable<ShellSettingsSection> get available =>
      isMacStoreBuild ? values.where((section) => section != billing) : values;

  String get label => switch (this) {
    ShellSettingsSection.appearance => tr('settings.section_appearance'),
    ShellSettingsSection.billing => tr('settings.section_billing'),
    ShellSettingsSection.workspace => tr('settings.section_workspace'),
    ShellSettingsSection.security => tr('settings.section_security'),
    ShellSettingsSection.analytics => tr('settings.section_analytics'),
  };
}

/// Which tab the Automation panel shows inside [ShellWorkspace.projects].
enum ShellFlowTab { storeVersions, fastlaneFlow, fastlaneCommand, projectTasks }

/// Which tab the Options inspector shows.
enum ShellOptionsTab { release, setup, telegram, remote }

/// Owns the shell-level UI state: active workspace, embedded tool sessions
/// (lazy-mount + keep-alive vs auto-locking transient tools), sidebar expand
/// mode, pinned tools, panel visibility, active Automation/Options tabs, and
/// command palette.
class AppShellController extends GetxController {
  AppShellController({required this.store});

  static const int maxPinnedTools = 8;
  static const List<String> defaultPinnedToolIds = [
    'gitManager',
    'planStudio',
    'apiTool',
    'apiMonitor',
    'diskCleaner',
    'safe',
    'bundleCheck',
  ];

  /// Security-sensitive modules that unmount immediately when the user leaves
  /// their tab so vaults lock and admin auth prompts reset cleanly.
  static const Set<String> transientToolIds = {'safe', 'appGuard'};

  final ProjectStoreService store;

  final workspace = ShellWorkspace.projects.obs;
  final activeToolId = RxnString();
  final settingsSection = ShellSettingsSection.appearance.obs;
  final flowTab = ShellFlowTab.storeVersions.obs;
  final optionsTab = ShellOptionsTab.release.obs;
  final isPaletteOpen = false.obs;
  final isProjectPanelVisible = true.obs;
  final isOptionsPanelVisible = true.obs;
  final isSidebarExpanded = false.obs;
  final pinnedToolIds = <String>[].obs;

  /// Keep-alive embedded tools that have been opened at least once in this
  /// session and remain mounted inside the workspace host.
  final mountedToolIds = <String>[].obs;

  /// Deep-link / open parameters for embedded tools. Each increment of the
  /// matching request nonce notifies an already-mounted tool to apply updates.
  final diskCleanerInitialTab = 0.obs;
  final diskCleanerOpenNonce = 0.obs;
  final planInitialItemId = RxnString();
  final planProjectPath = RxnString();
  final planOpenNonce = 0.obs;
  final apiMonitorInitialUrl = RxnString();
  final apiMonitorOpenNonce = 0.obs;
  final marketInitialAsset = RxnString();
  final marketOpenNonce = 0.obs;

  /// Command palette entries the user ran most recently, newest first. Drives
  /// the palette's default list so the common case needs no typing at all.
  final recentCommandIds = <String>[].obs;

  ShellWorkspace _previousWorkspace = ShellWorkspace.projects;
  String? _previousToolId;

  ShellWorkspace get previousWorkspace => _previousWorkspace;

  @override
  void onInit() {
    super.onInit();
    recentCommandIds.assignAll(store.recentCommandIds);
    isProjectPanelVisible.value = store.shellProjectPanelVisible;
    isOptionsPanelVisible.value = store.shellOptionsPanelVisible;
    isSidebarExpanded.value = store.shellSidebarExpanded;
    final savedPins = store.shellPinnedToolIds;
    pinnedToolIds.assignAll(
      (savedPins ?? defaultPinnedToolIds).take(maxPinnedTools),
    );
  }

  bool isToolKeepAlive(String id) => !transientToolIds.contains(id);

  bool isToolOpen(String id) =>
      mountedToolIds.contains(id) ||
      (workspace.value == ShellWorkspace.tool && activeToolId.value == id);

  void _recordPreviousIfDifferent(
    ShellWorkspace nextWorkspace, {
    String? nextToolId,
  }) {
    final currentWs = workspace.value;
    final currentTool = activeToolId.value;
    if (currentWs == nextWorkspace && currentTool == nextToolId) return;
    if (currentWs != ShellWorkspace.settings) {
      _previousWorkspace = currentWs;
      _previousToolId = currentWs == ShellWorkspace.tool ? currentTool : null;
    }
  }

  void showWorkspace(ShellWorkspace target) {
    if (target == ShellWorkspace.settings) {
      openSettings();
      return;
    }
    _recordPreviousIfDifferent(target);
    if (target != ShellWorkspace.tool) {
      activeToolId.value = null;
    }
    workspace.value = target;
    isPaletteOpen.value = false;
  }

  void openTool(
    String id, {
    int? diskCleanerTab,
    String? planItemId,
    String? planProject,
    String? apiMonitorUrl,
    String? marketAsset,
  }) {
    if (isMacStoreBuild && id == 'goldPrice') return;
    if (diskCleanerTab != null) {
      diskCleanerInitialTab.value = diskCleanerTab;
      diskCleanerOpenNonce.value++;
    }
    if (planItemId != null || planProject != null) {
      planInitialItemId.value = planItemId;
      planProjectPath.value = planProject;
      planOpenNonce.value++;
    }
    if (apiMonitorUrl != null && apiMonitorUrl.trim().isNotEmpty) {
      apiMonitorInitialUrl.value = apiMonitorUrl.trim();
      apiMonitorOpenNonce.value++;
    }
    if (marketAsset != null) {
      marketInitialAsset.value = marketAsset;
      marketOpenNonce.value++;
    }

    _recordPreviousIfDifferent(ShellWorkspace.tool, nextToolId: id);
    if (isToolKeepAlive(id) && !mountedToolIds.contains(id)) {
      mountedToolIds.add(id);
    }
    activeToolId.value = id;
    workspace.value = ShellWorkspace.tool;
    isPaletteOpen.value = false;
  }

  void closeTool(String id) {
    mountedToolIds.remove(id);
    if (_previousToolId == id) {
      _previousToolId = null;
      if (_previousWorkspace == ShellWorkspace.tool) {
        _previousWorkspace = ShellWorkspace.projects;
      }
    }
    if (workspace.value == ShellWorkspace.tool && activeToolId.value == id) {
      returnToPreviousWorkspace();
    }
  }

  void openSettings({ShellSettingsSection? section}) {
    _recordPreviousIfDifferent(ShellWorkspace.settings);
    if (section != null) {
      settingsSection.value = ShellSettingsSection.available.contains(section)
          ? section
          : ShellSettingsSection.appearance;
    }
    activeToolId.value = null;
    workspace.value = ShellWorkspace.settings;
    isPaletteOpen.value = false;
  }

  void returnToPreviousWorkspace() {
    if (_previousWorkspace == ShellWorkspace.tool &&
        _previousToolId != null &&
        mountedToolIds.contains(_previousToolId)) {
      activeToolId.value = _previousToolId;
      workspace.value = ShellWorkspace.tool;
      return;
    }
    if (_previousWorkspace == ShellWorkspace.tools) {
      activeToolId.value = null;
      workspace.value = ShellWorkspace.tools;
      return;
    }
    activeToolId.value = null;
    workspace.value = ShellWorkspace.projects;
  }

  void showFlowTab(ShellFlowTab tab) {
    showWorkspace(ShellWorkspace.projects);
    flowTab.value = tab;
  }

  void showOptionsTab(ShellOptionsTab tab) {
    showWorkspace(ShellWorkspace.projects);
    isOptionsPanelVisible.value = true;
    optionsTab.value = tab;
  }

  void setProjectPanelVisible(bool visible) {
    isProjectPanelVisible.value = visible;
    unawaited(store.saveShellProjectPanelVisible(visible));
  }

  void toggleProjectPanel() {
    if (workspace.value != ShellWorkspace.projects) {
      showWorkspace(ShellWorkspace.projects);
      setProjectPanelVisible(true);
      return;
    }
    setProjectPanelVisible(!isProjectPanelVisible.value);
  }

  void setOptionsPanelVisible(bool visible) {
    isOptionsPanelVisible.value = visible;
    unawaited(store.saveShellOptionsPanelVisible(visible));
  }

  void toggleOptionsPanel() {
    if (workspace.value != ShellWorkspace.projects) {
      showWorkspace(ShellWorkspace.projects);
      setOptionsPanelVisible(true);
      return;
    }
    setOptionsPanelVisible(!isOptionsPanelVisible.value);
  }

  void setSidebarExpanded(bool expanded) {
    if (isSidebarExpanded.value == expanded) return;
    isSidebarExpanded.value = expanded;
    unawaited(store.saveShellSidebarExpanded(expanded));
  }

  void toggleSidebarExpanded() => setSidebarExpanded(!isSidebarExpanded.value);

  bool isToolPinned(String id) => pinnedToolIds.contains(id);

  /// Pins or unpins a standalone module on the left Activity Rail.
  Future<void> togglePinTool(String id) async {
    final next = pinnedToolIds.toList();
    if (next.contains(id)) {
      next.remove(id);
    } else {
      if (next.length >= maxPinnedTools) {
        next.removeLast();
      }
      next.add(id);
    }
    pinnedToolIds.assignAll(next);
    await store.saveShellPinnedToolIds(next);
  }

  Future<void> reorderPinnedTool(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= pinnedToolIds.length) return;
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    target = target.clamp(0, pinnedToolIds.length - 1);
    if (oldIndex == target) return;
    final next = pinnedToolIds.toList();
    final item = next.removeAt(oldIndex);
    next.insert(target, item);
    pinnedToolIds.assignAll(next);
    await store.saveShellPinnedToolIds(next);
  }

  Future<void> movePinnedTool(String id, int delta) async {
    final index = pinnedToolIds.indexOf(id);
    if (index < 0) return;
    final target = (index + delta).clamp(0, pinnedToolIds.length - 1);
    if (target == index) return;
    final next = pinnedToolIds.toList();
    final item = next.removeAt(index);
    next.insert(target, item);
    pinnedToolIds.assignAll(next);
    await store.saveShellPinnedToolIds(next);
  }

  void openPalette() => isPaletteOpen.value = true;

  void closePalette() => isPaletteOpen.value = false;

  void togglePalette() => isPaletteOpen.toggle();

  /// Moves [commandId] to the front of the recent list and persists it.
  Future<void> markCommandUsed(String commandId) async {
    if (commandId.isEmpty) return;
    final next = <String>[
      commandId,
      ...recentCommandIds.where((id) => id != commandId),
    ];
    recentCommandIds.assignAll(next);
    await store.saveRecentCommandIds(recentCommandIds);
    recentCommandIds.assignAll(store.recentCommandIds);
  }
}
