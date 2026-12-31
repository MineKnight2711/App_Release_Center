import 'dart:async';
import 'dart:convert';

import 'package:app_management_center/app/data/amc_api_client.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'fuel_prices.dart';
import 'gold_prices.dart';

class FuelRepository extends ChangeNotifier {
  FuelRepository(
    this._api,
    this._preferences, {
    http.Client? directFallbackClient,
    DateTime Function()? clock,
  }) : _directFallbackClient = directFallbackClient,
       _clock = clock ?? DateTime.now;

  final AmcApiClient _api;
  final SharedPreferences _preferences;
  final http.Client? _directFallbackClient;
  final DateTime Function() _clock;
  final _cache = <FuelProduct, FuelPrices>{};
  final _received = <FuelProduct, Stopwatch>{};

  // Cache age tracks a successful local fetch, not the age of the quote.
  bool recentlyFetched(FuelProduct product) =>
      (_received[product]?.elapsed ?? const Duration(minutes: 5)) <
      const Duration(minutes: 1);
  final _pending = <FuelProduct, Future<FuelPrices>>{};
  Map<FuelProduct, List<FuelPoint>>? _directHistoryCache;
  DateTime? _directHistoryAt;

  FuelProduct get product => FuelProduct.values.firstWhere(
    (p) => p.code == _preferences.getString('fuel_product'),
    orElse: () => FuelProduct.ron95iii,
  );

  GoldPeriod get period => GoldPeriod.values.firstWhere(
    (p) => p.days == _preferences.getInt('fuel_period'),
    orElse: () => GoldPeriod.month,
  );

  Future<void> saveProduct(FuelProduct p) async {
    await _preferences.setString('fuel_product', p.code);
    notifyListeners();
  }

  Future<void> savePeriod(GoldPeriod p) async {
    await _preferences.setInt('fuel_period', p.days);
    notifyListeners();
  }

  FuelPrices? cached(FuelProduct product) => _cache[product];

  Future<FuelPrices> fetch(FuelProduct product) =>
      _pending[product] ??= _load(product).whenComplete(() {
        _pending.remove(product);
      });

  Future<FuelPrices> _load(FuelProduct product) async {
    FuelPrices prices;
    try {
      final json = await _api.get('/fuel?product=${product.code}');
      prices = FuelPrices.fromJson(product, json);
    } on AmcApiException catch (e) {
      if ((e.statusCode == 404 || e.statusCode == 503) &&
          _directFallbackClient != null) {
        final fallback = await _loadDirectFallback(product);
        if (fallback != null) {
          prices = fallback;
        } else {
          rethrow;
        }
      } else {
        rethrow;
      }
    }
    _received[product] = Stopwatch()..start();
    final previous = _cache[product];
    if (previous != null && prices.checkedAt.isBefore(previous.checkedAt)) {
      return previous;
    }
    _cache[product] = prices;
    notifyListeners();
    return prices;
  }

  /// Direct fallback to giaxanghomnay.com only when the deployed AMC Worker
  /// has not yet enabled `/v1/fuel` (404) or collected its first sample (503).
  Future<FuelPrices?> _loadDirectFallback(FuelProduct target) async {
    final client = _directFallbackClient;
    if (client == null) return null;

    final nowUtc = _clock().toUtc();
    final nowMarket = marketTime(nowUtc);
    final todayStr = _isoDate(nowMarket);
    final yesterdayStr = _isoDate(nowMarket.subtract(const Duration(days: 1)));

    Map<FuelProduct, _DirectQuote>? todayQuotes;
    Map<FuelProduct, _DirectQuote> yesterdayQuotes = const {};
    String activeDate = todayStr;

    for (final dateStr in [todayStr, yesterdayStr]) {
      final resp = await client
          .get(
            Uri.https('giaxanghomnay.com', '/api/pvdate/$dateStr'),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) continue;
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is! List || decoded.isEmpty) continue;
      final parsedToday = _parsePvSection(decoded[0], nowMarket);
      if (parsedToday.isEmpty) continue;
      todayQuotes = parsedToday;
      activeDate = dateStr;
      if (decoded.length >= 3) {
        yesterdayQuotes = _parsePvSection(decoded[2], nowMarket);
      }
      break;
    }

