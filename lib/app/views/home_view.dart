import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';
import 'dart:ui' as ui;

import '../services/app_background_service.dart';

import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/services/app_locale_service.dart';
import 'package:app_management_center/app/controllers/flowfin_controller.dart';
import 'package:app_management_center/app/controllers/home_controller.dart';
import 'package:app_management_center/app/modules/arf/catalog.dart';
import 'package:app_management_center/app/modules/arf/host.dart';
import 'package:app_management_center/app/modules/bundle_check/views/bundle_check_view.dart';
import 'package:app_management_center/app/modules/disk_cleaner/views/disk_cleaner_view.dart';
import 'package:app_management_center/app/modules/mail_cleaner/views/mail_cleaner_view.dart';
import 'package:app_management_center/app/modules/plan_studio/views/plan_studio_view.dart';
import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/cli_agent_release_fix_provider.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_error_ledger_store.dart';
import 'package:app_management_center/app/modules/release_healer/views/release_error_ledger_view.dart';
import 'package:app_management_center/app/modules/release_healer/views/release_fix_approval_dialog.dart';
import 'package:app_management_center/app/modules/app_guard/views/app_guard_view.dart';
import 'package:app_management_center/app/modules/safe/views/safe_view.dart';
import 'package:app_management_center/app/models/api_tool.dart';
import 'package:app_management_center/app/models/app_store_credentials.dart';
import 'package:app_management_center/app/models/app_store_project.dart';
import 'package:app_management_center/app/models/app_store_version_snapshot.dart';
import 'package:app_management_center/app/models/ch_play_credentials.dart';
import 'package:app_management_center/app/models/ch_play_project.dart';
import 'package:app_management_center/app/models/ch_play_version_snapshot.dart';
import 'package:app_management_center/app/models/cicd_dependency.dart';
import 'package:app_management_center/app/models/flowfin_models.dart';
import 'package:app_management_center/app/models/flowfin_settings.dart';
import 'package:app_management_center/app/models/ios_build_host.dart';
import 'package:app_management_center/app/models/ios_release.dart';
import 'package:app_management_center/app/models/pro_entitlement.dart';
import 'package:app_management_center/app/models/release_fastlane_lane.dart';
import 'package:app_management_center/app/models/release_notification.dart';
import 'package:app_management_center/app/models/release_project.dart';
import 'package:app_management_center/app/models/release_script.dart';
import 'package:app_management_center/app/models/release_workflow.dart';
import 'package:app_management_center/app/models/resource_catalog.dart';
import 'package:app_management_center/app/services/android_cicd_clone_service.dart';
import 'package:app_management_center/app/services/android_keystore_generation_service.dart';
import 'package:app_management_center/app/services/api_monitor_service.dart';
import 'package:app_management_center/app/services/api_tool_postman_import_service.dart';
import 'package:app_management_center/app/services/api_tool_repository_service.dart';
import 'package:app_management_center/app/services/api_tool_service.dart';
import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:app_management_center/app/services/git_inspector_service.dart';
import 'package:app_management_center/app/services/ios_release_backend.dart';
import 'package:app_management_center/app/services/machine_power_service.dart';
import 'package:app_management_center/app/services/pro_subscription_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/services/release_workflow_service.dart';
import 'package:app_management_center/app/services/remote_control_service.dart';
import 'package:app_management_center/app/services/remote_ios_release_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/services/window_chrome_service.dart';
import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:app_management_center/app/theme/clay_painter.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/theme/glass_painter.dart';
import 'package:app_management_center/app/theme/workspace_wallpaper.dart';
import 'package:app_management_center/app/views/app_settings_dialog.dart';
import 'package:app_management_center/app/views/app_settings_view.dart';
import 'package:app_management_center/app/views/pro_badge.dart';
import 'package:app_management_center/app/views/pro_paywall_dialog.dart';
import 'package:app_management_center/app/views/window_chrome.dart';
import 'package:app_management_center/app/modules/analytics/analytics_view.dart';
import 'package:app_management_center/app/modules/git_manager/views/git_manager_view.dart';
import 'package:app_management_center/app/modules/gold_price/fuel_controller.dart';
import 'package:app_management_center/app/modules/gold_price/fuel_prices.dart';
import 'package:app_management_center/app/modules/gold_price/gold_controller.dart';
import 'package:app_management_center/app/modules/gold_price/gold_dialog.dart';
import 'package:app_management_center/app/modules/gold_price/gold_widget_service.dart';
import 'package:app_management_center/app/modules/analytics/feature_analytics_service.dart';
import 'package:app_management_center/app/views/team_management_dialog.dart';
import 'package:file_selector/file_selector.dart' as file_selector;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_windows/webview_windows.dart';

