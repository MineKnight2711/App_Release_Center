import 'dart:async';
import 'dart:io';

import 'package:app_management_center/app/data/amc_api_client.dart';
import 'package:app_management_center/app/services/app_background_service.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import 'fuel_controller.dart';
import 'fuel_prices.dart';
import 'gold_controller.dart';
import 'gold_prices.dart';

class GoldWidgetService extends ChangeNotifier {
  GoldWidgetService({
    required this.repository,
    this.fuelRepository,
    MethodChannel? channel,
    AppBackgroundService? background,
    ThemeService? theme,
    AuthService? auth,
    VoidCallback? onOpenDialog,
    void Function(MarketAsset asset)? onOpenAssetDialog,
    DateTime Function()? clock,
    bool? desktopSupported,
  }) : channel = channel ?? defaultChannel,
       _background = background,
       _theme = theme,
       _auth = auth,
       _onOpenDialog = onOpenDialog,
       _onOpenAssetDialog = onOpenAssetDialog,
       _clock = clock ?? DateTime.now,
       supported =
           desktopSupported ?? (Platform.isWindows || Platform.isMacOS) {
    _enabled = repository.widgetEnabled;
    _topmost = repository.widgetTopmost;
    _asset = fuelRepository == null
        ? MarketAsset.gold
        : MarketAsset.fromCode(repository.widgetAsset);
  }

  static const defaultChannel = MethodChannel('amc/gold_widget');

  /// Ensures a permanent [GoldWidgetService] singleton exists even after a
  /// hot-reload of an older session where [AppBinding.initServices] did not
  /// register it yet.
  static GoldWidgetService? ensureRegistered({
    GoldRepository? repository,
    FuelRepository? fuelRepository,
    VoidCallback? onOpenDialog,
    void Function(MarketAsset asset)? onOpenAssetDialog,
  }) {
    if (Get.isRegistered<GoldWidgetService>()) {
      return Get.find<GoldWidgetService>()..start();
    }
    final repo =
        repository ??
        (Get.isRegistered<GoldRepository>()
            ? Get.find<GoldRepository>()
            : null);
    if (repo == null) return null;
    if (Get.testMode) return null;
    final fuelRepo =
        fuelRepository ??
        (Get.isRegistered<FuelRepository>()
            ? Get.find<FuelRepository>()
            : null);
    final service = GoldWidgetService(
      repository: repo,
      fuelRepository: fuelRepo,
      background: AppBackgroundService.shared,
      theme: Get.isRegistered<ThemeService>() ? Get.find<ThemeService>() : null,
      auth: Get.isRegistered<AuthService>() ? Get.find<AuthService>() : null,
      onOpenDialog: onOpenDialog,
      onOpenAssetDialog: onOpenAssetDialog,
    )..start();
    return Get.put<GoldWidgetService>(service, permanent: true);
  }

  final GoldRepository repository;
  final FuelRepository? fuelRepository;
  final MethodChannel channel;
  final AppBackgroundService? _background;
  final ThemeService? _theme;
  final AuthService? _auth;
  final VoidCallback? _onOpenDialog;
  final void Function(MarketAsset asset)? _onOpenAssetDialog;
  final DateTime Function() _clock;
  final bool supported;

  late bool _enabled;
  late bool _topmost;
  late MarketAsset _asset;
  bool _loading = false;
  bool _started = false;
  bool _inAppFallback = false;
  bool _fallbackHintShown = false;
  String? _error;
  String? _platformError;
  Timer? _timer;
  Worker? _themeWorker;
  Worker? _authStatusWorker;
  Worker? _authProfileWorker;
  int _generation = 0;
  int _lifecycleRevision = 0;
  Object? _lastSnapshot;
  bool _disposed = false;

  bool get _hasRecentQuote {
    final fuel = fuelRepository;
    return _asset == MarketAsset.fuel && fuel != null
        ? fuel.recentlyFetched(fuel.product)
        : repository.recentlyFetched(repository.product);
  }

  bool get enabled => _enabled;
  bool get topmost => _topmost;
  MarketAsset get asset => _asset;
  bool get canSwitchAsset => fuelRepository != null;
  bool get loading => _loading;
  bool get inAppFallback => _inAppFallback;
  String? get error => _error;
  String? get platformError => _platformError;
  DateTime get now => marketTime(_clock());

  bool consumeFallbackHint() {
    if (!_inAppFallback || _fallbackHintShown) return false;
    _fallbackHintShown = true;
    return true;
  }

