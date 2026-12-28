part of 'app_settings_view.dart';

class _BatteryProgressSettingsCard extends StatelessWidget {
  const _BatteryProgressSettingsCard();

  @override
  Widget build(BuildContext context) {
    final settings = Get.find<AppSettingsService>();
    final theme = Get.find<ThemeService>();
    final pro = Get.isRegistered<ProSubscriptionService>()
        ? Get.find<ProSubscriptionService>()
        : null;

    return Obx(() {
      AppLocaleService.currentLanguage;
      final choice = theme.choice.value;
      final palette = AppCyberTheme.paletteFor(choice);
      final unlocked = pro?.hasProVisualAccess ?? false;
      final preference =
          pro?.previewBatteryStyle ?? settings.batteryProgressStyle.value;
      final effective = resolveEffectiveBatteryStyle(
        preference: preference,
        theme: choice,
        hasProVisualAccess: unlocked,
      );

      void select(BatteryProgressStyle style) {
        if (pro?.isPro ?? false) {
          unawaited(
            style == BatteryProgressStyle.auto
                ? settings.resetBatteryProgressStyle()
                : settings.setBatteryProgressStyle(style),
          );
        } else {
          pro?.setPreviewBatteryStyle(style);
        }
      }

      return _SettingsCard(
        title: tr('battery.title'),
        hintTooltip: tr('battery.hint'),
        child: Column(
          key: const Key('battery-progress-settings-card'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (unlocked)
              _BatteryProgressPreview(style: effective, palette: palette)
            else ...[
              Row(
                children: [
                  const ProBadge(compact: true, locked: true),
                  const SizedBox(width: 8),
                  Expanded(child: Text(tr('battery.locked'))),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.icon(
                  key: const Key('unlock-battery-progress'),
                  onPressed: () => unawaited(
                    showProPaywallDialog(context, previewBatteryProgress: true),
                  ),
                  icon: const Icon(Icons.workspace_premium_outlined, size: 16),
                  label: Text(tr('pro.unlock_cta')),
                ),
              ),
            ],
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                const gap = 8.0;
                final columns = (constraints.maxWidth / 175).floor().clamp(
                  1,
                  4,
                );
                final width =
                    (constraints.maxWidth - gap * (columns - 1)) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final style in BatteryProgressStyle.values)
                      SizedBox(
                        width: width,
                        child: _BatteryStyleTile(
                          style: style,
                          sampleStyle: resolveEffectiveBatteryStyle(
                            preference: style,
                            theme: choice,
                            hasProVisualAccess: true,
                          ),
                          palette: palette,
                          selected:
                              style == (unlocked ? preference : effective),
                          locked:
                              !unlocked &&
                              style != BatteryProgressStyle.classic,
                          onSelect: unlocked ? () => select(style) : null,
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      );
    });
  }
}

class _BatteryStyleTile extends StatelessWidget {
  const _BatteryStyleTile({
    required this.style,
    required this.sampleStyle,
    required this.palette,
    required this.selected,
    required this.locked,
    required this.onSelect,
  });

  final BatteryProgressStyle style;
  final BatteryProgressStyle sampleStyle;
  final AppPalette palette;
  final bool selected;
  final bool locked;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(9);
    return Semantics(
      selected: selected,
      enabled: onSelect != null,
      label: locked ? tr('battery.locked_style', {'style': style.label}) : null,
      child: Material(
        color: selected ? palette.accentSoft : palette.panelStrong,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: selected ? palette.accentBorder : palette.line,
          ),
        ),
        child: InkWell(
          key: Key('battery-style-${style.name}'),
          onTap: onSelect,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(style.icon, size: 16, color: palette.accent),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        style.label,
                        style: AppCyberTheme.uiTextStyle(
                          size: 12,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (locked)
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 13,
                        color: palette.textMuted,
                      )
                    else if (selected)
                      Icon(
                        Icons.check_circle_outline_rounded,
                        size: 14,
                        color: palette.accent,
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                CustomPaint(
                  painter: BatteryProgressPainter(
                    style: sampleStyle,
                    palette: palette,
                    status: BatteryProgressStatus.running,
                    progress: 0.68,
                  ),
                  child: const SizedBox(width: double.infinity, height: 17),
                ),
                const SizedBox(height: 5),
                Text(
                  style.description,
                  style: AppCyberTheme.uiTextStyle(
                    size: 11,
                    color: palette.textMuted,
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

class _BatteryProgressPreview extends StatefulWidget {
  const _BatteryProgressPreview({required this.style, required this.palette});

  final BatteryProgressStyle style;
  final AppPalette palette;

  @override
  State<_BatteryProgressPreview> createState() =>
      _BatteryProgressPreviewState();
}

class _BatteryProgressPreviewState extends State<_BatteryProgressPreview> {
  BatteryProgressStatus _status = BatteryProgressStatus.idle;
  double _progress = 0;

  void _setStatus(BatteryProgressStatus status) {
    setState(() {
      _progress = switch (status) {
        BatteryProgressStatus.running when _progress == 0 || _progress == 1 =>
          0.68,
        BatteryProgressStatus.failed when _progress == 0 => 0.54,
        BatteryProgressStatus.completed => 1,
        BatteryProgressStatus.idle => 0,
        _ => _progress,
      };
      _status = status;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final accent = _status.accent(palette);
    final percent = '${(_progress * 100).round()}%';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.base.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.line),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('battery.effective_style', {'style': widget.style.label}),
              style: AppCyberTheme.uiTextStyle(
                size: 11,
                color: palette.textMuted,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(_status.icon, size: 22, color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _status.label,
                    style: AppCyberTheme.uiTextStyle(
                      size: 12,
                      color: accent,
                      weight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  percent,
                  style: AppCyberTheme.dataTextStyle(
                    size: 11,
                    color: accent,
                    weight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            BatteryProgressTrack(
              paintKey: const Key('battery-settings-preview-track'),
              style: widget.style,
              palette: palette,
              status: _status,
              progress: _progress,
            ),
            Slider(
              key: const Key('battery-preview-slider'),
              value: _progress,
              label: percent,
              divisions: 100,
              semanticFormatterCallback: (value) => tr(
                'battery.preview_percent',
                {'percent': (value * 100).round()},
              ),
              onChanged: (value) => setState(() {
                _progress = value;
                if (_status == BatteryProgressStatus.idle ||
                    _status == BatteryProgressStatus.completed) {
                  _status = BatteryProgressStatus.running;
                }
              }),
            ),
            Wrap(
              spacing: 7,
              runSpacing: 6,
              children: [
                for (final status in BatteryProgressStatus.values)
                  ChoiceChip(
                    key: Key('battery-preview-${status.name}'),
                    label: Text(status.label),
                    selected: _status == status,
                    onSelected: (_) => _setStatus(status),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
