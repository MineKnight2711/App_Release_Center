part of '../../home_view.dart';

/// Ultra-minimal Pro Basic top action bar (44px).
///
/// Concentrates the highest-frequency power-user actions in one horizontal strip
/// (Fitts's Law): Project switcher popover, Cmd+K palette trigger, primary
/// monochrome Release CTA, Sync stores, Options drawer toggle, and overflow menu.
class _ProBasicTopBar extends GetView<HomeController> {
  const _ProBasicTopBar({
    required this.optionsDrawerOpen,
    required this.onToggleOptionsDrawer,
  });

  final bool optionsDrawerOpen;
  final VoidCallback onToggleOptionsDrawer;

  @override
  Widget build(BuildContext context) {
    final shell = Get.find<AppShellController>();
    final palette = AppCyberTheme.palette;

    return WindowDragArea(
      child: Container(
        key: const Key('pro-basic-top-bar'),
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: palette.base,
          border: Border(bottom: BorderSide(color: palette.line, width: 1)),
        ),
        child: Obx(() {
          AppLocaleService.currentLanguage;
          final ws = shell.workspace.value;
          final isProjects = ws == ShellWorkspace.projects;
          final project = controller.project.value;
          final isBusy = controller.runner.isBusy;
          final isRefreshing =
              controller.isRefreshingChPlay.value ||
              controller.isRefreshingAppStore.value;

          return LayoutBuilder(
            builder: (context, constraints) {
              final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
              final effectiveWidth = constraints.maxWidth / textScale;
              final compactSearch = effectiveWidth < 680;
              final compactRelease = effectiveWidth < 560;

              return Row(
                children: [
                  const MacOsTrafficLightInset(),
                  // Minimal monochrome brand wordmark
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => shell.showWorkspace(ShellWorkspace.projects),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Text(
                        'AMC',
                        style: AppCyberTheme.uiTextStyle(
                          size: 13,
                          weight: FontWeight.w800,
                          color: palette.textPrimary,
                        ).copyWith(letterSpacing: 0.4),
                      ),
                    ),
                  ),
                  Container(
                    width: 1,
                    height: 16,
                    margin: const EdgeInsets.symmetric(horizontal: 8),
                    color: palette.line,
                  ),
                  // Project switcher popover OR minimal breadcrumb
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: isProjects
                          ? _ProBasicProjectSwitcher(project: project)
                          : _ProBasicBreadcrumb(shell: shell),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Minimal Cmd+K trigger
                  Tooltip(
                    message: 'Command Palette (Ctrl+K)',
                    child: InkWell(
                      key: const Key('pro-basic-palette-trigger'),
                      borderRadius: BorderRadius.circular(6),
                      onTap: shell.openPalette,
                      child: Container(
                        height: 28,
                        padding: EdgeInsets.symmetric(
                          horizontal: compactSearch ? 6 : 8,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surfaceHighest,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: palette.line),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.search_rounded,
                              size: 14,
                              color: palette.textMuted,
                            ),
                            if (!compactSearch) ...[
                              const SizedBox(width: 6),
                              Text(
                                Platform.isMacOS ? '⌘K' : 'Ctrl+K',
                                style: AppCyberTheme.dataTextStyle(
                                  size: 10.5,
                                  color: palette.textFaint,
                                  weight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Primary monochrome Release CTA
                  _ProBasicReleaseButton(
                    busy: isBusy,
                    compact: compactRelease,
                    enabled:
                        controller.releaseWorkflow.currentRun.value != null ||
                        (project != null && !isBusy),
                    onPressed: () =>
                        unawaited(_chooseReleaseWorkflow(context, controller)),
                  ),
                  if (isProjects) ...[
                    const SizedBox(width: 4),
                    Tooltip(
                      message: trBi('Làm mới store', 'Refresh stores'),
                      child: IconButton(
                        key: const Key('pro-basic-refresh-stores'),
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(
                          width: 30,
                          height: 30,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: project == null || isBusy || isRefreshing
                            ? null
                            : () =>
                                  unawaited(_refreshProjectStores(controller)),
                        icon: isRefreshing
                            ? SizedBox.square(
                                dimension: 13,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                  color: palette.textPrimary,
                                ),
                              )
                            : Icon(
                                Icons.refresh_rounded,
                                size: 16,
                                color: palette.textMuted,
                              ),
                      ),
                    ),
                    Tooltip(
                      message: tr('basic.options'),
                      child: InkWell(
                        key: const Key('pro-basic-toggle-options'),
                        borderRadius: BorderRadius.circular(6),
                        onTap: onToggleOptionsDrawer,
                        child: Container(
                          width: 30,
                          height: 30,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: optionsDrawerOpen
                                ? palette.surfaceHighest
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(6),
                            border: optionsDrawerOpen
                                ? Border.all(color: palette.lineStrong)
                                : null,
                          ),
                          child: Icon(
                            Icons.tune_rounded,
                            size: 16,
                            color: optionsDrawerOpen
                                ? palette.textPrimary
                                : palette.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 2),
                  const _ProBasicOverflowMenu(),
                  const WindowsCaptionButtons(),
                ],
              );
            },
          );
        }),
      ),
    );
  }

  Future<void> _refreshProjectStores(HomeController controller) async {
    final selected = controller.project.value;
    if (selected == null) return;
    for (final item in controller.chPlayProjects.where(
      (p) => _sameStoreProjectPath(p.path, selected.path),
    )) {
      await controller.refreshChPlayProject(item);
    }
    for (final item in controller.appStoreProjects.where(
      (p) => _sameStoreProjectPath(p.path, selected.path),
    )) {
      await controller.refreshAppStoreProject(item);
    }
  }
}

class _ProBasicReleaseButton extends StatelessWidget {
  const _ProBasicReleaseButton({
    required this.busy,
    required this.enabled,
    required this.onPressed,
    this.compact = false,
  });

  final bool busy;
  final bool enabled;
  final VoidCallback onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final fg = palette.isDark ? const Color(0xFF09090B) : Colors.white;
    return Material(
      color: enabled ? palette.accent : palette.accent.withValues(alpha: 0.28),
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        key: const Key('pro-basic-release-btn'),
        borderRadius: BorderRadius.circular(6),
        onTap: enabled ? onPressed : null,
        child: Container(
          height: 28,
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                SizedBox.square(
                  dimension: 11,
                  child: CircularProgressIndicator(strokeWidth: 1.8, color: fg),
                )
              else
                Icon(Icons.play_arrow_rounded, size: 15, color: fg),
              if (!compact) ...[
                const SizedBox(width: 4),
                Text(
                  tr('basic.release'),
                  style: AppCyberTheme.uiTextStyle(
                    size: 12,
                    weight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ProBasicProjectSwitcher extends GetView<HomeController> {
  const _ProBasicProjectSwitcher({required this.project});

  final ReleaseProject? project;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return PopupMenuButton<String>(
      key: const Key('pro-basic-project-switcher'),
      tooltip: project == null
          ? tr('basic.no_project')
          : '${project!.name}\n${project!.path}',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      onSelected: (value) async {
        if (value == '__pick__') {
          final loaded = await controller.pickProjectDirectory();
          if (loaded && context.mounted) {
            await _runProjectSetupWizard(context);
          }
          return;
        }
        if (value == '__copy__' && project != null) {
          await Clipboard.setData(ClipboardData(text: project!.path));
          return;
        }
        if (value == '__setup__' && project != null) {
          await _runProjectSetupWizard(context);
          return;
        }
        if (value.startsWith('open:')) {
          await controller.loadProject(value.substring(5));
        }
      },
      itemBuilder: (context) {
        final recent = controller.recentPaths.toList(growable: false);
        final activePath = project?.path.toLowerCase();
        return <PopupMenuEntry<String>>[
          PopupMenuItem<String>(
            value: '__pick__',
            height: 36,
            child: Row(
              children: [
                Icon(Icons.add_rounded, size: 16, color: palette.textPrimary),
                const SizedBox(width: 8),
                Text(
                  tr('basic.choose_folder'),
                  style: AppCyberTheme.uiTextStyle(
                    size: 12.5,
                    weight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          if (project != null) ...[
            PopupMenuItem<String>(
              value: '__setup__',
              height: 34,
              child: Row(
                children: [
                  Icon(
                    Icons.add_task_outlined,
                    size: 15,
                    color: palette.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    tr('project.setup_store'),
                    style: AppCyberTheme.uiTextStyle(size: 12.2),
                  ),
                ],
              ),
            ),
            PopupMenuItem<String>(
              value: '__copy__',
              height: 34,
              child: Row(
                children: [
                  Icon(
                    Icons.content_copy_outlined,
                    size: 15,
                    color: palette.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    trBi('Sao chép đường dẫn', 'Copy path'),
                    style: AppCyberTheme.uiTextStyle(size: 12.2),
                  ),
                ],
              ),
            ),
          ],
          if (recent.isNotEmpty) ...[
            const PopupMenuDivider(height: 8),
            for (final path in recent.take(12))
              PopupMenuItem<String>(
                value: 'open:$path',
                height: 36,
                child: Row(
                  children: [
                    Icon(
                      path.toLowerCase() == activePath
                          ? Icons.check_rounded
                          : Icons.folder_outlined,
                      size: 15,
                      color: path.toLowerCase() == activePath
                          ? palette.textPrimary
                          : palette.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        p.basename(path),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppCyberTheme.uiTextStyle(
                          size: 12.5,
                          weight: path.toLowerCase() == activePath
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ];
      },
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          color: Colors.transparent,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                project?.name ?? tr('basic.no_project'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppCyberTheme.uiTextStyle(
                  size: 13,
                  weight: FontWeight.w600,
                  color: project == null
                      ? palette.textMuted
                      : palette.textPrimary,
                ),
              ),
            ),
            if (project?.pubspecVersion != null) ...[
              const SizedBox(width: 8),
              Text(
                project!.pubspecVersion!,
                style: AppCyberTheme.dataTextStyle(
                  size: 11.2,
                  color: palette.textMuted,
                ),
              ),
            ],
            const SizedBox(width: 4),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 16,
              color: palette.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

class _ProBasicBreadcrumb extends StatelessWidget {
  const _ProBasicBreadcrumb({required this.shell});

  final AppShellController shell;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Obx(() {
      AppLocaleService.currentLanguage;
      final ws = shell.workspace.value;
      final activeId = shell.activeToolId.value;
      final currentLabel = switch (ws) {
        ShellWorkspace.tools => tr('shell.tools'),
        ShellWorkspace.settings => shell.settingsSection.value.label,
        ShellWorkspace.tool =>
          (activeId == null ? null : _findAppToolById(activeId)?.title) ??
              tr('shell.tools'),
        ShellWorkspace.projects => tr('shell.projects'),
      };
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            key: const Key('breadcrumb-back-projects'),
            borderRadius: BorderRadius.circular(4),
            onTap: () => shell.showWorkspace(ShellWorkspace.projects),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                tr('shell.projects'),
                style: AppCyberTheme.uiTextStyle(
                  size: 12.5,
                  color: palette.textMuted,
                  weight: FontWeight.w500,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '/',
              style: AppCyberTheme.uiTextStyle(
                size: 12,
                color: palette.textFaint,
              ),
            ),
          ),
          Flexible(
            child: Text(
              currentLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppCyberTheme.uiTextStyle(
                size: 12.8,
                weight: FontWeight.w600,
                color: palette.textPrimary,
              ),
            ),
          ),
        ],
      );
    });
  }
}

class _ProBasicOverflowMenu extends StatelessWidget {
  const _ProBasicOverflowMenu();

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final theme = Get.find<ThemeService>();
    final shell = Get.find<AppShellController>();
    final auth = Get.isRegistered<AuthService>()
        ? Get.find<AuthService>()
        : null;
    final pro = Get.isRegistered<ProSubscriptionService>()
        ? Get.find<ProSubscriptionService>()
        : null;

    return PopupMenuButton<String>(
      key: const Key('pro-basic-overflow-menu'),
      tooltip: tr('shell.more_tools'),
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      icon: Icon(Icons.more_horiz_rounded, size: 18, color: palette.textMuted),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
      onSelected: (value) {
        switch (value) {
          case 'toggle_variant':
            final next = theme.choice.value == AppThemeChoice.proBasicLight
                ? AppThemeChoice.proBasicDark
                : AppThemeChoice.proBasicLight;
            if (isThemeUnlockedForCurrentUser(next)) {
              unawaited(theme.setChoice(next));
            } else {
              unawaited(showProPaywallDialog(context, requestedTheme: next));
            }
          case 'exit_basic':
            unawaited(theme.setChoice(AppThemeChoice.console));
          case 'settings':
            shell.openSettings();
          case 'billing':
            if (pro?.isPro ?? false) {
              shell.openSettings(section: ShellSettingsSection.billing);
            } else {
              unawaited(showProPaywallDialog(context));
            }
          case 'team':
            unawaited(showTeamManagementDialog(context));
          case 'logout':
            if (auth != null) unawaited(auth.signOut());
        }
      },
      itemBuilder: (_) {
        final isDark = theme.choice.value == AppThemeChoice.proBasicDark;
        final profile = auth?.profile.value;
        final isPro = pro?.isPro ?? false;
        return <PopupMenuEntry<String>>[
          if (profile != null) ...[
            PopupMenuItem<String>(
              enabled: false,
              height: 38,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    profile.email,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.uiTextStyle(
                      size: 12,
                      weight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  Text(
                    isPro ? 'PRO' : 'FREE',
                    style: AppCyberTheme.dataTextStyle(
                      size: 10,
                      color: palette.textMuted,
                      weight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const PopupMenuDivider(height: 8),
          ],
          PopupMenuItem<String>(
            value: 'toggle_variant',
            height: 36,
            child: Row(
              children: [
                Icon(
                  isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                  size: 16,
                  color: palette.textMuted,
                ),
                const SizedBox(width: 8),
                Text(
                  isDark ? tr('basic.switch_light') : tr('basic.switch_dark'),
                ),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'exit_basic',
            height: 36,
            child: Row(
              children: [
                Icon(
                  Icons.space_dashboard_outlined,
                  size: 16,
                  color: palette.textMuted,
                ),
                const SizedBox(width: 8),
                Text(tr('basic.exit_basic')),
              ],
            ),
          ),
          const PopupMenuDivider(height: 8),
          PopupMenuItem<String>(
            value: 'settings',
            height: 36,
            child: Row(
              children: [
                Icon(
                  Icons.settings_outlined,
                  size: 16,
                  color: palette.textMuted,
                ),
                const SizedBox(width: 8),
                Text(tr('common.settings')),
              ],
            ),
          ),
          if (pro != null)
            PopupMenuItem<String>(
              value: 'billing',
              height: 36,
              child: Row(
                children: [
                  Icon(
                    Icons.workspace_premium_outlined,
                    size: 16,
                    color: palette.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    isPro
                        ? tr('shell.pro_billing_menu')
                        : tr('shell.upgrade_pro'),
                  ),
                ],
              ),
            ),
          if (profile != null) ...[
            PopupMenuItem<String>(
              value: 'team',
              height: 36,
              child: Row(
                children: [
                  Icon(
                    Icons.groups_outlined,
                    size: 16,
                    color: palette.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Text(tr('shell.team')),
                ],
              ),
            ),
            PopupMenuItem<String>(
              value: 'logout',
              height: 36,
              child: Row(
                children: [
                  Icon(
                    Icons.logout_outlined,
                    size: 16,
                    color: palette.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Text(tr('shell.sign_out')),
                ],
              ),
            ),
          ],
        ];
      },
    );
  }
}

/// Ultra-slim 48px icon-only rail for Pro Basic.
class _ProBasicRail extends StatelessWidget {
  const _ProBasicRail();

  @override
  Widget build(BuildContext context) {
    final shell = Get.find<AppShellController>();
    final home = Get.find<HomeController>();
    final palette = AppCyberTheme.palette;

    return Obx(() {
      AppLocaleService.currentLanguage;
      final activeWorkspace = shell.workspace.value;
      final activeToolId = shell.activeToolId.value;
      final runnerBusy = home.runner.isBusy;
      final mountedIds = shell.mountedToolIds.toSet();

      final availableTools = _availableAppTools();
      final byId = {for (final t in availableTools) t.id: t};
      final pinned = [
        for (final id in shell.pinnedToolIds.take(5))
          if (byId.containsKey(id)) byId[id]!,
      ];
      final pinnedSet = pinned.map((t) => t.id).toSet();
      final openUnpinned = [
        for (final id in shell.mountedToolIds)
          if (!pinnedSet.contains(id) && byId.containsKey(id)) byId[id]!,
        if (activeWorkspace == ShellWorkspace.tool &&
            activeToolId != null &&
            !pinnedSet.contains(activeToolId) &&
            !mountedIds.contains(activeToolId) &&
            byId.containsKey(activeToolId))
          byId[activeToolId]!,
      ];

      return Container(
        key: const Key('pro-basic-rail'),
        width: 48,
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border(right: BorderSide(color: palette.line, width: 1)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 8),
            _ProBasicRailButton(
              key: const Key('rail-workspace-projects'),
              icon: Icons.workspaces_outlined,
              activeIcon: Icons.workspaces_rounded,
              tooltip: tr('shell.projects'),
              selected: activeWorkspace == ShellWorkspace.projects,
              showDot: runnerBusy && activeWorkspace != ShellWorkspace.projects,
              dotColor: palette.warning,
              onTap: () => shell.showWorkspace(ShellWorkspace.projects),
            ),
            const SizedBox(height: 4),
            _ProBasicRailButton(
              key: const Key('rail-workspace-tools'),
              icon: Icons.grid_view_outlined,
              activeIcon: Icons.grid_view_rounded,
              tooltip: tr('shell.tools'),
              selected: activeWorkspace == ShellWorkspace.tools,
              onTap: () => shell.showWorkspace(ShellWorkspace.tools),
            ),
            Container(
              width: 20,
              height: 1,
              margin: const EdgeInsets.symmetric(vertical: 10),
              color: palette.line,
            ),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final tool in pinned) ...[
                      _ProBasicRailButton(
                        key: Key('rail-tool-${tool.id}'),
                        icon: tool.icon,
                        activeIcon: tool.icon,
                        tooltip: tool.title,
                        selected:
                            activeWorkspace == ShellWorkspace.tool &&
                            activeToolId == tool.id,
                        showDot:
                            mountedIds.contains(tool.id) &&
                            activeToolId != tool.id,
                        dotColor: palette.textMuted,
                        onTap: () => unawaited(tool.open(context)),
                      ),
                      const SizedBox(height: 4),
                    ],
                    if (openUnpinned.isNotEmpty) ...[
                      Container(
                        width: 14,
                        height: 1,
                        margin: const EdgeInsets.symmetric(vertical: 6),
                        color: palette.line,
                      ),
                      for (final tool in openUnpinned) ...[
                        _ProBasicRailButton(
                          key: Key('rail-tool-${tool.id}'),
                          icon: tool.icon,
                          activeIcon: tool.icon,
                          tooltip: tool.title,
                          selected:
                              activeWorkspace == ShellWorkspace.tool &&
                              activeToolId == tool.id,
                          showDot: activeToolId != tool.id,
                          dotColor: palette.textMuted,
                          onTap: () => unawaited(tool.open(context)),
                        ),
                        const SizedBox(height: 4),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            Container(
              width: 20,
              height: 1,
              margin: const EdgeInsets.symmetric(vertical: 8),
              color: palette.line,
            ),
            _ProBasicRailButton(
              key: const Key('rail-workspace-settings'),
              icon: Icons.settings_outlined,
              activeIcon: Icons.settings_rounded,
              tooltip: tr('common.settings'),
              selected: activeWorkspace == ShellWorkspace.settings,
              onTap: () => shell.openSettings(),
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    });
  }
}

class _ProBasicRailButton extends StatelessWidget {
  const _ProBasicRailButton({
    super.key,
    required this.icon,
    required this.activeIcon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
    this.showDot = false,
    this.dotColor,
  });

  final IconData icon;
  final IconData activeIcon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;
  final bool showDot;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 300),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: SizedBox(
          width: 48,
          height: 36,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (selected)
                Positioned(
                  left: 0,
                  top: 8,
                  bottom: 8,
                  child: Container(width: 2, color: palette.accent),
                ),
              Container(
                width: 34,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? palette.surfaceHighest : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(
                      selected ? activeIcon : icon,
                      size: 18,
                      color: selected ? palette.textPrimary : palette.textMuted,
                    ),
                    if (showDot)
                      Positioned(
                        right: -3,
                        top: -2,
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: dotColor ?? palette.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Single-focus linear workspace replacing the cramped 4-column card layout.
///
/// Structure:
/// - Pinned Store inline table at top (1 flat row per store).
/// - Flat segmented switcher (`Flows` | `Lanes` | `Tasks`) with 40px 1-click rows.
/// - Collapsible slim console at bottom (30px when idle + 2px top progress bar).
/// - On-demand slide-over Options inspector drawer (360px) sharing 100% of
///   existing option widgets without logic duplication.
class _ProBasicProjectsWorkspace extends StatefulWidget {
  const _ProBasicProjectsWorkspace({
    required this.optionsDrawerOpen,
    required this.onCloseOptionsDrawer,
  });

  final bool optionsDrawerOpen;
  final VoidCallback onCloseOptionsDrawer;

  @override
  State<_ProBasicProjectsWorkspace> createState() =>
      _ProBasicProjectsWorkspaceState();
}

enum _ProBasicActionTab { flows, lanes, tasks }

class _ProBasicProjectsWorkspaceState
    extends State<_ProBasicProjectsWorkspace> {
  _ProBasicActionTab _activeTab = _ProBasicActionTab.flows;
  bool _logExpanded = false;
  late final Worker _shellTabWorker;
  late final Worker _runnerActiveWorker;

  HomeController get controller => Get.find<HomeController>();
  AppShellController get shell => Get.find<AppShellController>();

  @override
  void initState() {
    super.initState();
    _adoptShellTab(shell.flowTab.value);
    _shellTabWorker = ever<ShellFlowTab>(shell.flowTab, (tab) {
      if (mounted) setState(() => _adoptShellTab(tab));
    });
    _runnerActiveWorker = ever<bool>(controller.runner.isRunning, (running) {
      if (running && mounted && !_logExpanded) {
        setState(() => _logExpanded = true);
      }
    });
  }

  void _adoptShellTab(ShellFlowTab tab) {
    switch (tab) {
      case ShellFlowTab.storeVersions:
      case ShellFlowTab.fastlaneFlow:
        _activeTab = _ProBasicActionTab.flows;
      case ShellFlowTab.fastlaneCommand:
        _activeTab = _ProBasicActionTab.lanes;
      case ShellFlowTab.projectTasks:
        _activeTab = _ProBasicActionTab.tasks;
    }
  }

  void _selectTab(_ProBasicActionTab tab) {
    setState(() => _activeTab = tab);
    shell.flowTab.value = switch (tab) {
      _ProBasicActionTab.flows => ShellFlowTab.fastlaneFlow,
      _ProBasicActionTab.lanes => ShellFlowTab.fastlaneCommand,
      _ProBasicActionTab.tasks => ShellFlowTab.projectTasks,
    };
  }

  @override
  void dispose() {
    _shellTabWorker.dispose();
    _runnerActiveWorker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Stack(
      children: [
        Column(
          key: const Key('pro-basic-projects-workspace'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ColoredBox(
                color: palette.base,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1080),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const _ProBasicStoreSection(),
                          const SizedBox(height: 20),
                          _buildActionTabBar(palette),
                          Divider(height: 1, color: palette.line),
                          Expanded(
                            child: switch (_activeTab) {
                              _ProBasicActionTab.flows =>
                                const _ProBasicFlowsList(),
                              _ProBasicActionTab.lanes =>
                                const _ProBasicLanesList(),
                              _ProBasicActionTab.tasks =>
                                const _ProBasicTasksList(),
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _ProBasicSlimConsole(
              expanded: _logExpanded,
              onToggleExpand: () =>
                  setState(() => _logExpanded = !_logExpanded),
            ),
          ],
        ),
        if (widget.optionsDrawerOpen) ...[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onCloseOptionsDrawer,
              child: ColoredBox(
                color: Colors.black.withValues(
                  alpha: palette.isDark ? 0.35 : 0.08,
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            child: _ProBasicOptionsDrawer(onClose: widget.onCloseOptionsDrawer),
          ),
        ],
      ],
    );
  }

  Widget _buildActionTabBar(AppPalette palette) {
    return Obx(() {
      AppLocaleService.currentLanguage;
      final project = controller.project.value;
      final flowsCount = project?.scripts.length ?? 0;
      final lanesCount = project?.fastlaneLanes.length ?? 0;

      Widget tabButton({
        required Key key,
        required _ProBasicActionTab tab,
        required String label,
        int? count,
      }) {
        final selected = _activeTab == tab;
        return InkWell(
          key: key,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
          onTap: () => _selectTab(tab),
          child: Container(
            padding: const EdgeInsets.fromLTRB(2, 6, 2, 8),
            margin: const EdgeInsets.only(right: 20),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: selected ? palette.accent : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: AppCyberTheme.uiTextStyle(
                    size: 12.8,
                    weight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? palette.textPrimary : palette.textMuted,
                  ),
                ),
                if (count != null && count > 0) ...[
                  const SizedBox(width: 6),
                  Text(
                    '$count',
                    style: AppCyberTheme.dataTextStyle(
                      size: 11,
                      color: palette.textFaint,
                      weight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      }

      return Row(
        children: [
          tabButton(
            key: const Key('pro-basic-tab-flows'),
            tab: _ProBasicActionTab.flows,
            label: tr('basic.flows'),
            count: flowsCount,
          ),
          tabButton(
            key: const Key('pro-basic-tab-lanes'),
            tab: _ProBasicActionTab.lanes,
            label: tr('basic.lanes'),
            count: lanesCount,
          ),
          tabButton(
            key: const Key('pro-basic-tab-tasks'),
            tab: _ProBasicActionTab.tasks,
            label: tr('basic.tasks'),
            count: 7,
          ),
        ],
      );
    });
  }
}

/// Pinned flat inline Store Versions table at the top of the Pro Basic canvas.
class _ProBasicStoreSection extends GetView<HomeController> {
  const _ProBasicStoreSection();

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Obx(() {
      AppLocaleService.currentLanguage;
      final selected = controller.project.value;
      if (selected == null) {
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.line)),
          ),
          child: Row(
            children: [
              Text(
                tr('project.none_selected'),
                style: AppCyberTheme.uiTextStyle(
                  size: 13,
                  color: palette.textMuted,
                ),
              ),
              const Spacer(),
              OutlinedButton(
                onPressed: () async {
                  final loaded = await controller.pickProjectDirectory();
                  if (loaded && context.mounted) {
                    await _runProjectSetupWizard(context);
                  }
                },
                child: Text(tr('basic.choose_folder')),
              ),
            ],
          ),
        );
      }

      final chPlay = controller.chPlayProjects
          .where((item) => _sameStoreProjectPath(item.path, selected.path))
          .toList(growable: false);
      final appStore = controller.appStoreProjects
          .where((item) => _sameStoreProjectPath(item.path, selected.path))
          .toList(growable: false);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                tr('basic.store'),
                style: AppCyberTheme.uiTextStyle(
                  size: 11.5,
                  weight: FontWeight.w600,
                  color: palette.textMuted,
                ),
              ),
              const Spacer(),
              InkWell(
                key: const Key('pro-basic-add-store'),
                borderRadius: BorderRadius.circular(4),
                onTap: () => unawaited(_runProjectSetupWizard(context)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  child: Text(
                    tr('basic.add_store'),
                    style: AppCyberTheme.uiTextStyle(
                      size: 11.5,
                      weight: FontWeight.w600,
                      color: palette.textMuted,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Divider(height: 1, color: palette.line),
          if (chPlay.isEmpty && appStore.isEmpty)
            SizedBox(
              height: 42,
              child: Row(
                children: [
                  Text(
                    tr('store.no_stores_hint'),
                    style: AppCyberTheme.uiTextStyle(
                      size: 12.2,
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ),
            )
          else ...[
            for (final item in chPlay) _ProBasicChPlayRow(project: item),
            for (final item in appStore) _ProBasicAppStoreRow(project: item),
          ],
          if (!appStore.any((item) => item.hasSavedRequiredCredentials))
            _ArfLocalIosBuildCard(
              project: selected,
              hasAppStoreEntryWithoutP8: appStore.isNotEmpty,
            ),
        ],
      );
    });
  }
}

class _ProBasicChPlayRow extends GetView<HomeController> {
  const _ProBasicChPlayRow({required this.project});

  final ChPlayProject project;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Obx(() {
      final snap =
          controller.chPlaySnapshots[project.id] ??
          const ChPlayVersionSnapshot();
      final isBusy = controller.runner.isBusy;
      final isRefreshing = snap.isRefreshing;
      final statusTone = switch (snap.status) {
        ChPlayComparisonStatus.upToDate => palette.success,
        ChPlayComparisonStatus.localAhead ||
        ChPlayComparisonStatus.localBehind => palette.warning,
        ChPlayComparisonStatus.failed ||
        ChPlayComparisonStatus.missingCredentials ||
        ChPlayComparisonStatus.missingLocalVersion => palette.danger,
        ChPlayComparisonStatus.notChecked => palette.textFaint,
      };

      return _ProBasicFlatRow(
        key: Key('store-version-chplay-${project.id}'),
        height: 42,
        child: Row(
          children: [
            Icon(Icons.android_rounded, size: 16, color: palette.textMuted),
            const SizedBox(width: 10),
            SizedBox(
              width: 82,
              child: Text(
                'Android',
                style: AppCyberTheme.uiTextStyle(
                  size: 12.8,
                  weight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(
                project.applicationId.isEmpty ? '-' : project.applicationId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppCyberTheme.dataTextStyle(
                  size: 11.8,
                  color: palette.textMuted,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              '${snap.localDisplay} → ${snap.storeDisplay}',
              style: AppCyberTheme.dataTextStyle(
                size: 12,
                weight: FontWeight.w600,
                color: palette.textPrimary,
              ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            const SizedBox(width: 16),
            SizedBox(
              width: 112,
              child: Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: statusTone,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _chPlayStatusLabel(snap.status),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 11.5,
                        color: palette.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: trBi('Làm mới', 'Refresh'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              onPressed: isBusy || isRefreshing
                  ? null
                  : () => controller.refreshChPlayProject(project),
              icon: isRefreshing
                  ? SizedBox.square(
                      dimension: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: palette.textPrimary,
                      ),
                    )
                  : Icon(
                      Icons.refresh_rounded,
                      size: 15,
                      color: palette.textMuted,
                    ),
            ),
            PopupMenuButton<String>(
              tooltip: tr('shell.more_tools'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              icon: Icon(
                Icons.more_horiz_rounded,
                size: 16,
                color: palette.textMuted,
              ),
              onSelected: (action) async {
                switch (action) {
                  case 'key':
                    await _showChPlayCredentialsDialog(context, project);
                  case 'edit':
                    final updated = await _showChPlayProjectDialog(
                      context,
                      project: project,
                    );
                    if (updated != null) {
                      await controller.saveChPlayProject(updated);
                    }
                  case 'delete':
                    if (!isBusy) await controller.deleteChPlayProject(project);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'key',
                  height: 34,
                  child: Text(trBi('Key & JSON', 'Key & JSON')),
                ),
                PopupMenuItem(
                  value: 'edit',
                  height: 34,
                  child: Text(trBi('Sửa cấu hình', 'Edit config')),
                ),
                PopupMenuItem(
                  value: 'delete',
                  height: 34,
                  enabled: !isBusy,
                  child: Text(
                    trBi('Xoá store', 'Remove store'),
                    style: TextStyle(color: palette.danger),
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

class _ProBasicAppStoreRow extends GetView<HomeController> {
  const _ProBasicAppStoreRow({required this.project});

  final AppStoreProject project;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Obx(() {
      final snap =
          controller.appStoreSnapshots[project.id] ??
          const AppStoreVersionSnapshot();
      final isBusy = controller.runner.isBusy;
      final isRefreshing = snap.isRefreshing;
      final shareableSources = project.hasSavedRequiredCredentials
          ? const <AppStoreProject>[]
          : controller.shareableAppStoreCredentialSourcesFor(project);
      final statusTone = switch (snap.status) {
        AppStoreComparisonStatus.upToDate => palette.success,
        AppStoreComparisonStatus.localAhead ||
        AppStoreComparisonStatus.localBehind => palette.warning,
        AppStoreComparisonStatus.failed ||
        AppStoreComparisonStatus.missingCredentials ||
        AppStoreComparisonStatus.missingBundleId ||
        AppStoreComparisonStatus.missingLocalVersion => palette.danger,
        AppStoreComparisonStatus.notChecked => palette.textFaint,
      };

      return _ProBasicFlatRow(
        key: Key('store-version-appstore-${project.id}'),
        height: 42,
        child: Row(
          children: [
            Icon(Icons.apple, size: 16, color: palette.textMuted),
            const SizedBox(width: 10),
            SizedBox(
              width: 82,
              child: Text(
                'iOS',
                style: AppCyberTheme.uiTextStyle(
                  size: 12.8,
                  weight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(
                project.bundleId.isEmpty ? '-' : project.bundleId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppCyberTheme.dataTextStyle(
                  size: 11.8,
                  color: palette.textMuted,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              '${snap.localDisplay} → ${snap.testFlightDisplay}',
              style: AppCyberTheme.dataTextStyle(
                size: 12,
                weight: FontWeight.w600,
                color: palette.textPrimary,
              ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            const SizedBox(width: 16),
            SizedBox(
              width: 112,
              child: Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: statusTone,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _appStoreStatusLabel(snap.status),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 11.5,
                        color: palette.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: trBi('Làm mới', 'Refresh'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              onPressed: isBusy || isRefreshing
                  ? null
                  : () => controller.refreshAppStoreProject(project),
              icon: isRefreshing
                  ? SizedBox.square(
                      dimension: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: palette.textPrimary,
                      ),
                    )
                  : Icon(
                      Icons.refresh_rounded,
                      size: 15,
                      color: palette.textMuted,
                    ),
            ),
            if (shareableSources.isNotEmpty)
              _buildAppStoreQuickShareControl(
                controller: controller,
                project: project,
                sources: shareableSources,
                compact: true,
                disabled: isBusy || isRefreshing,
              ),
            PopupMenuButton<String>(
              tooltip: tr('shell.more_tools'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              icon: Icon(
                Icons.more_horiz_rounded,
                size: 16,
                color: palette.textMuted,
              ),
              onSelected: (action) async {
                switch (action) {
                  case 'release':
                    if (!isBusy) {
                      await showIosReleaseDialog(context, controller, project);
                    }
                  case 'key':
                    await _showAppStoreCredentialsDialog(context, project);
                  case 'edit':
                    final updated = await _showAppStoreProjectDialog(
                      context,
                      project: project,
                    );
                    if (updated != null) {
                      await controller.saveAppStoreProject(updated);
                    }
                  case 'delete':
                    if (!isBusy) {
                      await _confirmDeleteAppStoreProject(
                        context,
                        controller,
                        project,
                      );
                    }
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'release',
                  height: 34,
                  enabled: !isBusy,
                  child: const Text('Release iOS'),
                ),
                PopupMenuItem(
                  value: 'key',
                  height: 34,
                  child: const Text('API Key'),
                ),
                PopupMenuItem(
                  value: 'edit',
                  height: 34,
                  child: Text(trBi('Sửa cấu hình', 'Edit config')),
                ),
                PopupMenuItem(
                  value: 'delete',
                  height: 34,
                  enabled: !isBusy,
                  child: Text(
                    trBi('Xoá store', 'Remove store'),
                    style: TextStyle(color: palette.danger),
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

/// Flat 1-click Flows (Scripts) list replacing the rigid card grid.
class _ProBasicFlowsList extends GetView<HomeController> {
  const _ProBasicFlowsList();

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Obx(() {
      final project = controller.project.value;
      final isBusy = controller.runner.isBusy;
      final activePath = controller.runner.activeScriptPath.value;

      if (project == null || project.scripts.isEmpty) {
        return Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              project == null
                  ? tr('project.none_selected')
                  : trBi('Không có flow', 'No flows'),
              style: AppCyberTheme.uiTextStyle(
                size: 12.5,
                color: palette.textMuted,
              ),
            ),
          ),
        );
      }

      return ListView.builder(
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: project.scripts.length,
        itemBuilder: (context, index) {
          final script = project.scripts[index];
          final active = activePath == script.path;
          return Tooltip(
            message: script.description,
            waitDuration: const Duration(milliseconds: 450),
            child: _ProBasicFlatRow(
              active: active,
              onTap: isBusy
                  ? null
                  : () {
                      if (script.kind == ReleaseScriptKind.release) {
                        showReleaseWorkflowDialog(context);
                      } else {
                        controller.runScript(script);
                      }
                    },
              child: Row(
                children: [
                  Icon(
                    _scriptIcon(script.kind),
                    size: 15,
                    color: active ? palette.textPrimary : palette.textMuted,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: Text(
                      script.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 13,
                        weight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: Text(
                      script.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.dataTextStyle(
                        size: 11.5,
                        color: palette.textFaint,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (active)
                    SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: palette.textPrimary,
                      ),
                    )
                  else
                    Icon(
                      Icons.play_arrow_rounded,
                      size: 17,
                      color: isBusy
                          ? palette.textFaint.withValues(alpha: 0.4)
                          : palette.textMuted,
                    ),
                ],
              ),
            ),
          );
        },
      );
    });
  }

  IconData _scriptIcon(ReleaseScriptKind kind) {
    return switch (kind) {
      ReleaseScriptKind.release => Icons.rocket_launch_outlined,
      ReleaseScriptKind.versionCode => Icons.pin_outlined,
      ReleaseScriptKind.versionName => Icons.sell_outlined,
      ReleaseScriptKind.commit => Icons.commit_outlined,
      ReleaseScriptKind.merge => Icons.call_merge_outlined,
      ReleaseScriptKind.deploy => Icons.cloud_upload_outlined,
      ReleaseScriptKind.imageValidation => Icons.image_search_outlined,
      ReleaseScriptKind.shell => Icons.terminal_outlined,
      ReleaseScriptKind.dartTool => Icons.data_object_outlined,
    };
  }
}

/// Flat 1-click Fastlane lanes list replacing the rigid card grid.
class _ProBasicLanesList extends GetView<HomeController> {
  const _ProBasicLanesList();

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Obx(() {
      final project = controller.project.value;
      final isBusy = controller.runner.isBusy;
      final activePath = controller.runner.activeScriptPath.value;

      if (project == null || project.fastlaneLanes.isEmpty) {
        return Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              project == null
                  ? tr('project.none_selected')
                  : trBi('Không có lane Fastlane', 'No Fastlane lanes'),
              style: AppCyberTheme.uiTextStyle(
                size: 12.5,
                color: palette.textMuted,
              ),
            ),
          ),
        );
      }

      return ListView.builder(
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: project.fastlaneLanes.length,
        itemBuilder: (context, index) {
          final lane = project.fastlaneLanes[index];
          final active = activePath == lane.key;
          return Tooltip(
            message: lane.summary,
            waitDuration: const Duration(milliseconds: 450),
            child: _ProBasicFlatRow(
              active: active,
              onTap: isBusy ? null : () => controller.runFastlaneLane(lane),
              child: Row(
                children: [
                  Icon(
                    lane.platform == 'ios'
                        ? Icons.apple
                        : lane.platform == 'android'
                        ? Icons.android_outlined
                        : Icons.alt_route_outlined,
                    size: 15,
                    color: active ? palette.textPrimary : palette.textMuted,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: Text(
                      lane.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 13,
                        weight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: Text(
                      lane.command,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.dataTextStyle(
                        size: 11.5,
                        color: palette.textFaint,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (active)
                    SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: palette.textPrimary,
                      ),
                    )
                  else
                    Icon(
                      Icons.play_arrow_rounded,
                      size: 17,
                      color: isBusy
                          ? palette.textFaint.withValues(alpha: 0.4)
                          : palette.textMuted,
                    ),
                ],
              ),
            ),
          );
        },
      );
    });
  }
}

/// Flat 1-click Tasks & Git list (zero 2-line subtitles; details in Tooltip).
class _ProBasicTasksList extends GetView<HomeController> {
  const _ProBasicTasksList();

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Obx(() {
      AppLocaleService.currentLanguage;
      final project = controller.project.value;
      final busy =
          controller.runner.isBusy ||
          controller.isGeneratingAndroidKeystore.value;
      final enabled = project != null && !busy;

      final items =
          <
            ({
              Key key,
              IconData icon,
              String label,
              String tooltip,
              bool canRun,
              VoidCallback onTap,
            })
          >[
            (
              key: const Key('tasks-open-git-manager'),
              icon: Icons.account_tree_outlined,
              label: tr('tools.git_manager_title'),
              tooltip: tr('tools.git_manager_sub'),
              canRun: true,
              onTap: () => unawaited(showGitManager(context)),
            ),
            (
              key: const Key('project-task-pullRemoteBranch'),
              icon: Icons.call_received_outlined,
              label: tr('tasks.pull_branch'),
              tooltip: tr('tasks.pull_branch_sub'),
              canRun: enabled,
              onTap: () => unawaited(
                _runExtendedAction(context, _ExtendedAction.pullRemoteBranch),
              ),
            ),
            (
              key: const Key('project-task-flutterClean'),
              icon: Icons.cleaning_services_outlined,
              label: tr('tasks.flutter_clean'),
              tooltip: tr('tasks.flutter_clean_sub'),
              canRun: enabled,
              onTap: () => unawaited(
                _runExtendedAction(context, _ExtendedAction.flutterClean),
              ),
            ),
            (
              key: const Key('project-task-flutterPubGet'),
              icon: Icons.download_for_offline_outlined,
              label: tr('tasks.flutter_pub_get'),
              tooltip: tr('tasks.flutter_pub_get_sub'),
              canRun: enabled,
              onTap: () => unawaited(
                _runExtendedAction(context, _ExtendedAction.flutterPubGet),
              ),
            ),
            (
              key: const Key('project-task-updateFastlaneWithGem'),
              icon: Icons.system_update_alt_outlined,
              label: tr('tasks.update_fastlane'),
              tooltip: tr('tasks.update_fastlane_sub'),
              canRun: enabled,
              onTap: () => unawaited(
                _runExtendedAction(
                  context,
                  _ExtendedAction.updateFastlaneWithGem,
                ),
              ),
            ),
            (
              key: const Key('project-task-cloneAndroidCicd'),
              icon: Icons.android_outlined,
              label: tr('tasks.clone_cicd'),
              tooltip: tr('tasks.clone_cicd_sub'),
              canRun: enabled,
              onTap: () => unawaited(
                _runExtendedAction(context, _ExtendedAction.cloneAndroidCicd),
              ),
            ),
            (
              key: const Key('project-task-cloneAndroidCicdFallback'),
              icon: Icons.low_priority_outlined,
              label: tr('tasks.clone_cicd_fallback'),
              tooltip: tr('tasks.clone_cicd_fallback_sub'),
              canRun: enabled,
              onTap: () => unawaited(
                _runExtendedAction(
                  context,
                  _ExtendedAction.cloneAndroidCicdFallback,
                ),
              ),
            ),
            (
              key: const Key('project-task-generateAndroidJks'),
              icon: Icons.vpn_key_outlined,
              label: tr('tasks.generate_jks'),
              tooltip: tr('tasks.generate_jks_sub'),
              canRun: enabled,
              onTap: () => unawaited(
                _runExtendedAction(context, _ExtendedAction.generateAndroidJks),
              ),
            ),
          ];

      return ListView.builder(
        key: const Key('project-tasks-panel'),
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          return Tooltip(
            message: item.tooltip,
            waitDuration: const Duration(milliseconds: 450),
            child: Opacity(
              opacity: item.canRun ? 1 : 0.45,
              child: _ProBasicFlatRow(
                key: item.key,
                onTap: item.canRun ? item.onTap : null,
                child: Row(
                  children: [
                    Icon(item.icon, size: 15, color: palette.textMuted),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppCyberTheme.uiTextStyle(
                          size: 13,
                          weight: FontWeight.w500,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    Icon(
                      index == 0
                          ? Icons.arrow_forward_rounded
                          : Icons.play_arrow_rounded,
                      size: 16,
                      color: palette.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    });
  }
}

/// Reusable 40px hairline flat row with whisper-subtle hover state.
class _ProBasicFlatRow extends StatefulWidget {
  const _ProBasicFlatRow({
    super.key,
    required this.child,
    this.onTap,
    this.height = 40,
    this.active = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double height;
  final bool active;

  @override
  State<_ProBasicFlatRow> createState() => _ProBasicFlatRowState();
}

class _ProBasicFlatRowState extends State<_ProBasicFlatRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final bg = widget.active || _hovered
        ? palette.surfaceHighest
        : Colors.transparent;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: bg,
        child: InkWell(
          onTap: widget.onTap,
          hoverColor: Colors.transparent,
          child: Container(
            height: widget.height,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.line, width: 1)),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Collapsible ultra-slim console bar at the bottom of the Pro Basic workspace.
///
/// Occupies only 30px when idle (eliminating the 58px battery bar + permanent
/// 200px log panel), integrates a 2px monochrome hairline progress indicator on
/// its top edge, and expands cleanly when a command runs or when toggled.
class _ProBasicSlimConsole extends StatefulWidget {
  const _ProBasicSlimConsole({
    required this.expanded,
    required this.onToggleExpand,
  });

  final bool expanded;
  final VoidCallback onToggleExpand;

  @override
  State<_ProBasicSlimConsole> createState() => _ProBasicSlimConsoleState();
}

class _ProBasicSlimConsoleState extends State<_ProBasicSlimConsole> {
  final _filterController = TextEditingController();
  final _stdinFocusNode = FocusNode();
  bool _showFilter = false;
  String _filterQuery = '';

  HomeController get controller => Get.find<HomeController>();

  @override
  void dispose() {
    _filterController.dispose();
    _stdinFocusNode.dispose();
    super.dispose();
  }

  void _sendInput() {
    controller.sendInput();
    _stdinFocusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Obx(() {
      AppLocaleService.currentLanguage;
      final runner = controller.activeLogRunner;
      final isRunning =
          runner.isWorkflowRunning.value || runner.isRunning.value;
      final progress = runner.overallProgress.value.clamp(0.0, 1.0);
      final isFailed =
          !isRunning && runner.runState.value == ReleaseRunnerState.failed;
      final isCompleted = !isRunning && progress >= 1;
      final lines = runner.logLines;
      final prompt = runner.yesNoPrompt.value;
      final exitCode = runner.exitCode.value;
      final hasErrorRecord = controller.lastConsoleError.value != null;

      final showExpanded = widget.expanded || prompt != null || hasErrorRecord;

      final dotColor = isFailed
          ? palette.danger
          : isRunning
          ? palette.warning
          : isCompleted
          ? palette.success
          : palette.textFaint;

      final statusLabel = isRunning
          ? runner.overallProgressLabel.value
          : (runner.status.value.isNotEmpty
                ? runner.status.value
                : tr('basic.ready'));

      return Container(
        key: const Key('pro-basic-slim-console'),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border(top: BorderSide(color: palette.line, width: 1)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 2px hairline progress bar (visible only while running/active)
            if (isRunning || isFailed)
              SizedBox(
                height: 2,
                child: LinearProgressIndicator(
                  value: isRunning && progress > 0 && progress < 1
                      ? progress
                      : (isFailed ? 1.0 : null),
                  backgroundColor: palette.line,
                  valueColor: AlwaysStoppedAnimation(
                    isFailed ? palette.danger : palette.accent,
                  ),
                ),
              ),
            // 30px status & toggle strip
            InkWell(
              key: const Key('pro-basic-console-toggle'),
              onTap: widget.onToggleExpand,
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        statusLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppCyberTheme.dataTextStyle(
                          size: 11.2,
                          color: isRunning
                              ? palette.textPrimary
                              : palette.textMuted,
                          weight: isRunning ? FontWeight.w600 : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (exitCode != null) ...[
                      Text(
                        'exit $exitCode',
                        style: AppCyberTheme.dataTextStyle(
                          size: 10.6,
                          color: exitCode == 0
                              ? palette.success
                              : palette.danger,
                          weight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    if (controller.arfRunner.isBusy ||
                        controller.arfRunner.logLines.isNotEmpty ||
                        controller.activeLogChannel.value ==
                            ConsoleLogChannel.arfIos)
                      PopupMenuButton<ConsoleLogChannel>(
                        key: const Key('log-channel-switcher'),
                        tooltip: 'Log',
                        initialValue: controller.activeLogChannel.value,
                        onSelected: controller.selectLogChannel,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        constraints: const BoxConstraints(minWidth: 28),
                        iconSize: 15,
                        icon: const Icon(Icons.swap_horiz_rounded),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: ConsoleLogChannel.main,
                            child: Text('Release'),
                          ),
                          PopupMenuItem(
                            value: ConsoleLogChannel.arfIos,
                            child: Text('ARF iOS'),
                          ),
                        ],
                      ),
                    Text(
                      'Log (${lines.length})',
                      style: AppCyberTheme.dataTextStyle(
                        size: 11,
                        color: palette.textMuted,
                      ),
                    ),
                    if (showExpanded) ...[
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: trBi('Lọc log', 'Filter log'),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                        onPressed: () => setState(() {
                          _showFilter = !_showFilter;
                          if (!_showFilter) {
                            _filterController.clear();
                            _filterQuery = '';
                          }
                        }),
                        icon: Icon(
                          Icons.search_rounded,
                          size: 14,
                          color: _showFilter
                              ? palette.textPrimary
                              : palette.textMuted,
                        ),
                      ),
                      IconButton(
                        key: const Key('copy-home-log'),
                        tooltip: trBi('Sao chép log', 'Copy log'),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                        onPressed: lines.isEmpty
                            ? null
                            : () => Clipboard.setData(
                                ClipboardData(text: lines.join('\n')),
                              ),
                        icon: Icon(
                          Icons.copy_all_outlined,
                          size: 14,
                          color: palette.textMuted,
                        ),
                      ),
                      IconButton(
                        key: const Key('clear-home-log'),
                        tooltip: tr('log.clear'),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                        onPressed: controller.clearLog,
                        icon: Icon(
                          Icons.clear_all_outlined,
                          size: 14,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                    if (Get.isRegistered<ReleaseErrorLedgerStore>())
                      IconButton(
                        key: const Key('open-ledger-from-log-panel'),
                        tooltip: trBi('Sổ lỗi', 'Error Ledger'),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                        onPressed: () => showReleaseErrorLedger(
                          context,
                          projectPath: controller.project.value?.path,
                        ),
                        icon: Icon(
                          Icons.troubleshoot_outlined,
                          size: 14,
                          color: palette.textMuted,
                        ),
                      ),
                    const SizedBox(width: 4),
                    Icon(
                      showExpanded
                          ? Icons.keyboard_arrow_down_rounded
                          : Icons.keyboard_arrow_up_rounded,
                      size: 16,
                      color: palette.textMuted,
                    ),
                  ],
                ),
              ),
            ),
            if (showExpanded) ...[
              Divider(height: 1, color: palette.line),
              if (_showFilter)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                  child: TextField(
                    controller: _filterController,
                    onChanged: (v) => setState(() => _filterQuery = v),
                    style: AppCyberTheme.dataTextStyle(size: 11.5),
                    decoration: InputDecoration(
                      hintText: trBi('Lọc log…', 'Filter log…'),
                      prefixIcon: const Icon(Icons.search_rounded, size: 15),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                    ),
                  ),
                ),
              SizedBox(
                height: 210,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  child: _LogLines(
                    lines: lines.toList(growable: false),
                    filterQuery: _filterQuery,
                    emptyLabel: tr('log.empty'),
                    emptyStyle: AppCyberTheme.dataTextStyle(
                      size: 11.5,
                      color: palette.textMuted,
                    ),
                    style: AppCyberTheme.dataTextStyle(
                      size: 11.8,
                      color: palette.textPrimary,
                    ).copyWith(height: 1.4),
                  ),
                ),
              ),
              const _ConsoleErrorDiagnosisBanner(),
              if (runner.isRunning.value || prompt != null)
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: palette.line)),
                  ),
                  child: prompt != null
                      ? Row(
                          children: [
                            Expanded(
                              child: _YesNoPromptActions(prompt: prompt),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              key: const Key('command-input-stop'),
                              onPressed: runner.isRunning.value
                                  ? controller.stopRun
                                  : null,
                              child: Text(tr('common.stop')),
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: controller.stdinController,
                                focusNode: _stdinFocusNode,
                                onSubmitted: (_) => _sendInput(),
                                style: AppCyberTheme.dataTextStyle(size: 11.5),
                                decoration: InputDecoration(
                                  hintText: tr('log.stdin_hint'),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              key: const Key('command-input-send'),
                              onPressed: _sendInput,
                              child: Text(tr('common.send')),
                            ),
                            const SizedBox(width: 6),
                            OutlinedButton(
                              key: const Key('command-input-stop'),
                              onPressed: controller.stopRun,
                              child: Text(tr('common.stop')),
                            ),
                          ],
                        ),
                ),
            ],
          ],
        ),
      );
    });
  }
}

/// On-demand slide-over Options inspector drawer for Pro Basic.
///
/// Reuses 100% of existing option tabs (`_ReleaseOptions`, `_CiCdSetupOptions`,
/// `_ResourceOptions`, `_TelegramReleaseOptions`, `_NotificationOptions`,
/// `_RemoteControlOptions`) without duplicating any business logic.
class _ProBasicOptionsDrawer extends StatefulWidget {
  const _ProBasicOptionsDrawer({required this.onClose});

  final VoidCallback onClose;

  @override
  State<_ProBasicOptionsDrawer> createState() => _ProBasicOptionsDrawerState();
}

class _ProBasicOptionsDrawerState extends State<_ProBasicOptionsDrawer> {
  AppShellController get shell => Get.find<AppShellController>();

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final maxW = MediaQuery.sizeOf(context).width;
    final drawerWidth = maxW < 420 ? maxW - 48 : 376.0;

    return Material(
      color: palette.base,
      child: Container(
        key: const Key('pro-basic-options-drawer'),
        width: drawerWidth,
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: palette.lineStrong, width: 1)),
        ),
        child: Obx(() {
          AppLocaleService.currentLanguage;
          final activeTab = shell.optionsTab.value;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Compact header
              Container(
                height: 44,
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: palette.line)),
                ),
                child: Row(
                  children: [
                    Text(
                      tr('basic.options'),
                      style: AppCyberTheme.uiTextStyle(
                        size: 13.2,
                        weight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      key: const Key('pro-basic-close-options'),
                      tooltip: tr('common.close'),
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close_rounded, size: 17),
                    ),
                  ],
                ),
              ),
              // Horizontal slim tab strip (replaces 2x3 card grid)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    for (final tab in ShellOptionsTab.values)
                      InkWell(
                        key: Key('options-tab-${tab.name}'),
                        onTap: () => shell.optionsTab.value = tab,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: activeTab == tab
                                    ? palette.accent
                                    : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                          child: Text(
                            tab.label,
                            style: AppCyberTheme.uiTextStyle(
                              size: 12,
                              weight: activeTab == tab
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: activeTab == tab
                                  ? palette.textPrimary
                                  : palette.textMuted,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Divider(height: 1, color: palette.line),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(14),
                  child: switch (activeTab) {
                    ShellOptionsTab.release => const _ReleaseOptions(),
                    ShellOptionsTab.setup => const _CiCdSetupOptions(),
                    ShellOptionsTab.telegram => const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _TelegramReleaseOptions(),
                        SizedBox(height: 10),
                        _InstallerTelegramOptions(),
                      ],
                    ),
                    ShellOptionsTab.remote => const _RemoteControlOptions(),
                  },
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}
