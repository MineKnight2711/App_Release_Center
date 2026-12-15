import 'dart:async';
import 'dart:math' as math;

import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import 'gold_chart.dart';
import 'gold_dialog.dart';
import 'gold_prices.dart';
import 'gold_widget_service.dart';

class GoldDesktopWidgetApp extends StatefulWidget {
  const GoldDesktopWidgetApp({super.key, MethodChannel? channel})
    : channel = channel ?? GoldWidgetService.defaultChannel;

  final MethodChannel channel;

  @override
  State<GoldDesktopWidgetApp> createState() => _GoldDesktopWidgetAppState();
}

class _GoldDesktopWidgetAppState extends State<GoldDesktopWidgetApp> {
  Map<String, Object?> _snapshot = const {};
  bool _receivedSnapshot = false;

  @override
  void initState() {
    super.initState();
    widget.channel.setMethodCallHandler((call) async {
      if (call.method == 'snapshot') {
        _applySnapshot(call.arguments);
      }
      return null;
    });
    unawaited(_ready());
  }

  Future<void> _ready() async {
    for (var attempt = 0; attempt < 25; attempt++) {
      if (!mounted || _receivedSnapshot) return;
      try {
        final initial = await widget.channel.invokeMethod<dynamic>('ready');
        if (initial is Map) {
          _applySnapshot(initial);
          return;
        }
      } on MissingPluginException {
        // In AOT Release builds the Dart isolate can reach initState slightly
        // before the Win32 main thread finishes registering the channel.
      } catch (_) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  void _applySnapshot(dynamic raw) {
    if (!mounted || raw is! Map) return;
    _receivedSnapshot = true;
    setState(() {
      _snapshot = Map<String, Object?>.from(raw);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(widget.channel.invokeMethod<void>('rendered'));
      }
    });
  }

  Future<void> _sendAction(String type, [Map<String, Object?> extra = const {}]) {
    return widget.channel.invokeMethod<void>('action', {
      'type': type,
      ...extra,
    });
  }

  @override
  void dispose() {
    widget.channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeName = _snapshot['theme'] as String?;
    final choice =
        AppThemeChoice.values.where((t) => t.name == themeName).firstOrNull ??
        AppThemeChoice.console;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppCyberTheme.themeData(choice),
      home: Material(
        type: MaterialType.transparency,
        child: GoldDesktopWidgetCard(
          snapshot: _snapshot,
          onStartDrag: () =>
              unawaited(widget.channel.invokeMethod<void>('startDrag')),
          onSwitchProduct: () => unawaited(_sendAction('switchProduct')),
          onToggleTopmost: () => unawaited(_sendAction('toggleTopmost')),
          onOpenDialog: () => unawaited(_sendAction('openDialog')),
          onRefresh: () => unawaited(_sendAction('refresh')),
          onClose: () => unawaited(_sendAction('close')),
        ),
      ),
    );
  }
}

class GoldDesktopWidgetCard extends StatelessWidget {
  const GoldDesktopWidgetCard({
    super.key,
    required this.snapshot,
    this.onStartDrag,
    this.onSwitchProduct,
    this.onToggleTopmost,
    this.onOpenDialog,
    this.onRefresh,
    this.onClose,
  });

