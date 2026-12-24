part of '../home_view.dart';

/// Left desktop navigation rail supporting compact (86px) and expanded (216px)
/// modes, live selected indicators for every embedded workspace/tool/settings,
/// an unpinned "Đang mở" group, running-command status dot, and secondary-click
/// context menus to manage pinning, ordering, and active sessions.
class _ActivityRail extends StatelessWidget {
  const _ActivityRail();

  static const double compactWidth = 86;
  static const double expandedWidth = 216;

  @override
  Widget build(BuildContext context) {
    final shell = Get.find<AppShellController>();
    final home = Get.find<HomeController>();
    final palette = AppCyberTheme.palette;

    return Obx(() {
      AppLocaleService.currentLanguage;
      final expanded = shell.isSidebarExpanded.value;
      final activeWorkspace = shell.workspace.value;
      final activeToolId = shell.activeToolId.value;
      final runnerBusy = home.runner.isBusy;
      final mountedIds = shell.mountedToolIds.toSet();

      final availableTools = _availableAppTools();
      final byId = {for (final t in availableTools) t.id: t};
      final pinnedIds = shell.pinnedToolIds.toList(growable: false);
      final pinned = [
        for (final id in pinnedIds)
          if (byId.containsKey(id)) byId[id]!,
      ];
      final pinnedSet = pinned.map((t) => t.id).toSet();

      // Any open or currently active tool that is NOT pinned gets a temporary
      // slot under "Đang mở" so navigation context is never lost.
      final openUnpinnedIds = <String>[
        for (final id in shell.mountedToolIds)
          if (!pinnedSet.contains(id) && byId.containsKey(id)) id,
        if (activeWorkspace == ShellWorkspace.tool &&
            activeToolId != null &&
            !pinnedSet.contains(activeToolId) &&
            !mountedIds.contains(activeToolId) &&
            byId.containsKey(activeToolId))
          activeToolId,
      ];
      final openUnpinned = [for (final id in openUnpinnedIds) byId[id]!];

      if (palette.isGlass && Get.isRegistered<AppSettingsService>()) {
        final settings = Get.find<AppSettingsService>();
        settings.glassTransparency.value;
        settings.glassGloss.value;
        settings.glassBlur.value;
      }

      final blur = AppCyberTheme.effectiveGlassBlurSigma * 0.85;
      final railSurface = AnimatedContainer(
        key: const Key('shell-activity-rail'),
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        width: expanded ? expandedWidth : compactWidth,
        decoration: BoxDecoration(
          color: palette.isClay
              ? palette.panel.withValues(alpha: 0.94)
              : (palette.isGlass
                  ? AppCyberTheme.glassPanelFill(palette)
                  : AppCyberTheme.panelBackgroundStrong.withValues(
                      alpha: 0.94,
                    )),
          border: palette.isClay
              ? null
              : Border(
                  right: BorderSide(
                    color: palette.isGlass
                        ? palette.glassRimTop.withValues(
                            alpha: (palette.isDark ? 0.24 : 0.78) *
                                (0.45 + 0.55 * AppCyberTheme.glassGloss),
                          )
                        : palette.line,
                  ),
                ),
          boxShadow: palette.isClay
              ? [
                  BoxShadow(
                    color: palette.clayShadowDark.withValues(
                      alpha: palette.isDark ? 0.48 : 0.24,
                    ),
                    blurRadius: 18,
                    offset: const Offset(5, 0),
                  ),
                ]
              : const [],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 6),
            if (expanded)
              _RailSectionHeading(title: tr('shell.section_workspace')),
            _RailItem(
              key: const Key('rail-workspace-projects'),
              expanded: expanded,
              icon: Icons.workspaces_outlined,
              activeIcon: Icons.workspaces_rounded,
              label: tr('shell.projects'),
              fullLabel: trBi('Dự án & Phát hành', 'Projects & Releases'),
              tooltip: runnerBusy
                  ? trBi(
                      'Không gian Dự án & Phát hành (đang chạy lệnh)',
                      'Projects & Releases (command running)',
                    )
                  : trBi('Không gian Dự án & Phát hành', 'Projects & Releases'),
              selected: activeWorkspace == ShellWorkspace.projects,
              showRunningDot:
                  runnerBusy && activeWorkspace != ShellWorkspace.projects,
              onTap: () => shell.showWorkspace(ShellWorkspace.projects),
            ),
            const SizedBox(height: 2),
            _RailItem(
              key: const Key('rail-workspace-tools'),
              expanded: expanded,
              icon: Icons.grid_view_outlined,
              activeIcon: Icons.grid_view_rounded,
              label: tr('shell.tools'),
              fullLabel: tr('shell.tools_hub'),
              tooltip:
                  '${tr('shell.tools_hub')} (${availableTools.length})',
              selected: activeWorkspace == ShellWorkspace.tools,
              onTap: () => shell.showWorkspace(ShellWorkspace.tools),
            ),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: expanded ? 12 : 14,
                vertical: 5,
              ),
              child: Divider(height: 1, color: palette.line),
            ),
            if (pinned.isNotEmpty)
              _RailSectionHeading(
                title: expanded
                    ? tr('shell.section_pinned_expanded')
                    : tr('shell.section_pinned'),
                centered: !expanded,
              ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < pinned.length; i++) ...[
                      _buildToolRailItem(
                        context,
                        shell: shell,
                        tool: pinned[i],
                        expanded: expanded,
                        selected:
                            activeWorkspace == ShellWorkspace.tool &&
                            activeToolId == pinned[i].id,
                        isMounted: mountedIds.contains(pinned[i].id),
                        isPinned: true,
                        canMoveUp: i > 0,
                        canMoveDown: i < pinned.length - 1,
                        palette: palette,
                      ),
                      const SizedBox(height: 2),
                    ],
                    if (openUnpinned.isNotEmpty) ...[
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: expanded ? 12 : 14,
                          vertical: 5,
                        ),
                        child: Divider(height: 1, color: palette.line),
                      ),
                      _RailSectionHeading(
                        title: tr('shell.section_open'),
                        centered: !expanded,
                      ),
                      for (final tool in openUnpinned) ...[
                        _buildToolRailItem(
                          context,
                          shell: shell,
                          tool: tool,
                          expanded: expanded,
                          selected:
                              activeWorkspace == ShellWorkspace.tool &&
                              activeToolId == tool.id,
                          isMounted: mountedIds.contains(tool.id),
                          isPinned: false,
                          canMoveUp: false,
                          canMoveDown: false,
                          palette: palette,
                        ),
                        const SizedBox(height: 2),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: expanded ? 12 : 14),
              child: Divider(height: 1, color: palette.line),
            ),
            const SizedBox(height: 4),
            if (expanded) _RailSectionHeading(title: tr('shell.section_system')),
            _RailItem(
              key: const Key('rail-workspace-settings'),
              expanded: expanded,
              icon: Icons.settings_outlined,
              activeIcon: Icons.settings_rounded,
              label: tr('common.settings'),
              fullLabel: tr('settings.title'),
              tooltip: tr('settings.title'),
              selected: activeWorkspace == ShellWorkspace.settings,
              onTap: () => shell.openSettings(),
            ),
            const SizedBox(height: 2),
            _RailItem(
              key: const Key('rail-toggle-expand'),
              expanded: expanded,
              icon: expanded
                  ? Icons.keyboard_double_arrow_left_rounded
                  : Icons.keyboard_double_arrow_right_rounded,
              activeIcon: expanded
                  ? Icons.keyboard_double_arrow_left_rounded
                  : Icons.keyboard_double_arrow_right_rounded,
              label: expanded
                  ? tr('shell.collapse_short')
                  : tr('shell.expand_short'),
              fullLabel: tr('shell.collapse_sidebar'),
              tooltip: expanded
                  ? tr('shell.collapse_sidebar')
                  : tr('shell.expand_sidebar'),
              selected: false,
              onTap: shell.toggleSidebarExpanded,
            ),
            const SizedBox(height: 6),
          ],
        ),
      );

      if (!palette.isGlass || blur <= 0.1) return railSurface;
      return ClipRect(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: railSurface,
        ),
      );
    });
  }

  Widget _buildToolRailItem(
    BuildContext context, {
    required AppShellController shell,
    required _AppToolEntry tool,
    required bool expanded,
    required bool selected,
    required bool isMounted,
    required bool isPinned,
    required bool canMoveUp,
    required bool canMoveDown,
    required AppPalette palette,
  }) {
    return _RailItem(
      key: Key('rail-tool-${tool.id}'),
      expanded: expanded,
      icon: tool.icon,
      activeIcon: tool.icon,
      label: tool.shortLabel,
      fullLabel: tool.title,
      tooltip: '${tool.title}\n${tool.subtitle}\n(Chuột phải để tuỳ chỉnh)',
      selected: selected,
      accentColor: tool.accentColor(palette),
      showOpenDot: isMounted && !selected,
      trailingAction: expanded
          ? _RailTrailingQuickAction(
              isPinned: isPinned,
              isMounted: isMounted,
              onTogglePin: () => unawaited(shell.togglePinTool(tool.id)),
              onClose: () => shell.closeTool(tool.id),
            )
          : null,
      onTap: () => unawaited(tool.open(context)),
      onSecondaryTapDown: (details) => _showToolContextMenu(
        context,
        position: details.globalPosition,
        shell: shell,
        tool: tool,
        isPinned: isPinned,
        isMounted: isMounted || selected,
        canMoveUp: canMoveUp,
        canMoveDown: canMoveDown,
      ),
    );
  }

  Future<void> _showToolContextMenu(
    BuildContext context, {
    required Offset position,
    required AppShellController shell,
    required _AppToolEntry tool,
    required bool isPinned,
    required bool isMounted,
    required bool canMoveUp,
    required bool canMoveDown,
  }) async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;

    final items = <PopupMenuEntry<String>>[
      PopupMenuItem<String>(
        value: 'pin',
        child: Row(
          children: [
            Icon(
              isPinned ? Icons.push_pin_outlined : Icons.push_pin_rounded,
              size: 16,
            ),
            const SizedBox(width: 8),
            Text(isPinned ? 'Bỏ ghim khỏi thanh bên' : 'Ghim lên thanh bên'),
          ],
        ),
      ),
      if (isPinned && canMoveUp)
        const PopupMenuItem<String>(
          value: 'up',
          child: Row(
            children: [
              Icon(Icons.arrow_upward_rounded, size: 16),
              SizedBox(width: 8),
              Text('Đưa lên trên'),
            ],
          ),
        ),
      if (isPinned && canMoveDown)
        const PopupMenuItem<String>(
          value: 'down',
          child: Row(
            children: [
              Icon(Icons.arrow_downward_rounded, size: 16),
              SizedBox(width: 8),
              Text('Đưa xuống dưới'),
            ],
          ),
        ),
      if (tool.id == 'apiMonitor' && Get.isRegistered<ApiMonitorService>())
        const PopupMenuItem<String>(
          value: 'standalone',
          child: Row(
            children: [
              Icon(Icons.open_in_new_rounded, size: 16),
              SizedBox(width: 8),
              Text('Mở cửa sổ riêng'),
            ],
          ),
        ),
      if (isMounted) ...[
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: 'close',
          child: Row(
            children: [
              Icon(Icons.close_rounded, size: 16),
              SizedBox(width: 8),
              Text('Đóng phiên'),
            ],
          ),
        ),
      ],
    ];

    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(position.dx, position.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: items,
    );

    if (action == null) return;
    switch (action) {
      case 'pin':
        await shell.togglePinTool(tool.id);
      case 'up':
        await shell.movePinnedTool(tool.id, -1);
      case 'down':
        await shell.movePinnedTool(tool.id, 1);
      case 'standalone':
        if (Get.isRegistered<ApiMonitorService>()) {
          await Get.find<ApiMonitorService>().openStandaloneWindow();
        }
      case 'close':
        shell.closeTool(tool.id);
    }
  }
}