    if (todayQuotes == null || !todayQuotes.containsKey(target)) return null;

    final history = await _loadDirectHistory(client, nowUtc);
    final activeAt = DateTime.parse('${activeDate}T00:00:00Z');
    final yesterdayAt = activeAt.subtract(const Duration(days: 1));

    for (final entry in todayQuotes.entries) {
      final prod = entry.key;
      final q = entry.value;
      final byDate = <DateTime, FuelPoint>{
        for (final pt in (history[prod] ?? const <FuelPoint>[])) pt.at: pt,
      };
      final yq = yesterdayQuotes[prod];
      if (yq != null) {
        byDate[yesterdayAt] = FuelPoint(yesterdayAt, yq.zone1, yq.zone2);
      }
      byDate[activeAt] = FuelPoint(activeAt, q.zone1, q.zone2);
      final daily = byDate.values.toList()
        ..sort((a, b) => a.at.compareTo(b.at));

      final prev = _cache[prod];
      final existingIntraday = prev != null
          ? prev.intraday
                .where((p) => !p.at.isBefore(marketMidnight(nowMarket)))
                .toList()
          : <FuelPoint>[];
      final sample = FuelPoint(nowMarket, q.zone1, q.zone2);
      final intraday = <FuelPoint>[...existingIntraday, sample];

      _cache[prod] = FuelPrices(
        product: prod,
        latest: FuelPoint(q.sourceAt, q.zone1, q.zone2),
        checkedAt: nowMarket,
        adjustmentChange: q.adjustmentChange,
        zone2AdjustmentChange: q.zone2AdjustmentChange,
        intraday: intraday,
        daily: daily,
      );
    }