  final Map<String, Object?> snapshot;
  final VoidCallback? onStartDrag;
  final VoidCallback? onSwitchProduct;
  final VoidCallback? onToggleTopmost;
  final VoidCallback? onOpenDialog;
  final VoidCallback? onRefresh;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final sellColor = goldLineColor(GoldSide.sell, p);
    final buyColor = goldLineColor(GoldSide.buy, p);
    final loading = snapshot['loading'] == true;
    final hasData = snapshot['hasData'] == true;
    final topmost = snapshot['topmost'] != false;
    final error = snapshot['error'] as String?;
    final warning = snapshot['warning'] as String?;
    final productLabel = snapshot['productLabel'] as String? ?? 'Miếng SJC';
    final buy = snapshot['buy'] as String? ?? '—';
    final sell = snapshot['sell'] as String? ?? '—';
    final spread = snapshot['spread'] as String? ?? '—';
    final buyChange = snapshot['buyChange'] as String? ?? '—';
    final sellChange = snapshot['sellChange'] as String? ?? '—';
    final buyTrend = (snapshot['buyTrend'] as num?)?.toInt() ?? 0;
    final sellTrend = (snapshot['sellTrend'] as num?)?.toInt() ?? 0;
    final updatedAt = snapshot['updatedAt'] as String? ?? '';
    final sparkSell = [
      for (final n in (snapshot['sparklineSell'] as List? ?? const []))
        if (n is num) n.toInt(),
    ];
    final sparkBuy = [
      for (final n in (snapshot['sparklineBuy'] as List? ?? const []))
        if (n is num) n.toInt(),
    ];

