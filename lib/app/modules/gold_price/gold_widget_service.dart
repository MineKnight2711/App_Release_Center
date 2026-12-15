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

import 'gold_controller.dart';
import 'gold_prices.dart';

class GoldWidgetService extends ChangeNotifier {
  GoldWidgetService({
    required this.repository,
    MethodChannel? channel,
    AppBackgroundService? background,
    ThemeService? theme,
    AuthService? auth,
    VoidCallback? onOpenDialog,
    DateTime Function()? clock,
    bool? desktopSupported,
  }) : channel = channel ?? defaultChannel,
       _background = background,
       _theme = theme,
       _auth = auth,
       _onOpenDialog = onOpenDialog,
       _clock = clock ?? DateTime.now,
       supported =
           desktopSupported ?? (Platform.isWindows || Platform.isMacOS) {
    _enabled = repository.widgetEnabled;
    _topmost = repository.widgetTopmost;
  }

  static const defaultChannel = MethodChannel('amc/gold_widget');

  /// Ensures a permanent [GoldWidgetService] singleton exists even after a
  /// hot-reload of an older session where [AppBinding.initServices] did not
  /// register it yet.
  static GoldWidgetService? ensureRegistered({
    GoldRepository? repository,
    VoidCallback? onOpenDialog,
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
    final service = GoldWidgetService(
      repository: repo,
      background: AppBackgroundService.shared,
      theme: Get.isRegistered<ThemeService>() ? Get.find<ThemeService>() : null,
      auth: Get.isRegistered<AuthService>() ? Get.find<AuthService>() : null,
      onOpenDialog: onOpenDialog,
    )..start();
    return Get.put<GoldWidgetService>(service, permanent: true);
  }

  final GoldRepository repository;
  final MethodChannel channel;
  final AppBackgroundService? _background;
  final ThemeService? _theme;
  final AuthService? _auth;
  final VoidCallback? _onOpenDialog;
  final DateTime Function() _clock;
  final bool supported;

  late bool _enabled;
  late bool _topmost;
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

  bool get enabled => _enabled;
  bool get topmost => _topmost;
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
      supported && _enabled && (_auth == null || _auth.isAuthenticated);

  void start() {
    if (_started) return;
    _started = true;
    channel.setMethodCallHandler(_handleCall);
    repository.addListener(_onRepositoryChanged);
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

  Future<void> switchProduct([GoldProduct? next]) async {
    final target =
        next ??
        (repository.product == GoldProduct.bar
            ? GoldProduct.ring
            : GoldProduct.bar);
    await repository.saveProduct(target);
    if (_canPresent) {
      await _pushSnapshot();
      await refresh();
    }
  }

  Future<void> refresh() async {
    if (!_canPresent) return;
    final request = ++_generation;
    final product = repository.product;
    _loading = true;
    _error = null;
    notifyListeners();
    await _pushSnapshot();
    try {
      await repository.fetch(product);
    } catch (e) {
      if (request == _generation) {
        _error = switch (e) {
          AmcApiException(statusCode: 401) =>
            'Cần đăng nhập AMC để xem giá vàng',
          AmcApiException(statusCode: 503) => 'Chưa nhận được giá vàng',
          AmcApiException(statusCode: 404) => 'Máy chủ chưa hỗ trợ Giá vàng',
          FormatException() => 'Bảng giá không hợp lệ',
          _ => 'Không tải được giá vàng',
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
    final product = repository.product;
    final period = repository.period;
    final prices = repository.cached(product);
    final currentNow = now;
    final points = prices?.points(period, currentNow) ?? const <GoldPoint>[];
    final first = points.length >= 2 ? points.first : null;
    final buyDelta = prices == null
        ? null
        : goldPercentDelta(prices.latest.buy, first?.buy);
    final sellDelta = prices == null
        ? null
        : goldPercentDelta(prices.latest.sell, first?.sell);
    final themeName =
        _theme?.choice.value.name ?? AppCyberTheme.activeChoice.name;
    final sparkPoints = points.isNotEmpty
        ? points
        : (prices?.daily ?? const <GoldPoint>[]);

    int trendOf(double? delta) {
      if (delta == null || delta == 0) return 0;
      return delta > 0 ? 1 : -1;
    }

    return {
      'theme': themeName,
      'topmost': _topmost,
      'loading': _loading,
      'error': _error,
      'hasData': prices != null,
      'product': product.code,
      'productLabel': product.label,
      'productSubtitle': product.subtitle,
      'periodLabel': period.label,
      'buy': prices == null ? '—' : goldMillions(prices.latest.buy),
      'sell': prices == null ? '—' : goldMillions(prices.latest.sell),
      'spread': prices == null ? '—' : goldMillions(prices.latest.spread),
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
      'sparklineSell': [for (final p in sparkPoints) p.sell],
      'sparklineBuy': [for (final p in sparkPoints) p.buy],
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
    if (_canPresent) {
      unawaited(_pushSnapshot());
    }
  }

  void _syncLifecycle() {
    unawaited(_syncLifecycleAsync());
  }

  Future<void> _syncLifecycleAsync() async {
    _timer?.cancel();
    _timer = null;
    if (!_canPresent) {
      _generation++;
      _loading = false;
      await _updateBackgroundReason(false);
      await _invokeHide();
      notifyListeners();
      return;
    }
    await _updateBackgroundReason(true);
    await _pushSnapshot();
    _timer = Timer.periodic(const Duration(minutes: 5), (_) {
      unawaited(refresh());
    });
    if (repository.cached(repository.product) == null) {
      await refresh();
    } else {
      unawaited(refresh());
    }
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
    try {
      await channel.invokeMethod<void>('show', buildSnapshot());
      if (_inAppFallback) {
        _inAppFallback = false;
        notifyListeners();
      }
    } on MissingPluginException {
      // Running inside an older hot-reloaded binary or headless test without
      // the native amc/gold_widget channel: fall back to the in-app floating
      // widget overlay so toggling ON still shows the widget immediately.
      if (!_inAppFallback) {
        _inAppFallback = true;
        notifyListeners();
      }
    } on PlatformException catch (e) {
      _platformError = e.message ?? 'Không mở được widget màn hình';
      notifyListeners();
    }
  }

  Future<void> _invokeHide() async {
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
      _onOpenDialog?.call();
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
          case 'switchProduct':
            final code = args['product'] as String?;
            final target = code == null
                ? null
                : GoldProduct.values
                      .where((p) => p.code == code)
                      .firstOrNull;
            await switchProduct(target);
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
    _generation++;
    _timer?.cancel();
    _themeWorker?.dispose();
    _authStatusWorker?.dispose();
    _authProfileWorker?.dispose();
    repository.removeListener(_onRepositoryChanged);
    if (_started) {
      channel.setMethodCallHandler(null);
      unawaited(_updateBackgroundReason(false));
      unawaited(_invokeHide());
    }
    super.dispose();
  }
}