class _RailSectionHeading extends StatelessWidget {
  const _RailSectionHeading({required this.title, this.centered = false});

  final String title;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(centered ? 4 : 14, 0, centered ? 4 : 10, 3),
      child: Text(
        title,
        textAlign: centered ? TextAlign.center : TextAlign.left,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppCyberTheme.dataTextStyle(
          size: 9.2,
          color: AppCyberTheme.textMuted.withValues(alpha: 0.78),
          weight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _RailTrailingQuickAction extends StatelessWidget {
  const _RailTrailingQuickAction({
    required this.isPinned,
    required this.isMounted,
    required this.onTogglePin,
    required this.onClose,
  });

  final bool isPinned;
  final bool isMounted;
  final VoidCallback onTogglePin;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!isPinned)
          Tooltip(
            message: 'Ghim lên thanh bên',
            child: InkWell(
              borderRadius: BorderRadius.circular(5),
              onTap: onTogglePin,
              child: const Padding(
                padding: EdgeInsets.all(3),
                child: Icon(Icons.push_pin_outlined, size: 13),
              ),
            ),
          ),
        if (isMounted)
          Tooltip(
            message: 'Đóng phiên',
            child: InkWell(
              borderRadius: BorderRadius.circular(5),
              onTap: onClose,
              child: const Padding(
                padding: EdgeInsets.all(3),
                child: Icon(Icons.close_rounded, size: 13),
              ),
            ),
          ),
      ],
    );
  }
}

