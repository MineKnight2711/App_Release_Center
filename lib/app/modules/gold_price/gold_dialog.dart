import 'dart:async';
import 'dart:io';

import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import 'fuel_chart.dart';
import 'fuel_controller.dart';
import 'fuel_prices.dart';
import 'gold_chart.dart';
import 'gold_controller.dart';
import 'gold_prices.dart';
import 'gold_widget_service.dart';

bool _goldDialogVisible = false;

Future<void> showFuelPrices(BuildContext context) =>
    showGoldPrices(context, initialAsset: MarketAsset.fuel);

Future<void> showGoldPrices(
  BuildContext context, {
  MarketAsset? initialAsset,
}) async {
  if (isMacStoreBuild) return;
  if (Get.isRegistered<AppShellController>()) {
    Get.find<AppShellController>().openTool(
      'goldPrice',
      marketAsset: initialAsset?.name,
    );
    return;
  }
  if (_goldDialogVisible) return;
  _goldDialogVisible = true;
  try {
    final widgetService = Get.isRegistered<GoldWidgetService>()
        ? Get.find<GoldWidgetService>()
        : null;
    final fuelController = Get.isRegistered<FuelRepository>()
        ? FuelController(Get.find<FuelRepository>())
        : null;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: initialAsset == MarketAsset.fuel
          ? 'Giá xăng dầu'
          : 'Giá vàng',
      barrierColor: Colors.black.withValues(alpha: 0.64),
      transitionDuration: const Duration(milliseconds: 210),
      pageBuilder: (_, _, _) => GoldDialog(
        controller: GoldController(Get.find<GoldRepository>()),
        fuelController: fuelController,
        initialAsset: initialAsset,
        widgetService: widgetService,
      ),
      transitionBuilder: (context, animation, _, child) {
        final reduceMotion =
            MediaQuery.maybeOf(context)?.disableAnimations ?? false;
        if (reduceMotion) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    );
  } finally {
    _goldDialogVisible = false;
  }
}

class GoldDialog extends StatefulWidget {
  const GoldDialog({
    super.key,
    required this.controller,
    this.fuelController,
    this.initialAsset,
    this.widgetService,
    this.embedded = false,
    this.onClose,
  });

  final GoldController controller;
  final FuelController? fuelController;
  final MarketAsset? initialAsset;
  final GoldWidgetService? widgetService;
  final bool embedded;
  final VoidCallback? onClose;

  @override
  State<GoldDialog> createState() => _GoldDialogState();
}

class _GoldDialogState extends State<GoldDialog> {
  late final String _controllerTag = UniqueKey().toString();
  late final String _fuelControllerTag = UniqueKey().toString();
  GoldWidgetService? _localWidgetService;
  late MarketAsset _asset;
  Worker? _shellMarketWorker;

  bool get _hasFuel => widget.fuelController != null;

