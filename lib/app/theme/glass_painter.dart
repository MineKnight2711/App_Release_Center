import 'dart:math' as math;

import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:flutter/material.dart';

/// Builds crisp, airy drop shadows for frosted glass surfaces plus an optional
/// subtle cyan aurora aura when [active] is true.
List<BoxShadow> buildGlassBoxShadows(
  AppPalette palette, {
  bool active = false,
  bool compact = false,
}) {
  if (!palette.isGlass) return const [];

  final baseShadow = palette.isDark
      ? const Color(0x66020612)
      : const Color(0x244A6898);
  return [
    BoxShadow(
      color: baseShadow,
      blurRadius: compact ? 14 : 26,
      spreadRadius: compact ? -4 : -6,
      offset: Offset(0, compact ? 4 : 10),
    ),
    if (active)
      BoxShadow(
        color: palette.accent.withValues(alpha: palette.isDark ? 0.26 : 0.20),
        blurRadius: compact ? 12 : 18,
        spreadRadius: -3,
        offset: const Offset(0, 4),
      ),
  ];
}

/// Paints Glassmorphism's razor-crisp refractive specular rim and user-tunable
/// glossy surface reflections ([gloss] in `0.0..1.0`).
///
/// - `gloss = 0.0`: clean matte frosted glass with subtle edge seam only
/// - `gloss = 0.65`: balanced Apple Liquid Glass sheen + crisp top-left glint
/// - `gloss = 1.0`: high-gloss crystal glass with pronounced diagonal light
///   reflection band and luminous beveled rim
class GlassEdgePainter extends CustomPainter {
  const GlassEdgePainter({
    required this.radius,
    required this.rimTop,
    required this.rimBottom,
    required this.sheenColor,
    this.accentTint,
    this.includeSheen = true,
    this.strokeWidth = 1.1,
    this.gloss = 0.65,
  });

  final double radius;
  final Color rimTop;
  final Color rimBottom;
  final Color sheenColor;
  final Color? accentTint;
  final bool includeSheen;
  final double strokeWidth;
  final double gloss;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final g = gloss.clamp(0.0, 1.0);
    final rect = Offset.zero & size;
    final clampedRadius = radius.clamp(
      0.0,
      math.min(size.width, size.height) / 2,
    );
    final outerRRect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(clampedRadius),
    );

    // 1. Dynamic glossy reflections (sheen sweep + diagonal crystal glint band)
    if (includeSheen && g > 0.01 && sheenColor.a > 0) {
      canvas.save();
      canvas.clipRRect(outerRRect);

      // Broad upper-left specular reflection sweep
      final sweepAlpha = (sheenColor.a * (0.45 + 1.45 * g)).clamp(0.0, 0.52);
      final sheenPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: const Alignment(0.18, 0.58),
          stops: const [0.0, 0.36, 1.0],
          colors: [
            sheenColor.withValues(alpha: sweepAlpha),
            sheenColor.withValues(alpha: sweepAlpha * 0.24),
            Colors.transparent,
          ],
        ).createShader(rect);
      canvas.drawRect(rect, sheenPaint);

      // Diagonal liquid-glass light glint ribbon (activates smoothly from 25%+)
      if (g > 0.22) {
        final glintStrength = ((g - 0.22) / 0.78).clamp(0.0, 1.0);
        final glintAlpha =
            (sheenColor.a * (0.85 * glintStrength)).clamp(0.0, 0.34);
        final glintPaint = Paint()
          ..shader = LinearGradient(
            begin: const Alignment(-0.9, -1.0),
            end: const Alignment(0.9, 1.0),
            stops: const [0.22, 0.34, 0.40, 0.52],
            colors: [
              Colors.transparent,
              Colors.white.withValues(alpha: glintAlpha * 0.65),
              Colors.white.withValues(alpha: glintAlpha),
              Colors.transparent,
            ],
          ).createShader(rect);
        canvas.drawRect(rect, glintPaint);
      }

      // Razor-thin overhead specular catchline along the top edge
      if (g > 0.15) {
        final topGlowAlpha = (rimTop.a * 0.55 * g).clamp(0.0, 0.72);
        final topLinePaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            stops: const [0.04, 0.35, 0.65, 0.96],
            colors: [
              Colors.transparent,
              Colors.white.withValues(alpha: topGlowAlpha),
              Colors.white.withValues(alpha: topGlowAlpha * 0.6),
              Colors.transparent,
            ],
          ).createShader(Rect.fromLTWH(0, 0, size.width, 2.2));
        canvas.drawRect(Rect.fromLTWH(0, 0.6, size.width, 1.4), topLinePaint);
      }

      canvas.restore();
    }

    // 2. Razor-crisp directional refractive glass rim scaled by gloss
    final rimScale = 0.35 + 0.65 * g;
    final effectiveRimTop = rimTop.withValues(
      alpha: (rimTop.a * (0.55 + 0.45 * g)).clamp(0.0, 1.0),
    );
    final effectiveRimBottom = rimBottom.withValues(
      alpha: (rimBottom.a * rimScale).clamp(0.0, 1.0),
    );
    final midRim = accentTint != null
        ? accentTint!.withValues(
            alpha: (effectiveRimTop.a * (0.35 + 0.25 * g)).clamp(0.0, 1.0),
          )
        : Color.lerp(effectiveRimTop, effectiveRimBottom, 0.52)!;

    final effectiveStroke = strokeWidth + (0.25 * g);
    final borderRect = rect.deflate(effectiveStroke * 0.5);
    final borderRRect = RRect.fromRectAndRadius(
      borderRect,
      Radius.circular(
        (clampedRadius - effectiveStroke * 0.5).clamp(0.0, clampedRadius),
      ),
    );
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = effectiveStroke
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.45, 1.0],
        colors: [effectiveRimTop, midRim, effectiveRimBottom],
      ).createShader(rect);
    canvas.drawRRect(borderRRect, rimPaint);
  }

  @override
  bool shouldRepaint(covariant GlassEdgePainter oldDelegate) {
    return radius != oldDelegate.radius ||
        rimTop != oldDelegate.rimTop ||
        rimBottom != oldDelegate.rimBottom ||
        sheenColor != oldDelegate.sheenColor ||
        accentTint != oldDelegate.accentTint ||
        includeSheen != oldDelegate.includeSheen ||
        strokeWidth != oldDelegate.strokeWidth ||
        gloss != oldDelegate.gloss;
  }
}