    return Container(
      key: const Key('gold-desktop-widget'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: p.isDark
              ? [
                  Color.lerp(p.panelStrong, sellColor, p.hasGlow ? 0.08 : 0.05)!,
                  p.base,
                ]
              : [
                  Colors.white,
                  Color.lerp(p.base, sellColor, 0.04)!,
                ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: p.hasGlow
              ? sellColor.withValues(alpha: 0.45)
              : p.dialogBorder,
          width: 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: p.isDark ? 0.36 : 0.12),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: DefaultTextStyle(
        style: TextStyle(
          fontFamily: 'Segoe UI Variable',
          fontFamilyFallback: const ['Segoe UI', 'Roboto'],
          color: p.textPrimary,
          fontSize: 12,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 10, 11, 10),
          child: Column(
            mainAxisSize: MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top draggable header bar
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: onStartDrag == null
                          ? null
                          : (_) => onStartDrag!(),
                      child: Row(
                        children: [
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  sellColor.withValues(alpha: 0.26),
                                  sellColor.withValues(alpha: 0.1),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: sellColor.withValues(alpha: 0.42),
                              ),
                            ),
                            child: Icon(
                              Icons.toll_rounded,
                              size: 14,
                              color: sellColor,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'Vàng SJC',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: p.textPrimary,
                                  letterSpacing: -0.2,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  _WidgetPillButton(
                    key: const Key('gold-widget-product'),
                    label: productLabel,
                    tooltip: 'Đổi loại vàng (Miếng / Nhẫn SJC)',
                    onTap: onSwitchProduct,
                    palette: p,
                    accent: sellColor,
                  ),
                  const SizedBox(width: 4),
                  _WidgetIconAction(
                    key: const Key('gold-widget-pin'),
                    icon: topmost
                        ? Icons.push_pin_rounded
                        : Icons.push_pin_outlined,
                    tooltip: topmost
                        ? 'Đang ghim nổi trên cùng'
                        : 'Ghim nổi trên cùng',
                    active: topmost,
                    onTap: onToggleTopmost,
                    palette: p,
                    accent: sellColor,
                  ),
                  _WidgetIconAction(
                    key: const Key('gold-widget-expand'),
                    icon: Icons.open_in_full_rounded,
                    tooltip: 'Mở bảng Giá vàng chi tiết',
                    onTap: onOpenDialog,
                    palette: p,
                  ),
                  _WidgetIconAction(
                    key: const Key('gold-widget-close'),
                    icon: Icons.close_rounded,
                    tooltip: 'Tắt Widget giá vàng',
                    onTap: onClose,
                    palette: p,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (!hasData && error != null)
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          error,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.textMuted, fontSize: 12),
                        ),
                        const SizedBox(height: 6),
                        InkWell(
                          onTap: onRefresh,
                          borderRadius: BorderRadius.circular(6),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            child: Text(
                              'Thử lại',
                              style: TextStyle(
                                color: sellColor,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Two side-by-side quote tiles
                      Row(
                        children: [
                          Expanded(
                            child: _WidgetQuoteTile(
                              label: 'Mua vào',
                              price: buy,
                              change: buyChange,
                              trend: buyTrend,
                              accent: buyColor,
                              palette: p,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _WidgetQuoteTile(
                              label: 'Bán ra',
                              price: sell,
                              change: sellChange,
                              trend: sellTrend,
                              accent: sellColor,
                              highlight: true,
                              palette: p,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // Mini sparkline
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onOpenDialog,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: p.base.withValues(
                                alpha: p.isDark ? 0.55 : 0.72,
                              ),
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(
                                color: p.line.withValues(alpha: 0.65),
                              ),
                            ),
                            child: sparkSell.length >= 2
                                ? CustomPaint(
                                    painter: _WidgetSparklinePainter(
                                      sellValues: sparkSell,
                                      buyValues: sparkBuy,
                                      sellColor: sellColor,
                                      buyColor: buyColor,
                                    ),
                                    child: const SizedBox.expand(),
                                  )
                                : Center(
                                    child: Text(
                                      loading
                                          ? 'Đang cập nhật…'
                                          : 'Nhấn để mở biểu đồ chi tiết',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: p.textMuted,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 7),
              // Footer strip: Spread + status/time + refresh
              Row(
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Chênh ',
                            style: TextStyle(fontSize: 11, color: p.textMuted),
                          ),
                          Text(
                            spread == '—' ? '—' : '$spread tr',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (warning != null) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: p.warningSoft,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  warning,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: p.warning,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Text(
                              updatedAt,
                              style: TextStyle(
                                fontSize: 10.8,
                                color: p.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (loading)
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: SizedBox.square(
                        dimension: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.6,
                          color: sellColor,
                        ),
                      ),
                    )
                  else
                    _WidgetIconAction(
                      key: const Key('gold-widget-refresh'),
                      icon: Icons.refresh_rounded,
                      tooltip: 'Làm mới',
                      size: 13.5,
                      onTap: onRefresh,
                      palette: p,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WidgetQuoteTile extends StatelessWidget {
  const _WidgetQuoteTile({
    required this.label,
    required this.price,
    required this.change,
    required this.trend,
    required this.accent,
    required this.palette,
    this.highlight = false,
  });

  final String label;
  final String price;
  final String change;
  final int trend;
  final Color accent;
  final AppPalette palette;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final trendColor = trend > 0
        ? palette.success
        : trend < 0
        ? palette.danger
        : palette.textMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6.5),
      decoration: BoxDecoration(
        color: highlight
            ? Color.lerp(
                palette.panelStrong,
                accent,
                palette.isDark ? 0.09 : 0.06,
              )
            : palette.panelStrong.withValues(alpha: palette.isDark ? 0.72 : 1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: highlight
              ? accent.withValues(alpha: palette.isDark ? 0.42 : 0.35)
              : palette.line.withValues(alpha: 0.8),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.8,
                    fontWeight: FontWeight.w600,
                    color: palette.textMuted,
                  ),
                ),
              ),
              Text(
                change,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: trendColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              price,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.7,
                height: 1.15,
                color: highlight && palette.isDark ? accent : palette.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WidgetPillButton extends StatelessWidget {
  const _WidgetPillButton({
    super.key,
    required this.label,
    required this.tooltip,
    required this.onTap,
    required this.palette,
    required this.accent,
  });

  final String label;
  final String tooltip;
  final VoidCallback? onTap;
  final AppPalette palette;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final child = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: palette.isDark ? 0.14 : 0.1),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: accent.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(width: 3),
              Icon(
                Icons.swap_horiz_rounded,
                size: 12,
                color: accent,
              ),
            ],
          ),
        ),
      ),
    );
    if (Overlay.maybeOf(context) == null) {
      return Semantics(label: tooltip, child: child);
    }
    return Tooltip(message: tooltip, child: child);
  }
}

class _WidgetIconAction extends StatelessWidget {
  const _WidgetIconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.palette,
    this.active = false,
    this.accent,
    this.size = 14.5,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final AppPalette palette;
  final bool active;
  final Color? accent;
  final double size;

  @override
  Widget build(BuildContext context) {
    final activeColor = accent ?? palette.accent;
    final child = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.all(4.5),
          child: Icon(
            icon,
            size: size,
            color: active ? activeColor : palette.textMuted,
          ),
        ),
      ),
    );
    if (Overlay.maybeOf(context) == null) {
      return Semantics(label: tooltip, child: child);
    }
    return Tooltip(message: tooltip, child: child);
  }
}

class _WidgetSparklinePainter extends CustomPainter {
  const _WidgetSparklinePainter({
    required this.sellValues,
    required this.buyValues,
    required this.sellColor,
    required this.buyColor,
  });

  final List<int> sellValues;
  final List<int> buyValues;
  final Color sellColor;
  final Color buyColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (sellValues.length < 2 || size.width <= 4 || size.height <= 4) return;
    final hasBuy = buyValues.length == sellValues.length;
    var minVal = sellValues.reduce(math.min);
    var maxVal = sellValues.reduce(math.max);
    if (hasBuy) {
      minVal = math.min(minVal, buyValues.reduce(math.min));
      maxVal = math.max(maxVal, buyValues.reduce(math.max));
    }
    final pad = math.max(10000, ((maxVal - minVal) * 0.12).round());
    final low = minVal - pad;
    final high = maxVal + pad;
    final rect = Rect.fromLTWH(2, 3, size.width - 6, size.height - 6);

    Offset pointAt(int index, int value) {
      final dx = rect.left + (index / (sellValues.length - 1)) * rect.width;
      final dy = rect.bottom - ((value - low) / (high - low)) * rect.height;
      return Offset(dx, dy);
    }

    final sellOffsets = [
      for (int i = 0; i < sellValues.length; i++) pointAt(i, sellValues[i]),
    ];

    final sellPath = Path()..moveTo(sellOffsets.first.dx, sellOffsets.first.dy);
    for (int i = 1; i < sellOffsets.length; i++) {
      sellPath.lineTo(sellOffsets[i].dx, sellOffsets[i].dy);
    }

    if (hasBuy) {
      final buyOffsets = [
        for (int i = 0; i < buyValues.length; i++) pointAt(i, buyValues[i]),
      ];
      final corridor = Path.from(sellPath);
      for (int i = buyOffsets.length - 1; i >= 0; i--) {
        corridor.lineTo(buyOffsets[i].dx, buyOffsets[i].dy);
      }
      corridor.close();
      canvas.drawPath(
        corridor,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              sellColor.withValues(alpha: 0.2),
              buyColor.withValues(alpha: 0.08),
            ],
          ).createShader(rect),
      );
      final buyPath = Path()..moveTo(buyOffsets.first.dx, buyOffsets.first.dy);
      for (int i = 1; i < buyOffsets.length; i++) {
        buyPath.lineTo(buyOffsets[i].dx, buyOffsets[i].dy);
      }
      final buyLine = Paint()
        ..color = buyColor.withValues(alpha: 0.72)
        ..strokeWidth = 1.4
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      for (final metric in buyPath.computeMetrics()) {
        for (double d = 0; d < metric.length; d += 7) {
          canvas.drawPath(
            metric.extractPath(d, math.min(d + 4, metric.length)),
            buyLine,
          );
        }
      }
    } else {
      canvas.drawPath(
        Path.from(sellPath)
          ..lineTo(sellOffsets.last.dx, rect.bottom)
          ..lineTo(sellOffsets.first.dx, rect.bottom)
          ..close(),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              sellColor.withValues(alpha: 0.22),
              sellColor.withValues(alpha: 0.0),
            ],
          ).createShader(rect),
      );
    }

    canvas.drawPath(
      sellPath,
      Paint()
        ..color = sellColor
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final tip = sellOffsets.last;
    canvas.drawCircle(
      tip,
      5.0,
      Paint()..color = sellColor.withValues(alpha: 0.24),
    );
    canvas.drawCircle(tip, 2.7, Paint()..color = sellColor);
  }

  @override
  bool shouldRepaint(_WidgetSparklinePainter oldDelegate) =>
      !listEquals(oldDelegate.sellValues, sellValues) ||
      !listEquals(oldDelegate.buyValues, buyValues) ||
      oldDelegate.sellColor != sellColor ||
      oldDelegate.buyColor != buyColor;
}

bool listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Renders a draggable floating [GoldDesktopWidgetCard] inside AMC whenever the
/// native OS desktop channel is unavailable (for example, right after a hot
/// reload before the updated native runner executable has been restarted).
class GoldWidgetFallbackOverlay extends StatefulWidget {
  const GoldWidgetFallbackOverlay({super.key, this.service});