  @override
  void initState() {
    super.initState();
    _asset = !_hasFuel
        ? MarketAsset.gold
        : (widget.initialAsset ??
              widget.widgetService?.asset ??
              MarketAsset.gold);
    if (widget.embedded && Get.isRegistered<AppShellController>()) {
      final shell = Get.find<AppShellController>();
      _shellMarketWorker = ever<int>(shell.marketOpenNonce, (_) {
        final requested = shell.marketInitialAsset.value;
        if (requested == MarketAsset.fuel.name) {
          _selectAsset(MarketAsset.fuel);
        } else if (requested == MarketAsset.gold.name) {
          _selectAsset(MarketAsset.gold);
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMarketVisibility();
  }

  void _updateMarketVisibility() {
    final active = TickerMode.of(context);
    widget.controller.setVisible(active && _asset == MarketAsset.gold);
    widget.fuelController?.setVisible(active && _asset == MarketAsset.fuel);
  }

  GoldWidgetService get _effectiveWidgetService {
    if (widget.widgetService != null) return widget.widgetService!;
    final global = GoldWidgetService.ensureRegistered(
      repository: widget.controller.repository,
      fuelRepository: widget.fuelController?.repository,
      onOpenAssetDialog: (asset) {
        final ctx = Get.key.currentContext;
        if (ctx != null) unawaited(showGoldPrices(ctx, initialAsset: asset));
      },
    );
    if (global != null) return global;
    return _localWidgetService ??= GoldWidgetService(
      repository: widget.controller.repository,
      fuelRepository: widget.fuelController?.repository,
      desktopSupported: true,
    );
  }

  void _selectAsset(MarketAsset next) {
    if (!_hasFuel || _asset == next) return;
    setState(() => _asset = next);
    _updateMarketVisibility();
  }

  @override
  void dispose() {
    _shellMarketWorker?.dispose();
    _goldDialogVisible = false;
    _localWidgetService?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final activeAccent = _asset == MarketAsset.fuel
        ? fuelLineColor(FuelZone.zone1, p)
        : goldLineColor(GoldSide.sell, p);
    final narrow = MediaQuery.sizeOf(context).width < 580;
    final widgetService = _effectiveWidgetService;
    final radius = widget.embedded ? 12.0 : 20.0;

    final card = DecoratedBox(
      key: widget.embedded ? const Key('gold-dialog') : null,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: p.isDark
              ? [
                  Color.lerp(
                    p.panelStrong,
                    activeAccent,
                    p.hasGlow ? 0.065 : 0.04,
                  )!,
                  p.panel,
                  p.base,
                ]
              : [
                  Colors.white,
                  Color.lerp(Colors.white, activeAccent, 0.025)!,
                  p.base,
                ],
          stops: const [0.0, 0.45, 1.0],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: p.hasGlow
              ? activeAccent.withValues(alpha: 0.46)
              : (widget.embedded ? p.cardBorder : p.dialogBorder),
          width: 1.1,
        ),
        boxShadow: widget.embedded
            ? const []
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: p.isDark ? 0.46 : 0.14),
                  blurRadius: 32,
                  offset: const Offset(0, 14),
                ),
                if (p.hasGlow)
                  BoxShadow(
                    color: activeAccent.withValues(alpha: 0.14),
                    blurRadius: 28,
                    spreadRadius: -4,
                  ),
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(
          children: [
            if (p.hasScanlines)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _GoldScanlinePainter(
                      color: p.accent.withValues(alpha: 0.055),
                    ),
                  ),
                ),
              ),
            if (p.hasCornerBrackets)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _GoldCornerBracketPainter(
                      color: activeAccent.withValues(alpha: 0.6),
                    ),
                  ),
                ),
              ),
            DefaultTextStyle(
              style: TextStyle(
                fontFamily: 'Segoe UI Variable',
                fontFamilyFallback: const ['Segoe UI', 'Roboto'],
                fontSize: 14,
                color: p.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              child: GetBuilder<GoldController>(
                init: widget.controller,
                tag: _controllerTag,
                builder: (goldCtrl) {
                  Widget buildContent(FuelController? fuelCtrl) {
                    final isFuel =
                        _asset == MarketAsset.fuel && fuelCtrl != null;
                    final padding = narrow ? 14.0 : 24.0;
                    return SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              padding,
                              narrow ? 12 : 14,
                              padding,
                              narrow ? 11 : 13,
                            ),
                            child: _Header(
                              controller: goldCtrl,
                              fuelController: fuelCtrl,
                              asset: isFuel
                                  ? MarketAsset.fuel
                                  : MarketAsset.gold,
                              onSelectAsset: _hasFuel ? _selectAsset : null,
                              widgetService: widgetService,
                              onClose: widget.onClose,
                            ),
                          ),
                          Divider(
                            color: p.hasGlow
                                ? activeAccent.withValues(alpha: 0.2)
                                : p.line,
                            height: 1,
                          ),
                          if (_hasFuel)
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                padding,
                                narrow ? 10 : 12,
                                padding,
                                0,
                              ),
                              child: isFuel
                                  ? _FuelProductBar(controller: fuelCtrl)
                                  : _GoldProductBar(controller: goldCtrl),
                            ),
                          if (isFuel)
                            _buildFuelBody(fuelCtrl, p, narrow, padding)
                          else
                            _buildGoldBody(goldCtrl, p, narrow, padding),
                        ],
                      ),
                    );
                  }

                  if (widget.fuelController == null) {
                    return buildContent(null);
                  }
                  return GetBuilder<FuelController>(
                    init: widget.fuelController,
                    tag: _fuelControllerTag,
                    builder: buildContent,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );

    if (widget.embedded) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: card,
          ),
        ),
      );
    }

    return Dialog(
      key: const Key('gold-dialog'),
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: EdgeInsets.all(narrow ? 10 : 26),
      constraints: const BoxConstraints(maxWidth: 820),
      child: card,
    );
  }

  Widget _buildGoldBody(
    GoldController c,
    AppPalette p,
    bool narrow,
    double padding,
  ) {
    final sellAccent = goldLineColor(GoldSide.sell, p);
    final data = c.prices;
    final now = c.now;
    final points = data?.points(c.period, now) ?? const <GoldPoint>[];
    if (data == null) {
      return _LoadingOrErrorPane(
        loading: c.loading,
        loadingMessage: 'Đang đồng bộ bảng giá SJC…',
        error: c.error,
        accent: sellAccent,
        onRetry: c.reload,
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(
        padding,
        narrow ? 10 : 13,
        padding,
        narrow ? 4 : 6,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Prices(
            c,
            data.latest,
            points.length >= 2 ? points.first : null,
            GoldRangeStats.compute(
              points,
              data.latest,
              side: c.side ?? GoldSide.sell,
            ),
          ),
          const SizedBox(height: 12),
          _Periods(c, points),
          const SizedBox(height: 8),
          GoldChart(
            points: points,
            period: c.period,
            side: c.side,
            onShowWeek: () => c.selectPeriod(GoldPeriod.week),
            footer: _Footer(c, data, now),
          ),
        ],
      ),
    );
  }

  Widget _buildFuelBody(
    FuelController c,
    AppPalette p,
    bool narrow,
    double padding,
  ) {
    final fuelAccent = fuelLineColor(FuelZone.zone1, p);
    final data = c.prices;
    final now = c.now;
    final points = data?.points(c.period, now) ?? const <FuelPoint>[];
    if (data == null) {
      return _LoadingOrErrorPane(
        loading: c.loading,
        loadingMessage: 'Đang đồng bộ bảng giá xăng Petrolimex…',
        error: c.error,
        accent: fuelAccent,
        onRetry: c.reload,
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(
        padding,
        narrow ? 10 : 13,
        padding,
        narrow ? 4 : 6,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _FuelPricesSection(
            c,
            data,
            points.length >= 2 ? points.first : null,
            FuelRangeStats.compute(
              points,
              data.latest,
              zone: c.zone ?? FuelZone.zone1,
            ),
          ),
          const SizedBox(height: 12),
          _FuelPeriods(c, points),
          const SizedBox(height: 8),
          FuelChart(
            points: points,
            period: c.period,
            zone: c.zone,
            onShowWeek: () => c.selectPeriod(GoldPeriod.week),
            onClearZoneFilter: c.zone == null ? null : () => c.toggle(c.zone!),
            footer: _FuelFooter(c, data, now),
          ),
        ],
      ),
    );
  }
}

class _LoadingOrErrorPane extends StatelessWidget {
  const _LoadingOrErrorPane({
    required this.loading,
    required this.loadingMessage,
    required this.error,
    required this.accent,
    required this.onRetry,
  });

