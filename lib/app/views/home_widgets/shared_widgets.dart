part of '../home_view.dart';

class GlobalCommandProgress extends StatelessWidget {
  const GlobalCommandProgress({
    super.key,
    required this.runner,
    this.secondaryRunner,
    this.onTapSecondary,
    this.onStopSecondary,
  });

  final ReleaseRunnerService runner;
  final ReleaseRunnerService? secondaryRunner;
  final VoidCallback? onTapSecondary;
  final VoidCallback? onStopSecondary;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Obx(() {
        final pro = Get.isRegistered<ProSubscriptionService>()
            ? Get.find<ProSubscriptionService>()
            : null;
        final settings = Get.isRegistered<AppSettingsService>()
            ? Get.find<AppSettingsService>()
            : null;
        final theme = Get.isRegistered<ThemeService>()
            ? Get.find<ThemeService>().choice.value
            : AppCyberTheme.activeChoice;
        final palette = AppCyberTheme.paletteFor(theme);
        final hasProAccess = hasProVisualAccessForCurrentUser();
        final style = resolveEffectiveBatteryStyle(
          preference:
              pro?.previewBatteryStyle ??
              settings?.batteryProgressStyle.value ??
              BatteryProgressStyle.auto,
          theme: theme,
          hasProVisualAccess: hasProAccess,
        );

        final actualProgress = runner.overallProgress.value.clamp(0.0, 1.0);
        final runState = runner.runState.value;
        final isRunning =
            runner.isWorkflowRunning.value || runner.isRunning.value;
        // The trial provides a sample when the dock has no live command status.
        final isSample =
            (pro?.previewShowsBatterySample ?? false) &&
            !isRunning &&
            runState == ReleaseRunnerState.idle;
        final status = switch (runState) {
          _ when isRunning || isSample => BatteryProgressStatus.running,
          ReleaseRunnerState.failed => BatteryProgressStatus.failed,
          _ when actualProgress >= 1 => BatteryProgressStatus.completed,
          _ => BatteryProgressStatus.idle,
        };
        final progress = isSample ? 0.68 : actualProgress;
        final label = isSample
            ? tr('battery.preview_label')
            : runner.overallProgressLabel.value;
        final steps = runner.workflowTotalSteps.value;
        final step = runner.workflowStep.value;
        final stepText = isSample
            ? tr('battery.sample')
            : steps > 0
            ? tr('battery.step', {'step': step, 'total': steps})
            : tr('battery.ready');
        final percent = '${(progress * 100).round()}%';
        final accent = status.accent(palette);
        final secondary = secondaryRunner;
        final secondaryRunning =
            secondary != null &&
            (secondary.isRunning.value || secondary.isWorkflowRunning.value);

        if (palette.isGlass && settings != null) {
          settings.glassTransparency.value;
          settings.glassBlur.value;
        }
        final blur = AppCyberTheme.effectiveGlassBlurSigma * 0.85;
        final dock = Semantics(
          container: true,
          label: label,
          value: percent,
          child: Container(
            key: const Key('global-command-progress'),
            constraints: const BoxConstraints(minHeight: 58),
            padding: const EdgeInsets.fromLTRB(16, 7, 16, 8),
            decoration: BoxDecoration(
              color: palette.isGlass
                  ? AppCyberTheme.glassPanelFill(palette)
                  : (palette.isClay ? palette.panel : palette.panelStrong)
                        .withValues(alpha: 0.96),
              border: Border(
                top: BorderSide(
                  color:
                      palette.isGlass && status != BatteryProgressStatus.running
                      ? palette.glassRimTop.withValues(
                          alpha: palette.isDark ? 0.28 : 0.82,
                        )
                      : accent.withValues(alpha: palette.hasGlow ? 0.5 : 0.28),
                ),
              ),
              boxShadow: [
                if (palette.hasGlow && status == BatteryProgressStatus.running)
                  BoxShadow(
                    color: accent.withValues(alpha: 0.16),
                    blurRadius: 18,
                    offset: const Offset(0, -4),
                  ),
                if (palette.isClay)
                  BoxShadow(
                    color: palette.clayShadowDark,
                    blurRadius: 14,
                    spreadRadius: -4,
                    offset: const Offset(0, -4),
                  ),
              ],
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 440;
                return Row(
                  children: [
                    _CommandBatteryIcon(
                      status: status,
                      style: style,
                      palette: palette,
                    ),
                    SizedBox(width: compact ? 8 : 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          LayoutBuilder(
                            builder: (context, constraints) => Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    label,
                                    key: const Key(
                                      'global-command-progress-label',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppCyberTheme.dataTextStyle(
                                      size: 10.6,
                                      color:
                                          status ==
                                              BatteryProgressStatus.running
                                          ? palette.textPrimary
                                          : palette.textMuted,
                                      weight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: constraints.maxWidth * 0.6,
                                  ),
                                  child: Text(
                                    '$stepText  |  $percent',
                                    key: const Key(
                                      'global-command-progress-value',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppCyberTheme.dataTextStyle(
                                      size: 10.2,
                                      color: accent,
                                      weight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 5),
                          BatteryProgressTrack(
                            paintKey: const Key('global-command-battery-track'),
                            style: style,
                            palette: palette,
                            status: status,
                            progress: progress,
                            animateProgress: !isSample,
                          ),
                        ],
                      ),
                    ),
                    if (secondaryRunning)
                      Padding(
                        padding: EdgeInsets.only(left: compact ? 6 : 12),
                        child: _buildSecondaryPill(context, palette, compact),
                      ),
                  ],
                );
              },
            ),
          ),
        );

        if (!palette.isGlass || blur <= 0.1) return dock;
        return ClipRect(
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
            child: dock,
          ),
        );
      }),
    );
  }

  Widget _buildSecondaryPill(
    BuildContext context,
    AppPalette palette,
    bool compact,
  ) {
    final label = trBi('ARF iOS · Đang chạy', 'ARF iOS · Running');
    return Material(
      color: Colors.transparent,
      child: Tooltip(
        message: label,
        child: InkWell(
          key: const Key('global-parallel-arf-pill'),
          borderRadius: BorderRadius.circular(8),
          onTap: onTapSecondary,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 6 : 10,
              vertical: 5,
            ),
            decoration: BoxDecoration(
              color: palette.info.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.info.withValues(alpha: 0.45)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 12,
                  child: MediaQuery.disableAnimationsOf(context)
                      ? Icon(Icons.sync_rounded, size: 12, color: palette.info)
                      : CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.info,
                        ),
                ),
                if (!compact) ...[
                  const SizedBox(width: 7),
                  Text(
                    label,
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.4,
                      color: palette.info,
                      weight: FontWeight.w800,
                    ),
                  ),
                ],
                if (onStopSecondary != null) ...[
                  const SizedBox(width: 6),
                  InkWell(
                    onTap: onStopSecondary,
                    borderRadius: BorderRadius.circular(999),
                    child: Icon(
                      Icons.stop_circle_outlined,
                      size: 15,
                      color: palette.info,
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
}

class _CommandBatteryIcon extends StatelessWidget {
  const _CommandBatteryIcon({
    required this.status,
    required this.style,
    required this.palette,
  });

  final BatteryProgressStatus status;
  final BatteryProgressStyle style;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    final accent = status.accent(palette);
    final clay = style == BatteryProgressStyle.claySculpted;
    final glass =
        style == BatteryProgressStyle.liquidWave ||
        style == BatteryProgressStyle.hyperCharge;
    final plasma =
        style == BatteryProgressStyle.electricCharge ||
        style == BatteryProgressStyle.hyperCharge;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: clay ? palette.panelStrong : accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(clay || glass ? 10 : 6),
        border: Border.all(
          color: clay ? palette.line : accent.withValues(alpha: 0.45),
        ),
        boxShadow: [
          if (clay)
            BoxShadow(
              color: palette.isClay ? palette.clayShadowDark : Colors.black26,
              offset: const Offset(0, 3),
              blurRadius: 7,
            ),
          if (plasma && status == BatteryProgressStatus.running)
            BoxShadow(color: accent.withValues(alpha: 0.32), blurRadius: 12),
        ],
      ),
      child: SizedBox.square(
        dimension: 34,
        child: Icon(status.icon, size: 20, color: accent),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child, this.padding = const EdgeInsets.all(14)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    // No BackdropFilter here: panels sit on a static backdrop and the console
    // panels are opaque, yet the blur re-ran over every panel on every frame.
    // On a 240 Hz Windows laptop that kept the GPU near 90%. The boundary
    // stops one panel's repaint from re-recording the other two.
    if (palette.isGlass) {
      Widget buildGlassPanel() {
        final blur = AppCyberTheme.effectiveGlassBlurSigma;
        final gloss = AppCyberTheme.glassGloss;
        final baseFill = AppCyberTheme.glassPanelFill(palette);
        final topTint = Color.alphaBlend(
          palette.glassSheen.withValues(
            alpha: ((palette.isDark ? 0.14 : 0.42) * gloss).clamp(0.0, 0.55),
          ),
          baseFill,
        );
        final fillBox = DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [topTint, baseFill],
            ),
          ),
        );
        return RepaintBoundary(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(palette.panelRadius),
              boxShadow: buildGlassBoxShadows(palette),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(palette.panelRadius),
              child: Material(
                type: MaterialType.transparency,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: blur > 0.1
                            ? BackdropFilter(
                                filter: ui.ImageFilter.blur(
                                  sigmaX: blur,
                                  sigmaY: blur,
                                ),
                                child: fillBox,
                              )
                            : fillBox,
                      ),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: GlassEdgePainter(
                            radius: palette.panelRadius,
                            rimTop: palette.glassRimTop,
                            rimBottom: palette.glassRimBottom,
                            sheenColor: palette.glassSheen,
                            accentTint: palette.accent,
                            includeSheen: true,
                            gloss: gloss,
                          ),
                        ),
                      ),
                    ),
                    Padding(padding: padding, child: child),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      if (Get.isRegistered<AppSettingsService>()) {
        final settings = Get.find<AppSettingsService>();
        return Obx(() {
          // Subscribe to live glass sliders for instant 60 FPS updates.
          settings.glassTransparency.value;
          settings.glassGloss.value;
          settings.glassBlur.value;
          return buildGlassPanel();
        });
      }
      return buildGlassPanel();
    }

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: AppCyberTheme.panelDecoration(),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(palette.panelRadius),
          child: Material(
            type: MaterialType.transparency,
            child: Stack(
              children: [
                if (palette.hasScanlines)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          palette.panelRadius,
                        ),
                        child: CustomPaint(
                          painter: _ScanlinePainter(
                            color: palette.accent.withValues(alpha: 0.08),
                            spacing: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (palette.hasCornerBrackets)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _CornerBracketPainter(
                          color: palette.accent.withValues(alpha: 0.55),
                          inset: 5,
                          bracketLength: 10,
                        ),
                      ),
                    ),
                  ),
                Padding(padding: padding, child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HudCardShell extends StatelessWidget {
  const _HudCardShell({
    required this.child,
    this.active = false,
    bool? pulse,
    this.padding = const EdgeInsets.all(11),
  }) : pulse = pulse ?? active;

  final Widget child;
  final bool active;

  /// Whether an active card also pulses. Pass false for states that can last
  /// all session, such as a selection: a pulse repaints every vsync.
  final bool pulse;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final palette = AppCyberTheme.palette;

    Widget buildCard() {
      return _PulseGlow(
        enabled: active && pulse && palette.pulseOnActive && !reduceMotion,
        child: AnimatedContainer(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          decoration: AppCyberTheme.gridShellDecoration(active: active),
          child: Stack(
            children: [
              if (palette.hasScanlines)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(palette.cardRadius),
                      child: CustomPaint(
                        painter: _ScanlinePainter(
                          color: palette.accent.withValues(alpha: 0.1),
                          spacing: 11,
                        ),
                      ),
                    ),
                  ),
                ),
              if (palette.hasCornerBrackets)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _CornerBracketPainter(
                        color: palette.accent.withValues(alpha: 0.75),
                        inset: 4,
                        bracketLength: 8,
                      ),
                    ),
                  ),
                ),
              if (palette.isClay)
                Positioned.fill(
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: ClayInnerRimPainter(
                          radius: palette.cardRadius,
                          highlightColor: palette.clayInnerHighlight,
                          shadowColor: palette.clayInnerShadow,
                          depth: 0.85,
                        ),
                      ),
                    ),
                  ),
                ),
              if (palette.isGlass)
                Positioned.fill(
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: GlassEdgePainter(
                          radius: palette.cardRadius,
                          rimTop: active
                              ? palette.accent.withValues(alpha: 0.78)
                              : palette.glassRimTop,
                          rimBottom: palette.glassRimBottom,
                          sheenColor: palette.glassSheen,
                          accentTint: active ? palette.accent : null,
                          includeSheen: AppCyberTheme.glassGloss > 0.25,
                          strokeWidth: 1.0,
                          gloss: AppCyberTheme.glassGloss * 0.85,
                        ),
                      ),
                    ),
                  ),
                ),
              Material(
                type: MaterialType.transparency,
                child: Padding(padding: padding, child: child),
              ),
            ],
          ),
        ),
      );
    }

    if (palette.isGlass && Get.isRegistered<AppSettingsService>()) {
      final settings = Get.find<AppSettingsService>();
      return Obx(() {
        settings.glassTransparency.value;
        settings.glassGloss.value;
        return buildCard();
      });
    }
    return buildCard();
  }
}