  bool get _canPresent =>
      !_disposed &&
      supported &&
      _enabled &&
      (_auth == null || _auth.isAuthenticated);

  void start() {
    if (_started) return;
    _started = true;
    channel.setMethodCallHandler(_handleCall);
    repository.addListener(_onRepositoryChanged);
    fuelRepository?.addListener(_onRepositoryChanged);
    _background?.register(
      'goldWidget',
      open: _openFullDialog,
      shutdown: () async {
        _timer?.cancel();
        await _invokeHide();
      },
    );
    if (_theme != null) {
      _themeWorker = ever<AppThemeChoice>(_theme.choice, (_) {
        if (_canPresent) unawaited(_pushSnapshot());
      });
    }
    if (_auth != null) {
      _authStatusWorker = ever(_auth.authStatus, (_) => _syncLifecycle());
      _authProfileWorker = ever(_auth.profile, (_) => _syncLifecycle());
    }
    _syncLifecycle();
  }

  Future<void> toggle() => setEnabled(!_enabled);

  Future<void> setEnabled(bool value) async {
    if (!supported) return;
    if (!_started) start();
    if (_enabled == value && _platformError == null) return;
    _enabled = value;
    _platformError = null;
    await repository.saveWidgetEnabled(value);
    notifyListeners();
    await _syncLifecycleAsync();
  }

  Future<void> setTopmost(bool value) async {
    if (_topmost == value) return;
    _topmost = value;
    await repository.saveWidgetTopmost(value);
    notifyListeners();
    if (_canPresent) await _pushSnapshot();
  }

  Future<void> switchAsset([MarketAsset? next]) async {
    if (fuelRepository == null) return;
    final target =
        next ??
        (_asset == MarketAsset.gold ? MarketAsset.fuel : MarketAsset.gold);
    if (_asset == target) return;
    _asset = target;
    _error = null;
    await repository.saveWidgetAsset(target.code);
    notifyListeners();
    if (_canPresent) {
      await _pushSnapshot();
      if (!_hasRecentQuote) await refresh();
    }
  }

  Future<void> switchProduct([GoldProduct? next]) async {
    if (_asset == MarketAsset.fuel && fuelRepository != null) {
      await switchFuelProduct();
      return;
    }
    final target =
        next ??
        (repository.product == GoldProduct.bar
            ? GoldProduct.ring
            : GoldProduct.bar);
    await repository.saveProduct(target);
    if (_canPresent) {
      await _pushSnapshot();
      if (!_hasRecentQuote) await refresh();
    }
  }

  Future<void> switchFuelProduct([FuelProduct? next]) async {
    final fuelRepo = fuelRepository;
    if (fuelRepo == null) return;
    final target = next ?? fuelRepo.product.next;
    await fuelRepo.saveProduct(target);
    if (_canPresent) {
      await _pushSnapshot();
      if (!_hasRecentQuote) await refresh();
    }
  }

  Future<void> switchPeriod([GoldPeriod? next]) async {
    if (_asset == MarketAsset.fuel && fuelRepository != null) {
      final current = fuelRepository!.period;
      final target =
          next ??
          GoldPeriod.values[(current.index + 1) % GoldPeriod.values.length];
      await fuelRepository!.savePeriod(target);
    } else {
      final current = repository.period;
      final target =
          next ??
          GoldPeriod.values[(current.index + 1) % GoldPeriod.values.length];
      await repository.savePeriod(target);
    }
    if (_canPresent) {
      await _pushSnapshot();
    }
  }

  Future<void> refresh() async {
    if (!_canPresent) return;
    final request = ++_generation;
    final activeAsset = _asset;
    _loading = true;
    _error = null;
    notifyListeners();
    await _pushSnapshot();
    try {
      if (activeAsset == MarketAsset.fuel && fuelRepository != null) {
        await fuelRepository!.fetch(fuelRepository!.product);
      } else {
        await repository.fetch(repository.product);
      }
    } catch (e) {
      if (request == _generation) {
        final isFuel = activeAsset == MarketAsset.fuel;
        _error = switch (e) {
          AmcApiException(statusCode: 401) =>
            isFuel
                ? 'Cần đăng nhập AMC để xem giá xăng'
                : 'Cần đăng nhập AMC để xem giá vàng',
          AmcApiException(statusCode: 503) =>
            isFuel ? 'Chưa nhận được giá xăng' : 'Chưa nhận được giá vàng',
          AmcApiException(statusCode: 404) =>
            isFuel
                ? 'Máy chủ chưa hỗ trợ Giá xăng'
                : 'Máy chủ chưa hỗ trợ Giá vàng',
          FormatException() =>
            isFuel ? 'Bảng giá xăng không hợp lệ' : 'Bảng giá không hợp lệ',
          _ => isFuel ? 'Không tải được giá xăng' : 'Không tải được giá vàng',
        };
      }
    } finally {
      if (request == _generation) {
        _loading = false;
        notifyListeners();
        if (_canPresent) await _pushSnapshot();
      }
    }
  }