  final GoldWidgetService? service;

  @override
  State<GoldWidgetFallbackOverlay> createState() =>
      _GoldWidgetFallbackOverlayState();
}

class _GoldWidgetFallbackOverlayState extends State<GoldWidgetFallbackOverlay> {
  GoldWidgetService? _resolveService() {
    if (widget.service != null) return widget.service;
    return GoldWidgetService.ensureRegistered(
      onOpenDialog: () {
        final ctx = Get.key.currentContext;
        if (ctx != null) unawaited(showGoldPrices(ctx));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return _DraggableFallbackCard(resolveService: _resolveService);
  }
}

class _DraggableFallbackCard extends StatefulWidget {
  const _DraggableFallbackCard({required this.resolveService});

  final GoldWidgetService? Function() resolveService;

  @override
  State<_DraggableFallbackCard> createState() => _DraggableFallbackCardState();
}

class _DraggableFallbackCardState extends State<_DraggableFallbackCard> {
  Offset? _offset;

  @override
  Widget build(BuildContext context) {
    final service = widget.resolveService();
    if (service == null) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: Listenable.merge([service, service.repository]),
      builder: (context, _) {
        if (!service.enabled || !service.inAppFallback) {
          return const SizedBox.shrink();
        }
        return LayoutBuilder(
          builder: (context, box) {
            const width = 318.0;
            const height = 192.0;
            final maxLeft = math.max(8.0, box.maxWidth - width - 12);
            final maxTop = math.max(8.0, box.maxHeight - height - 12);
            final current =
                _offset ?? Offset(math.max(8.0, box.maxWidth - width - 20), 56);
            final clamped = Offset(
              current.dx.clamp(8.0, maxLeft),
              current.dy.clamp(8.0, maxTop),
            );
            final snapshot = service.buildSnapshot();

            return Stack(
              children: [
                Positioned(
                  left: clamped.dx,
                  top: clamped.dy,
                  width: width,
                  height: height,
                  child: GestureDetector(
                    onPanUpdate: (details) {
                      setState(() {
                        _offset = Offset(
                          (clamped.dx + details.delta.dx).clamp(8.0, maxLeft),
                          (clamped.dy + details.delta.dy).clamp(8.0, maxTop),
                        );
                      });
                    },
                    child: Material(
                      type: MaterialType.transparency,
                      child: GoldDesktopWidgetCard(
                        snapshot: snapshot,
                        onSwitchProduct: () =>
                            unawaited(service.switchProduct()),
                        onToggleTopmost: () =>
                            unawaited(service.setTopmost(!service.topmost)),
                        onOpenDialog: () {
                          final ctx = Get.key.currentContext ?? context;
                          unawaited(showGoldPrices(ctx));
                        },
                        onRefresh: () => unawaited(service.refresh()),
                        onClose: () => unawaited(service.setEnabled(false)),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

