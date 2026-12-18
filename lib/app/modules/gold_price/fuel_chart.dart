import 'dart:math' as math;

import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'fuel_prices.dart';
import 'gold_prices.dart';

Color fuelLineColor(FuelZone zone, AppPalette palette) {
  final light = palette.brightness == Brightness.light;
  return zone == FuelZone.zone1
      ? (light ? const Color(0xff0f766e) : const Color(0xff2dd4bf))
      : (light ? const Color(0xff2563eb) : const Color(0xff93c5fd));
}

class FuelSwatch extends StatelessWidget {
  const FuelSwatch(this.zone, {super.key});
  final FuelZone zone;

  @override
  Widget build(BuildContext context) {
    final color = fuelLineColor(zone, AppCyberTheme.palette);
    return SizedBox(
      width: 18,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (int i = 0; i < (zone == FuelZone.zone2 ? 3 : 1); i++)
            Container(
              height: 3,
              width: zone == FuelZone.zone2 ? 4.2 : 18,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      ),
    );
  }
}

class FuelChart extends StatefulWidget {
  const FuelChart({
    super.key,
    required this.points,
    required this.period,
    required this.zone,
    required this.footer,
    this.onShowWeek,
    this.onClearZoneFilter,
  });

  final List<FuelPoint> points;
  final GoldPeriod period;
  final FuelZone? zone;
  final Widget footer;
  final VoidCallback? onShowWeek;
  final VoidCallback? onClearZoneFilter;

  @override
  State<FuelChart> createState() => _FuelChartState();
}

class _FuelChartState extends State<FuelChart> {
  final _focus = FocusNode(debugLabel: 'Fuel chart');
  int? _index;

  List<FuelPoint> get _activePoints => widget.zone == FuelZone.zone2
      ? [
          for (final point in widget.points)
            if (point.zone2 != null) point,
        ]
      : widget.points;

  @override
  void didUpdateWidget(FuelChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.period != widget.period ||
        oldWidget.zone != widget.zone ||
        oldWidget.points.length != widget.points.length ||
        oldWidget.points.firstOrNull != widget.points.firstOrNull) {
      _index = null;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _set(int? value) {
    if (value != _index) setState(() => _index = value);
  }

  void _move(int by) {
    final last = _activePoints.length - 1;
    if (last >= 0) {
      _set(((_index ?? (by < 0 ? last + 1 : -1)) + by).clamp(0, last));
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final pts = _activePoints;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        _move(-1);
      case LogicalKeyboardKey.arrowRight:
        _move(1);
      case LogicalKeyboardKey.home:
        if (pts.isNotEmpty) _set(0);
      case LogicalKeyboardKey.end:
        if (pts.isNotEmpty) _set(pts.length - 1);
      case LogicalKeyboardKey.escape when _index != null:
        _set(null);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final daily = widget.period != GoldPeriod.day;
    final points = _activePoints;
    final viewportDecoration = BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          p.base.withValues(alpha: p.isDark ? 0.62 : 0.78),
          p.base.withValues(alpha: p.isDark ? 0.36 : 0.45),
        ],
      ),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(
        color: p.hasGlow
            ? fuelLineColor(FuelZone.zone1, p).withValues(alpha: 0.25)
            : p.line.withValues(alpha: p.isDark ? 0.85 : 1),
      ),
    );