  Map<String, Object?> buildSnapshot() {
    final themeName =
        _theme?.choice.value.name ?? AppCyberTheme.activeChoice.name;
    final currentNow = now;

    int trendOf(double? delta) {
      if (delta == null || delta == 0) return 0;
      return delta > 0 ? 1 : -1;
    }

    if (_asset == MarketAsset.fuel && fuelRepository != null) {
      final fuelRepo = fuelRepository!;
      final product = fuelRepo.product;
      final period = fuelRepo.period;
      final prices = fuelRepo.cached(product);
      final points = prices?.points(period, currentNow) ?? const <FuelPoint>[];
      final first = points.length >= 2 ? points.first : null;
      final zone1Delta = prices == null
          ? null
          : goldPercentDelta(prices.latest.zone1, first?.zone1);
      final zone2Delta =
          prices == null || prices.latest.zone2 == null || first?.zone2 == null
          ? null
          : goldPercentDelta(prices.latest.zone2!, first!.zone2!);
      final sparkPoints = points.isNotEmpty
          ? points
          : (prices?.daily ?? const <FuelPoint>[]);
      final sparkZone1 = [for (final p in sparkPoints) p.zone1];
      final sparkZone2 =
          sparkPoints.length >= 2 && sparkPoints.every((p) => p.zone2 != null)
          ? [for (final p in sparkPoints) p.zone2!]
          : const <int>[];
      final zone1Str = prices == null ? '—' : fuelPrice(prices.latest.zone1);
      final zone2Str = prices?.latest.zone2 == null
          ? '—'
          : fuelPrice(prices!.latest.zone2!);
      final adj = prices?.adjustmentChange;
      final spread = prices?.latest.spread;
      final footerLabel = adj != null ? 'Kỳ ' : 'Chênh ';
      final footerValue = adj != null
          ? fuelSignedDelta(adj)
          : (spread == null ? '—' : fuelExact(spread));

      return {
        'asset': MarketAsset.fuel.code,
        'canSwitchAsset': true,
        'title': 'Xăng dầu',
        'theme': themeName,
        'topmost': _topmost,
        'loading': _loading,
        'error': _error,
        'hasData': prices != null,
        'product': product.code,
        'productLabel': product.label,
        'productSubtitle': product.subtitle,
        'periodLabel': period.label,
        'periodDays': period.days,
        'leftLabel': 'Vùng 1',
        'leftPrice': zone1Str,
        'leftChange': goldPercentLabel(zone1Delta),
        'leftTrend': trendOf(zone1Delta),
        'leftHighlight': true,
        'rightLabel': 'Vùng 2',
        'rightPrice': zone2Str,
        'rightChange': goldPercentLabel(zone2Delta),
        'rightTrend': trendOf(zone2Delta),
        'rightHighlight': false,
        'footerLabel': footerLabel,
        'footerValue': footerValue,
        'buy': zone1Str,
        'sell': zone2Str,
        'spread': spread == null ? '—' : fuelExact(spread),
        'buyChange': goldPercentLabel(zone1Delta),
        'sellChange': goldPercentLabel(zone2Delta),
        'buyTrend': trendOf(zone1Delta),
        'sellTrend': trendOf(zone2Delta),
        'updatedAt': prices == null
            ? 'Đang tải…'
            : '${goldClock(prices.latest.at)} · ${goldDate(prices.latest.at)}',
        'warning': prices == null
            ? null
            : (_error == null ? prices.warning(currentNow) : 'Dữ liệu chậm'),
        'sparklinePrimary': sparkZone1,
        'sparklineSecondary': sparkZone2,
        'sparklineSell': sparkZone1,
        'sparklineBuy': sparkZone2,
      };
    }

    final product = repository.product;
    final period = repository.period;
    final prices = repository.cached(product);
    final points = prices?.points(period, currentNow) ?? const <GoldPoint>[];
    final first = points.length >= 2 ? points.first : null;
    final buyDelta = prices == null
        ? null
        : goldPercentDelta(prices.latest.buy, first?.buy);
    final sellDelta = prices == null
        ? null
        : goldPercentDelta(prices.latest.sell, first?.sell);
    final sparkPoints = points.isNotEmpty
        ? points
        : (prices?.daily ?? const <GoldPoint>[]);
    final buyStr = prices == null ? '—' : goldMillions(prices.latest.buy);
    final sellStr = prices == null ? '—' : goldMillions(prices.latest.sell);
    final spreadStr = prices == null ? '—' : goldMillions(prices.latest.spread);
    final sparkSell = [for (final p in sparkPoints) p.sell];
    final sparkBuy = [for (final p in sparkPoints) p.buy];

    return {
      'asset': MarketAsset.gold.code,
      'canSwitchAsset': fuelRepository != null,
      'title': 'Vàng SJC',
      'theme': themeName,
      'topmost': _topmost,
      'loading': _loading,
      'error': _error,
      'hasData': prices != null,
      'product': product.code,
      'productLabel': product.label,
      'productSubtitle': product.subtitle,
      'periodLabel': period.label,
      'periodDays': period.days,
      'leftLabel': 'Mua vào',
      'leftPrice': buyStr,
      'leftChange': goldPercentLabel(buyDelta),
      'leftTrend': trendOf(buyDelta),
      'leftHighlight': false,
      'rightLabel': 'Bán ra',
      'rightPrice': sellStr,
      'rightChange': goldPercentLabel(sellDelta),
      'rightTrend': trendOf(sellDelta),
      'rightHighlight': true,
      'footerLabel': 'Chênh ',
      'footerValue': spreadStr == '—' ? '—' : '$spreadStr tr',
      'buy': buyStr,
      'sell': sellStr,
      'spread': spreadStr,
      'buyChange': goldPercentLabel(buyDelta),
      'sellChange': goldPercentLabel(sellDelta),
      'buyTrend': trendOf(buyDelta),
      'sellTrend': trendOf(sellDelta),
      'updatedAt': prices == null
          ? 'Đang tải…'
          : '${goldClock(prices.latest.at)} · ${goldDate(prices.latest.at)}',
      'warning': prices == null
          ? null
          : (_error == null ? prices.warning(currentNow) : 'Dữ liệu chậm'),
      'sparklinePrimary': sparkSell,
      'sparklineSecondary': sparkBuy,
      'sparklineSell': sparkSell,
      'sparklineBuy': sparkBuy,
    };
  }