    notifyListeners();
    return _cache[target];
  }

  Future<Map<FuelProduct, List<FuelPoint>>> _loadDirectHistory(
    http.Client client,
    DateTime nowUtc,
  ) async {
    if (_directHistoryCache != null &&
        _directHistoryAt != null &&
        nowUtc.difference(_directHistoryAt!) < const Duration(hours: 6)) {
      return _directHistoryCache!;
    }
    try {
      final resp = await client
          .get(
            Uri.https('giaxanghomnay.com', '/api/chart', {'range': '1y'}),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 9));
      if (resp.statusCode != 200) return _directHistoryCache ?? const {};
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is! List) return _directHistoryCache ?? const {};

      final map = <FuelProduct, List<FuelPoint>>{
        for (final p in FuelProduct.values) p: <FuelPoint>[],
      };
      for (final row in decoded.whereType<Map>()) {
        final dateStr = row['date'];
        if (dateStr is! String ||
            !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(dateStr)) {
          continue;
        }
        DateTime at;
        try {
          at = DateTime.parse('${dateStr}T00:00:00Z');
          if (dateStr != at.toIso8601String().substring(0, 10)) continue;
        } on FormatException {
          continue;
        }
        for (final prod in FuelProduct.values) {
          final vnd = _chartPriceFor(row, prod);
          if (vnd != null) {
            map[prod]!.add(FuelPoint(at, vnd));
          }
        }
      }
      _directHistoryCache = map;
      _directHistoryAt = nowUtc;
      return map;
    } catch (_) {
      return _directHistoryCache ?? const {};
    }
  }

  static String _isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static int? _chartPriceFor(Map row, FuelProduct prod) {
    final keys = switch (prod) {
      FuelProduct.ron95iii => const ['e', 'a'],
      FuelProduct.e5ron92 => const ['b'],
      FuelProduct.ron95v => const ['g'],
      FuelProduct.do005s => const ['c'],
    };
    for (final k in keys) {
      final raw = row[k];
      if (raw is num && raw.isFinite && raw > 1 && raw < 200) {
        return (raw * 1000).round();
      }
    }
    return null;
  }

  static Map<FuelProduct, _DirectQuote> _parsePvSection(
    Object? raw,
    DateTime fallbackAt,
  ) {
    if (raw is! List) return const {};
    final found = <FuelProduct, (int, _DirectQuote)>{};
    for (final row in raw.whereType<Map>()) {
      final match = _matchProduct(row['title']);
      if (match == null) continue;
      final z1 = row['zone1_price'];
      final z2 = row['zone2_price'];
      if (z1 is! int || z2 is! int || z1 < 1000 || z2 < z1) continue;
      final prev = found[match.$1];
      if (prev != null && prev.$1 > match.$2) continue;
      final updatedRaw = row['updated_at'];
      DateTime sourceAt = fallbackAt;
      if (updatedRaw is String) {
        final parsed = DateTime.tryParse(updatedRaw);
        if (parsed != null) sourceAt = marketTime(parsed);
      }
      found[match.$1] = (
        match.$2,
        _DirectQuote(
          zone1: z1,
          zone2: z2,
          sourceAt: sourceAt,
          adjustmentChange: row['adjustment_change'] is int
              ? row['adjustment_change'] as int
              : null,
          zone2AdjustmentChange: row['zone2_adjustment_change'] is int
              ? row['zone2_adjustment_change'] as int
              : null,
        ),
      );
    }
    return {for (final e in found.entries) e.key: e.value.$2};
  }

  static (FuelProduct, int)? _matchProduct(Object? raw) {
    if (raw is! String) return null;
    final t = raw
        .toLowerCase()
        .replaceAll('ứ', 'u')
        .replaceAll('ă', 'a')
        .replaceAll('ầ', 'a')
        .replaceAll('đ', 'd')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (t.contains('ron 95') &&
        (t.contains('muc 3') || t.contains('95-iii') || t.contains('95 iii'))) {
      return (FuelProduct.ron95iii, t.contains('e10') ? 2 : 1);
    }
    if (t.contains('e5') && t.contains('ron 92')) {
      return (FuelProduct.e5ron92, 2);
    }
    if (t.contains('ron 95') &&
        (t.contains('muc 5') || t.contains('95-v') || t.contains('95 v'))) {
      return (FuelProduct.ron95v, t.contains('e10') ? 2 : 1);
    }
    if (t.contains('0,05s') || t.contains('0.05s')) {
      return (FuelProduct.do005s, 2);
    }
    return null;
  }
}

class _DirectQuote {
  const _DirectQuote({
    required this.zone1,
    required this.zone2,
    required this.sourceAt,
    this.adjustmentChange,
    this.zone2AdjustmentChange,
  });

  final int zone1;
  final int zone2;
  final DateTime sourceAt;
  final int? adjustmentChange;
  final int? zone2AdjustmentChange;
}

class FuelController extends GetxController {
  FuelController(this._repository, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      product = _repository.product,
      period = _repository.period;

  final FuelRepository _repository;
  FuelRepository get repository => _repository;
  final DateTime Function() _clock;
  DateTime get now => marketTime(_clock());
  FuelProduct product;
  GoldPeriod period;
  FuelZone? zone;
  FuelPrices? prices;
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
            'Cần đăng nhập AMC để xem giá xăng',
          AmcApiException(statusCode: 503) => 'Chưa nhận được giá xăng',
          AmcApiException(statusCode: 404) => 'Máy chủ chưa hỗ trợ Giá xăng',
          FormatException() => 'Bảng giá xăng không hợp lệ',
          _ => 'Không tải được giá xăng',
        };
      }
    } finally {
      if (request == _generation) {
        loading = false;
        if (_visible) update();
      }
    }
  }

  void selectProduct(FuelProduct value) {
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

  void toggle(FuelZone value) {
    zone = zone == value ? null : value;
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
