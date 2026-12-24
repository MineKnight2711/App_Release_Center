part of '../home_view.dart';

/// Right-hand collapsible inspector panel hosting the 6 project/app option tabs.
///
/// Each tab implementation lives in its own focused file under
/// `home_widgets/options/` to keep every section small, scannable, and easy to
/// maintain.
class _OptionsPanel extends StatefulWidget {
  const _OptionsPanel();

  @override
  State<_OptionsPanel> createState() => _OptionsPanelState();
}

class _OptionsPanelState extends State<_OptionsPanel>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late final Worker _shellTabWorker;

  AppShellController get shell => Get.find<AppShellController>();

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: ShellOptionsTab.values.length,
      vsync: this,
      initialIndex: shell.optionsTab.value.index,
    );
    _tabs.addListener(_publishTabToShell);
    _shellTabWorker = ever<ShellOptionsTab>(
      shell.optionsTab,
      _adoptTabFromShell,
    );
  }

  @override
  void dispose() {
    _shellTabWorker.dispose();
    _tabs.removeListener(_publishTabToShell);
    _tabs.dispose();
    super.dispose();
  }

  /// Keeps the shell in step when the user clicks a tab button directly, so the
  /// palette's "Go to" entries and the tab strip never disagree.
  void _publishTabToShell() {
    if (_tabs.indexIsChanging) return;
    shell.showOptionsTab(ShellOptionsTab.values[_tabs.index]);
  }

  void _adoptTabFromShell(ShellOptionsTab tab) {
    if (!mounted || _tabs.index == tab.index) return;
    _tabs.animateTo(tab.index);
  }

  @override
  Widget build(BuildContext context) {
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _PanelTitle(
                  icon: Icons.tune_outlined,
                  title: tr('options.title'),
                ),
              ),
              Tooltip(
                message: tr('shell.toggle_options_hide'),
                child: IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => shell.setOptionsPanelVisible(false),
                  icon: const Icon(Icons.chevron_right_rounded, size: 18),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _OptionsTabSelector(controller: _tabs),
          const SizedBox(height: 10),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: const [
                _OptionsTabShell(child: _ReleaseOptions()),
                _OptionsTabShell(child: _CiCdSetupOptions()),
                _OptionsTabShell(child: _ResourceOptions()),
                _OptionsTabShell(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _TelegramReleaseOptions(),
                      SizedBox(height: 10),
                      _InstallerTelegramOptions(),
                    ],
                  ),
                ),
                _OptionsTabShell(child: _NotificationOptions()),
                _OptionsTabShell(child: _RemoteControlOptions()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

extension _OptionsTabMeta on ShellOptionsTab {
  IconData get icon {
    return switch (this) {
      ShellOptionsTab.release => Icons.rocket_launch_outlined,
      ShellOptionsTab.setup => Icons.construction_outlined,
      ShellOptionsTab.resources => Icons.inventory_2_outlined,
      ShellOptionsTab.telegram => Icons.send_outlined,
      ShellOptionsTab.push => Icons.notifications_active_outlined,
      ShellOptionsTab.remote => Icons.settings_remote_outlined,
    };
  }

  String get label {
    return switch (this) {
      ShellOptionsTab.release => tr('options.tab_release'),
      ShellOptionsTab.setup => tr('options.tab_setup'),
      ShellOptionsTab.resources => tr('options.tab_resources'),
      ShellOptionsTab.telegram => tr('options.tab_telegram'),
      ShellOptionsTab.push => tr('options.tab_notifications'),
      ShellOptionsTab.remote => tr('options.tab_remote'),
    };
  }
}

class _OptionsTabSelector extends StatefulWidget {
  const _OptionsTabSelector({required this.controller});

  final TabController controller;

  @override
  State<_OptionsTabSelector> createState() => _OptionsTabSelectorState();
}

class _OptionsTabSelectorState extends State<_OptionsTabSelector> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handleTabChange);
  }

  @override
  void didUpdateWidget(covariant _OptionsTabSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_handleTabChange);
    widget.controller.addListener(_handleTabChange);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleTabChange);
    super.dispose();
  }

  void _handleTabChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final selectedIndex = widget.controller.index;
    const spacing = 5.0;
    final rows = <Widget>[];
    final tabs = ShellOptionsTab.values;

    for (var index = 0; index < tabs.length; index += 2) {
      final first = tabs[index];
      final second = index + 1 < tabs.length ? tabs[index + 1] : null;
      rows.add(
        Row(
          children: [
            Expanded(
              child: _OptionsTabButton(
                tab: first,
                selected: selectedIndex == first.index,
                onTap: _select,
              ),
            ),
            if (second != null) ...[
              const SizedBox(width: spacing),
              Expanded(
                child: _OptionsTabButton(
                  tab: second,
                  selected: selectedIndex == second.index,
                  onTap: _select,
                ),
              ),
            ] else ...[
              const SizedBox(width: spacing),
              const Expanded(child: SizedBox.shrink()),
            ],
          ],
        ),
      );
      if (index + 2 < tabs.length) {
        rows.add(const SizedBox(height: spacing));
      }
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppCyberTheme.panelBackgroundStrong.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppCyberTheme.palette.cardBorder),
      ),
      child: Column(children: rows),
    );
  }

  void _select(ShellOptionsTab tab) => widget.controller.animateTo(tab.index);
}