class _PanelTitle extends StatelessWidget {
  const _PanelTitle({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    if (palette.isProBasic) {
      return Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          letterSpacing: -0.1,
          fontWeight: FontWeight.w600,
          color: palette.textPrimary,
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 17,
          color: palette.hasGlow ? palette.accent : palette.accent,
        ),
        const SizedBox(width: 8),
        // Titles are translated, so their width is not fixed; let a long one
        // ellipsize rather than overflow its panel.
        Flexible(
          child: Text(
            title.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              letterSpacing: 0.75,
              fontWeight: FontWeight.w800,
              color: palette.hasGlow
                  ? palette.accent.withValues(alpha: 0.95)
                  : palette.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.running});

  final String label;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final borderColor = palette.hasGlow
        ? (running
              ? palette.accentAlt.withValues(alpha: 0.72)
              : palette.accent.withValues(alpha: 0.45))
        : (running ? palette.successBorder : palette.line);
    final backgroundColor = palette.hasGlow
        ? (running
              ? palette.accentAlt.withValues(alpha: 0.14)
              : palette.panelStrong.withValues(alpha: 0.85))
        : (running ? palette.successSoft : palette.panelStrong);
    final signalColor = running
        ? palette.success
        : (palette.hasGlow
              ? palette.accent.withValues(alpha: 0.9)
              : palette.textMuted);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
        border: palette.isClay && !running
            ? null
            : Border.all(
                color: palette.isGlass && !running
                    ? palette.glassRimTop
                    : borderColor,
              ),
        boxShadow: palette.hasGlow
            ? [
                BoxShadow(
                  color:
                      (running
                              ? palette.accentAlt
                              : palette.accent)
                          .withValues(alpha: 0.22),
                  blurRadius: 12,
                  spreadRadius: -4,
                ),
              ]
            : (palette.isClay
                ? buildClayBoxShadows(
                    palette,
                    active: running,
                    compact: true,
                  )
                : (palette.isGlass
                    ? buildGlassBoxShadows(
                        palette,
                        active: running,
                        compact: true,
                      )
                    : const [])),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (running)
              RepaintBoundary(
                child: SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation(
                      AppCyberTheme.neonGreen.withValues(alpha: 0.95),
                    ),
                  ),
                ),
              )
            else
              Icon(Icons.circle, size: 9, color: signalColor),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppCyberTheme.uiTextStyle(
                  size: 11.8,
                  color: AppCyberTheme.textPrimary,
                  weight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    required this.icon,
    required this.label,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final backgroundColor = highlighted
        ? (palette.hasGlow
              ? palette.accent.withValues(alpha: 0.16)
              : palette.accentSoft)
        : (palette.hasGlow
              ? palette.panelStrong.withValues(alpha: 0.86)
              : (palette.isDark
                    ? palette.surfaceHighest.withValues(alpha: 0.65)
                    : const Color(0xFFF3F5F8)));
    final borderColor = highlighted
        ? (palette.hasGlow
              ? palette.accent.withValues(alpha: 0.9)
              : palette.accentBorder)
        : (palette.hasGlow
              ? palette.accent.withValues(alpha: 0.35)
              : palette.line);
    final iconColor = highlighted
        ? (palette.hasGlow ? palette.accentAlt : palette.accentBorder)
        : (palette.hasGlow ? palette.accent : palette.textMuted);
    final textColor = highlighted
        ? palette.textPrimary
        : palette.textMuted;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: highlighted ? 10 : 8,
        vertical: highlighted ? 5.5 : 4.5,
      ),
      decoration: BoxDecoration(
        color: (palette.isClay || palette.isGlass) && !highlighted
            ? palette.panelStrong
            : backgroundColor,
        borderRadius: BorderRadius.circular(
          palette.isClay ? 11 : (palette.isGlass ? 9 : 6),
        ),
        border: palette.isClay && !highlighted
            ? null
            : Border.all(
                color: palette.isGlass && !highlighted
                    ? palette.glassRimTop.withValues(
                        alpha: palette.isDark ? 0.24 : 0.8,
                      )
                    : borderColor,
              ),
        boxShadow: highlighted && palette.hasGlow
            ? [
                BoxShadow(
                  color: palette.accent.withValues(alpha: 0.3),
                  blurRadius: 14,
                  spreadRadius: -3,
                ),
              ]
            : (palette.isClay
                ? [
                    BoxShadow(
                      color: palette.clayShadowDark.withValues(
                        alpha: palette.isDark ? 0.4 : 0.22,
                      ),
                      blurRadius: 7,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : const []),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13.5, color: iconColor),
          const SizedBox(width: 5.5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppCyberTheme.uiTextStyle(
                size: 11.2,
                color: textColor,
                weight: highlighted ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Command output, one row per line, built only for the rows on screen.
///
/// Logs used to be a single [SelectableText] of every line joined together,
/// so each chunk of output re-laid out the whole log. Near the runner's
/// 1500-line cap a long build spent most of every frame on text layout, and
/// got slower the longer it ran. The list is reversed so it stays on the
/// newest line without a scroll animation per chunk, and shrink-wraps so a
/// short log still reads from the top.
class _LogLines extends StatelessWidget {
  const _LogLines({
    required this.lines,
    required this.style,
    this.padding = EdgeInsets.zero,
    this.emptyLabel = 'Chưa có output.',
    this.emptyStyle,
    this.filterQuery = '',
  });

  final List<String> lines;
  final TextStyle style;
  final EdgeInsets padding;
  final String emptyLabel;
  final TextStyle? emptyStyle;
  final String filterQuery;

  @override
  Widget build(BuildContext context) {
    final trimmedFilter = filterQuery.trim().toLowerCase();
    final visibleLines = trimmedFilter.isEmpty
        ? lines
        : lines
              .where((line) => line.toLowerCase().contains(trimmedFilter))
              .toList(growable: false);

    if (visibleLines.isEmpty) {
      return Padding(
        padding: padding,
        child: Text(
          trimmedFilter.isEmpty
              ? emptyLabel
              : 'Không có dòng log nào khớp "$filterQuery".',
          style: emptyStyle ?? style,
        ),
      );
    }
    return SelectionArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ListView.builder(
          reverse: true,
          shrinkWrap: true,
          padding: padding,
          itemCount: visibleLines.length,
          itemBuilder: (context, index) {
            final line = visibleLines[visibleLines.length - 1 - index];
            final lineStyle = _semanticLogStyle(line, style);
            return Text(line, style: lineStyle);
          },
        ),
      ),
    );
  }

  TextStyle _semanticLogStyle(String line, TextStyle base) {
    final lower = line.toLowerCase();
    final palette = AppCyberTheme.palette;
    if (lower.contains('[error]') ||
        lower.startsWith('error:') ||
        lower.contains('exception:') ||
        lower.contains('failed') ||
        lower.contains('lỗi:')) {
      return base.copyWith(color: palette.danger, fontWeight: FontWeight.w600);
    }
    if (lower.contains('[warn]') ||
        lower.startsWith('warning:') ||
        lower.contains('cảnh báo:')) {
      return base.copyWith(color: palette.warning);
    }
    if (lower.contains('✓') ||
        lower.contains('[ok]') ||
        lower.contains('thành công') ||
        lower.contains('hoàn tất') ||
        lower.contains('succeeded')) {
      return base.copyWith(color: palette.success);
    }
    if (line.startsWith(r'$ ') ||
        line.startsWith('> ') ||
        lower.startsWith('[cmd]')) {
      return base.copyWith(color: palette.info, fontWeight: FontWeight.w600);
    }
    return base;
  }
}

class _PanelSplitter extends StatefulWidget {
  const _PanelSplitter({
    super.key,
    required this.axis,
    required this.onDelta,
    this.onDoubleTap,
  });

  final Axis axis;
  final ValueChanged<double> onDelta;
  final VoidCallback? onDoubleTap;

  @override
  State<_PanelSplitter> createState() => _PanelSplitterState();
}

class _PanelSplitterState extends State<_PanelSplitter> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isHorizontal = widget.axis == Axis.horizontal;
    final cursor = isHorizontal
        ? SystemMouseCursors.resizeColumn
        : SystemMouseCursors.resizeRow;
    final palette = AppCyberTheme.palette;
    final barLength = _hovered ? 64.0 : 44.0;
    final barThickness = palette.isClay
        ? (_hovered ? 5.0 : 4.0)
        : (_hovered ? 3.0 : 2.0);

    return MouseRegion(
      cursor: cursor,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onDoubleTap: widget.onDoubleTap,
        onHorizontalDragUpdate: isHorizontal
            ? (details) => widget.onDelta(details.delta.dx)
            : null,
        onVerticalDragUpdate: !isHorizontal
            ? (details) => widget.onDelta(details.delta.dy)
            : null,
        child: SizedBox(
          width: isHorizontal ? 12 : double.infinity,
          height: isHorizontal ? double.infinity : 12,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              width: isHorizontal ? barThickness : barLength,
              height: isHorizontal ? barLength : barThickness,
              decoration: palette.hasGlow
                  ? BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          palette.accent.withValues(alpha: 0.05),
                          palette.accent.withValues(
                            alpha: _hovered ? 1.0 : 0.82,
                          ),
                          palette.accent.withValues(alpha: 0.05),
                        ],
                        begin: isHorizontal
                            ? Alignment.topCenter
                            : Alignment.centerLeft,
                        end: isHorizontal
                            ? Alignment.bottomCenter
                            : Alignment.centerRight,
                      ),
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: [
                        BoxShadow(
                          color: palette.accent.withValues(
                            alpha: _hovered ? 0.45 : 0.28,
                          ),
                          blurRadius: _hovered ? 14 : 12,
                          spreadRadius: -2,
                        ),
                      ],
                    )
                  : BoxDecoration(
                      color: _hovered ? palette.accent : palette.lineStrong,
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: palette.isClay
                          ? [
                              BoxShadow(
                                color: palette.clayShadowDark,
                                blurRadius: 5,
                                offset: const Offset(0, 2),
                              ),
                            ]
                          : const [],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HudBackdrop extends StatelessWidget {
  const _HudBackdrop();

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    if (palette.isProBasic) {
      return ColoredBox(color: palette.base);
    }
    final defaultBackdrop = _buildThemeBackdrop(palette);

    if (!Get.isRegistered<AppSettingsService>()) {
      return defaultBackdrop;
    }

    final settings = Get.find<AppSettingsService>();
    return Obx(() {
      if (Get.isRegistered<ProSubscriptionService>() &&
          !hasProVisualAccessForCurrentUser()) {
        return defaultBackdrop;
      }
      final preset = settings.wallpaperPreset.value;
      final path = settings.wallpaperPath.value;
      final dim = settings.wallpaperDim.value;
      final blur = settings.wallpaperBlur.value;
      final hasActiveWallpaper =
          preset != WorkspaceWallpaperPreset.none &&
          (preset != WorkspaceWallpaperPreset.custom ||
              (path.trim().isNotEmpty && File(path.trim()).existsSync()));

      if (!hasActiveWallpaper) return defaultBackdrop;

      return Stack(
        fit: StackFit.expand,
        children: [
          defaultBackdrop,
          WorkspaceWallpaperLayer(
            preset: preset,
            customPath: path,
            dim: dim,
            blur: blur,
            isDark: palette.isDark,
          ),
        ],
      );
    });
  }

  Widget _buildThemeBackdrop(AppPalette palette) {
    final gradientColors = palette.backdropGradient;

    if (palette.isGlass) {
      final primaryAlpha = palette.isDark ? 0.36 : 0.45;
      final secondaryAlpha = palette.isDark ? 0.34 : 0.40;
      final tertiaryAlpha = palette.isDark ? 0.26 : 0.32;
      return Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: gradientColors,
              ),
            ),
          ),
          Positioned(
            left: -120,
            top: -110,
            child: _GlowOrb(
              size: 480,
              color: palette.glassOrbPrimary.withValues(alpha: primaryAlpha),
            ),
          ),
          Positioned(
            right: -130,
            bottom: -140,
            child: _GlowOrb(
              size: 520,
              color: palette.glassOrbSecondary.withValues(
                alpha: secondaryAlpha,
              ),
            ),
          ),
          Positioned(
            right: 120,
            top: -130,
            child: _GlowOrb(
              size: 380,
              color: palette.glassOrbTertiary.withValues(alpha: tertiaryAlpha),
            ),
          ),
          Positioned(
            left: 220,
            bottom: -140,
            child: _GlowOrb(
              size: 360,
              color: palette.glassOrbPrimary.withValues(
                alpha: primaryAlpha * 0.72,
              ),
            ),
          ),
        ],
      );
    }

    if (palette.isClay) {
      final skyAlpha = palette.isDark ? 0.08 : 0.13;
      final lavenderAlpha = palette.isDark ? 0.09 : 0.12;
      return Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: gradientColors,
              ),
            ),
          ),
          Positioned(
            left: -140,
            top: -130,
            child: _GlowOrb(
              size: 400,
              color: palette.accent.withValues(alpha: skyAlpha),
            ),
          ),
          Positioned(
            right: -150,
            bottom: -160,
            child: _GlowOrb(
              size: 440,
              color: palette.accentAlt.withValues(alpha: lavenderAlpha),
            ),
          ),
        ],
      );
    }

    if (!palette.hasGlow) {
      if (gradientColors.length > 1 &&
          gradientColors.first != gradientColors.last) {
        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: gradientColors,
            ),
          ),
        );
      }
      return ColoredBox(color: gradientColors.first);
    }

    return Stack(
      children: [
        Container(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment.topRight,
              radius: 1.55,
              colors: gradientColors,
            ),
          ),
        ),
        Positioned(
          left: -120,
          top: -140,
          child: _GlowOrb(
            size: 320,
            color: palette.accent.withValues(alpha: 0.18),
          ),
        ),
        Positioned(
          right: -150,
          bottom: -160,
          child: _GlowOrb(
            size: 340,
            color: palette.accentAlt.withValues(alpha: 0.11),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _HudGridPainter(
                color: palette.accent.withValues(alpha: 0.06),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _GlowOrb extends StatelessWidget {
  const _GlowOrb({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    // The radial fade is already soft; blurring the gradient behind it cost a
    // full-size GPU pass per frame for no visible difference.
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
      ),
    );
  }
}

class _PulseGlow extends StatefulWidget {
  const _PulseGlow({required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  State<_PulseGlow> createState() => _PulseGlowState();
}

class _PulseGlowState extends State<_PulseGlow>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    if (widget.enabled) {
      _controller?.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant _PulseGlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controller = _controller;
    if (controller == null) return;

    if (widget.enabled && !controller.isAnimating) {
      controller.repeat(reverse: true);
    } else if (!widget.enabled && controller.isAnimating) {
      controller.stop();
      controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The same shape whether or not it pulses: the pulse now stops whenever
    // the window loses focus, and a different shape would rebuild the card,
    // dropping anything typed into it. The boundary keeps each tick to this
    // card instead of the whole panel. Only the glow's strength breathes: a
    // blur radius that changed every frame could never reuse the blur drawn
    // for the previous one, so each frame built a new one on the GPU.
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller ?? const AlwaysStoppedAnimation(0),
        builder: (context, child) {
          final t = Curves.easeInOutSine.transform(_controller?.value ?? 0);
          return DecoratedBox(
            decoration: BoxDecoration(
              boxShadow: widget.enabled
                  ? [
                      BoxShadow(
                        color: AppCyberTheme.electricBlue.withValues(
                          alpha: 0.12 + (t * 0.22),
                        ),
                        blurRadius: 24,
                        spreadRadius: -5,
                      ),
                    ]
                  : const [],
            ),
            child: child,
          );
        },
        child: widget.child,
      ),
    );
  }
}

class _HudGridPainter extends CustomPainter {
  const _HudGridPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final horizontal = Paint()
      ..color = color
      ..strokeWidth = 1;
    final vertical = Paint()
      ..color = color.withValues(alpha: color.a * 0.75)
      ..strokeWidth = 1;

    for (double y = 0; y < size.height; y += 32) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), horizontal);
    }
    for (double x = 0; x < size.width; x += 42) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), vertical);
    }
  }

  @override
  bool shouldRepaint(covariant _HudGridPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

class _ScanlinePainter extends CustomPainter {
  const _ScanlinePainter({required this.color, this.spacing = 10});

  final Color color;
  final double spacing;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;

    for (double y = 0; y < size.height; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ScanlinePainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.spacing != spacing;
  }
}

class _CornerBracketPainter extends CustomPainter {
  const _CornerBracketPainter({
    required this.color,
    required this.inset,
    required this.bracketLength,
  });

  final Color color;
  final double inset;
  final double bracketLength;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;

    final right = size.width - inset;
    final bottom = size.height - inset;
    final left = inset;
    final top = inset;
    final l = bracketLength;

    final path = Path()
      ..moveTo(left, top + l)
      ..lineTo(left, top)
      ..lineTo(left + l, top)
      ..moveTo(right - l, top)
      ..lineTo(right, top)
      ..lineTo(right, top + l)
      ..moveTo(left, bottom - l)
      ..lineTo(left, bottom)
      ..lineTo(left + l, bottom)
      ..moveTo(right - l, bottom)
      ..lineTo(right, bottom)
      ..lineTo(right, bottom - l);

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _CornerBracketPainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.inset != inset ||
        oldDelegate.bracketLength != bracketLength;
  }
}