    if (points.isEmpty) {
      final zone2Empty =
          widget.zone == FuelZone.zone2 && widget.points.isNotEmpty;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 200,
            padding: const EdgeInsets.all(16),
            decoration: viewportDecoration,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    daily
                        ? Icons.show_chart_rounded
                        : Icons.schedule_rounded,
                    size: 26,
                    color: p.textFaint,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    zone2Empty
                        ? 'Chưa có lịch sử Vùng 2 cho kỳ này'
                        : (daily
                              ? 'Chưa có lịch sử giá xăng'
                              : 'Chưa có mốc giá hôm nay'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: p.textMuted,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (zone2Empty && widget.onClearZoneFilter != null) ...[
                    const SizedBox(height: 10),
                    TextButton.icon(
                      onPressed: widget.onClearZoneFilter,
                      icon: const Icon(Icons.layers_rounded, size: 16),
                      label: const Text('Xem lại Vùng 1'),
                    ),
                  ] else if (!daily && widget.onShowWeek != null) ...[
                    const SizedBox(height: 10),
                    TextButton.icon(
                      onPressed: widget.onShowWeek,
                      icon: const Icon(Icons.date_range_rounded, size: 16),
                      label: const Text('Xem theo Tuần'),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Divider(height: 1, color: p.line),
          widget.footer,
        ],
      );
    }

    final safeIndex = _index?.clamp(0, points.length - 1);
    final selected = safeIndex == null ? null : points[safeIndex];
    final textSize = MediaQuery.textScalerOf(context).scale(12);

    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 36 * textSize;
        final innerPadding = narrow ? 10.0 : 14.0;
        final canvasWidth = math.max(40.0, box.maxWidth - innerPadding * 2);
        final height =
            (narrow ? 186.0 : 200.0) + (textSize - 12).clamp(0, 10) * 3;
        final layout = _FuelPlot(
          points,
          widget.period,
          widget.zone,
          p,
          Size(canvasWidth, height),
          textSize,
        );
        void locate(Offset pos) => _set(layout.nearest(pos.dx));
        final current = selected ?? points.last;
        final index = safeIndex ?? points.length - 1;
        String describe(FuelPoint point) {
          final z2Text = point.zone2 == null
              ? ''
              : ', vùng 2 ${fuelExact(point.zone2!)}';
          return '${layout.stamp(point.at)}, vùng 1 ${fuelExact(point.zone1)}$z2Text';
        }

        final detail = selected == null
            ? null
            : _FuelDetail(
                point: selected,
                daily: daily,
                inline: narrow,
                focusedZone: widget.zone,
              );
        final tipWidth = math.min(212.0 * textSize / 12, canvasWidth);
        final x = layout.x(current);
        final placeRight = x < canvasWidth / 2;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              decoration: viewportDecoration,
              padding: EdgeInsets.fromLTRB(
                innerPadding,
                10,
                innerPadding,
                points.length == 1 ? 6 : 10,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Focus(
                    focusNode: _focus,
                    autofocus: true,
                    onKeyEvent: _key,
                    onFocusChange: (hasFocus) {
                      if (!hasFocus && mounted) _set(null);
                    },
                    child: Semantics(
                      label: 'Biểu đồ giá xăng ${widget.period.label}, đồng mỗi lít',
                      value: describe(current),
                      increasedValue: index < points.length - 1
                          ? describe(points[index + 1])
                          : null,
                      decreasedValue: index > 0
                          ? describe(points[index - 1])
                          : null,
                      onIncrease: index < points.length - 1
                          ? () => _set(index + 1)
                          : null,
                      onDecrease: index > 0 ? () => _set(index - 1) : null,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.precise,
                        onHover: (e) => locate(e.localPosition),
                        onExit: (_) => _set(null),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (d) {
                            _focus.requestFocus();
                            locate(d.localPosition);
                          },
                          onHorizontalDragUpdate: (d) =>
                              locate(d.localPosition),
                          child: SizedBox(
                            key: const Key('fuel-chart'),
                            height: height,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Positioned.fill(
                                  child: CustomPaint(
                                    painter: _FuelPainter(layout, selected),
                                  ),
                                ),
                                if (detail != null && !narrow)
                                  Positioned(
                                    top: 6,
                                    width: tipWidth,
                                    left:
                                        (placeRight
                                                ? x + 14
                                                : x - tipWidth - 14)
                                            .clamp(0, canvasWidth - tipWidth)
                                            .toDouble(),
                                    child: IgnorePointer(child: detail),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (points.length == 1)
                    Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 2),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.hourglass_top_rounded,
                            size: 13,
                            color: p.textMuted,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              widget.zone == FuelZone.zone2
                                  ? 'Đang tích lũy lịch sử Vùng 2'
                                  : 'Đang tích lũy dữ liệu',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: p.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Divider(height: 1, color: p.line),
            if (detail != null && narrow) detail else widget.footer,
          ],
        );
      },
    );
  }
}

