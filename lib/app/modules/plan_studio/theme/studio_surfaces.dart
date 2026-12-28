import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../services/app_settings_service.dart';
import '../../../theme/app_palette.dart';
import '../../../theme/clay_painter.dart';
import '../../../theme/cyber_theme.dart';
import '../../../theme/glass_painter.dart';
import 'studio_tokens.dart';

/// Wraps [builder] with live Glassmorphism reactivity when [AppSettingsService]
/// is registered (full app), while gracefully falling back in standalone tests.
Widget _watchGlass(AppPalette palette, Widget Function() builder) {
  if (palette.isGlass && Get.isRegistered<AppSettingsService>()) {
    final settings = Get.find<AppSettingsService>();
    return Obx(() {
      settings.glassTransparency.value;
      settings.glassGloss.value;
      settings.glassBlur.value;
      return builder();
    });
  }
  return builder();
}

/// Theme-matched structural panel for Plan Studio headers, Kanban columns, and
/// Today groups. Mirrors AMC's main `_Panel` across all 7 themes.
class StudioSurface extends StatelessWidget {
  const StudioSurface({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.active = false,
    this.accentColor,
    this.radius,
    this.enableBlur = true,
    this.fillOverride,
    this.borderRadius,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool active;
  final Color? accentColor;
  final double? radius;
  final bool enableBlur;
  final Color? fillOverride;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final r = radius ?? tokens.radiusPanel;
    final effectiveRadius = borderRadius ?? BorderRadius.circular(r);
    final accent = accentColor ?? palette.accent;

    return _watchGlass(palette, () {
      if (palette.isGlass) {
        final blur = enableBlur ? AppCyberTheme.effectiveGlassBlurSigma : 0.0;
        final gloss = AppCyberTheme.glassGloss;
        final baseFill = fillOverride ?? AppCyberTheme.glassPanelFill(palette);
        final activeFill = active
            ? Color.alphaBlend(
                accent.withValues(alpha: palette.isDark ? 0.16 : 0.10),
                baseFill,
              )
            : baseFill;
        final sheenAlpha = ((palette.isDark ? 0.14 : 0.36) * gloss).clamp(
          0.0,
          0.52,
        );
        final topTint = Color.alphaBlend(
          palette.glassSheen.withValues(alpha: sheenAlpha),
          activeFill,
        );
        final fillBox = DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [topTint, activeFill],
            ),
          ),
        );
        return RepaintBoundary(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: effectiveRadius,
              boxShadow: buildGlassBoxShadows(palette, active: active),
            ),
            child: ClipRRect(
              borderRadius: effectiveRadius,
              child: Material(
                type: MaterialType.transparency,
                child: Stack(
                  children: [
                    Positioned.fill(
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
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: GlassEdgePainter(
                            radius: r,
                            rimTop: active
                                ? accent.withValues(alpha: 0.78)
                                : palette.glassRimTop,
                            rimBottom: palette.glassRimBottom,
                            sheenColor: palette.glassSheen,
                            accentTint: active ? accent : null,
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

      if (palette.isClay) {
        final base = fillOverride ?? palette.panel;
        final color = active
            ? Color.alphaBlend(
                accent.withValues(alpha: palette.isDark ? 0.14 : 0.08),
                base,
              )
            : base;
        return RepaintBoundary(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              borderRadius: effectiveRadius,
              border: Border.all(
                color: active
                    ? accent.withValues(alpha: 0.65)
                    : palette.line.withValues(
                        alpha: palette.isDark ? 0.55 : 0.72,
                      ),
                width: active ? 1.25 : 1,
              ),
              boxShadow: buildClayBoxShadows(
                palette,
                active: active,
                compact: true,
              ),
            ),
            child: ClipRRect(
              borderRadius: effectiveRadius,
              child: Material(
                type: MaterialType.transparency,
                child: Padding(padding: padding, child: child),
              ),
            ),
          ),
        );
      }

      // Console, Cyber, Default
      final baseFill = fillOverride ?? tokens.columnFill;
      final effectiveFill = active
          ? Color.alphaBlend(
              accent.withValues(alpha: palette.isDark ? 0.14 : 0.08),
              baseFill,
            )
          : baseFill;
      final borderColor = active
          ? (palette.hasGlow ? accent.withValues(alpha: 0.85) : accent)
          : (palette.hasGlow
                ? palette.accent.withValues(alpha: 0.26)
                : palette.line);

      return RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: effectiveFill,
            borderRadius: effectiveRadius,
            border: Border.all(color: borderColor, width: active ? 1.25 : 1),
            boxShadow: palette.hasGlow
                ? [
                    BoxShadow(
                      color: (active ? accent : palette.accent).withValues(
                        alpha: active ? 0.24 : 0.10,
                      ),
                      blurRadius: active ? 22 : 14,
                      spreadRadius: active ? -4 : -8,
                    ),
                  ]
                : [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: palette.isDark ? 0.20 : 0.04,
                      ),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
          ),
          child: ClipRRect(
            borderRadius: effectiveRadius,
            child: Material(
              type: MaterialType.transparency,
              child: Padding(padding: padding, child: child),
            ),
          ),
        ),
      );
    });
  }
}

