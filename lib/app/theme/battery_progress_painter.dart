import 'dart:math' as math;

import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:app_management_center/app/theme/battery_progress_style.dart';
import 'package:flutter/material.dart';

/// Paints a resolved battery style. The two animations invalidate paint only.
class BatteryProgressPainter extends CustomPainter {
  BatteryProgressPainter({
    required this.style,
    required this.palette,
    required this.status,
    required this.progress,
    this.charge,
    this.completion,
  }) : super(repaint: Listenable.merge([charge, completion]));

  final BatteryProgressStyle style;
  final AppPalette palette;
  final BatteryProgressStatus status;
  final double progress;
  final Animation<double>? charge;
  final Animation<double>? completion;

  static const _turn = math.pi * 2;
  Color get _primary => status.accent(palette);
  Color get _secondary =>
      status == BatteryProgressStatus.running ? palette.accentAlt : _primary;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 20 || size.height < 10) return;
    final progress = this.progress.clamp(0.0, 1.0);
    final phase = charge?.value;
    final classic = style == BatteryProgressStyle.classic;
    final glass =
        style == BatteryProgressStyle.liquidWave ||
        style == BatteryProgressStyle.hyperCharge;
    final clay = style == BatteryProgressStyle.claySculpted;
    final electric = style == BatteryProgressStyle.electricCharge;
    final telemetry = style == BatteryProgressStyle.quantumPulse;
    final rounded = glass || clay || style == BatteryProgressStyle.minimalSilk;
    final insetY = classic ? 0.5 : 1.5;
    final terminalWidth = classic ? 4.0 : 5.5;
    final body = Rect.fromLTRB(
      0.5,
      insetY,
      size.width - terminalWidth - 3,
      size.height - insetY,
    );
    final terminal = Rect.fromLTWH(
      body.right + 2,
      body.center.dy - body.height * 0.23,
      terminalWidth,
      body.height * 0.46,
    );
    final track = _shape(body, rounded ? body.height / 2 : 3, bevel: electric);
    final tip = _shape(terminal, rounded ? 2.5 : 1, bevel: electric);
    final well = switch (style) {
      BatteryProgressStyle.liquidWave || BatteryProgressStyle.hyperCharge =>
        palette.isGlass
            ? palette.glassWell
            : palette.base.withValues(alpha: 0.72),
      BatteryProgressStyle.claySculpted =>
        palette.isClay
            ? palette.clayWell
            : Color.lerp(palette.base, palette.line, 0.32)!,
      BatteryProgressStyle.classic =>
        palette.hasGlow
            ? palette.accent.withValues(alpha: 0.09)
            : palette.line.withValues(alpha: 0.35),
      _ => palette.base.withValues(alpha: 0.72),
    };

    canvas.drawPath(track, Paint()..color = well);
    final glassRim = palette.isGlass
        ? palette.glassRimTop
        : Colors.white.withValues(alpha: palette.isDark ? 0.46 : 0.80);
    final clayLight = palette.isClay
        ? palette.clayShadowLight
        : Colors.white.withValues(alpha: palette.isDark ? 0.16 : 0.75);
    final clayDark = palette.isClay
        ? palette.clayShadowDark
        : Colors.black.withValues(alpha: palette.isDark ? 0.56 : 0.27);
    final rim = glass
        ? [glassRim, palette.lineStrong.withValues(alpha: 0.55)]
        : clay
        ? [clayDark, clayLight]
        : [
            _primary.withValues(alpha: electric ? 0.8 : 0.55),
            palette.lineStrong,
          ];
    final tipColor = progress >= 0.97
        ? _primary
        : _primary.withValues(alpha: 0.65);
    if (electric && phase != null) {
      canvas.drawPath(
        tip,
        Paint()
          ..color = _primary.withValues(
            alpha: 0.42 + 0.16 * math.cos(_turn * phase * 3),
          )
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.6),
      );
    }
    canvas.drawPath(
      tip,
      Paint()
        ..shader = _vertical(terminal, [
          glass || clay ? Color.lerp(tipColor, Colors.white, 0.28)! : tipColor,
          tipColor,
        ]),
    );

    final inner = body.deflate(classic ? 2.5 : 2.7);
    if (inner.width > 0 && inner.height > 0) {
      final filled = Rect.fromLTRB(
        inner.left,
        inner.top,
        inner.left + inner.width * progress,
        inner.bottom,
      );
      canvas.save();
      canvas.clipPath(
        _shape(inner, rounded ? inner.height / 2 : 2, bevel: electric),
      );
      switch (style) {
        case BatteryProgressStyle.classic:
        case BatteryProgressStyle.quantumPulse:
          _paintCells(canvas, inner, progress, phase, telemetry: telemetry);
        case BatteryProgressStyle.liquidWave:
        case BatteryProgressStyle.hyperCharge:
          if (filled.width > 0) {
            _paintLiquid(
              canvas,
              filled,
              phase,
              plasma: style == BatteryProgressStyle.hyperCharge,
            );
          }
        case BatteryProgressStyle.electricCharge:
          _paintElectric(canvas, inner, filled, phase);
        case BatteryProgressStyle.claySculpted:
          if (filled.width > 0) _paintClay(canvas, filled, phase);
        case BatteryProgressStyle.minimalSilk:
          if (filled.width > 0) _paintSilk(canvas, filled, phase);
        case BatteryProgressStyle.auto:
          break;
      }
      final burst = completion?.value ?? 0;
      if (burst > 0 && burst < 1) {
        final band = math.max(38.0, inner.width * 0.25);
        final x = inner.left - band + burst * (inner.width + band * 2);
        _drawSweep(canvas, inner, x, band, math.sin(burst * math.pi) * 0.78);
      }
      canvas.restore();
    }

    canvas.drawPath(
      track,
      Paint()
        ..shader = _vertical(body, rim)
        ..style = PaintingStyle.stroke
        ..strokeWidth = clay ? 1.7 : 1,
    );
    if (glass || style == BatteryProgressStyle.minimalSilk) {
      final glare = Rect.fromLTRB(
        body.left + 3,
        body.top + 2,
        body.right - 3,
        body.top + body.height * 0.34,
      );
      canvas.drawRRect(
        _rounded(glare, 3),
        Paint()
          ..shader = _vertical(glare, [
            Colors.white.withValues(alpha: glass ? 0.24 : 0.38),
            Colors.white.withValues(alpha: 0),
          ]),
      );
    }
    if (telemetry) {
      final marker = Paint()..color = _primary.withValues(alpha: 0.52);
      for (final stop in [0.25, 0.5, 0.75]) {
        final x = body.left + body.width * stop;
        canvas.drawLine(Offset(x, body.top), Offset(x, body.top + 4), marker);
        canvas.drawLine(
          Offset(x, body.bottom - 4),
          Offset(x, body.bottom),
          marker,
        );
      }
    }
  }

  void _paintLiquid(
    Canvas canvas,
    Rect fill,
    double? phase, {
    required bool plasma,
  }) {
    final angle = _turn * (phase ?? 0);
    final amplitude = phase == null ? 0.55 : fill.height * 0.15;
    final slosh = phase == null ? 0.0 : math.min(4.0, fill.width * 0.25);
    final back = _wave(
      fill,
      angle * 2,
      amplitude,
      28,
      0.17,
      meniscus: slosh * math.sin(angle * 3 + 1.4),
    );
    final front = _wave(
      fill,
      angle * 3 + 1.4,
      amplitude * 0.84,
      22,
      0.31,
      meniscus: slosh * math.sin(angle * 2),
    );
    canvas.drawPath(
      back,
      Paint()
        ..shader = _across(fill, [
          _secondary.withValues(alpha: 0.67),
          _primary.withValues(alpha: 0.72),
        ]),
    );
    canvas.drawPath(
      front,
      Paint()
        ..shader = _across(
          fill,
          [_primary, _secondary, Color.lerp(_secondary, Colors.white, 0.76)!],
          stops: const [0, 0.72, 1],
        ),
    );

    if (phase == null) return;
    canvas.save();
    canvas.clipPath(front);
    final band = math.min(42.0, fill.width * 0.5);
    for (var index = 0; index < 2; index++) {
      final travel = (phase + index / 2) % 1;
      final x = fill.left - band + travel * (fill.width + 2 * band);
      _drawSweep(canvas, fill, x, band, 0.30);
    }
    final bubbleCount = (fill.width / 29).round().clamp(2, 11);
    final bubble = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7;
    for (var index = 0; index < bubbleCount; index++) {
      final travel = (phase * (1 + index % 2) + index * 0.618) % 1;
      final x = fill.left + travel * fill.width;
      final y =
          fill.center.dy +
          math.sin(angle * 2 + index * 2.1) * fill.height * 0.23;
      bubble.color = Colors.white.withValues(
        alpha: math.sin(travel * math.pi) * 0.85,
      );
      canvas.drawCircle(Offset(x, y), 1 + index % 3 * 0.48, bubble);
    }
    canvas.restore();

    if (plasma) {
      _drawBolt(canvas, fill, phase, level: 0.33, spread: 0.17, seed: 1.1);
      _drawElectrons(canvas, fill, phase, level: 0.30);
    }
  }

  void _paintElectric(Canvas canvas, Rect inner, Rect fill, double? phase) {
    final grid = Path();
    for (double x = inner.left - inner.height; x < inner.right; x += 11) {
      grid.moveTo(x, inner.bottom);
      grid.lineTo(x + inner.height, inner.top);
    }
    canvas.drawPath(
      grid,
      Paint()
        ..color = _primary.withValues(alpha: 0.13)
        ..style = PaintingStyle.stroke,
    );
    if (fill.width <= 0) return;

    canvas.drawRect(
      fill,
      Paint()
        ..shader = _across(
          fill,
          [
            _primary.withValues(alpha: 0.44),
            _primary.withValues(alpha: 0.78),
            _secondary,
            Color.lerp(_secondary, Colors.white, 0.86)!,
          ],
          stops: const [0, 0.55, 0.94, 1],
        ),
    );
    final divider = Paint()..color = palette.base.withValues(alpha: 0.31);
    for (var x = fill.left + 18; x < fill.right; x += 18) {
      canvas.drawLine(Offset(x, fill.top), Offset(x, fill.bottom), divider);
    }
    if (phase == null) return;
    _drawBolt(canvas, fill, phase, level: 0.43, spread: 0.30, seed: 1.7);
    _drawBolt(canvas, fill, phase, level: 0.65, spread: 0.26, seed: 5.9);
    _drawElectrons(canvas, fill, phase);
    final tip = Offset(fill.right, fill.center.dy);
    canvas.drawCircle(
      tip,
      3.2,
      Paint()
        ..color = _primary.withValues(alpha: 0.85)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.1),
    );
    canvas.drawOval(
      Rect.fromCenter(center: tip, width: 1.8, height: fill.height * 0.78),
      Paint()..color = Colors.white.withValues(alpha: 0.83),
    );
  }

  void _drawBolt(
    Canvas canvas,
    Rect fill,
    double phase, {
    required double level,
    required double spread,
    required double seed,
  }) {
    final segments = (fill.width / 15).round().clamp(4, 34);
    final path = Path()..moveTo(fill.left, fill.top + fill.height * level);
    for (var index = 1; index <= segments; index++) {
      final fraction = index / segments;
      final angle = _turn * phase;
      final jitter =
          math.sin(index * 81.27 + seed + angle * 13) *
          math.cos(index * 27.13 + angle * 7) *
          math.sin(math.pi * fraction);
      path.lineTo(
        fill.left + fraction * fill.width,
        fill.top + fill.height * (level + jitter * spread),
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.4
        ..color = _primary.withValues(alpha: 0.85)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.95
        ..color = Colors.white.withValues(alpha: 0.82),
    );
  }

  void _drawElectrons(
    Canvas canvas,
    Rect fill,
    double phase, {
    double level = 0.52,
  }) {
    final count = (fill.width / 27).round().clamp(2, 13);
    final paint = Paint()
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;
    for (var index = 0; index < count; index++) {
      final travel = (index * 0.618 + phase * (2 + index % 3)) % 1;
      final x = fill.left + travel * fill.width;
      final y =
          fill.top +
          fill.height *
              (level + 0.21 * math.sin(travel * _turn * 3 + index * 1.7));
      final length = math.min(x - fill.left, 8.0 + index % 3 * 3);
      if (length <= 0) continue;
      final end = Offset(x, y);
      final start = Offset(x - length, y);
      paint.shader = LinearGradient(
        colors: [
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: math.sin(travel * math.pi) * 0.84),
        ],
      ).createShader(Rect.fromLTRB(start.dx, y, x, y + 1));
      canvas.drawLine(start, end, paint);
    }
  }

  void _paintClay(Canvas canvas, Rect fill, double? phase) {
    final capsule = _rounded(fill, fill.height / 2);
    canvas.drawRRect(
      capsule.shift(const Offset(0, 1.1)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.34)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawRRect(
      capsule,
      Paint()..shader = _across(fill, [_primary, _secondary]),
    );
    canvas.drawRRect(
      capsule,
      Paint()
        ..shader = _vertical(
          fill,
          [
            Colors.white.withValues(alpha: 0.56),
            Colors.white.withValues(alpha: 0.10),
            Colors.black.withValues(alpha: 0.04),
            Colors.black.withValues(alpha: 0.37),
          ],
          stops: const [0, 0.33, 0.62, 1],
        ),
    );

    if (phase == null) return;
    canvas.save();
    canvas.clipRRect(capsule);
    final radius = fill.height * 1.5;
    for (var index = 0; index < 3; index++) {
      final travel = (phase + index / 3) % 1;
      final center = Offset(
        fill.left - radius + travel * (fill.width + 2 * radius),
        fill.center.dy + math.cos(_turn * phase * 2 + index * 2) * 1.4,
      );
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.white.withValues(alpha: 0.56),
              Colors.white.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }
    canvas.restore();
  }

  void _paintSilk(Canvas canvas, Rect fill, double? phase) {
    canvas.drawRRect(
      _rounded(fill, fill.height / 2),
      Paint()..shader = _across(fill, [_primary, _secondary]),
    );
    canvas.save();
    canvas.clipRRect(_rounded(fill, fill.height / 2));
    final angle = _turn * (phase ?? 0);
    canvas.drawPath(
      _wave(fill, angle * 2, fill.height * 0.18, 42, 0.42),
      Paint()..color = Colors.white.withValues(alpha: 0.23),
    );
    canvas.drawPath(
      _wave(fill, angle * 3, fill.height * 0.12, 33, 0.63),
      Paint()..color = Colors.white.withValues(alpha: 0.11),
    );
    if (phase != null) {
      const band = 35.0;
      final x = fill.left - band + phase * (fill.width + 2 * band);
      _drawSweep(canvas, fill, x, band, 0.31);
    }
    canvas.restore();
  }

  void _paintCells(
    Canvas canvas,
    Rect inner,
    double progress,
    double? phase, {
    required bool telemetry,
  }) {
    final gap = telemetry ? 1.6 : 2.0;
    final pitch = telemetry ? 8 : 18;
    final count = ((inner.width + gap) / pitch).floor().clamp(
      1,
      telemetry ? 54 : 28,
    );
    final width = (inner.width + gap) / count - gap;
    final head = (phase ?? 0) * (count + 12) - 3;
    final paint = Paint();
    for (var index = 0; index < count; index++) {
      final x = inner.left + index * (width + gap);
      final cell = Rect.fromLTWH(x, inner.top, width, inner.height);
      final fraction = (progress * count - index).clamp(0.0, 1.0);
      if (telemetry) {
        paint.color = palette.textPrimary.withValues(alpha: 0.07);
        canvas.drawRRect(_rounded(cell, 1.2), paint);
      }
      if (fraction > 0) {
        final fill = Rect.fromLTWH(
          x,
          inner.top,
          width * fraction,
          inner.height,
        );
        paint.color = telemetry
            ? Color.lerp(
                _primary,
                _secondary,
                index / count,
              )!.withValues(alpha: 0.86)
            : _primary.withValues(alpha: 0.86);
        canvas.drawRRect(_rounded(fill, 1.2), paint);
      }
      if (phase != null) {
        final distance = head - index;
        final strength = telemetry
            ? (1 - (distance / (distance < 0 ? 1.7 : 8.5)).abs()).clamp(
                0.0,
                1.0,
              )
            : (1 - distance.abs() / 2.2).clamp(0.0, 1.0);
        if (strength > 0) {
          paint.color = (telemetry && fraction > 0 ? Colors.white : _primary)
              .withValues(alpha: strength * 0.54);
          canvas.drawRRect(_rounded(cell, 1.2), paint);
        }
      }
    }

    if (telemetry && phase != null && progress > 0 && progress < 1) {
      final x = inner.left + inner.width * progress;
      final laser = Rect.fromCenter(
        center: Offset(x, inner.center.dy),
        width: 1.4,
        height: inner.height,
      );
      canvas.drawRect(
        laser.inflate(1),
        Paint()
          ..color = _primary
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
      );
      canvas.drawRect(
        laser,
        Paint()..color = Colors.white.withValues(alpha: 0.94),
      );
    }
  }

  static Path _wave(
    Rect fill,
    double angle,
    double amplitude,
    double wavelength,
    double level, {
    double meniscus = 0,
  }) {
    final steps = (fill.width / 4).ceil().clamp(1, 180);
    final path = Path()..moveTo(fill.left, fill.bottom);
    for (var index = 0; index <= steps; index++) {
      final x = fill.width * index / steps;
      path.lineTo(
        fill.left + x,
        fill.top +
            fill.height * level +
            math.sin(x * _turn / wavelength - angle) * amplitude,
      );
    }
    path.cubicTo(
      fill.right + meniscus,
      fill.top + fill.height * 0.48,
      fill.right - meniscus,
      fill.bottom - fill.height * 0.2,
      fill.right,
      fill.bottom,
    );
    return path..close();
  }

  static void _drawSweep(
    Canvas canvas,
    Rect rect,
    double x,
    double band,
    double alpha,
  ) {
    if (x + band / 2 < rect.left || x - band / 2 > rect.right) return;
    final sweep = Rect.fromLTRB(
      x - band / 2,
      rect.top,
      x + band / 2,
      rect.bottom,
    );
    final transparent = Colors.white.withValues(alpha: 0);
    canvas.drawRect(
      sweep.intersect(rect),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            transparent,
            Colors.white.withValues(alpha: alpha),
            transparent,
          ],
        ).createShader(sweep),
    );
  }

  static RRect _rounded(Rect rect, double radius) =>
      RRect.fromRectAndRadius(rect, Radius.circular(radius));

  static Path _shape(Rect rect, double radius, {required bool bevel}) {
    if (!bevel) return Path()..addRRect(_rounded(rect, radius));
    final cut = math.min(rect.height * 0.26, rect.width * 0.32);
    return Path()
      ..moveTo(rect.left + cut, rect.top)
      ..lineTo(rect.right - cut, rect.top)
      ..lineTo(rect.right, rect.top + cut)
      ..lineTo(rect.right, rect.bottom - cut)
      ..lineTo(rect.right - cut, rect.bottom)
      ..lineTo(rect.left + cut, rect.bottom)
      ..lineTo(rect.left, rect.bottom - cut)
      ..lineTo(rect.left, rect.top + cut)
      ..close();
  }

  static Shader _across(Rect rect, List<Color> colors, {List<double>? stops}) =>
      LinearGradient(colors: colors, stops: stops).createShader(rect);

  static Shader _vertical(
    Rect rect,
    List<Color> colors, {
    List<double>? stops,
  }) => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: colors,
    stops: stops,
  ).createShader(rect);

  @override
  bool shouldRepaint(covariant BatteryProgressPainter oldDelegate) =>
      style != oldDelegate.style ||
      palette != oldDelegate.palette ||
      status != oldDelegate.status ||
      progress != oldDelegate.progress ||
      charge != oldDelegate.charge ||
      completion != oldDelegate.completion;
}