  final bool loading;
  final String loadingMessage;
  final String? error;
  final Color accent;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    return SizedBox(
      height: 320,
      child: Center(
        child: loading
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.6,
                      color: accent,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    loadingMessage,
                    style: TextStyle(color: p.textMuted, fontSize: 13),
                  ),
                ],
              )
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: p.panelStrong,
                        shape: BoxShape.circle,
                        border: Border.all(color: p.line),
                      ),
                      child: Icon(
                        Icons.cloud_off_outlined,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      error ?? 'Chưa có dữ liệu',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text('Thử lại'),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.controller,
    required this.widgetService,
    this.fuelController,
    this.asset = MarketAsset.gold,
    this.onSelectAsset,
    this.onClose,
  });
  final GoldController controller;
  final FuelController? fuelController;
  final MarketAsset asset;
  final ValueChanged<MarketAsset>? onSelectAsset;
  final GoldWidgetService widgetService;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final isFuel = asset == MarketAsset.fuel && fuelController != null;
    final activeAccent = isFuel
        ? fuelLineColor(FuelZone.zone1, p)
        : goldLineColor(GoldSide.sell, p);

    final brand = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                activeAccent.withValues(alpha: p.isDark ? 0.28 : 0.18),
                activeAccent.withValues(alpha: p.isDark ? 0.10 : 0.06),
              ],
            ),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: activeAccent.withValues(alpha: p.isDark ? 0.48 : 0.35),
            ),
            boxShadow: p.hasGlow
                ? [
                    BoxShadow(
                      color: activeAccent.withValues(alpha: 0.24),
                      blurRadius: 12,
                      spreadRadius: -2,
                    ),
                  ]
                : null,
          ),
          child: Icon(
            isFuel ? Icons.local_gas_station_rounded : Icons.toll_rounded,
            size: 22,
            color: activeAccent,
          ),
        ),
        const SizedBox(width: 11),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isFuel ? 'Giá xăng dầu' : 'Giá vàng',
              style: TextStyle(
                color: p.textPrimary,
                fontSize: 18.5,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.45,
                height: 1.15,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              isFuel
                  ? '${fuelController!.product.subtitle} · Đồng/lít'
                  : '${controller.product.subtitle} · Triệu đồng/lượng',
              style: TextStyle(
                color: p.textMuted,
                fontSize: 11.8,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ],
    );

    final primarySwitcher = onSelectAsset != null
        ? _AssetSwitcher(
            selected: asset,
            onSelect: onSelectAsset!,
          )
        : _ProductSwitcher(controller: controller);
    final widgetToggle = widgetService.supported
        ? _WidgetToggleButton(service: widgetService, activeAsset: asset)
        : null;
    final close = IconButton(
      onPressed: () {
        if (onClose != null) {
          onClose!();
        } else {
          Navigator.of(context).pop();
        }
      },
      tooltip: 'Đóng',
      color: p.textMuted,
      icon: const Icon(Icons.close_rounded, size: 19),
    );

    return LayoutBuilder(
      builder: (context, box) {
        final compactHeader =
            box.maxWidth < MediaQuery.textScalerOf(context).scale(560);
        if (!compactHeader) {
          return Row(
            children: [
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: brand,
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: primarySwitcher,
                    ),
                    if (widgetToggle != null)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: widgetToggle,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              close,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(fit: BoxFit.scaleDown, child: brand),
                  ),
                ),
                const SizedBox(width: 6),
                close,
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: primarySwitcher,
                ),
                if (widgetToggle != null)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: widgetToggle,
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _AssetSwitcher extends StatelessWidget {
  const _AssetSwitcher({required this.selected, required this.onSelect});

  final MarketAsset selected;
  final ValueChanged<MarketAsset> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final activeAccent = selected == MarketAsset.fuel
        ? fuelLineColor(FuelZone.zone1, p)
        : goldLineColor(GoldSide.sell, p);

    Widget segment(MarketAsset item, IconData icon, String label, Color accent) {
      final isSelected = selected == item;
      return Semantics(
        button: true,
        selected: isSelected,
        child: Material(
          color: isSelected
              ? (p.isDark
                    ? Color.lerp(p.surfaceHighest, accent, 0.16)!
                    : Colors.white)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            key: Key('market-asset-${item.code}'),
            onTap: () => onSelect(item),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: isSelected
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: accent.withValues(alpha: p.isDark ? 0.48 : 0.36),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: p.isDark ? 0.18 : 0.05,
                          ),
                          blurRadius: 6,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    )
                  : null,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      size: 14,
                      color: isSelected ? accent : p.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12.8,
                        fontWeight: isSelected
                            ? FontWeight.w700
                            : FontWeight.w600,
                        color: isSelected ? p.textPrimary : p.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      key: const Key('market-asset-switcher'),
      decoration: BoxDecoration(
        color: p.base.withValues(alpha: p.isDark ? 0.85 : 1),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: p.hasGlow
              ? activeAccent.withValues(alpha: 0.28)
              : p.line.withValues(alpha: 0.9),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: segment(
                MarketAsset.gold,
                Icons.toll_rounded,
                'Vàng',
                goldLineColor(GoldSide.sell, p),
              ),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: segment(
                MarketAsset.fuel,
                Icons.local_gas_station_rounded,
                'Xăng dầu',
                fuelLineColor(FuelZone.zone1, p),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GoldProductBar extends StatelessWidget {
  const _GoldProductBar({required this.controller});
  final GoldController controller;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 8,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: _ProductSwitcher(controller: controller),
        ),
        Text(
          'SJC 99,99% · Triệu ₫/lượng',
          style: TextStyle(
            fontSize: 11.8,
            fontWeight: FontWeight.w500,
            color: p.textMuted,
          ),
        ),
      ],
    );
  }
}

class _FuelProductBar extends StatelessWidget {
  const _FuelProductBar({required this.controller});
  final FuelController controller;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final adj = controller.prices?.adjustmentChange;
    final isUp = adj != null && adj > 0;
    final isDown = adj != null && adj < 0;
    final adjColor = isUp
        ? p.success
        : isDown
        ? p.danger
        : p.textMuted;

    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 8,
      children: [
        _FuelProductSwitcher(controller: controller),
        if (adj != null)
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: isUp
                    ? p.successSoft
                    : isDown
                    ? p.dangerSoft
                    : p.base.withValues(alpha: p.isDark ? 0.55 : 0.85),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isUp
                      ? p.successBorder
                      : isDown
                      ? p.dangerBorder
                      : p.line,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Kỳ điều chỉnh ',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: p.textMuted,
                    ),
                  ),
                  Text(
                    fuelSignedDelta(adj),
                    style: TextStyle(
                      fontSize: 11.8,
                      fontWeight: FontWeight.w700,
                      color: adjColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _FuelProductSwitcher extends StatelessWidget {
  const _FuelProductSwitcher({required this.controller});
  final FuelController controller;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final fuelAccent = fuelLineColor(FuelZone.zone1, p);

    Widget buildChip(FuelProduct product) {
      final selected = controller.product == product;
      return Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected
              ? (p.isDark
                    ? Color.lerp(p.surfaceHighest, fuelAccent, 0.16)!
                    : Colors.white)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            key: Key('fuel-product-${product.code}'),
            onTap: () => controller.selectProduct(product),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
              decoration: selected
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: fuelAccent.withValues(
                          alpha: p.isDark ? 0.45 : 0.35,
                        ),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: p.isDark ? 0.18 : 0.05,
                          ),
                          blurRadius: 6,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    )
                  : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    product == FuelProduct.do005s
                        ? Icons.oil_barrel_outlined
                        : Icons.local_gas_station_outlined,
                    size: 13.5,
                    color: selected ? fuelAccent : p.textMuted,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    product.label,
                    style: TextStyle(
                      fontSize: 12.4,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: selected ? p.textPrimary : p.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      key: const Key('fuel-product'),
      decoration: BoxDecoration(
        color: p.base.withValues(alpha: p.isDark ? 0.85 : 1),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: p.hasGlow
              ? fuelAccent.withValues(alpha: 0.28)
              : p.line.withValues(alpha: 0.9),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final product in FuelProduct.values) buildChip(product),
          ],
        ),
      ),
    );
  }
}