class _RailItem extends StatefulWidget {
  const _RailItem({
    super.key,
    required this.expanded,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.fullLabel,
    required this.tooltip,
    required this.selected,
    required this.onTap,
    this.accentColor,
    this.showRunningDot = false,
    this.showOpenDot = false,
    this.trailingAction,
    this.onSecondaryTapDown,
  });

  final bool expanded;
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final String fullLabel;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;
  final Color? accentColor;
  final bool showRunningDot;
  final bool showOpenDot;
  final Widget? trailingAction;
  final GestureTapDownCallback? onSecondaryTapDown;

  @override
  State<_RailItem> createState() => _RailItemState();
}

class _RailItemState extends State<_RailItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final activeTint = widget.accentColor ?? palette.accent;
    final iconColor = widget.selected
        ? activeTint
        : (widget.accentColor ?? AppCyberTheme.textMuted);

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapDown: widget.onSecondaryTapDown,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: widget.expanded ? 8 : 5),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(
                  palette.isClay ? 16 : (palette.isGlass ? 12 : 10),
                ),
                onTap: widget.onTap,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: double.infinity,
                      padding: widget.expanded
                          ? const EdgeInsets.symmetric(
                              vertical: 7,
                              horizontal: 10,
                            )
                          : const EdgeInsets.symmetric(
                              vertical: 5,
                              horizontal: 3,
                            ),
                      decoration: palette.isClay
                          ? BoxDecoration(
                              gradient: widget.selected
                                  ? LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        Color.alphaBlend(
                                          activeTint.withValues(
                                            alpha: palette.isDark ? 0.2 : 0.12,
                                          ),
                                          palette.claySurfaceTop,
                                        ),
                                        Color.alphaBlend(
                                          activeTint.withValues(
                                            alpha: palette.isDark ? 0.14 : 0.08,
                                          ),
                                          palette.claySurfaceBottom,
                                        ),
                                      ],
                                    )
                                  : null,
                              color: widget.selected
                                  ? null
                                  : _hovered
                                  ? palette.panelStrong.withValues(alpha: 0.85)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: widget.selected
                                  ? buildClayBoxShadows(
                                      palette,
                                      active: true,
                                      compact: true,
                                    )
                                  : const [],
                            )
                          : (palette.isGlass
                              ? BoxDecoration(
                                  color: widget.selected
                                      ? Color.alphaBlend(
                                          activeTint.withValues(
                                            alpha: palette.isDark ? 0.22 : 0.14,
                                          ),
                                          palette.panelStrong,
                                        )
                                      : _hovered
                                      ? palette.panelStrong.withValues(
                                          alpha: 0.55,
                                        )
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: widget.selected
                                        ? activeTint.withValues(alpha: 0.55)
                                        : _hovered
                                        ? palette.glassRimTop.withValues(
                                            alpha: palette.isDark ? 0.22 : 0.75,
                                          )
                                        : Colors.transparent,
                                  ),
                                  boxShadow: widget.selected
                                      ? buildGlassBoxShadows(
                                          palette,
                                          active: true,
                                          compact: true,
                                        )
                                      : const [],
                                )
                              : BoxDecoration(
                                  color: widget.selected
                                      ? activeTint.withValues(alpha: 0.16)
                                      : _hovered
                                      ? palette.surfaceHighest.withValues(
                                          alpha: 0.55,
                                        )
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: widget.selected
                                        ? activeTint.withValues(alpha: 0.52)
                                        : Colors.transparent,
                                  ),
                                )),
                      child: widget.expanded
                          ? _buildExpandedContent(iconColor, activeTint)
                          : _buildCompactContent(iconColor, activeTint),
                    ),
                    if (widget.selected)
                      Positioned(
                        left: 1,
                        top: 7,
                        bottom: 7,
                        child: Container(
                          width: 3,
                          decoration: BoxDecoration(
                            color: activeTint,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIconWithBadge(Color iconColor, Color activeTint) {
    final palette = AppCyberTheme.palette;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(
          widget.selected ? widget.activeIcon : widget.icon,
          size: 19,
          color: iconColor,
        ),
        if (widget.showRunningDot)
          Positioned(
            right: -3,
            top: -2,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: palette.warning,
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppCyberTheme.panelBackgroundStrong,
                  width: 1.4,
                ),
              ),
            ),
          )
        else if (widget.showOpenDot)
          Positioned(
            right: -2,
            top: -1,
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: activeTint.withValues(alpha: 0.85),
                shape: BoxShape.circle,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildCompactContent(Color iconColor, Color activeTint) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildIconWithBadge(iconColor, activeTint),
        const SizedBox(height: 2),
        Text(
          widget.label,
          maxLines: 2,
          softWrap: true,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: AppCyberTheme.uiTextStyle(
            size: 10.2,
            height: 1.15,
            weight: widget.selected ? FontWeight.w700 : FontWeight.w600,
            color: widget.selected ? activeTint : AppCyberTheme.textMuted,
          ).copyWith(letterSpacing: 0),
        ),
      ],
    );
  }

  Widget _buildExpandedContent(Color iconColor, Color activeTint) {
    return Row(
      children: [
        const SizedBox(width: 2),
        _buildIconWithBadge(iconColor, activeTint),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            widget.fullLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppCyberTheme.uiTextStyle(
              size: 12.2,
              weight: widget.selected ? FontWeight.w700 : FontWeight.w600,
              color: widget.selected
                  ? AppCyberTheme.textPrimary
                  : AppCyberTheme.textMuted,
            ),
          ),
        ),
        if (widget.trailingAction != null && (_hovered || widget.selected)) ...[
          const SizedBox(width: 4),
          widget.trailingAction!,
        ],
      ],
    );
  }
}
