import 'dart:async';
import 'dart:convert';

import 'package:app_management_center/app/data/amc_api_client.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'gold_prices.dart';

class GoldRepository extends ChangeNotifier {
  GoldRepository(
    this._api,
    this._preferences, {
    http.Client? directFallbackClient,
  }) : _directFallbackClient = directFallbackClient;
  final AmcApiClient _api;
  final SharedPreferences _preferences;
  final http.Client? _directFallbackClient;
  final _cache = <GoldProduct, GoldPrices>{};
  final _received = <GoldProduct, Stopwatch>{};

  // Cache age tracks a successful local fetch, not the age of the quote.
  bool recentlyFetched(GoldProduct product) =>
      (_received[product]?.elapsed ?? const Duration(minutes: 5)) <
      const Duration(minutes: 1);
  final _pending = <GoldProduct, Future<GoldPrices>>{};
  final _yearSupplement = <GoldProduct, List<GoldPoint>>{};

  GoldProduct get product => GoldProduct.values.firstWhere(
    (p) => p.code == _preferences.getString('gold_product'),
    orElse: () => GoldProduct.bar,
  );
  GoldPeriod get period => GoldPeriod.values.firstWhere(
    (p) => p.days == _preferences.getInt('gold_period'),
    orElse: () => GoldPeriod.month,
  );
  bool get widgetEnabled =>
      _preferences.getBool('gold_widget_enabled') ?? false;
  bool get widgetTopmost => _preferences.getBool('gold_widget_topmost') ?? true;
  String get widgetAsset =>
      _preferences.getString('gold_widget_asset') ?? 'gold';

  Future<void> saveProduct(GoldProduct p) async {
    await _preferences.setString('gold_product', p.code);
    notifyListeners();
  }

  Future<void> savePeriod(GoldPeriod p) async {
    await _preferences.setInt('gold_period', p.days);
    notifyListeners();
  }

  Future<void> saveWidgetEnabled(bool enabled) async {
    await _preferences.setBool('gold_widget_enabled', enabled);
    notifyListeners();
  }

  Future<void> saveWidgetTopmost(bool topmost) async {
    await _preferences.setBool('gold_widget_topmost', topmost);
    notifyListeners();
  }

  Future<void> saveWidgetAsset(String asset) async {
    await _preferences.setString('gold_widget_asset', asset);
    notifyListeners();
  }

  GoldPrices? cached(GoldProduct product) => _cache[product];

  Future<GoldPrices> fetch(GoldProduct product) =>
      _pending[product] ??= _load(product).whenComplete(() {
        _pending.remove(product);
      });

  Future<GoldPrices> _load(GoldProduct product) async {
    final json = await _api.get('/gold?product=${product.code}');
    var prices = GoldPrices.fromJson(product, json);
    if (prices.daily.length <= 35 && _directFallbackClient != null) {
      final extra = await _loadYearSupplement(product);
      if (extra.isNotEmpty) {
        prices = prices.mergeDaily(extra);
      }
    }
    _received[product] = Stopwatch()..start();
    final previous = _cache[product];
    if (previous != null &&
        (prices.checkedAt.isBefore(previous.checkedAt) ||
            prices.latest.at.isBefore(previous.latest.at))) {
      return previous;
    }
    _cache[product] = prices;
    notifyListeners();
    return prices;
  }

  /// Supplements older daily points directly from vang.today only when the
  /// deployed Worker has not yet been updated beyond 30-day history.
  Future<List<GoldPoint>> _loadYearSupplement(GoldProduct product) async {
    final existing = _yearSupplement[product];
    if (existing != null) return existing;
    final client = _directFallbackClient;
    if (client == null) return const [];
    try {
      final response = await client
          .get(
            Uri.https('www.vang.today', '/api/prices', {
              'type': product.code,
              'days': '365',
            }),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 7));
      if (response.statusCode != 200) return const [];
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map ||
          decoded['success'] != true ||
          decoded['history'] is! List) {
        return const [];
      }
      final points = <DateTime, GoldPoint>{};
      for (final item in (decoded['history'] as List).whereType<Map>()) {
        final dateStr = item['date'];
        if (dateStr is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(dateStr)) {
          continue;
        }
        final priceMap = item['prices'];
        if (priceMap is! Map || priceMap[product.code] is! Map) continue;
        try {
          final at = DateTime.parse('${dateStr}T00:00:00Z');
          if (dateStr != at.toIso8601String().substring(0, 10)) continue;
          points[at] = GoldPoint.parse(at, priceMap[product.code] as Map);
        } on FormatException {
          continue;
        }
      }
      final sorted = points.values.toList()
        ..sort((a, b) => a.at.compareTo(b.at));
      if (sorted.isNotEmpty) {
        _yearSupplement[product] = sorted;
      }
      return sorted;
    } catch (_) {
      return const [];
    }
  }
}

class GoldController extends GetxController {
  GoldController(this._repository, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      product = _repository.product,
      period = _repository.period;
  final GoldRepository _repository;
  GoldRepository get repository => _repository;
  final DateTime Function() _clock;
  DateTime get now => marketTime(_clock());
  GoldProduct product;
  GoldPeriod period;
  GoldSide? side;
  GoldPrices? prices;
  bool loading = false;
  String? error;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  int _generation = 0;
  bool _visible = true;
  bool _foreground = true;

  void setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    _timer?.cancel();
    if (!visible || _lifecycle == null) return;
    // TickerMode can change while Flutter is rebuilding the host.
    scheduleMicrotask(() {
      if (!isClosed && _visible && _foreground) _resume();
    });
  }

  @override
  void onInit() {
    super.onInit();
    _repository.addListener(_onRepositoryChanged);
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = state == AppLifecycleState.resumed;
        if (_foreground) {
          _resume();
        } else {
          _timer?.cancel();
        }
      },
    );
    _resume();
  }

  void _onRepositoryChanged() {
    if (!_visible || loading) return;
    final fresh = _repository.cached(product);
    if (fresh != null && !identical(fresh, prices)) {
      prices = fresh;
      error = null;
      update();
    }
  }

  void _resume() {
    if (!_visible || !_foreground) return;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 5), (_) => reload());
    if (loading) return;
    if (_repository.recentlyFetched(product)) {
      _onRepositoryChanged();
    } else {
      unawaited(reload());
    }
  }

  Future<void> reload() async {
    final request = ++_generation;
    final selected = product;
    prices = _repository.cached(selected);
    loading = true;
    error = null;
    update();
    try {
      final result = await _repository.fetch(selected);
      if (request == _generation) prices = result;
    } catch (e) {
      if (request == _generation) {
        error = switch (e) {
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
        loading = false;
        if (_visible) update();
      }
    }
  }

  void selectProduct(GoldProduct value) {
    if (product == value) return;
    product = value;
    unawaited(_repository.saveProduct(value));
    unawaited(reload());
  }

  void selectPeriod(GoldPeriod value) {
    if (period == value) return;
    period = value;
    unawaited(_repository.savePeriod(value));
    update();
  }

  void toggle(GoldSide value) {
    side = side == value ? null : value;
    update();
  }

  @override
  void onClose() {
    _generation++;
    _repository.removeListener(_onRepositoryChanged);
    _timer?.cancel();
    _lifecycle?.dispose();
    super.onClose();
  }
}
