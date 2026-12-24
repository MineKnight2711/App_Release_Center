import 'dart:math' as math;

import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:flutter/material.dart';

/// Builds refined, clean studio-lit 3D shadows for Claymorphism surfaces.
///
/// Uses a tight contact shadow + soft directional downward drop shadow (no
/// bloated foggy halos) so cards float cleanly over calm matte panels.
List<BoxShadow> buildClayBoxShadows(
  AppPalette palette, {
  bool active = false,
  bool compact = false,
}) {
  if (!palette.isClay) return const [];

  final liftY = compact ? 4.0 : 8.0;
  final liftBlur = compact ? 12.0 : 20.0;
  final contactY = compact ? 1.5 : 2.5;
  final contactBlur = compact ? 3.5 : 6.0;

  return [
    // 1. Clean directional downward drop shadow
    BoxShadow(
      color: palette.clayShadowDark,
      blurRadius: liftBlur,
      spreadRadius: compact ? -3 : -5,
      offset: Offset(0, liftY),
    ),
    // 2. Crisp contact shadow grounding the tile
    BoxShadow(
      color: palette.clayShadowDark.withValues(
        alpha: (palette.clayShadowDark.a * (palette.isDark ? 0.65 : 0.55))
            .clamp(0.0, 1.0),
      ),
      blurRadius: contactBlur,
      spreadRadius: -1.5,
      offset: Offset(0, contactY),
    ),
    // 3. Subtle overhead specular lift (tight, never cloudy)
    BoxShadow(
      color: palette.clayShadowLight,
      blurRadius: compact ? 3.0 : 5.0,
      spreadRadius: -1,
      offset: const Offset(0, -1),
    ),
    if (active)
      BoxShadow(
        color: palette.accent.withValues(alpha: palette.isDark ? 0.24 : 0.18),
        blurRadius: compact ? 10 : 16,
        spreadRadius: -3,
        offset: const Offset(0, 4),
      ),
  ];
}

/// Renders a crisp, delicate top-edge specular lip and soft bottom-edge clay
/// thickness bevel inside [radius] — giving cards a tactile machined-3D feel
/// without heavy foggy pillow smudges.
class ClayInnerRimPainter extends CustomPainter {
  const ClayInnerRimPainter({
    required this.radius,
    required this.highlightColor,
    required this.shadowColor,
    this.depth = 1.0,
  });

  final double radius;
  final Color highlightColor;
  final Color shadowColor;

  /// Scales lip thickness (e.g. 0.85 for cards, 0.38 for small icon squircles).
  final double depth;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final rect = Offset.zero & size;
    final clampedRadius = radius.clamp(
      0.0,
      math.min(size.width, size.height) / 2,
    );
    final outerRRect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(clampedRadius),
    );

    canvas.save();
    canvas.clipRRect(outerRRect);

    // 1. Delicate top-edge studio rim highlight (~1.8px tight soft sheen)
    _paintInsetRim(
      canvas,
      rect: rect,
      rrect: outerRRect,
      offset: Offset(0, 1.6 * depth),
      blurSigma: 1.5 * depth,
      color: highlightColor,
    );

    // 2. Subtle bottom-edge tactile clay lip (~2px soft grounded thickness)
    _paintInsetRim(
      canvas,
      rect: rect,
      rrect: outerRRect,
      offset: Offset(0, -2.0 * depth),
      blurSigma: 2.1 * depth,
      color: shadowColor,
    );

    canvas.restore();
  }

  void _paintInsetRim(
    Canvas canvas, {
    required Rect rect,
    required RRect rrect,
    required Offset offset,
    required double blurSigma,
    required Color color,
  }) {
    final spreadMargin = blurSigma * 3 + offset.distance + 8;
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect.inflate(spreadMargin))
      ..addRRect(rrect.shift(offset));

    final paint = Paint()
      ..color = color
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blurSigma);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant ClayInnerRimPainter oldDelegate) {
    return radius != oldDelegate.radius ||
        highlightColor != oldDelegate.highlightColor ||
        shadowColor != oldDelegate.shadowColor ||
        depth != oldDelegate.depth;
  }
}