  void _onRepositoryChanged() {
    if (_enabled != repository.widgetEnabled) {
      _enabled = repository.widgetEnabled;
      notifyListeners();
    }
    if (_topmost != repository.widgetTopmost) {
      _topmost = repository.widgetTopmost;
      notifyListeners();
    }
    if (fuelRepository != null) {
      final persisted = MarketAsset.fromCode(repository.widgetAsset);
      if (_asset != persisted) {
        _asset = persisted;
        notifyListeners();
      }
    }
    if (_canPresent && !_loading) {
      unawaited(_pushSnapshot());
    }
  }

  void _syncLifecycle() {
    unawaited(_syncLifecycleAsync());
  }

  Future<void> _syncLifecycleAsync() async {
    final revision = ++_lifecycleRevision;
    _timer?.cancel();
    _timer = null;
    if (!_canPresent) {
      _generation++;
      _loading = false;
      await Future.wait([_invokeHide(), _updateBackgroundReason(false)]);
      if (!_disposed && revision == _lifecycleRevision) notifyListeners();
      return;
    }
    await Future.wait([_pushSnapshot(), _updateBackgroundReason(true)]);
    if (!_canPresent || revision != _lifecycleRevision) return;
    _timer = Timer.periodic(const Duration(minutes: 5), (_) {
      if (!_hasRecentQuote) unawaited(refresh());
    });
    if (!_hasRecentQuote && !_loading) await refresh();
  }

  Future<void> _updateBackgroundReason(bool active) async {
    final bg = _background;
    if (bg == null) return;
    try {
      await bg.reason('goldWidget', active);
    } on MissingPluginException {
      // Headless tests run without the native tray channel.
    } catch (_) {
      // Tray failure must not break the widget itself.
    }
  }

