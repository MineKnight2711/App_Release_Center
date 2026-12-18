import 'dart:math' as math;

import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'gold_prices.dart';

Color goldLineColor(GoldSide side, AppPalette palette) {
  final light = palette.brightness == Brightness.light;
  return side == GoldSide.buy
      ? (light ? const Color(0xff1d5fbf) : const Color(0xff79aaff))
      : (light ? const Color(0xffb4690e) : const Color(0xfff5c451));
}

class GoldSwatch extends StatelessWidget {
  const GoldSwatch(this.side, {super.key});
  final GoldSide side;
  @override
  Widget build(BuildContext context) {
    final color = goldLineColor(side, AppCyberTheme.palette);
    return SizedBox(
      width: 18,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (int i = 0; i < (side == GoldSide.buy ? 3 : 1); i++)
            Container(
              height: 3,
              width: side == GoldSide.buy ? 4.2 : 18,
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

class GoldChart extends StatefulWidget {
  const GoldChart({
    super.key,
    required this.points,
    required this.period,
    required this.side,
    required this.footer,
    this.onShowWeek,
  });
  final List<GoldPoint> points;
  final GoldPeriod period;
  final GoldSide? side;
  final Widget footer;
  final VoidCallback? onShowWeek;

  @override
  State<GoldChart> createState() => _GoldChartState();
}

class _GoldChartState extends State<GoldChart> {
  final _focus = FocusNode(debugLabel: 'Gold chart');
  int? _index;

  @override
  void didUpdateWidget(GoldChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.period != widget.period ||
        oldWidget.side != widget.side ||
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
    final last = widget.points.length - 1;
    if (last >= 0) {
      _set(((_index ?? (by < 0 ? last + 1 : -1)) + by).clamp(0, last));
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        _move(-1);
      case LogicalKeyboardKey.arrowRight:
        _move(1);
      case LogicalKeyboardKey.home:
        _set(0);
      case LogicalKeyboardKey.end:
        _set(widget.points.length - 1);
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
    final points = widget.points;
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
            ? p.accent.withValues(alpha: 0.22)
            : p.line.withValues(alpha: p.isDark ? 0.85 : 1),
      ),
    );

    if (points.isEmpty) {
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
                    daily ? 'Chưa có lịch sử' : 'Chưa có mốc giá hôm nay',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: p.textMuted,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (!daily && widget.onShowWeek != null) ...[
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

    final selected = _index == null ? null : points[_index!];
    final textSize = MediaQuery.textScalerOf(context).scale(12);
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 36 * textSize;
        final innerPadding = narrow ? 10.0 : 14.0;
        final canvasWidth = math.max(40.0, box.maxWidth - innerPadding * 2);
        final height =
            (narrow ? 186.0 : 200.0) + (textSize - 12).clamp(0, 10) * 3;
        final layout = _Plot(
          points,
          widget.period,
          widget.side,
          p,
          Size(canvasWidth, height),
          textSize,
        );
        void locate(Offset pos) => _set(layout.nearest(pos.dx));
        final current = selected ?? points.last;
        final index = _index ?? points.length - 1;
        String describe(GoldPoint point) =>
            '${layout.stamp(point.at)}, mua ${goldExact(point.buy)}, bán ${goldExact(point.sell)}';
        final detail = selected == null
            ? null
            : _Detail(
                point: selected,
                daily: daily,
                inline: narrow,
                focusedSide: widget.side,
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
                      label: 'Biểu đồ ${widget.period.label}, đồng mỗi lượng',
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
                            key: const Key('gold-chart'),
                            height: height,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Positioned.fill(
                                  child: CustomPaint(
                                    painter: _GoldPainter(layout, selected),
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
                              'Đang tích lũy dữ liệu',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12, color: p.textMuted),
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

class _Detail extends StatelessWidget {
  const _Detail({
    required this.point,
    required this.daily,
    required this.inline,
    required this.focusedSide,
  });
  final GoldPoint point;
  final bool daily, inline;
  final GoldSide? focusedSide;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    return Container(
      key: const Key('gold-detail'),
      padding: EdgeInsets.symmetric(
        horizontal: inline ? 2 : 12,
        vertical: inline ? 10 : 10,
      ),
      decoration: inline
          ? null
          : BoxDecoration(
              color: p.panelStrong.withValues(alpha: p.isDark ? 0.96 : 0.98),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: p.hasGlow
                    ? p.accent.withValues(alpha: 0.5)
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
                      '${daily ? '' : '${goldClock(point.at)} · '}${goldDate(point.at)}/${point.at.year} · ₫/lượng',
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
            for (final s in GoldSide.values)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Opacity(
                  opacity: focusedSide != null && focusedSide != s ? 0.55 : 1,
                  child: Row(
                    children: [
                      GoldSwatch(s),
                      const SizedBox(width: 6),
                      Text(
                        s == GoldSide.buy ? 'Mua' : 'Bán',
                        style: TextStyle(color: p.textMuted),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FittedBox(
                          alignment: Alignment.centerRight,
                          fit: BoxFit.scaleDown,
                          child: Text(
                            goldExact(point.value(s)),
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: s == GoldSide.sell && p.isDark
                                  ? goldLineColor(GoldSide.sell, p)
                                  : p.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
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
                        'Chênh lệch',
                        style: TextStyle(color: p.textMuted, fontSize: 11.2),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FittedBox(
                          alignment: Alignment.centerRight,
                          fit: BoxFit.scaleDown,
                          child: Text(
                            goldExact(point.spread),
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

class _Plot {
  _Plot(
    this.points,
    this.period,
    this.side,
    this.palette,
    this.size,
    this.fontSize,
  ) {
    final values = [
      for (final point in points)
        for (final s in visible) point.value(s),
    ];
    final min = values.reduce(math.min), max = values.reduce(math.max);
    final pad = math.max(10000, (max - min) * .045);
    final raw = (max - min + 2 * pad) / 5;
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
    low = ((min - pad) / step).floor() * step;
    high = ((max + pad) / step).ceil() * step;
    final widest = math.max(labelWidth(axis(low)), labelWidth(axis(high)));
    area = Rect.fromLTRB(
      6,
      fontSize + 4,
      math.max(12, size.width - widest - 14),
      size.height - fontSize - 20,
    );
  }
  final List<GoldPoint> points;
  final GoldPeriod period;
  bool get daily => period != GoldPeriod.day;
  final GoldSide? side;
  final AppPalette palette;
  final Size size;
  final double fontSize;
  late final int low, high, step;
  late final Rect area;
  List<GoldSide> get visible =>
      side == null ? const [GoldSide.sell, GoldSide.buy] : [side!];
  GoldSide get primarySide => side ?? GoldSide.sell;
  String stamp(DateTime at) => switch (period) {
    GoldPeriod.day => goldClock(at),
    GoldPeriod.year => goldMonthYear(at),
    GoldPeriod.week || GoldPeriod.month => goldDate(at),
  };
  String axis(int price) =>
      goldMillions(price).replaceFirst(RegExp(r'(?<=,\d)0$'), '');
  int get duration => points.last.at.difference(points.first.at).inMilliseconds;
  double x(GoldPoint point) => duration == 0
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

class _GoldPainter extends CustomPainter {
  _GoldPainter(this.layout, this.selected);
  final _Plot layout;
  final GoldPoint? selected;

  @override
  void paint(Canvas canvas, Size size) {
    final a = layout.area, p = layout.palette;
    final points = layout.points;

    // 1. Subtle horizontal gridlines + Y-axis labels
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

    // 2. X-axis date/time labels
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

    // 3. Contiguous segment discovery (respecting missing days or >15m intraday gaps)
    final maxGap = layout.daily
        ? const Duration(days: 1)
        : const Duration(minutes: 15);
    final segments = <(int, int)>[];
    var segStart = 0;
    for (int end = 0; end < points.length; end++) {
      if (end + 1 < points.length &&
          points[end + 1].at.difference(points[end].at) <= maxGap) {
        continue;
      }
      segments.add((segStart, end));
      segStart = end + 1;
    }

    // 4. Buy-Sell Spread Corridor shading when both series are shown
    if (layout.visible.length == 2) {
      final sellColor = goldLineColor(GoldSide.sell, p);
      final buyColor = goldLineColor(GoldSide.buy, p);
      final corridorPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            sellColor.withValues(alpha: p.isDark ? 0.16 : 0.13),
            buyColor.withValues(alpha: p.isDark ? 0.06 : 0.05),
          ],
        ).createShader(a);
      final underBuyPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            buyColor.withValues(alpha: p.isDark ? 0.08 : 0.06),
            buyColor.withValues(alpha: 0),
          ],
        ).createShader(a);

      for (final (start, end) in segments) {
        if (start == end) continue;
        final corridor = Path()
          ..moveTo(
            layout.x(points[start]),
            layout.y(points[start].sell),
          );
        for (int i = start + 1; i <= end; i++) {
          if (!layout.daily) {
            corridor.lineTo(
              layout.x(points[i]),
              layout.y(points[i - 1].sell),
            );
          }
          corridor.lineTo(layout.x(points[i]), layout.y(points[i].sell));
        }
        for (int i = end; i >= start; i--) {
          corridor.lineTo(layout.x(points[i]), layout.y(points[i].buy));
          if (!layout.daily && i > start) {
            corridor.lineTo(layout.x(points[i]), layout.y(points[i - 1].buy));
          }
        }
        corridor.close();
        canvas.drawPath(corridor, corridorPaint);

        final lower = Path()
          ..moveTo(layout.x(points[start]), layout.y(points[start].buy));
        for (int i = start + 1; i <= end; i++) {
          if (!layout.daily) {
            lower.lineTo(layout.x(points[i]), layout.y(points[i - 1].buy));
          }
          lower.lineTo(layout.x(points[i]), layout.y(points[i].buy));
        }
        lower
          ..lineTo(layout.x(points[end]), a.bottom)
          ..lineTo(layout.x(points[start]), a.bottom)
          ..close();
        canvas.drawPath(lower, underBuyPaint);
      }
    }

    // 5. Crosshair lines when inspecting
    if (selected != null) {
      final sx = layout.x(selected!);
      final sy = layout.y(selected!.value(layout.primarySide));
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
        ..color = goldLineColor(
          layout.primarySide,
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

    // 6. Series lines & endpoints
    for (final side in layout.visible) {
      final color = goldLineColor(side, p);
      final line = Paint()
        ..color = color
        ..strokeWidth = side == GoldSide.sell ? 2.5 : 2.1
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final singleFill = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: p.isDark ? 0.22 : 0.16),
            color.withValues(alpha: 0),
          ],
        ).createShader(a);
      final dot = Paint()..color = color;
      final border = Paint()..color = p.panel;
      final offsets = [
        for (final point in points)
          Offset(layout.x(point), layout.y(point.value(side))),
      ];

      for (final (start, end) in segments) {
        final path = Path()..moveTo(offsets[start].dx, offsets[start].dy);
        for (int i = start + 1; i <= end; i++) {
          if (!layout.daily) path.lineTo(offsets[i].dx, offsets[i - 1].dy);
          path.lineTo(offsets[i].dx, offsets[i].dy);
        }
        if (layout.visible.length == 1 && start < end) {
          canvas.drawPath(
            Path.from(path)
              ..lineTo(offsets[end].dx, a.bottom)
              ..lineTo(offsets[start].dx, a.bottom)
              ..close(),
            singleFill,
          );
        }
        if (side == GoldSide.buy) {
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
          if (end == points.length - 1) {
            canvas.drawCircle(
              offsets[end],
              8.5,
              Paint()..color = color.withValues(alpha: 0.20),
            );
          }
          canvas.drawCircle(offsets[end], 5.3, border);
          canvas.drawCircle(offsets[end], 3.6, dot);
        }
      }

      if (selected != null) {
        final pos = Offset(
          layout.x(selected!),
          layout.y(selected!.value(side)),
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

    // 7. Period High & Low callout pills when not hovering and wide enough
    if (selected == null && points.length >= 3 && a.width >= 240) {
      final focusSide = layout.primarySide;
      var minIdx = 0, maxIdx = 0;
      for (int i = 1; i < points.length; i++) {
        if (points[i].value(focusSide) < points[minIdx].value(focusSide)) {
          minIdx = i;
        }
        if (points[i].value(focusSide) >= points[maxIdx].value(focusSide)) {
          maxIdx = i;
        }
      }
      if (points[maxIdx].value(focusSide) > points[minIdx].value(focusSide)) {
        final accent = goldLineColor(focusSide, p);
        _drawCallout(
          canvas,
          point: points[maxIdx],
          value: points[maxIdx].value(focusSide),
          above: true,
          accent: accent,
        );
        _drawCallout(
          canvas,
          point: points[minIdx],
          value: points[minIdx].value(focusSide),
          above: false,
          accent: accent,
        );
      }
    }
  }

  void _drawCallout(
    Canvas canvas, {
    required GoldPoint point,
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
  bool shouldRepaint(_GoldPainter oldDelegate) =>
      oldDelegate.layout != layout || oldDelegate.selected != selected;
}