class _ProductSwitcher extends StatelessWidget {
  const _ProductSwitcher({required this.controller});
  final GoldController controller;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final sellAccent = goldLineColor(GoldSide.sell, p);
    return DecoratedBox(
      key: const Key('gold-product'),
      decoration: BoxDecoration(
        color: p.base.withValues(alpha: p.isDark ? 0.85 : 1),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: p.hasGlow
              ? sellAccent.withValues(alpha: 0.28)
              : p.line.withValues(alpha: 0.9),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < GoldProduct.values.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Flexible(
                child: _ProductSegment(
                  product: GoldProduct.values[i],
                  selected: controller.product == GoldProduct.values[i],
                  onTap: () => controller.selectProduct(GoldProduct.values[i]),
                  palette: p,
                  accent: sellAccent,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ProductSegment extends StatelessWidget {
  const _ProductSegment({
    required this.product,
    required this.selected,
    required this.onTap,
    required this.palette,
    required this.accent,
  });

  final GoldProduct product;
  final bool selected;
  final VoidCallback onTap;
  final AppPalette palette;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? (palette.isDark
                  ? Color.lerp(palette.surfaceHighest, accent, 0.14)!
                  : Colors.white)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          key: Key('gold-product-${product.code}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: selected
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: accent.withValues(
                        alpha: palette.isDark ? 0.45 : 0.35,
                      ),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: palette.isDark ? 0.18 : 0.05,
                        ),
                        blurRadius: 6,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  )
                : null,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    product == GoldProduct.bar
                        ? Icons.view_agenda_outlined
                        : Icons.trip_origin_rounded,
                    size: 13.5,
                    color: selected ? accent : palette.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    product.label,
                    style: TextStyle(
                      fontSize: 12.8,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: selected
                          ? palette.textPrimary
                          : palette.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WidgetToggleButton extends StatelessWidget {
  const _WidgetToggleButton({
    required this.service,
    this.activeAsset = MarketAsset.gold,
  });
  final GoldWidgetService service;
  final MarketAsset activeAsset;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final activeAccent = activeAsset == MarketAsset.fuel
        ? fuelLineColor(FuelZone.zone1, p)
        : goldLineColor(GoldSide.sell, p);

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final active = service.enabled;
        final borderColor = active
            ? activeAccent.withValues(alpha: p.isDark ? 0.65 : 0.52)
            : (p.hasGlow ? p.accent.withValues(alpha: 0.3) : p.line);
        final bgColor = active
            ? activeAccent.withValues(alpha: p.isDark ? 0.16 : 0.12)
            : (p.isDark
                  ? p.panelStrong.withValues(alpha: 0.85)
                  : Colors.white);

        return Semantics(
          button: true,
          toggled: active,
          label: 'Widget giá vàng & xăng màn hình',
          child: Tooltip(
            message: active
                ? 'Đang bật Widget màn hình (Windows & macOS) · Nhấn để tắt'
                : 'Bật Widget giá vàng & xăng nổi trên màn hình (Windows & macOS)',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: const Key('gold-widget-toggle'),
                onTap: () async {
                  if (!service.enabled && service.canSwitchAsset) {
                    await service.switchAsset(activeAsset);
                  }
                  await service.toggle();
                  final err = service.platformError;
                  if (err != null && context.mounted) {
                    ScaffoldMessenger.maybeOf(
                      context,
                    )?.showSnackBar(SnackBar(content: Text(err)));
                  } else if (service.enabled &&
                      service.consumeFallbackHint() &&
                      !Platform.environment.containsKey('FLUTTER_TEST') &&
                      context.mounted) {
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(
                        duration: Duration(seconds: 5),
                        content: Text(
                          'Đã bật Widget nổi trong AMC. Khởi động lại bản build mới 1 lần để tách Widget độc lập ra ngoài màn hình Desktop.',
                        ),
                      ),
                    );
                  }
                },
                borderRadius: BorderRadius.circular(10),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7.5,
                  ),
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: borderColor),
                    boxShadow: active && p.hasGlow
                        ? [
                            BoxShadow(
                              color: activeAccent.withValues(alpha: 0.24),
                              blurRadius: 12,
                              spreadRadius: -3,
                            ),
                          ]
                        : null,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          active
                              ? Icons.widgets_rounded
                              : Icons.widgets_outlined,
                          size: 15.5,
                          color: active ? activeAccent : p.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Widget',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: active ? p.textPrimary : p.textMuted,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5.5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: active
                                ? p.successSoft
                                : p.base.withValues(
                                    alpha: p.isDark ? 0.7 : 0.9,
                                  ),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: active
                                  ? p.successBorder
                                  : p.line.withValues(alpha: 0.8),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 5.5,
                                height: 5.5,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: active ? p.success : p.textFaint,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                active ? 'BẬT' : 'TẮT',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.3,
                                  color: active ? p.success : p.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Prices extends StatelessWidget {
  const _Prices(this.c, this.latest, this.start, this.rangeStats);
  final GoldController c;
  final GoldPoint latest;
  final GoldPoint? start;
  final GoldRangeStats? rangeStats;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    return LayoutBuilder(
      builder: (context, box) {
        final compact =
            box.maxWidth < MediaQuery.textScalerOf(context).scale(540);
        final ultraNarrow =
            box.maxWidth < MediaQuery.textScalerOf(context).scale(340);

        Widget quoteCard(GoldSide side) {
          final value = latest.value(side);
          final first = start?.value(side);
          final delta = goldPercentDelta(value, first);
          final change = goldPercentLabel(delta);
          final absDelta = first == null ? null : value - first;
          final selected = c.side == side;
          final muted = c.side != null && c.side != side;
          final label = side == GoldSide.buy ? 'Mua vào' : 'Bán ra';
          final accent = goldLineColor(side, p);
          final isPositive = delta != null && delta > 0;
          final isNegative = delta != null && delta < 0;
          final deltaColor = isPositive
              ? p.success
              : isNegative
              ? p.danger
              : p.textMuted;
          final badgeBg = isPositive
              ? p.successSoft
              : isNegative
              ? p.dangerSoft
              : p.base.withValues(alpha: p.isDark ? 0.6 : 0.85);
          final badgeBorder = isPositive
              ? p.successBorder
              : isNegative
              ? p.dangerBorder
              : p.line;

          return Semantics(
            button: true,
            selected: selected,
            hint: selected
                ? 'Hiện cả hai đường giá'
                : 'Chỉ xem giá ${label.toLowerCase()}',
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 160),
              opacity: muted ? 0.46 : 1.0,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: Key('gold-${side.name}'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => c.toggle(side),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: EdgeInsets.fromLTRB(
                      compact ? 12 : 15,
                      compact ? 10 : 12,
                      compact ? 12 : 15,
                      compact ? 10 : 12,
                    ),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: side == GoldSide.sell
                            ? [
                                Color.lerp(
                                  p.panelStrong,
                                  accent,
                                  p.isDark ? 0.10 : 0.055,
                                )!,
                                p.panelStrong.withValues(
                                  alpha: p.isDark ? 0.85 : 1,
                                ),
                              ]
                            : [
                                Color.lerp(
                                  p.panelStrong,
                                  accent,
                                  p.isDark ? 0.06 : 0.03,
                                )!,
                                p.panelStrong.withValues(
                                  alpha: p.isDark ? 0.82 : 1,
                                ),
                              ],
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: selected
                            ? accent
                            : (side == GoldSide.sell
                                  ? accent.withValues(
                                      alpha: p.isDark ? 0.34 : 0.28,
                                    )
                                  : p.line.withValues(alpha: 0.9)),
                        width: selected ? 1.4 : 1.0,
                      ),
                      boxShadow: [
                        if (selected && p.hasGlow)
                          BoxShadow(
                            color: accent.withValues(alpha: 0.22),
                            blurRadius: 16,
                            spreadRadius: -3,
                          )
                        else if (!p.isDark)
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.03),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              GoldSwatch(side),
                              const SizedBox(width: 7),
                              Text(
                                label,
                                style: TextStyle(
                                  color: selected ? p.textPrimary : p.textMuted,
                                  fontSize: 13.2,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (selected) ...[
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.visibility_rounded,
                                  size: 13,
                                  color: accent,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            goldMillions(value),
                            style: TextStyle(
                              color: side == GoldSide.sell && p.isDark && !muted
                                  ? Color.lerp(p.textPrimary, accent, 0.38)
                                  : p.textPrimary,
                              fontSize: compact ? 29 : 36,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -1.2,
                              height: 1.15,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: badgeBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: badgeBorder.withValues(alpha: 0.75),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (isPositive || isNegative) ...[
                                      Icon(
                                        isPositive
                                            ? Icons.trending_up_rounded
                                            : Icons.trending_down_rounded,
                                        size: 13,
                                        color: deltaColor,
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    Text(
                                      change,
                                      style: TextStyle(
                                        fontSize: 12.2,
                                        fontWeight: FontWeight.w700,
                                        color: deltaColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (absDelta != null && !compact) ...[
                                const SizedBox(width: 7),
                                Text(
                                  goldSignedMillions(absDelta),
                                  style: TextStyle(
                                    fontSize: 11.8,
                                    fontWeight: FontWeight.w600,
                                    color: p.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        final spreadPct = latest.sell > 0
            ? (100 * latest.spread / latest.sell)
                  .toStringAsFixed(2)
                  .replaceAll('.', ',')
            : null;

        Widget summaryCard({required bool horizontal}) {
          final sellAccent = goldLineColor(GoldSide.sell, p);
          final stats = rangeStats;

          return Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 12 : 14,
              vertical: compact ? 10 : 12,
            ),
            decoration: BoxDecoration(
              color: p.panelStrong.withValues(alpha: p.isDark ? 0.65 : 0.9),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.line.withValues(alpha: 0.85)),
            ),
            child: horizontal
                ? Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Chênh lệch',
                              style: TextStyle(
                                color: p.textMuted,
                                fontSize: 12.8,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              goldMillions(latest.spread),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                            if (spreadPct != null) ...[
                              const SizedBox(width: 6),
                              Text(
                                '($spreadPct%)',
                                style: TextStyle(
                                  color: p.textMuted,
                                  fontSize: 11.8,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (stats != null && stats.high > stats.low)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Biên độ: ',
                                style: TextStyle(
                                  color: p.textMuted,
                                  fontSize: 12,
                                ),
                              ),
                              Text(
                                '${goldMillions(stats.low)} – ${goldMillions(stats.high)} tr',
                                style: TextStyle(
                                  color: p.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Chênh lệch',
                              style: TextStyle(
                                color: p.textMuted,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (spreadPct != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: p.base.withValues(
                                  alpha: p.isDark ? 0.65 : 0.9,
                                ),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '$spreadPct%',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: p.textMuted,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          goldMillions(latest.spread),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 26,
                            letterSpacing: -0.8,
                            height: 1.15,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (stats != null && stats.position != null) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'Thấp ${goldMillions(stats.low)} tr',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: p.textMuted,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'Cao ${goldMillions(stats.high)} tr',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: p.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        _RangePositionBar(
                          position: stats.position!,
                          accent: sellAccent,
                          palette: p,
                        ),
                      ] else
                        Text(
                          'Bán ra − Mua vào',
                          style: TextStyle(fontSize: 11.5, color: p.textMuted),
                        ),
                    ],
                  ),
          );
        }

        if (ultraNarrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              quoteCard(GoldSide.buy),
              const SizedBox(height: 8),
              quoteCard(GoldSide.sell),
              const SizedBox(height: 8),
              summaryCard(horizontal: true),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 6, child: quoteCard(GoldSide.buy)),
                  const SizedBox(width: 10),
                  Expanded(flex: 6, child: quoteCard(GoldSide.sell)),
                  if (!compact) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 5,
                      child: summaryCard(horizontal: false),
                    ),
                  ],
                ],
              ),
            ),
            if (compact) ...[
              const SizedBox(height: 10),
              summaryCard(horizontal: true),
            ],
          ],
        );
      },
    );
  }
}

class _RangePositionBar extends StatelessWidget {
  const _RangePositionBar({
    required this.position,
    required this.accent,
    required this.palette,
  });

  final double position;
  final Color accent;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 10,
      child: LayoutBuilder(
        builder: (context, box) {
          final dotX = (position * (box.maxWidth - 8)).clamp(
            0.0,
            (box.maxWidth - 8).clamp(0.0, double.infinity),
          );
          return Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(
                height: 4,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  gradient: LinearGradient(
                    colors: [
                      palette.line,
                      accent.withValues(alpha: 0.65),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: dotX,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                    border: Border.all(color: palette.panelStrong, width: 1.4),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Periods extends StatelessWidget {
  const _Periods(this.c, this.points);
  final GoldController c;
  final List<GoldPoint> points;

  String get interval {
    if (points.isEmpty) return goldDate(c.now);
    final first = points.first.at, last = points.last.at;
    if (c.period == GoldPeriod.day) {
      return '${goldDate(first)} · ${goldClock(first)}${points.length == 1 ? '' : ' – ${goldClock(last)}'}';
    }
    if (c.period == GoldPeriod.year || first.year != last.year) {
      return points.length == 1
          ? goldFullDate(first)
          : '${goldFullDate(first)} – ${goldFullDate(last)}';
    }
    return points.length == 1
        ? goldDate(first)
        : '${goldDate(first)} – ${goldDate(last)}';
  }

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final sellAccent = goldLineColor(GoldSide.sell, p);
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 450;
        return Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 8,
          spacing: 8,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: p.base.withValues(alpha: p.isDark ? 0.55 : 0.8),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: p.line.withValues(alpha: 0.7)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.calendar_today_outlined,
                          size: 13.5,
                          color: p.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          interval,
                          style: TextStyle(
                            color: p.textMuted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (c.side != null && !compact) ...[
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () => c.toggle(c.side!),
                      borderRadius: BorderRadius.circular(7),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4.5,
                        ),
                        decoration: BoxDecoration(
                          color: p.accentSoft,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(color: p.accentBorder),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Đang lọc: ${c.side == GoldSide.buy ? 'Mua vào' : 'Bán ra'}',
                              style: TextStyle(
                                fontSize: 11.8,
                                fontWeight: FontWeight.w600,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.close_rounded,
                              size: 13,
                              color: p.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: p.base.withValues(alpha: p.isDark ? 0.85 : 1),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: p.line.withValues(alpha: 0.85)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final period in GoldPeriod.values)
                      Flexible(
                        child: Semantics(
                          selected: c.period == period,
                          button: true,
                          child: Material(
                            color: period == c.period
                                ? (p.isDark ? p.surfaceHighest : Colors.white)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                            child: InkWell(
                              key: Key('gold-period-${period.days}'),
                              onTap: () => c.selectPeriod(period),
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: compact ? 8 : 13,
                                  vertical: 7,
                                ),
                                decoration: period == c.period
                                    ? BoxDecoration(
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: p.hasGlow
                                              ? sellAccent.withValues(
                                                  alpha: 0.45,
                                                )
                                              : p.lineStrong.withValues(
                                                  alpha: 0.7,
                                                ),
                                        ),
                                      )
                                    : null,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    period.label,
                                    style: TextStyle(
                                      fontSize: 12.8,
                                      color: c.period == period
                                          ? p.textPrimary
                                          : p.textMuted,
                                      fontWeight: c.period == period
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer(this.c, this.data, this.now);
  final GoldController c;
  final GoldPrices data;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final at = data.latest.at;
    final warning = c.error == null ? data.warning(now) : 'Dữ liệu chậm';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 4,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: () async {
              try {
                if (await launchUrl(
                  Uri.https('www.vang.today', '/vi'),
                  mode: LaunchMode.externalApplication,
                )) {
                  return;
                }
              } catch (_) {
                /* The desktop may have no default browser. */
              }
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(content: Text('Không mở được trang nguồn.')),
                );
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.public_rounded, size: 13.5, color: p.textMuted),
                  const SizedBox(width: 5),
                  Text(
                    'Vàng.Today',
                    style: TextStyle(
                      color: p.textMuted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.open_in_new_rounded,
                    size: 12.5,
                    color: p.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (warning != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
              decoration: BoxDecoration(
                color: p.warningSoft,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: p.warningBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 13,
                    color: p.warning,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    warning,
                    style: TextStyle(
                      color: p.warning,
                      fontSize: 11.8,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (warning == null) ...[
                Container(
                  width: 6.5,
                  height: 6.5,
                  decoration: BoxDecoration(
                    color: p.success,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
              ] else ...[
                Icon(Icons.schedule_rounded, size: 14.5, color: p.textMuted),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  '${goldClock(at)} · ${goldDate(at)}/${at.year}',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              if (c.loading)
                const Padding(
                  padding: EdgeInsets.all(10),
                  child: SizedBox.square(
                    dimension: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                IconButton(
                  onPressed: c.reload,
                  tooltip: 'Làm mới',
                  icon: Icon(
                    Icons.refresh_rounded,
                    size: 17,
                    color: p.textMuted,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FuelPricesSection extends StatelessWidget {
  const _FuelPricesSection(this.c, this.data, this.start, this.rangeStats);

  final FuelController c;
  final FuelPrices data;
  final FuelPoint? start;
  final FuelRangeStats? rangeStats;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final latest = data.latest;
    final zone1Accent = fuelLineColor(FuelZone.zone1, p);

    return LayoutBuilder(
      builder: (context, box) {
        final compact =
            box.maxWidth < MediaQuery.textScalerOf(context).scale(540);
        final ultraNarrow =
            box.maxWidth < MediaQuery.textScalerOf(context).scale(340);

        Widget quoteCard(FuelZone zone) {
          final value = latest.value(zone);
          final first = start?.value(zone);
          final delta = value == null ? null : goldPercentDelta(value, first);
          final change = goldPercentLabel(delta);
          final absDelta = (value == null || first == null)
              ? null
              : value - first;
          final adj = data.adjustmentFor(zone);
          final selected = c.zone == zone;
          final muted = c.zone != null && c.zone != zone;
          final isPrimary = zone == FuelZone.zone1;
          final label = isPrimary ? 'Vùng 1' : 'Vùng 2';
          final accent = fuelLineColor(zone, p);
          final isPositive = delta != null && delta > 0;
          final isNegative = delta != null && delta < 0;
          final deltaColor = isPositive
              ? p.success
              : isNegative
              ? p.danger
              : p.textMuted;
          final badgeBg = isPositive
              ? p.successSoft
              : isNegative
              ? p.dangerSoft
              : p.base.withValues(alpha: p.isDark ? 0.6 : 0.85);
          final badgeBorder = isPositive
              ? p.successBorder
              : isNegative
              ? p.dangerBorder
              : p.line;

          final subDeltaText = (absDelta != null && absDelta != 0)
              ? fuelSignedDelta(absDelta)
              : (adj != null ? 'Kỳ ${fuelSignedDelta(adj)}' : null);

          return Semantics(
            button: true,
            selected: selected,
            hint: selected
                ? 'Hiện cả hai vùng giá'
                : 'Chỉ xem giá ${label.toLowerCase()}',
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 160),
              opacity: muted ? 0.46 : 1.0,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: Key('fuel-${zone.name}'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => c.toggle(zone),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: EdgeInsets.fromLTRB(
                      compact ? 12 : 15,
                      compact ? 10 : 12,
                      compact ? 12 : 15,
                      compact ? 10 : 12,
                    ),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: isPrimary
                            ? [
                                Color.lerp(
                                  p.panelStrong,
                                  accent,
                                  p.isDark ? 0.10 : 0.055,
                                )!,
                                p.panelStrong.withValues(
                                  alpha: p.isDark ? 0.85 : 1,
                                ),
                              ]
                            : [
                                Color.lerp(
                                  p.panelStrong,
                                  accent,
                                  p.isDark ? 0.06 : 0.03,
                                )!,
                                p.panelStrong.withValues(
                                  alpha: p.isDark ? 0.82 : 1,
                                ),
                              ],
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: selected
                            ? accent
                            : (isPrimary
                                  ? accent.withValues(
                                      alpha: p.isDark ? 0.34 : 0.28,
                                    )
                                  : p.line.withValues(alpha: 0.9)),
                        width: selected ? 1.4 : 1.0,
                      ),
                      boxShadow: [
                        if (selected && p.hasGlow)
                          BoxShadow(
                            color: accent.withValues(alpha: 0.22),
                            blurRadius: 16,
                            spreadRadius: -3,
                          )
                        else if (!p.isDark)
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.03),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FuelSwatch(zone),
                              const SizedBox(width: 7),
                              Text(
                                label,
                                style: TextStyle(
                                  color: selected ? p.textPrimary : p.textMuted,
                                  fontSize: 13.2,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (selected) ...[
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.visibility_rounded,
                                  size: 13,
                                  color: accent,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            value == null ? '—' : fuelPrice(value),
                            style: TextStyle(
                              color: isPrimary && p.isDark && !muted
                                  ? Color.lerp(p.textPrimary, accent, 0.38)
                                  : p.textPrimary,
                              fontSize: compact ? 29 : 36,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -1.2,
                              height: 1.15,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: badgeBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: badgeBorder.withValues(alpha: 0.75),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (isPositive || isNegative) ...[
                                      Icon(
                                        isPositive
                                            ? Icons.trending_up_rounded
                                            : Icons.trending_down_rounded,
                                        size: 13,
                                        color: deltaColor,
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    Text(
                                      change,
                                      style: TextStyle(
                                        fontSize: 12.2,
                                        fontWeight: FontWeight.w700,
                                        color: deltaColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (subDeltaText != null && !compact) ...[
                                const SizedBox(width: 7),
                                Text(
                                  subDeltaText,
                                  style: TextStyle(
                                    fontSize: 11.8,
                                    fontWeight: FontWeight.w600,
                                    color: p.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        final spread = latest.spread;
        final spreadPct = spread != null && latest.zone1 > 0
            ? (100 * spread / latest.zone1)
                  .toStringAsFixed(2)
                  .replaceAll('.', ',')
            : null;

        Widget summaryCard({required bool horizontal}) {
          final stats = rangeStats;
          return Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 12 : 14,
              vertical: compact ? 10 : 12,
            ),
            decoration: BoxDecoration(
              color: p.panelStrong.withValues(alpha: p.isDark ? 0.65 : 0.9),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.line.withValues(alpha: 0.85)),
            ),
            child: horizontal
                ? Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Chênh vùng',
                              style: TextStyle(
                                color: p.textMuted,
                                fontSize: 12.8,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              spread == null ? '—' : fuelExact(spread),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                            if (spreadPct != null) ...[
                              const SizedBox(width: 6),
                              Text(
                                '($spreadPct%)',
                                style: TextStyle(
                                  color: p.textMuted,
                                  fontSize: 11.8,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (stats != null && stats.high > stats.low)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Biên độ: ',
                                style: TextStyle(
                                  color: p.textMuted,
                                  fontSize: 12,
                                ),
                              ),
                              Text(
                                '${fuelPrice(stats.low)} – ${fuelExact(stats.high)}',
                                style: TextStyle(
                                  color: p.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Chênh vùng',
                              style: TextStyle(
                                color: p.textMuted,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (spreadPct != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: p.base.withValues(
                                  alpha: p.isDark ? 0.65 : 0.9,
                                ),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '$spreadPct%',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: p.textMuted,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          spread == null ? '—' : fuelExact(spread),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 26,
                            letterSpacing: -0.8,
                            height: 1.15,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (stats != null && stats.position != null) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'Thấp ${fuelPrice(stats.low)}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: p.textMuted,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'Cao ${fuelPrice(stats.high)}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: p.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        _RangePositionBar(
                          position: stats.position!,
                          accent: zone1Accent,
                          palette: p,
                        ),
                      ] else
                        Text(
                          'Vùng 2 − Vùng 1',
                          style: TextStyle(fontSize: 11.5, color: p.textMuted),
                        ),
                    ],
                  ),
          );
        }

        if (ultraNarrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              quoteCard(FuelZone.zone1),
              const SizedBox(height: 8),
              quoteCard(FuelZone.zone2),
              const SizedBox(height: 8),
              summaryCard(horizontal: true),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 6, child: quoteCard(FuelZone.zone1)),
                  const SizedBox(width: 10),
                  Expanded(flex: 6, child: quoteCard(FuelZone.zone2)),
                  if (!compact) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 5,
                      child: summaryCard(horizontal: false),
                    ),
                  ],
                ],
              ),
            ),
            if (compact) ...[
              const SizedBox(height: 10),
              summaryCard(horizontal: true),
            ],
          ],
        );
      },
    );
  }
}

class _FuelPeriods extends StatelessWidget {
  const _FuelPeriods(this.c, this.points);
  final FuelController c;
  final List<FuelPoint> points;

  String get interval {
    if (points.isEmpty) return goldDate(c.now);
    final first = points.first.at, last = points.last.at;
    if (c.period == GoldPeriod.day) {
      return '${goldDate(first)} · ${goldClock(first)}${points.length == 1 ? '' : ' – ${goldClock(last)}'}';
    }
    if (c.period == GoldPeriod.year || first.year != last.year) {
      return points.length == 1
          ? goldFullDate(first)
          : '${goldFullDate(first)} – ${goldFullDate(last)}';
    }
    return points.length == 1
        ? goldDate(first)
        : '${goldDate(first)} – ${goldDate(last)}';
  }

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final fuelAccent = fuelLineColor(FuelZone.zone1, p);
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 450;
        return Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 8,
          spacing: 8,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: p.base.withValues(alpha: p.isDark ? 0.55 : 0.8),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: p.line.withValues(alpha: 0.7)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.calendar_today_outlined,
                          size: 13.5,
                          color: p.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          interval,
                          style: TextStyle(
                            color: p.textMuted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (c.zone != null && !compact) ...[
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () => c.toggle(c.zone!),
                      borderRadius: BorderRadius.circular(7),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4.5,
                        ),
                        decoration: BoxDecoration(
                          color: fuelAccent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                            color: fuelAccent.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Đang lọc: ${c.zone == FuelZone.zone1 ? 'Vùng 1' : 'Vùng 2'}',
                              style: TextStyle(
                                fontSize: 11.8,
                                fontWeight: FontWeight.w600,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.close_rounded,
                              size: 13,
                              color: p.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: p.base.withValues(alpha: p.isDark ? 0.85 : 1),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: p.line.withValues(alpha: 0.85)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final period in GoldPeriod.values)
                      Flexible(
                        child: Semantics(
                          selected: c.period == period,
                          button: true,
                          child: Material(
                            color: period == c.period
                                ? (p.isDark ? p.surfaceHighest : Colors.white)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                            child: InkWell(
                              key: Key('fuel-period-${period.days}'),
                              onTap: () => c.selectPeriod(period),
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: compact ? 8 : 13,
                                  vertical: 7,
                                ),
                                decoration: period == c.period
                                    ? BoxDecoration(
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: p.hasGlow
                                              ? fuelAccent.withValues(
                                                  alpha: 0.45,
                                                )
                                              : p.lineStrong.withValues(
                                                  alpha: 0.7,
                                                ),
                                        ),
                                      )
                                    : null,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    period.label,
                                    style: TextStyle(
                                      fontSize: 12.8,
                                      color: c.period == period
                                          ? p.textPrimary
                                          : p.textMuted,
                                      fontWeight: c.period == period
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FuelFooter extends StatelessWidget {
  const _FuelFooter(this.c, this.data, this.now);
  final FuelController c;
  final FuelPrices data;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final p = AppCyberTheme.palette;
    final at = data.latest.at;
    final warning = c.error == null ? data.warning(now) : 'Dữ liệu chậm';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 4,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: () async {
              try {
                if (await launchUrl(
                  Uri.https('giaxanghomnay.com', '/'),
                  mode: LaunchMode.externalApplication,
                )) {
                  return;
                }
              } catch (_) {}
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(content: Text('Không mở được trang nguồn.')),
                );
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.public_rounded, size: 13.5, color: p.textMuted),
                    const SizedBox(width: 5),
                    Text(
                      'GiaXangHomNay · Petrolimex',
                      style: TextStyle(
                        color: p.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.open_in_new_rounded,
                      size: 12.5,
                      color: p.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (warning != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
              decoration: BoxDecoration(
                color: p.warningSoft,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: p.warningBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 13,
                    color: p.warning,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    warning,
                    style: TextStyle(
                      color: p.warning,
                      fontSize: 11.8,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (warning == null) ...[
                Container(
                  width: 6.5,
                  height: 6.5,
                  decoration: BoxDecoration(
                    color: p.success,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
              ] else ...[
                Icon(Icons.schedule_rounded, size: 14.5, color: p.textMuted),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  '${goldClock(at)} · ${goldFullDate(at)}',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              if (c.loading)
                const Padding(
                  padding: EdgeInsets.all(10),
                  child: SizedBox.square(
                    dimension: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                IconButton(
                  onPressed: c.reload,
                  tooltip: 'Làm mới',
                  icon: Icon(
                    Icons.refresh_rounded,
                    size: 17,
                    color: p.textMuted,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GoldScanlinePainter extends CustomPainter {
  const _GoldScanlinePainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (double y = 0; y < size.height; y += 12) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GoldScanlinePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _GoldCornerBracketPainter extends CustomPainter {
  const _GoldCornerBracketPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 6.0;
    const len = 12.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final left = inset;
    final top = inset;
    final right = size.width - inset;
    final bottom = size.height - inset;

    canvas.drawPath(
      Path()
        ..moveTo(left, top + len)
        ..lineTo(left, top)
        ..lineTo(left + len, top)
        ..moveTo(right - len, top)
        ..lineTo(right, top)
        ..lineTo(right, top + len)
        ..moveTo(left, bottom - len)
        ..lineTo(left, bottom)
        ..lineTo(left + len, bottom)
        ..moveTo(right - len, bottom)
        ..lineTo(right, bottom)
        ..lineTo(right, bottom - len),
      paint,
    );
  }

  @override
  bool shouldRepaint(_GoldCornerBracketPainter oldDelegate) =>
      oldDelegate.color != color;
}