part 'home_widgets/activity_rail.dart';
part 'home_widgets/api_monitor_dialog.dart';
part 'home_widgets/app_tool_catalog.dart';
part 'home_widgets/command_palette.dart';
part 'home_widgets/flow_panel.dart';
part 'home_widgets/ios_release_dialog.dart';
part 'home_widgets/flowfin_dialog.dart';
part 'home_widgets/flowfin/flowfin_shared.dart';
part 'home_widgets/flowfin/flowfin_transactions_tab.dart';
part 'home_widgets/flowfin/flowfin_accounts_tab.dart';
part 'home_widgets/flowfin/flowfin_budgets_tab.dart';
part 'home_widgets/flowfin/flowfin_statistics_tab.dart';
part 'home_widgets/flowfin/flowfin_reconcile_tab.dart';
part 'home_widgets/flowfin/flowfin_imports_tab.dart';
part 'home_widgets/flowfin/flowfin_settings_tab.dart';
part 'home_widgets/api_tool_dialog.dart';
part 'home_widgets/api_tool/api_tool_components.dart';
part 'home_widgets/api_tool/api_tool_omnibar.dart';
part 'home_widgets/api_tool/api_tool_sidebar.dart';
part 'home_widgets/api_tool/api_tool_request_panel.dart';
part 'home_widgets/api_tool/api_tool_response_panel.dart';
part 'home_widgets/api_tool/api_tool_environment_dialog.dart';
part 'home_widgets/api_tool/api_tool_quick_request_dialog.dart';
part 'home_widgets/fastlane_panel.dart';
part 'home_widgets/ch_play_versions_panel.dart';
part 'home_widgets/log_panel.dart';
part 'home_widgets/arf_log_dialog.dart';
part 'home_widgets/main_panel.dart';
part 'home_widgets/options_panel.dart';
part 'home_widgets/options/options_release_tab.dart';
part 'home_widgets/options/options_setup_tab.dart';
part 'home_widgets/options/options_resources_tab.dart';
part 'home_widgets/options/options_telegram_tab.dart';
part 'home_widgets/options/options_notifications_tab.dart';
part 'home_widgets/options/options_remote_tab.dart';
part 'home_widgets/project_panel.dart';
part 'home_widgets/project_tasks_panel.dart';
part 'home_widgets/release_workflow_dialog.dart';
part 'home_widgets/shared_widgets.dart';
part 'home_widgets/shell_top_bar.dart';
part 'home_widgets/tools_hub_view.dart';
part 'home_widgets/pro_basic/pro_basic_workspace.dart';
part 'home_widgets/pro_basic/pro_basic_tools_hub.dart';

class HomeView extends GetView<HomeController> {
  const HomeView({super.key});

  @override
  Widget build(BuildContext context) => const _HomeScaffold();
}

class _HomeScaffold extends StatefulWidget {
  const _HomeScaffold();

  @override
  State<_HomeScaffold> createState() => _HomeScaffoldState();
}

class _HomeScaffoldState extends State<_HomeScaffold> {
  static const double _outerPadding = 12;
  static const double _minLeftPanelWidth = 230;
  static const double _maxLeftPanelWidth = 380;
  static const double _defaultLeftPanelWidth = 272;
  static const double _minRightPanelWidth = 320;
  static const double _maxRightPanelWidth = 480;
  static const double _defaultRightPanelWidth = 372;
  static const double _minMainPanelWidth = 460;
  static const double _splitterThickness = 12;

  double _leftPanelWidth = _defaultLeftPanelWidth;
  double _rightPanelWidth = _defaultRightPanelWidth;
  bool _proBasicOptionsDrawerOpen = false;
  Worker? _proBasicOptionsTabWorker;

  HomeController get controller => Get.find<HomeController>();