class _OptionsTabButton extends StatelessWidget {
  const _OptionsTabButton({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final ShellOptionsTab tab;
  final bool selected;
  final ValueChanged<ShellOptionsTab> onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final radius = (palette.isClay || palette.isGlass)
        ? palette.controlRadius
        : 7.0;
    final borderColor = selected
        ? (palette.isClay
            ? palette.accent.withValues(alpha: 0.35)
            : (palette.isGlass
                ? palette.accent.withValues(alpha: 0.55)
                : AppCyberTheme.electricBlue.withValues(alpha: 0.65)))
        : Colors.transparent;
    final backgroundColor = selected
        ? ((palette.isClay || palette.isGlass)
            ? palette.panelStrong
            : AppCyberTheme.electricBlue.withValues(alpha: 0.16))
        : Colors.transparent;
    final foregroundColor = selected
        ? AppCyberTheme.electricBlue
        : AppCyberTheme.textMuted;

    return Tooltip(
      message: tab.label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('options-tab-${tab.name}'),
          borderRadius: BorderRadius.circular(radius),
          onTap: () => onTap(tab),
          child: AnimatedContainer(
            height: 34,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: borderColor),
              boxShadow: selected && palette.hasGlow
                  ? [
                      BoxShadow(
                        color: AppCyberTheme.electricBlue.withValues(
                          alpha: 0.16,
                        ),
                        blurRadius: 10,
                        spreadRadius: -4,
                      ),
                    ]
                  : (selected && palette.isClay
                      ? buildClayBoxShadows(
                          palette,
                          active: true,
                          compact: true,
                        )
                      : (selected && palette.isGlass
                          ? buildGlassBoxShadows(
                              palette,
                              active: true,
                              compact: true,
                            )
                          : const [])),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(tab.icon, size: 15, color: foregroundColor),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    tab.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.uiTextStyle(
                      size: 11.6,
                      color: foregroundColor,
                      weight: selected ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OptionsTabShell extends StatelessWidget {
  const _OptionsTabShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.only(right: 2, bottom: 2),
      child: child,
    );
  }
}

/// Shared collapsible section header used across option cards (Gemini AI,
/// Notification Server, etc.) to keep accordion chrome consistent.
class _OptionsAccordionHeader extends StatelessWidget {
  const _OptionsAccordionHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.expanded,
    required this.onToggle,
    this.statusIcon,
    this.statusLabel,
    this.statusHighlighted = false,
  });

  final IconData icon;
  final String title;
  final bool expanded;
  final VoidCallback onToggle;
  final IconData? statusIcon;
  final String? statusLabel;
  final bool statusHighlighted;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Icon(
              expanded
                  ? Icons.expand_more_rounded
                  : Icons.chevron_right_rounded,
              size: 18,
              color: AppCyberTheme.textMuted,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _PanelTitle(icon: icon, title: title),
            ),
            if (statusLabel != null)
              _MetaChip(
                icon: statusIcon ?? Icons.info_outline,
                label: statusLabel!,
                highlighted: statusHighlighted,
              ),
          ],
        ),
      ),
    );
  }
}

class _YesNoPromptActions extends GetView<HomeController> {
  const _YesNoPromptActions({required this.prompt});

  final String prompt;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            prompt,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: AppCyberTheme.dataTextStyle(
              size: 11.2,
              color: AppCyberTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => controller.sendYesNoInput(false),
                  icon: const Icon(Icons.close_outlined),
                  label: const Text('Không'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => controller.sendYesNoInput(true),
                  icon: const Icon(Icons.check_circle_outline),
                  label: const Text('Có'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