  Future<void> _pushSnapshot() async {
    if (!_canPresent) return;
    final fuel = _asset == MarketAsset.fuel ? fuelRepository : null;
    // The preferences listener, chart and widget may all publish the same
    // quote. Skip before building/serializing up to 365 sparkline points.
    final key = (
      _asset,
      _topmost,
      _loading,
      _error,
      _theme?.choice.value ?? AppCyberTheme.activeChoice,
      fuel?.product ?? repository.product,
      fuel?.period ?? repository.period,
      fuel == null
          ? repository.cached(repository.product)
          : fuel.cached(fuel.product),
      now.millisecondsSinceEpoch ~/ 60000,
    );
    if (_lastSnapshot == key && _platformError == null) return;
    _lastSnapshot = key;
    try {
      await channel.invokeMethod<void>('show', buildSnapshot());
      if (!_canPresent || _lastSnapshot != key) return;
      _platformError = null;
      if (_inAppFallback) {
        _inAppFallback = false;
        notifyListeners();
      }
    } on MissingPluginException {
      if (!_canPresent || _lastSnapshot != key) return;
      // Running inside an older hot-reloaded binary or headless test without
      // the native amc/gold_widget channel: fall back to the in-app floating
      // widget overlay so toggling ON still shows the widget immediately.
      if (!_inAppFallback) {
        _inAppFallback = true;
        notifyListeners();
      }
    } on PlatformException catch (e) {
      if (!_canPresent || _lastSnapshot != key) return;
      _lastSnapshot = null;
      _platformError = e.message ?? 'Không mở được widget màn hình';
      notifyListeners();
    }
  }

  Future<void> _invokeHide() async {
    _lastSnapshot = null;
    if (_inAppFallback) {
      _inAppFallback = false;
      notifyListeners();
    }
    try {
      await channel.invokeMethod<void>('hide');
    } on MissingPluginException {
      // Handled by clearing _inAppFallback above.
    } on PlatformException {
      // Ignore hide failures when window was already torn down.
    }
  }

  void _openFullDialog() {
    unawaited(() async {
      try {
        await _background?.restore();
      } catch (_) {}
      if (_onOpenAssetDialog != null) {
        _onOpenAssetDialog(_asset);
      } else {
        _onOpenDialog?.call();
      }
    }());
  }

  Future<dynamic> _handleCall(MethodCall call) async {
    switch (call.method) {
      case 'closed':
        await setEnabled(false);
        return null;
      case 'action':
        final args = call.arguments is Map
            ? Map<Object?, Object?>.from(call.arguments as Map)
            : const <Object?, Object?>{};
        final type = args['type'] as String? ?? '';
        switch (type) {
          case 'switchAsset':
            final raw = args['asset'] as String?;
            await switchAsset(raw == null ? null : MarketAsset.fromCode(raw));
          case 'switchProduct':
            if (_asset == MarketAsset.fuel && fuelRepository != null) {
              final code = args['product'] as String?;
              final target = code == null
                  ? null
                  : FuelProduct.values.where((p) => p.code == code).firstOrNull;
              await switchFuelProduct(target);
            } else {
              final code = args['product'] as String?;
              final target = code == null
                  ? null
                  : GoldProduct.values.where((p) => p.code == code).firstOrNull;
              await switchProduct(target);
            }
          case 'switchPeriod':
            final days = (args['days'] as num?)?.toInt();
            final target = days == null
                ? null
                : GoldPeriod.values.where((p) => p.days == days).firstOrNull;
            await switchPeriod(target);
          case 'refresh':
            await refresh();
          case 'toggleTopmost':
            await setTopmost(!_topmost);
          case 'openDialog':
            _openFullDialog();
          case 'close':
            await setEnabled(false);
        }
        return null;
    }
    throw MissingPluginException(call.method);
  }

  @override
  void dispose() {
    _disposed = true;
    _lifecycleRevision++;
    _generation++;
    _timer?.cancel();
    _themeWorker?.dispose();
    _authStatusWorker?.dispose();
    _authProfileWorker?.dispose();
    repository.removeListener(_onRepositoryChanged);
    fuelRepository?.removeListener(_onRepositoryChanged);
    if (_started) {
      channel.setMethodCallHandler(null);
      unawaited(_updateBackgroundReason(false));
      unawaited(_invokeHide());
    }
    super.dispose();
  }
}
