part of '../home_view.dart';

/// Unified global header spanning the top of the desktop shell.
///
/// Shows project context + sidebar toggles on the Projects workspace, or a
/// clean context breadcrumb with 1-click return when viewing Tools Hub, an
/// embedded tool, or full-frame Settings.
class _ShellTopBar extends GetView<HomeController> {
  const _ShellTopBar();

  @override
  Widget build(BuildContext context) {
    final shell = Get.find<AppShellController>();
    final palette = AppCyberTheme.palette;

    Widget buildTopBar() {
      final chrome = Get.isRegistered<WindowChromeService>()
          ? Get.find<WindowChromeService>()
          : null;
      final blur = AppCyberTheme.effectiveGlassBlurSigma * 0.85;
      final topBarBody = WindowDragArea(
        child: Container(
          key: const Key('shell-top-bar'),
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: palette.isClay
                ? palette.panel.withValues(alpha: 0.96)
                : (palette.isGlass
                    ? AppCyberTheme.glassPanelFill(palette)
                    : AppCyberTheme.panelBackgroundStrong.withValues(
                        alpha: 0.96,
                      )),
            border: palette.isClay
                ? null
                : Border(
                    bottom: BorderSide(
                      color: palette.isGlass
                          ? palette.glassRimTop.withValues(
                              alpha: (0.45 + 0.55 * AppCyberTheme.glassGloss)
                                  .clamp(0.0, 1.0),
                            )
                          : palette.line,
                    ),
                  ),
            boxShadow: palette.isClay
                ? [
                    BoxShadow(
                      color: palette.clayShadowDark.withValues(
                        alpha: palette.isDark ? 0.52 : 0.26,
                      ),
                      blurRadius: 18,
                      offset: const Offset(0, 5),
                    ),
                  ]
                : (palette.isGlass
                    ? buildGlassBoxShadows(palette, compact: true)
                    : const []),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final textScale =
                  MediaQuery.textScalerOf(context).scale(12) / 12;
              final chromeInset = chrome == null
                  ? 0.0
                  : (chrome.isMacOsChrome && !chrome.isFullScreen.value
                        ? kMacOsTrafficLightsWidth
                        : (chrome.isWindowsChrome
                              ? kWindowsCaptionControlsWidth
                              : 0.0));
              final width =
                  (constraints.maxWidth - chromeInset).clamp(0.0, 99999.0) /
                  textScale;
              final showProjectChip = width >= 980;
              final showBreadcrumb = width >= 940;
              final showStatusPill = width >= 860;
              final compactSearch = width < 680;
              final compactRelease = width < 760;

              return Row(
                children: [
                  const MacOsTrafficLightInset(),
                  // Brand badge
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => shell.showWorkspace(ShellWorkspace.projects),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8.5),
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: palette.isDark ? 0.24 : 0.45,
                          ),
                          width: 0.9,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF3B82F6).withValues(
                              alpha: palette.isDark ? 0.34 : 0.24,
                            ),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(7.8),
                        child: Image.asset(
                          'assets/images/amc_logo.png',
                          width: 30,
                          height: 30,
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.high,
                          errorBuilder: (_, _, _) => DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [palette.accent, palette.accentAlt],
                              ),
                            ),
                            child: const Center(
                              child: Icon(
                                Icons.rocket_launch_rounded,
                                size: 16,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'AMC',
                      style: AppCyberTheme.uiTextStyle(
                        size: 13.5,
                        weight: FontWeight.w800,
                        color: AppCyberTheme.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              // Toggle Left Project Sidebar (switches back to Projects if away)
              Obx(() {
                AppLocaleService.currentLanguage;
                final visible =
                    shell.workspace.value == ShellWorkspace.projects &&
                    shell.isProjectPanelVisible.value;
                return _TopBarToggleButton(
                  key: const Key('toggle-project-panel'),
                  icon: Icons.view_sidebar_outlined,
                  tooltip: visible
                      ? tr('shell.toggle_projects_hide')
                      : tr('shell.toggle_projects_show'),
                  active: visible,
                  onPressed: shell.toggleProjectPanel,
                );
              }),
              // Project pill (on Projects workspace) OR Context Breadcrumb
              Obx(() {
                final ws = shell.workspace.value;
                if (ws == ShellWorkspace.projects) {
                  if (!showProjectChip) return const SizedBox.shrink();
                  final project = controller.project.value;
                  if (project == null) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Tooltip(
                      message:
                          '${project.name}\n${project.path}\nBấm để chuyển nhanh dự án',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: shell.openPalette,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 230),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: (palette.isClay || palette.isGlass)
                                ? palette.panelStrong
                                : palette.surfaceHighest.withValues(
                                    alpha: 0.65,
                                  ),
                            borderRadius: BorderRadius.circular(
                              palette.controlRadius,
                            ),
                            border: palette.isClay
                                ? null
                                : Border.all(
                                    color: palette.isGlass
                                        ? palette.glassRimTop
                                        : palette.line,
                                  ),
                            boxShadow: palette.isClay
                                ? buildClayBoxShadows(palette, compact: true)
                                : const [],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.folder_outlined,
                                size: 14,
                                color: palette.accent,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  project.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppCyberTheme.uiTextStyle(
                                    size: 12,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (project.pubspecVersion != null) ...[
                                const SizedBox(width: 6),
                                Text(
                                  project.pubspecVersion!,
                                  style: AppCyberTheme.dataTextStyle(
                                    size: 10.4,
                                    color: AppCyberTheme.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }

                if (!showBreadcrumb) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: _TopBarContextBreadcrumb(shell: shell),
                );
              }),
              const SizedBox(width: 12),
              // Center global search / command palette bar
              Expanded(
                child: Align(
                  alignment: Alignment.center,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: _CommandPaletteBar(compact: compactSearch),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // Primary action + status + account + settings + options toggle
              _ReleaseWorkflowButton(compact: compactRelease),
              if (showStatusPill) ...[
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Obx(
                    () => _StatusPill(
                      label: controller.runner.status.value,
                      running: controller.runner.isBusy,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              const _AccountHud(),
              const SizedBox(width: 6),
              const AppSettingsButton(),
              const SizedBox(width: 6),
              Obx(() {
                AppLocaleService.currentLanguage;
                final visible =
                    shell.workspace.value == ShellWorkspace.projects &&
                    shell.isOptionsPanelVisible.value;
                return _TopBarToggleButton(
                  key: const Key('toggle-options-panel'),
                  icon: Icons.tune_outlined,
                  tooltip: visible
                      ? tr('shell.toggle_options_hide')
                      : tr('shell.toggle_options_show'),
                  active: visible,
                  onPressed: shell.toggleOptionsPanel,
                );
              }),
              const WindowsCaptionButtons(),
            ],
          );
        },
      ),
        ),
      );

      if (!palette.isGlass || blur <= 0.1) return topBarBody;
      return ClipRect(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: topBarBody,
        ),
      );
    }

    final chrome = Get.isRegistered<WindowChromeService>()
        ? Get.find<WindowChromeService>()
        : null;
    final localeService = Get.isRegistered<AppLocaleService>()
        ? Get.find<AppLocaleService>()
        : null;
    if ((palette.isGlass && Get.isRegistered<AppSettingsService>()) ||
        chrome != null ||
        localeService != null) {
      final settings = Get.isRegistered<AppSettingsService>()
          ? Get.find<AppSettingsService>()
          : null;
      return Obx(() {
        localeService?.language.value;
        if (palette.isGlass && settings != null) {
          settings.glassTransparency.value;
          settings.glassGloss.value;
          settings.glassBlur.value;
        }
        chrome?.isCustomChromeActive.value;
        chrome?.isFullScreen.value;
        return buildTopBar();
      });
    }
    return buildTopBar();
  }
}

class _TopBarContextBreadcrumb extends StatelessWidget {
  const _TopBarContextBreadcrumb({required this.shell});

  final AppShellController shell;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Obx(() {
      AppLocaleService.currentLanguage;
      final ws = shell.workspace.value;
      final activeId = shell.activeToolId.value;
      final String rootLabel;
      final String currentLabel;
      final IconData currentIcon;
      if (ws == ShellWorkspace.tools) {
        rootLabel = tr('shell.projects');
        currentLabel = tr('shell.tools_hub');
        currentIcon = Icons.grid_view_rounded;
      } else if (ws == ShellWorkspace.settings) {
        rootLabel = tr('common.settings');
        currentLabel = shell.settingsSection.value.label;
        currentIcon = Icons.settings_outlined;
      } else {
        final tool = activeId == null ? null : _findAppToolById(activeId);
        rootLabel = tr('shell.projects');
        currentLabel = tool?.title ?? tr('shell.tools');
        currentIcon = tool?.icon ?? Icons.widgets_outlined;
      }

      return Container(
        key: const Key('shell-top-breadcrumb'),
        constraints: const BoxConstraints(maxWidth: 280),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: (palette.isClay || palette.isGlass)
              ? palette.panelStrong
              : palette.surfaceHighest.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(palette.controlRadius),
          border: palette.isClay
              ? null
              : Border.all(
                  color: palette.isGlass ? palette.glassRimTop : palette.line,
                ),
          boxShadow: palette.isClay
              ? buildClayBoxShadows(palette, compact: true)
              : const [],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: tr('shell.back_to_projects_tooltip'),
              child: InkWell(
                key: const Key('breadcrumb-back-projects'),
                borderRadius: BorderRadius.circular(5),
                onTap: () => shell.showWorkspace(ShellWorkspace.projects),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.arrow_back_rounded,
                        size: 13,
                        color: AppCyberTheme.textMuted,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        rootLabel,
                        style: AppCyberTheme.uiTextStyle(
                          size: 11.5,
                          color: AppCyberTheme.textMuted,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Icon(
                Icons.chevron_right_rounded,
                size: 14,
                color: AppCyberTheme.textMuted,
              ),
            ),
            Icon(currentIcon, size: 13.5, color: palette.accent),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                currentLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppCyberTheme.uiTextStyle(
                  size: 11.8,
                  weight: FontWeight.w700,
                  color: AppCyberTheme.textPrimary,
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}

class _TopBarToggleButton extends StatelessWidget {
  const _TopBarToggleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(palette.controlRadius),
          onTap: onPressed,
          child: Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: (palette.isClay || palette.isGlass)
                  ? (active
                      ? Color.alphaBlend(
                          palette.accent.withValues(
                            alpha: palette.isDark ? 0.22 : 0.14,
                          ),
                          palette.panelStrong,
                        )
                      : palette.panelStrong)
                  : (active
                      ? palette.accent.withValues(alpha: 0.16)
                      : Colors.transparent),
              borderRadius: BorderRadius.circular(palette.controlRadius),
              border: palette.isClay
                  ? (active
                      ? Border.all(
                          color: palette.accent.withValues(alpha: 0.55),
                        )
                      : null)
                  : Border.all(
                      color: active
                          ? palette.accent.withValues(alpha: 0.55)
                          : (palette.isGlass
                              ? palette.glassRimTop.withValues(
                                  alpha: palette.isDark ? 0.26 : 0.82,
                                )
                              : palette.line.withValues(alpha: 0.7)),
                    ),
              boxShadow: palette.isClay
                  ? buildClayBoxShadows(
                      palette,
                      active: active,
                      compact: true,
                    )
                  : const [],
            ),
            child: Icon(
              icon,
              size: 17,
              color: active ? palette.accent : AppCyberTheme.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}