/// Theme-matched card shell for Plan Studio tickets and Today rows.
/// Mirrors `_HudCardShell` with hover lift, Clay inner bevels, Glass edges,
/// and Cyber glow without per-card `BackdropFilter` overhead.
class StudioCardSurface extends StatelessWidget {
  const StudioCardSurface({
    super.key,
    required this.child,
    this.cardKey,
    this.active = false,
    this.elevated = false,
    this.accentColor,
    this.radius,
  });

  final Widget child;
  final Key? cardKey;
  final bool active;
  final bool elevated;
  final Color? accentColor;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final r = radius ?? tokens.radiusCard;
    final accent = accentColor ?? palette.accent;

    return _watchGlass(palette, () {
      final baseDecoration = AppCyberTheme.gridShellDecoration(active: active);
      final decoration = baseDecoration.copyWith(
        borderRadius: BorderRadius.circular(r),
        boxShadow: [
          ...?baseDecoration.boxShadow,
          if (elevated)
            BoxShadow(
              color: palette.hasGlow
                  ? accent.withValues(alpha: 0.34)
                  : Colors.black.withValues(alpha: palette.isDark ? 0.42 : 0.16),
              blurRadius: 22,
              spreadRadius: -2,
              offset: const Offset(0, 10),
            )
          else if (active && !palette.isClay && !palette.isGlass)
            BoxShadow(
              color: Colors.black.withValues(
                alpha: palette.isDark ? 0.24 : 0.08,
              ),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
        ],
      );

      return AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        decoration: decoration,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(r),
          child: Material(
            key: cardKey,
            type: MaterialType.transparency,
            child: Stack(
              children: [
                if (palette.isClay)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: ClayInnerRimPainter(
                            radius: r,
                            highlightColor: palette.clayInnerHighlight,
                            shadowColor: palette.clayInnerShadow,
                            depth: 0.78,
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
                            radius: r,
                            rimTop: active
                                ? accent.withValues(alpha: 0.78)
                                : palette.glassRimTop,
                            rimBottom: palette.glassRimBottom,
                            sheenColor: palette.glassSheen,
                            accentTint: active ? accent : null,
                            includeSheen: AppCyberTheme.glassGloss > 0.25,
                            strokeWidth: 1.0,
                            gloss: AppCyberTheme.glassGloss * 0.82,
                          ),
                        ),
                      ),
                    ),
                  ),
                child,
              ],
            ),
          ),
        ),
      );
    });
  }
}

/// Theme-matched elevated surface for Popovers, Command Palette and Slide-over
/// Ticket Editor drawers.
class StudioOverlaySurface extends StatelessWidget {
  const StudioOverlaySurface({
    super.key,
    required this.child,
    this.borderRadius,
    this.radius,
  });

  final Widget child;
  final BorderRadius? borderRadius;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final r = radius ?? tokens.radiusPanel;
    final effectiveRadius = borderRadius ?? BorderRadius.circular(r);

    return _watchGlass(palette, () {
      final blur = palette.isGlass
          ? AppCyberTheme.effectiveGlassBlurSigma * 0.9
          : 0.0;
      final box = DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.overlaySurface,
          borderRadius: effectiveRadius,
          border: Border.all(color: tokens.overlayBorder, width: 1),
          boxShadow: [
            BoxShadow(
              color: palette.dialogGlowColor,
              blurRadius: palette.hasGlow ? 28 : 24,
              spreadRadius: palette.hasGlow ? -2 : 0,
              offset: const Offset(0, 10),
            ),
            if (palette.isDark)
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.36),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
          ],
        ),
        child: ClipRRect(
          borderRadius: effectiveRadius,
          child: Material(type: MaterialType.transparency, child: child),
        ),
      );

      if (!palette.isGlass || blur <= 0.1) return box;
      return ClipRRect(
        borderRadius: effectiveRadius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: box,
        ),
      );
    });
  }
}

/// Draws a clean rounded dashed rectangle for Trello-style drop placeholders
/// and empty column drop wells.
class DashedBorderBox extends StatelessWidget {
  const DashedBorderBox({
    super.key,
    required this.color,
    required this.radius,
    this.fillColor = Colors.transparent,
    this.strokeWidth = 1.4,
    this.dashWidth = 6,
    this.dashGap = 4,
    this.child,
  });

  final Color color;
  final double radius;
  final Color fillColor;
  final double strokeWidth;
  final double dashWidth;
  final double dashGap;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedRRectPainter(
        color: color,
        radius: radius,
        fillColor: fillColor,
        strokeWidth: strokeWidth,
        dashWidth: dashWidth,
        dashGap: dashGap,
      ),
      child: child,
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  const _DashedRRectPainter({
    required this.color,
    required this.radius,
    required this.fillColor,
    required this.strokeWidth,
    required this.dashWidth,
    required this.dashGap,
  });

  final Color color;
  final double radius;
  final Color fillColor;
  final double strokeWidth;
  final double dashWidth;
  final double dashGap;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(strokeWidth * 0.5),
      Radius.circular(radius),
    );
    if (fillColor.a > 0) {
      canvas.drawRRect(rrect, Paint()..color = fillColor);
    }
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = (distance + dashWidth).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dashWidth + dashGap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      color != oldDelegate.color ||
      radius != oldDelegate.radius ||
      fillColor != oldDelegate.fillColor ||
      strokeWidth != oldDelegate.strokeWidth ||
      dashWidth != oldDelegate.dashWidth ||
      dashGap != oldDelegate.dashGap;
}
