import 'package:flutter/material.dart';
import '../../../theme/app_palette.dart';
import '../../../theme/cyber_theme.dart';
import '../models/work_item.dart';
import '../services/deadline.dart';

class ToneColors {
  const ToneColors(this.fg, this.bg, this.border);
  final Color fg, bg, border;
}

/// Plan Studio's visual vocabulary, derived directly from the active AMC
/// [AppPalette] so the board, editor, popovers and dialogs adapt seamlessly
/// across Console, Cyber, Default, Clay Light/Dark, and Glass Light/Dark.
class StudioTokens {
  StudioTokens._(this.palette, this.scheme);

  /// Reading [Theme] ties rebuilds to theme switches; the palette itself is the
  /// one [AppCyberTheme.themeData] activated for that theme.
  factory StudioTokens.of(BuildContext context) => StudioTokens._(
    AppCyberTheme.activePalette,
    Theme.of(context).colorScheme,
  );

  final AppPalette palette;
  final ColorScheme scheme;

  // Legacy static defaults kept for const contexts; prefer instance getters
  // (radiusPanel / radiusCard / radiusControl / radiusChip) for active theme.
  static const chipRadius = 6.0, cardRadius = 10.0, panelRadius = 14.0;
  static const columnWidth = 302.0, railWidth = 44.0;
  static const tabular = [FontFeature.tabularFigures()];

  double get radiusPanel => palette.panelRadius;
  double get radiusCard => palette.cardRadius;
  double get radiusControl => palette.controlRadius;
  double get radiusChip => (palette.controlRadius - 2).clamp(6.0, 9.0);

  Color get muted => palette.textMuted;
  Color get faint => palette.textFaint;

  Color get line => palette.isGlass
      ? palette.glassRimTop.withValues(alpha: palette.isDark ? 0.24 : 0.72)
      : palette.hasGlow
      ? palette.accent.withValues(alpha: 0.24)
      : palette.line;

  Color get lineStrong => palette.isGlass
      ? palette.glassRimTop.withValues(alpha: palette.isDark ? 0.36 : 0.90)
      : palette.lineStrong;

  /// Column well color calibrated per theme so cards always lift cleanly off it.
  Color get column => columnFill;

  Color get columnFill {
    if (palette.isGlass) return AppCyberTheme.glassPanelFill(palette);
    if (palette.isClay) return palette.panel;
    if (palette.hasGlow) return palette.panel;
    return palette.isDark ? palette.panel : palette.surfaceHighest;
  }

  /// Recessed surface for inputs, search bars, code blocks and quick-add wells.
  Color get inputWell {
    if (palette.isGlass) return AppCyberTheme.glassWellFill(palette);
    if (palette.isClay) return palette.clayWell;
    if (palette.hasGlow) return palette.panelStrong.withValues(alpha: 0.72);
    return palette.isDark ? palette.base : const Color(0xFFF8FAFC);
  }

  /// Elevated dialog / drawer background matched to the active AMC theme.
  Color get overlaySurface {
    if (palette.isGlass) {
      return palette.isDark ? const Color(0xE8131C32) : const Color(0xF2F7FBFF);
    }
    if (palette.isClay) return palette.panelStrong;
    return palette.panelStrong;
  }

  Color get overlayBorder =>
      palette.isGlass ? palette.glassRimTop : palette.dialogBorder;

  /// Borderless compact icon button for dense headers.
  ButtonStyle get quietIcon => IconButton.styleFrom(
    side: BorderSide.none,
    backgroundColor: Colors.transparent,
    foregroundColor: palette.textMuted,
    elevation: 0,
    shadowColor: Colors.transparent,
    minimumSize: const Size(30, 30),
    fixedSize: const Size(30, 30),
    padding: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusControl),
    ),
  );

  // The palette has no violet; rotate info's hue so it stays in the theme's
  // saturation and lightness band, lifted a little on dark backgrounds.
  Color get _violet {
    final hsl = HSLColor.fromColor(palette.info);
    return hsl
        .withHue(265)
        .withLightness(
          palette.isDark ? hsl.lightness.clamp(0.66, 0.8) : hsl.lightness,
        )
        .toColor();
  }

  Color status(WorkStatus status) => switch (status) {
    WorkStatus.backlog => palette.idle,
    WorkStatus.ready =>
      (palette.isClay || palette.isGlass) ? palette.accent : palette.info,
    WorkStatus.inProgress =>
      (palette.isClay || palette.isGlass) ? palette.accentAlt : _violet,
    // Orange: distinct from overdue red while still reading as a problem.
    WorkStatus.blocked => Color.lerp(palette.danger, palette.warning, 0.45)!,
    WorkStatus.review => palette.warning,
    WorkStatus.done => palette.success,
  };

  /// Distinct semantic accent per work item type so Plan / Task / Note read at a glance.
  Color workTypeColor(WorkType type) => switch (type) {
    WorkType.plan =>
      (palette.isClay || palette.isGlass) ? palette.info : palette.accent,
    WorkType.task =>
      (palette.isClay || palette.isGlass) ? palette.accent : palette.info,
    WorkType.note => palette.success,
  };

  /// Accent for P0/P1 only; lower priorities stay unmarked.
  Color? priority(String priority) => switch (priority) {
    'P0' => palette.danger,
    'P1' => palette.warning,
    _ => null,
  };

  ToneColors due(DueState state) => switch (state) {
    DueState.overdue => ToneColors(
      palette.danger,
      palette.dangerSoft,
      palette.dangerBorder,
    ),
    DueState.today => ToneColors(
      palette.warning,
      palette.warningSoft,
      palette.warningBorder,
    ),
    DueState.soon => ToneColors(
      palette.warning,
      Colors.transparent,
      palette.warningBorder,
    ),
    DueState.thisWeek => ToneColors(
      palette.textPrimary,
      Colors.transparent,
      palette.lineStrong,
    ),
    DueState.later || DueState.none => ToneColors(
      palette.textMuted,
      Colors.transparent,
      palette.line,
    ),
    DueState.doneOnTime => ToneColors(
      palette.success,
      palette.successSoft,
      palette.successBorder,
    ),
    DueState.doneLate => ToneColors(
      palette.textFaint,
      Colors.transparent,
      palette.line,
    ),
  };

  ToneColors tone(Color color) => ToneColors(
    color,
    color.withValues(alpha: palette.isDark ? 0.16 : 0.11),
    color.withValues(alpha: palette.isDark ? 0.44 : 0.34),
  );
}

const workTypeLabels = {
  WorkType.plan: 'Plan',
  WorkType.task: 'Task',
  WorkType.note: 'Note',
};

IconData workTypeIcon(WorkType type) => switch (type) {
  WorkType.plan => Icons.layers_outlined,
  WorkType.task => Icons.check_box_outline_blank,
  WorkType.note => Icons.sticky_note_2_outlined,
};