class _FuelDetail extends StatelessWidget {
  const _FuelDetail({
    required this.point,
    required this.daily,
    required this.inline,
    required this.focusedZone,
  });

  final FuelPoint point;
  final bool daily;
  final bool inline;
  final FuelZone? focusedZone;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final zone1Color = fuelLineColor(FuelZone.zone1, p);
    return Container(
      key: const Key('fuel-detail'),
      padding: EdgeInsets.symmetric(
        horizontal: inline ? 2 : 12,
        vertical: 10,
      ),
      decoration: inline
          ? null
          : BoxDecoration(
              color: p.panelStrong.withValues(alpha: p.isDark ? 0.96 : 0.98),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: p.hasGlow
                    ? zone1Color.withValues(alpha: 0.5)
                    : p.lineStrong,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: p.isDark ? 0.35 : 0.12),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          color: p.textPrimary,
          fontSize: 12,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.access_time_rounded, size: 12.5, color: p.textMuted),
                const SizedBox(width: 5),
                Expanded(
                  child: FittedBox(
                    alignment: Alignment.centerLeft,
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${daily ? '' : '${goldClock(point.at)} · '}${goldFullDate(point.at)} · ₫/lít',
                      style: TextStyle(
                        color: p.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            for (final z in FuelZone.values)
              if (point.value(z) != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Opacity(
                    opacity: focusedZone != null && focusedZone != z ? 0.55 : 1,
                    child: Row(
                      children: [
                        FuelSwatch(z),
                        const SizedBox(width: 6),
                        Text(
                          z == FuelZone.zone1 ? 'Vùng 1' : 'Vùng 2',
                          style: TextStyle(color: p.textMuted),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: FittedBox(
                            alignment: Alignment.centerRight,
                            fit: BoxFit.scaleDown,
                            child: Text(
                              fuelExact(point.value(z)!),
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: z == FuelZone.zone1 && p.isDark
                                    ? zone1Color
                                    : p.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            if (point.spread != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: p.line.withValues(alpha: 0.7)),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Row(
                      children: [
                        Text(
                          'Chênh vùng',
                          style: TextStyle(color: p.textMuted, fontSize: 11.2),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: FittedBox(
                            alignment: Alignment.centerRight,
                            fit: BoxFit.scaleDown,
                            child: Text(
                              fuelExact(point.spread!),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: p.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FuelPlot {
  _FuelPlot(
    this.points,
    this.period,
    this.zone,
    this.palette,
    this.size,
    this.fontSize,
  ) {
    final values = <int>[];
    for (final point in points) {
      for (final z in visible) {
        final v = point.value(z);
        if (v != null) values.add(v);
      }
    }
    final minVal = values.reduce(math.min);
    final maxVal = values.reduce(math.max);
    final pad = math.max(150.0, (maxVal - minVal) * .06);
    final raw = (maxVal - minVal + 2 * pad) / 5;
    final scale = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    step =
        ([
                  1.0,
                  2.0,
                  2.5,
                  5.0,
                  10.0,
                ].firstWhere((n) => n * scale >= raw, orElse: () => 10.0) *
                scale)
            .round();
    low = ((minVal - pad) / step).floor() * step;
    high = ((maxVal + pad) / step).ceil() * step;
    final widest = math.max(labelWidth(axis(low)), labelWidth(axis(high)));
    area = Rect.fromLTRB(
      6,
      fontSize + 4,
      math.max(12, size.width - widest - 14),
      size.height - fontSize - 20,
    );
  }

  final List<FuelPoint> points;
  final GoldPeriod period;
  bool get daily => period != GoldPeriod.day;
  final FuelZone? zone;
  final AppPalette palette;
  final Size size;
  final double fontSize;
  late final int low, high, step;
  late final Rect area;

  List<FuelZone> get visible =>
      zone == null ? const [FuelZone.zone1, FuelZone.zone2] : [zone!];
  FuelZone get primaryZone => zone ?? FuelZone.zone1;

  String stamp(DateTime at) => switch (period) {
    GoldPeriod.day => goldClock(at),
    GoldPeriod.year => goldMonthYear(at),
    GoldPeriod.week || GoldPeriod.month => goldDate(at),
  };

  String axis(int price) => fuelPrice(price);
  int get duration => points.last.at.difference(points.first.at).inMilliseconds;

  double x(FuelPoint point) => duration == 0
      ? area.center.dx
      : area.left +
            point.at.difference(points.first.at).inMilliseconds /
                duration *
                area.width;

  double y(int value) =>
      area.bottom - (value - low) / (high - low) * area.height;

  double labelWidth(String text) {
    final painter = label(text);
    final width = painter.width;
    painter.dispose();
    return width;
  }

  TextPainter label(String text, {Color? color, FontWeight? weight}) =>
      TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: fontSize,
            color: color ?? palette.textMuted,
            fontWeight: weight ?? FontWeight.w500,
            fontFamily: 'Segoe UI Variable',
            fontFamilyFallback: const ['Segoe UI', 'Roboto'],
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();

  int nearest(double pos) {
    int lo = 0, hi = points.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (pos > (x(points[mid]) + x(points[mid + 1])) / 2) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }
}

class _FuelPainter extends CustomPainter {
  _FuelPainter(this.layout, this.selected);
  final _FuelPlot layout;
  final FuelPoint? selected;

  @override
  void paint(Canvas canvas, Size size) {
    final a = layout.area, p = layout.palette;
    final points = layout.points;

    // 1. Horizontal gridlines + Y-axis labels
    final gridPaint = Paint()
      ..color = p.line.withValues(alpha: p.isDark ? 0.52 : 0.72)
      ..strokeWidth = 1;
    for (int v = layout.low; v <= layout.high; v += layout.step) {
      final y = layout.y(v);
      if (v == layout.low) {
        canvas.drawLine(Offset(a.left, y), Offset(a.right, y), gridPaint);
      } else {
        for (double gx = a.left; gx < a.right; gx += 6) {
          canvas.drawLine(
            Offset(gx, y),
            Offset(math.min(gx + 3, a.right), y),
            gridPaint,
          );
        }
      }
      final text = layout.label(layout.axis(v));
      text.paint(canvas, Offset(size.width - text.width, y - text.height / 2));
      text.dispose();
    }

    // 2. X-axis labels
    final stampWidth = layout.labelWidth(layout.stamp(points.last.at));
    final steps = math.min(
      6,
      math.min(points.length - 1, (a.width / (stampWidth + 22)).floor()),
    );
    for (var n = 0; n <= steps; n++) {
      final ratio = steps == 0 ? 0.5 : n / steps;
      final at = points.first.at.add(
        Duration(milliseconds: (layout.duration * ratio).round()),
      );
      final text = layout.label(layout.stamp(at));
      final x = (a.left + a.width * ratio - text.width / 2).clamp(
        0.0,
        math.max(0.0, a.right - text.width),
      );
      text.paint(canvas, Offset(x.toDouble(), size.height - text.height - 2));
      text.dispose();
    }

    final maxGap = layout.daily
        ? const Duration(days: 1)
        : const Duration(hours: 2);

    List<(int, int)> segmentsFor(bool Function(FuelPoint) include) {
      final result = <(int, int)>[];
      int? start;
      for (int i = 0; i < points.length; i++) {
        if (!include(points[i])) {
          if (start != null) {
            result.add((start, i - 1));
            start = null;
          }
          continue;
        }
        if (start == null) {
          start = i;
        } else if (points[i].at.difference(points[i - 1].at) > maxGap) {
          result.add((start, i - 1));
          start = i;
        }
      }
      if (start != null) result.add((start, points.length - 1));
      return result;
    }

    final zone1Color = fuelLineColor(FuelZone.zone1, p);
    final zone2Color = fuelLineColor(FuelZone.zone2, p);

    // 3. Corridor shading where both Zone 1 and Zone 2 exist
    final bothSegments = layout.visible.length == 2
        ? segmentsFor((pt) => pt.zone2 != null)
        : const <(int, int)>[];
    final hasAnyDualSegment = bothSegments.any((seg) => seg.$2 > seg.$1);

    if (hasAnyDualSegment) {
      final corridorPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            zone2Color.withValues(alpha: p.isDark ? 0.16 : 0.12),
            zone1Color.withValues(alpha: p.isDark ? 0.08 : 0.06),
          ],
        ).createShader(a);
      for (final (start, end) in bothSegments) {
        if (start == end) continue;
        final corridor = Path()
          ..moveTo(layout.x(points[start]), layout.y(points[start].zone2!));
        for (int i = start + 1; i <= end; i++) {
          if (!layout.daily) {
            corridor.lineTo(
              layout.x(points[i]),
              layout.y(points[i - 1].zone2!),
            );
          }
          corridor.lineTo(layout.x(points[i]), layout.y(points[i].zone2!));
        }
        for (int i = end; i >= start; i--) {
          corridor.lineTo(layout.x(points[i]), layout.y(points[i].zone1));
          if (!layout.daily && i > start) {
            corridor.lineTo(layout.x(points[i]), layout.y(points[i - 1].zone1));
          }
        }
        corridor.close();
        canvas.drawPath(corridor, corridorPaint);
      }
    }

    // 4. Crosshair when inspecting
    if (selected != null) {
      final focusVal =
          selected!.value(layout.primaryZone) ?? selected!.zone1;
      final sx = layout.x(selected!);
      final sy = layout.y(focusVal);
      final crossPaint = Paint()
        ..color = p.textMuted.withValues(alpha: 0.7)
        ..strokeWidth = 1.1;
      for (double y = a.top; y < a.bottom; y += 6) {
        canvas.drawLine(
          Offset(sx, y),
          Offset(sx, math.min(y + 3, a.bottom)),
          crossPaint,
        );
      }
      final hCrossPaint = Paint()
        ..color = fuelLineColor(
          layout.primaryZone,
          p,
        ).withValues(alpha: 0.35)
        ..strokeWidth = 1;
      for (double x = a.left; x < a.right; x += 6) {
        canvas.drawLine(
          Offset(x, sy),
          Offset(math.min(x + 3, a.right), sy),
          hCrossPaint,
        );
      }
    }

    // 5. Series lines & endpoints
    for (final zone in layout.visible) {
      final color = fuelLineColor(zone, p);
      final isSecondary = zone == FuelZone.zone2;
      final segs = segmentsFor((pt) => pt.value(zone) != null);
      if (segs.isEmpty) continue;

      final line = Paint()
        ..color = color
        ..strokeWidth = isSecondary ? 2.1 : 2.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: p.isDark ? 0.20 : 0.14),
            color.withValues(alpha: 0),
          ],
        ).createShader(a);
      final dot = Paint()..color = color;
      final border = Paint()..color = p.panel;

      for (final (start, end) in segs) {
        final path = Path()
          ..moveTo(
            layout.x(points[start]),
            layout.y(points[start].value(zone)!),
          );
        for (int i = start + 1; i <= end; i++) {
          final px = layout.x(points[i]);
          final py = layout.y(points[i].value(zone)!);
          if (!layout.daily) {
            path.lineTo(px, layout.y(points[i - 1].value(zone)!));
          }
          path.lineTo(px, py);
        }

        final shouldFill =
            start < end && (layout.visible.length == 1 || !isSecondary);
        if (shouldFill) {
          canvas.drawPath(
            Path.from(path)
              ..lineTo(layout.x(points[end]), a.bottom)
              ..lineTo(layout.x(points[start]), a.bottom)
              ..close(),
            fillPaint,
          );
        }

        if (isSecondary) {
          for (final metric in path.computeMetrics()) {
            for (double d = 0; d < metric.length; d += 9) {
              canvas.drawPath(
                metric.extractPath(d, math.min(d + 5.5, metric.length)),
                line,
              );
            }
          }
        } else {
          if (p.hasGlow) {
            canvas.drawPath(
              path,
              Paint()
                ..color = color.withValues(alpha: 0.25)
                ..strokeWidth = 6
                ..style = PaintingStyle.stroke
                ..strokeCap = StrokeCap.round
                ..strokeJoin = StrokeJoin.round
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
            );
          }
          canvas.drawPath(path, line);
        }

        if (start == end || end == points.length - 1) {
          final tip = Offset(
            layout.x(points[end]),
            layout.y(points[end].value(zone)!),
          );
          if (end == points.length - 1) {
            canvas.drawCircle(
              tip,
              8.5,
              Paint()..color = color.withValues(alpha: 0.20),
            );
          }
          canvas.drawCircle(tip, 5.3, border);
          canvas.drawCircle(tip, 3.6, dot);
        }
      }

      if (selected != null && selected!.value(zone) != null) {
        final pos = Offset(
          layout.x(selected!),
          layout.y(selected!.value(zone)!),
        );
        canvas.drawCircle(
          pos,
          9.0,
          Paint()..color = color.withValues(alpha: 0.24),
        );
        canvas.drawCircle(pos, 5.6, border);
        canvas.drawCircle(pos, 3.9, dot);
      }
    }

    // 6. Period High & Low callout pills when not inspecting
    if (selected == null && points.length >= 3 && a.width >= 240) {
      final focusZone = layout.primaryZone;
      int? minIdx;
      int? maxIdx;
      for (int i = 0; i < points.length; i++) {
        final v = points[i].value(focusZone);
        if (v == null) continue;
        if (minIdx == null || v < points[minIdx].value(focusZone)!) {
          minIdx = i;
        }
        if (maxIdx == null || v >= points[maxIdx].value(focusZone)!) {
          maxIdx = i;
        }
      }
      if (minIdx != null &&
          maxIdx != null &&
          points[maxIdx].value(focusZone)! > points[minIdx].value(focusZone)!) {
        final accent = fuelLineColor(focusZone, p);
        _drawCallout(
          canvas,
          point: points[maxIdx],
          value: points[maxIdx].value(focusZone)!,
          above: true,
          accent: accent,
        );
        _drawCallout(
          canvas,
          point: points[minIdx],
          value: points[minIdx].value(focusZone)!,
          above: false,
          accent: accent,
        );
      }
    }
  }

  void _drawCallout(
    Canvas canvas, {
    required FuelPoint point,
    required int value,
    required bool above,
    required Color accent,
  }) {
    final p = layout.palette;
    final a = layout.area;
    final px = layout.x(point);
    final py = layout.y(value);
    final tag = '${above ? '▲' : '▼'} ${layout.axis(value)}';
    final tp = TextPainter(
      text: TextSpan(
        text: tag,
        style: TextStyle(
          fontSize: math.max(10.0, layout.fontSize - 1.5),
          fontWeight: FontWeight.w700,
          color: p.textPrimary,
          fontFamily: 'Segoe UI Variable',
          fontFamilyFallback: const ['Segoe UI', 'Roboto'],
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    final pillW = tp.width + 10;
    final pillH = tp.height + 4;
    final left = (px - pillW / 2)
        .clamp(a.left, math.max(a.left, a.right - pillW))
        .toDouble();
    final top = above
        ? math.max(2.0, py - pillH - 7)
        : math.min(a.bottom - pillH - 2, py + 7);
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, pillW, pillH),
      const Radius.circular(6),
    );
    canvas.drawRRect(
      rrect,
      Paint()..color = p.panelStrong.withValues(alpha: p.isDark ? 0.90 : 0.94),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = accent.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    tp.paint(canvas, Offset(left + 5, top + 2));
    tp.dispose();
  }

  @override
  bool shouldRepaint(_FuelPainter oldDelegate) =>
      oldDelegate.layout != layout || oldDelegate.selected != selected;
}