  @override
  void initState() {
    super.initState();
    controller.onApproveFix = _approveReleaseFix;
    if (Get.isRegistered<AppShellController>()) {
      final shell = Get.find<AppShellController>();
      _proBasicOptionsTabWorker = ever<ShellOptionsTab>(shell.optionsTab, (_) {
        if (mounted &&
            AppCyberTheme.isProBasic &&
            shell.workspace.value == ShellWorkspace.projects &&
            !_proBasicOptionsDrawerOpen) {
          setState(() => _proBasicOptionsDrawerOpen = true);
        }
      });
    }
  }

  @override
  void dispose() {
    _proBasicOptionsTabWorker?.dispose();
    if (Get.isRegistered<HomeController>() &&
        controller.onApproveFix == _approveReleaseFix) {
      controller.onApproveFix = null;
    }
    super.dispose();
  }

  Future<ReleaseFixApprovalDecision> _approveReleaseFix(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseFixProposal proposal,
  ) {
    if (!mounted) return Future.value(ReleaseFixApprovalDecision.reject);
    return showReleaseFixApprovalDialog(
      context,
      diagnosis: diagnosis,
      proposal: proposal,
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeService = Get.find<ThemeService>();

    return Obx(() {
      AppLocaleService.currentLanguage;
      final themeChoice = themeService.choice.value;
      final isProBasic = AppCyberTheme.paletteFor(themeChoice).isProBasic;
      final shell = Get.find<AppShellController>();
      final showProjectPanel = shell.isProjectPanelVisible.value;
      final showOptionsPanel = shell.isOptionsPanelVisible.value;

      return CallbackShortcuts(
        bindings: {
          for (final activator in _paletteActivators)
            activator: shell.togglePalette,
          if (isProBasic && _proBasicOptionsDrawerOpen)
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                setState(() => _proBasicOptionsDrawerOpen = false),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            key: ValueKey(themeChoice),
            body: Stack(
              children: [
                // Static: kept on its own layer so no repaint above it
                // re-records the full-window grid.
                const Positioned.fill(
                  child: RepaintBoundary(child: _HudBackdrop()),
                ),
                SafeArea(
                  child: Column(
                    children: [
                      if (isProBasic)
                        _ProBasicTopBar(
                          optionsDrawerOpen: _proBasicOptionsDrawerOpen,
                          onToggleOptionsDrawer: () => setState(
                            () => _proBasicOptionsDrawerOpen =
                                !_proBasicOptionsDrawerOpen,
                          ),
                        )
                      else
                        const RepaintBoundary(child: _ShellTopBar()),
                      const _ProPreviewBanner(),
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (isProBasic)
                              const _ProBasicRail()
                            else
                              const RepaintBoundary(child: _ActivityRail()),
                            Expanded(
                              child: _ShellWorkspaceHost(
                                shell: shell,
                                projectsWorkspace: isProBasic
                                    ? _ProBasicProjectsWorkspace(
                                        optionsDrawerOpen:
                                            _proBasicOptionsDrawerOpen,
                                        onCloseOptionsDrawer: () => setState(
                                          () => _proBasicOptionsDrawerOpen =
                                              false,
                                        ),
                                      )
                                    : _buildProjectWorkspace(
                                        showProjectPanel: showProjectPanel,
                                        showOptionsPanel: showOptionsPanel,
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!isProBasic)
                        GlobalCommandProgress(runner: controller.runner),
                    ],
                  ),
                ),
                Obx(
                  () => shell.isPaletteOpen.value
                      ? const _CommandPalette()
                      : const SizedBox.shrink(),
                ),
                // Last in the stack so nothing can cover the cancel button:
                // whoever is at the machine outranks whoever holds the phone.
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: _PendingPowerBanner(),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _buildProjectWorkspace({
    required bool showProjectPanel,
    required bool showOptionsPanel,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final usableWidth = constraints.maxWidth - (_outerPadding * 2);
        final minNeededWidth =
            _minMainPanelWidth +
            (showProjectPanel
                ? _minLeftPanelWidth + _splitterThickness
                : 0) +
            (showOptionsPanel
                ? _minRightPanelWidth + _splitterThickness
                : 0);
        final isWide = usableWidth >= minNeededWidth;
        final mobileOptionsHeight =
            (constraints.maxHeight - (_outerPadding * 2))
                .clamp(560.0, 760.0)
                .toDouble();

        // Clamp rendered sidebar widths smoothly when the window shrinks so
        // the center main panel never drops below _minMainPanelWidth.
        var renderedLeft = showProjectPanel ? _leftPanelWidth : 0.0;
        var renderedRight = showOptionsPanel ? _rightPanelWidth : 0.0;
        if (isWide) {
          final splitters =
              (showProjectPanel ? _splitterThickness : 0) +
              (showOptionsPanel ? _splitterThickness : 0);
          final maxForSides = usableWidth - _minMainPanelWidth - splitters;
          final desiredSides = renderedLeft + renderedRight;
          if (desiredSides > maxForSides && desiredSides > 0) {
            final overflow = desiredSides - maxForSides;
            if (showProjectPanel && showOptionsPanel) {
              final leftGive = (renderedLeft - _minLeftPanelWidth).clamp(
                0.0,
                overflow / 2,
              );
              renderedLeft -= leftGive;
              final rem = overflow - leftGive;
              final rightGive = (renderedRight - _minRightPanelWidth).clamp(
                0.0,
                rem,
              );
              renderedRight -= rightGive;
              final leftExtra = (rem - rightGive).clamp(
                0.0,
                renderedLeft - _minLeftPanelWidth,
              );
              renderedLeft -= leftExtra;
            } else if (showProjectPanel) {
              renderedLeft = (renderedLeft - overflow).clamp(
                _minLeftPanelWidth,
                _maxLeftPanelWidth,
              );
            } else if (showOptionsPanel) {
              renderedRight = (renderedRight - overflow).clamp(
                _minRightPanelWidth,
                _maxRightPanelWidth,
              );
            }
          }
        }

        final content = isWide
            ? _WideHomeLayout(
                showLeftPanel: showProjectPanel,
                showRightPanel: showOptionsPanel,
                leftPanelWidth: renderedLeft,
                rightPanelWidth: renderedRight,
                splitterThickness: _splitterThickness,
                onLeftResize: (delta) => _resizeLeft(
                  delta,
                  usableWidth,
                  showRightPanel: showOptionsPanel,
                ),
                onRightResize: (delta) => _resizeRight(
                  delta,
                  usableWidth,
                  showLeftPanel: showProjectPanel,
                ),
                onLeftReset: () => setState(
                  () => _leftPanelWidth = _defaultLeftPanelWidth,
                ),
                onRightReset: () => setState(
                  () => _rightPanelWidth = _defaultRightPanelWidth,
                ),
              )
            : SingleChildScrollView(
                child: Column(
                  children: [
                    if (showProjectPanel) ...[
                      const _ProjectPanel(),
                      const SizedBox(height: 12),
                    ],
                    const SizedBox(height: 540, child: _MainPanel()),
                    if (showOptionsPanel) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        height: mobileOptionsHeight,
                        child: const _OptionsPanel(),
                      ),
                    ],
                  ],
                ),
              );

        return Padding(
          padding: const EdgeInsets.all(_outerPadding),
          child: content,
        );
      },
    );
  }

  void _resizeLeft(
    double delta,
    double usableWidth, {
    required bool showRightPanel,
  }) {
    final clamped = (_leftPanelWidth + delta).clamp(
      _minLeftPanelWidth,
      _maxLeftPanelWidth,
    );
    final nextLeft = _enforceMainWidth(
      usableWidth: usableWidth,
      nextLeft: clamped.toDouble(),
      nextRight: showRightPanel ? _rightPanelWidth : 0,
      splitterCount: showRightPanel ? 2 : 1,
      minBound: _minLeftPanelWidth,
      maxBound: _maxLeftPanelWidth,
      fallbackCurrent: _leftPanelWidth,
    );
    if (nextLeft == _leftPanelWidth) return;
    setState(() {
      _leftPanelWidth = nextLeft;
    });
  }

  void _resizeRight(
    double delta,
    double usableWidth, {
    required bool showLeftPanel,
  }) {
    final clamped = (_rightPanelWidth - delta).clamp(
      _minRightPanelWidth,
      _maxRightPanelWidth,
    );
    final nextRight = _enforceMainWidth(
      usableWidth: usableWidth,
      nextLeft: showLeftPanel ? _leftPanelWidth : 0,
      nextRight: clamped.toDouble(),
      splitterCount: showLeftPanel ? 2 : 1,
      minBound: _minRightPanelWidth,
      maxBound: _maxRightPanelWidth,
      fallbackCurrent: _rightPanelWidth,
      resizingRight: true,
    );
    if (nextRight == _rightPanelWidth) return;
    setState(() {
      _rightPanelWidth = nextRight;
    });
  }

  double _enforceMainWidth({
    required double usableWidth,
    required double nextLeft,
    required double nextRight,
    required int splitterCount,
    required double minBound,
    required double maxBound,
    required double fallbackCurrent,
    bool resizingRight = false,
  }) {
    final reserved = nextLeft + nextRight + (_splitterThickness * splitterCount);
    final minNeeded = reserved + _minMainPanelWidth;
    if (usableWidth >= minNeeded) {
      return resizingRight ? nextRight : nextLeft;
    }

    final maxSide =
        usableWidth -
        _minMainPanelWidth -
        _splitterThickness * splitterCount -
        (resizingRight ? nextLeft : nextRight);
    final adjusted = maxSide.clamp(minBound, maxBound);
    if (adjusted.isNaN || adjusted.isInfinite) {
      return fallbackCurrent;
    }
    return adjusted.toDouble();
  }
}

/// Hosts every desktop workspace beside the left Activity Rail without popping
/// modal dialogs or pushing full-screen routes over the navigation chrome.
///
/// Keep-alive workspaces (Projects, Tools Hub, and non-sensitive tools) stay
/// mounted inside [Offstage] + [TickerMode] + [FocusScope] gates so background
/// runs, logs, scroll offsets and draft inputs survive tab switches while
/// hidden panes consume zero animation frames and never hijack shortcuts.
/// Security-sensitive tools ([AppShellController.transientToolIds]: Két sắt,
/// Khoá ứng dụng) mount only while active so leaving their tab immediately
/// disposes and locks them.
class _ShellWorkspaceHost extends StatefulWidget {
  const _ShellWorkspaceHost({
    required this.shell,
    required this.projectsWorkspace,
  });

  final AppShellController shell;
  final Widget projectsWorkspace;

  @override
  State<_ShellWorkspaceHost> createState() => _ShellWorkspaceHostState();
}

class _ShellWorkspaceHostState extends State<_ShellWorkspaceHost> {
  final Map<String, Widget> _keepAliveToolWidgets = {};
  bool _toolsHubMounted = false;

  @override
  Widget build(BuildContext context) {
    final shell = widget.shell;
    return Obx(() {
      final ws = shell.workspace.value;
      final activeToolId = shell.activeToolId.value;
      final mountedIds = shell.mountedToolIds.toList(growable: false);

      if (ws == ShellWorkspace.tools) {
        _toolsHubMounted = true;
      }

      _keepAliveToolWidgets.removeWhere((id, _) => !mountedIds.contains(id));

      for (final id in mountedIds) {
        _keepAliveToolWidgets.putIfAbsent(id, () {
          final entry = _findAppToolById(id);
          if (entry == null) return const SizedBox.shrink();
          return entry.buildEmbedded(context, shell);
        });
      }

      Widget? activeTransientTool;
      if (ws == ShellWorkspace.tool &&
          activeToolId != null &&
          !mountedIds.contains(activeToolId)) {
        final entry = _findAppToolById(activeToolId);
        if (entry != null) {
          activeTransientTool = KeyedSubtree(
            key: ValueKey('transient-tool-$activeToolId'),
            child: entry.buildEmbedded(context, shell),
          );
        }
      }

      return Stack(
        fit: StackFit.expand,
        children: [
          _buildPane(
            key: const ValueKey('shell-pane-projects'),
            isActive: ws == ShellWorkspace.projects,
            child: widget.projectsWorkspace,
          ),
          if (_toolsHubMounted)
            _buildPane(
              key: const ValueKey('shell-pane-tools'),
              isActive: ws == ShellWorkspace.tools,
              child: const _ToolsHubView(),
            ),
          for (final id in mountedIds)
            _buildPane(
              key: ValueKey('shell-pane-tool-$id'),
              isActive: ws == ShellWorkspace.tool && activeToolId == id,
              child: _keepAliveToolWidgets[id] ?? const SizedBox.shrink(),
            ),
          if (activeTransientTool != null)
            _buildPane(
              key: ValueKey('shell-pane-transient-$activeToolId'),
              isActive: true,
              child: activeTransientTool,
            ),
          if (ws == ShellWorkspace.settings)
            _buildPane(
              key: const ValueKey('shell-pane-settings'),
              isActive: true,
              child: AppSettingsView(
                onClose: shell.returnToPreviousWorkspace,
                availableTools: _settingsPinnedToolOptions(),
              ),
            ),
        ],
      );
    });
  }

  Widget _buildPane({
    required Key key,
    required bool isActive,
    required Widget child,
  }) {
    return KeyedSubtree(
      key: key,
      child: Offstage(
        offstage: !isActive,
        child: TickerMode(
          enabled: isActive,
          child: FocusScope(
            canRequestFocus: isActive,
            descendantsAreFocusable: isActive,
            child: RepaintBoundary(child: child),
          ),
        ),
      ),
    );
  }
}

/// Ctrl+K is the primary binding; Ctrl+P matches the muscle memory of editors
/// the user already lives in.
const _paletteActivators = <SingleActivator>[
  SingleActivator(LogicalKeyboardKey.keyK, control: true),
  SingleActivator(LogicalKeyboardKey.keyK, meta: true),
  SingleActivator(LogicalKeyboardKey.keyP, control: true),
  SingleActivator(LogicalKeyboardKey.keyP, meta: true),
];

/// Shows a shutdown or restart a phone has queued, with a way out.
///
/// The phone can also cancel, but someone sitting at the machine should never
/// have to find their phone to stop it losing their work.
class _PendingPowerBanner extends StatelessWidget {
  const _PendingPowerBanner();

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<RemoteControlService>()) {
      return const SizedBox.shrink();
    }
    final remote = Get.find<RemoteControlService>();

    return Obx(() {
      final pending = remote.pendingPowerCommand.value;
      if (pending == null) return const SizedBox.shrink();
      return _PendingPowerCountdown(
        pending: pending,
        onCancel: () => unawaited(remote.cancelPendingPowerCommand()),
      );
    });
  }
}

/// Ticks only while a command is pending: a timer left running for the whole
/// session drew a full frame every second with nothing to show.
class _PendingPowerCountdown extends StatefulWidget {
  const _PendingPowerCountdown({required this.pending, required this.onCancel});

  final PendingPowerCommand pending;
  final VoidCallback onCancel;

  @override
  State<_PendingPowerCountdown> createState() => _PendingPowerCountdownState();
}

class _PendingPowerCountdownState extends State<_PendingPowerCountdown> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => mounted ? setState(() {}) : null,
    );
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pending = widget.pending;
    final remaining = pending.remaining();
    final label = pending.action == MachinePowerAction.restart
        ? 'Khởi động lại'
        : 'Tắt máy';

    return Material(
      color: Colors.transparent,
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: AppCyberTheme.palette.danger,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            const Icon(Icons.power_settings_new_outlined, color: Colors.white),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Điện thoại yêu cầu $label. Còn ${remaining.inSeconds} giây.',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            FilledButton.icon(
              onPressed: widget.onCancel,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: AppCyberTheme.palette.danger,
              ),
              icon: const Icon(Icons.undo_outlined),
              label: const Text('Huỷ ngay'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProPreviewBanner extends StatelessWidget {
  const _ProPreviewBanner();

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<ProSubscriptionService>()) {
      return const SizedBox.shrink();
    }
    final pro = Get.find<ProSubscriptionService>();
    return Obx(() {
      final preview = pro.previewTheme.value;
      if (preview == null) return const SizedBox.shrink();
      final seconds = pro.previewSecondsLeft.value;
      final palette = AppCyberTheme.palette;
      return Container(
        key: const Key('pro-preview-banner'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              const Color(0xFF1F1634).withValues(alpha: 0.94),
              const Color(0xFF331B4D).withValues(alpha: 0.94),
              const Color(0xFF472146).withValues(alpha: 0.94),
            ],
          ),
          border: Border(
            bottom: BorderSide(
              color: const Color(0xFFF5C542).withValues(alpha: 0.45),
            ),
          ),
        ),
        child: Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ProBadge(label: tr('pro.preview_badge'), compact: true),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    tr('pro.preview_banner_msg', {
                      'theme': preview.label,
                      'seconds': seconds,
                    }),
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.uiTextStyle(
                      size: 12.2,
                      weight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton.icon(
                  key: const Key('pro-preview-upgrade-button'),
                  onPressed: () => unawaited(
                    showProPaywallDialog(context, requestedTheme: preview),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFF5C542),
                    foregroundColor: const Color(0xFF1A1200),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 30),
                  ),
                  icon: const Icon(Icons.workspace_premium_rounded, size: 15),
                  label: Text(
                    tr('shell.upgrade_pro'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  key: const Key('pro-preview-stop-button'),
                  onPressed: pro.stopPreview,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white.withValues(alpha: 0.92),
                    side: BorderSide(
                      color: palette.glassRimTop.withValues(alpha: 0.35),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 30),
                  ),
                  child: Text(
                    tr('pro.preview_stop'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    });
  }
}

class _AccountHud extends StatelessWidget {
  const _AccountHud();

  void _openBillingWorkspace(BuildContext context) {
    if (Get.isRegistered<AppShellController>()) {
      Get.find<AppShellController>().openSettings(
        section: ShellSettingsSection.billing,
      );
      return;
    }
    unawaited(showProPaywallDialog(context));
  }

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<AuthService>()) return const SizedBox.shrink();
    final auth = Get.find<AuthService>();
    final pro = Get.isRegistered<ProSubscriptionService>()
        ? Get.find<ProSubscriptionService>()
        : null;
    return Obx(() {
      final profile = auth.profile.value;
      if (profile == null) return const SizedBox.shrink();
      final entitlement = pro?.entitlement.value;
      final isPro = pro?.isPro ?? false;
      final isFounder = entitlement?.tier == ProTier.founderLifetime;
      final palette = AppCyberTheme.palette;
      final displayName = profile.teamName.isEmpty
          ? profile.email
          : profile.teamName;

      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pro != null && !isPro) ...[
            Material(
              color: Colors.transparent,
              child: InkWell(
                key: const Key('account-hud-upgrade-pro'),
                borderRadius: BorderRadius.circular(999),
                onTap: () => unawaited(showProPaywallDialog(context)),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5.5,
                  ),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color(0xFFF59E0B),
                        Color(0xFFEC4899),
                        Color(0xFF7C3AED),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFEC4899).withValues(alpha: 0.32),
                        blurRadius: 10,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.workspace_premium_rounded,
                        size: 13.5,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        tr('shell.upgrade_pro'),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Material(
            color: Colors.transparent,
            child: PopupMenuButton<String>(
              key: const Key('account-hud-menu-button'),
              tooltip: isPro ? tr('shell.account_pro') : tr('shell.account'),
              position: PopupMenuPosition.under,
              offset: const Offset(0, 6),
              onSelected: (value) {
                if (value == 'pro') {
                  if (isPro) {
                    _openBillingWorkspace(context);
                  } else {
                    unawaited(showProPaywallDialog(context));
                  }
                } else if (value == 'team') {
                  unawaited(showTeamManagementDialog(context));
                } else if (value == 'logout') {
                  unawaited(auth.signOut());
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  enabled: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              profile.email,
                              overflow: TextOverflow.ellipsis,
                              style: AppCyberTheme.uiTextStyle(
                                size: 12.2,
                                weight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (pro != null) ...[
                            const SizedBox(width: 8),
                            ProBadge(
                              compact: true,
                              locked: !isPro,
                              label: isFounder
                                  ? 'FOUNDER'
                                  : (isPro ? 'PRO' : 'FREE'),
                            ),
                          ],
                        ],
                      ),
                      if (entitlement != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          isPro
                              ? (entitlement.expiresAt == null
                                  ? '${entitlement.tier.label} · ${tr('pro.forever')}'
                                  : entitlement.tier.label)
                              : tr('pro.free_menu_sub'),
                          style: AppCyberTheme.uiTextStyle(
                            size: 11,
                            color: AppCyberTheme.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const PopupMenuDivider(),
                if (pro != null)
                  PopupMenuItem(
                    value: 'pro',
                    child: ListTile(
                      leading: Icon(
                        Icons.workspace_premium_rounded,
                        color: isPro
                            ? const Color(0xFFF59E0B)
                            : const Color(0xFFEC4899),
                      ),
                      title: Text(
                        isPro
                            ? tr('shell.pro_billing_menu')
                            : tr('shell.upgrade_to_pro'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                PopupMenuItem(
                  value: 'team',
                  child: ListTile(
                    leading: const Icon(Icons.groups_outlined),
                    title: Text(tr('shell.team')),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuItem(
                  value: 'logout',
                  child: ListTile(
                    leading: const Icon(Icons.logout_outlined),
                    title: Text(tr('shell.sign_out')),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ],
              child: Container(
                key: const Key('account-hud-pill'),
                padding: EdgeInsets.symmetric(
                  horizontal: isPro ? 9 : 10,
                  vertical: isPro ? 4.5 : 6,
                ),
                decoration: BoxDecoration(
                  gradient: isPro
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: palette.isDark
                              ? [
                                  const Color(0xFF2B213A).withValues(
                                    alpha: 0.92,
                                  ),
                                  const Color(0xFF33261A).withValues(
                                    alpha: 0.90,
                                  ),
                                ]
                              : [
                                  const Color(0xFFFFFBF0).withValues(
                                    alpha: 0.96,
                                  ),
                                  const Color(0xFFFDF2FA).withValues(
                                    alpha: 0.94,
                                  ),
                                ],
                        )
                      : null,
                  color: isPro
                      ? null
                      : palette.surfaceHighest.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isPro
                        ? const Color(0xFFF5C542).withValues(
                            alpha: palette.isDark ? 0.68 : 0.85,
                          )
                        : palette.accent.withValues(alpha: 0.38),
                    width: isPro ? 1.25 : 1.0,
                  ),
                  boxShadow: isPro
                      ? [
                          BoxShadow(
                            color: const Color(0xFFF59E0B).withValues(
                              alpha: palette.isDark ? 0.24 : 0.18,
                            ),
                            blurRadius: 10,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : const [],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isPro)
                      Container(
                        width: 20,
                        height: 20,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Color(0xFFFDE047),
                              Color(0xFFF59E0B),
                              Color(0xFFEC4899),
                            ],
                          ),
                        ),
                        child: const Icon(
                          Icons.workspace_premium_rounded,
                          size: 13,
                          color: Colors.white,
                        ),
                      )
                    else
                      Icon(
                        Icons.account_circle_outlined,
                        size: 16,
                        color: palette.accent,
                      ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 122),
                      child: Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppCyberTheme.uiTextStyle(
                          size: 11.5,
                          color: AppCyberTheme.textPrimary,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (isPro) ...[
                      const SizedBox(width: 6),
                      const ProBadge(
                        key: Key('account-hud-pro-badge'),
                        compact: true,
                        showIcon: false,
                        label: 'PRO',
                      ),
                    ],
                    const SizedBox(width: 3),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 15,
                      color: isPro
                          ? const Color(0xFFF59E0B)
                          : AppCyberTheme.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    });
  }
}

class _WideHomeLayout extends StatelessWidget {
  const _WideHomeLayout({
    required this.showLeftPanel,
    required this.showRightPanel,
    required this.leftPanelWidth,
    required this.rightPanelWidth,
    required this.splitterThickness,
    required this.onLeftResize,
    required this.onRightResize,
    this.onLeftReset,
    this.onRightReset,
  });

  final bool showLeftPanel;
  final bool showRightPanel;
  final double leftPanelWidth;
  final double rightPanelWidth;
  final double splitterThickness;
  final ValueChanged<double> onLeftResize;
  final ValueChanged<double> onRightResize;
  final VoidCallback? onLeftReset;
  final VoidCallback? onRightReset;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showLeftPanel) ...[
          SizedBox(width: leftPanelWidth, child: const _ProjectPanel()),
          SizedBox(
            width: splitterThickness,
            child: _PanelSplitter(
              axis: Axis.horizontal,
              onDelta: onLeftResize,
              onDoubleTap: onLeftReset,
            ),
          ),
        ],
        const Expanded(child: _MainPanel()),
        if (showRightPanel) ...[
          SizedBox(
            width: splitterThickness,
            child: _PanelSplitter(
              axis: Axis.horizontal,
              onDelta: onRightResize,
              onDoubleTap: onRightReset,
            ),
          ),
          SizedBox(width: rightPanelWidth, child: const _OptionsPanel()),
        ],
      ],
    );
  }
}
