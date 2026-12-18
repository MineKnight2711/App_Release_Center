import 'gold_prices.dart';

enum MarketAsset {
  gold('gold', 'Vàng SJC'),
  fuel('fuel', 'Xăng dầu');

  const MarketAsset(this.code, this.label);
  final String code;
  final String label;

  static MarketAsset fromCode(String? code) =>
      code == fuel.code ? fuel : gold;
}

enum FuelProduct {
  ron95iii('RON95_III', 'RON 95-III', 'Xăng E10 RON 95-III · Petrolimex'),
  e5ron92('E5_RON92', 'E5 RON 92', 'Xăng E5 RON 92-II · Petrolimex'),
  ron95v('RON95_V', 'RON 95-V', 'Xăng E10 RON 95-V · Euro 5'),
  do005s('DO_005S', 'Dầu DO', 'DO 0,05S-II · Petrolimex');

  const FuelProduct(this.code, this.label, this.subtitle);
  final String code;
  final String label;
  final String subtitle;

  FuelProduct get next =>
      FuelProduct.values[(index + 1) % FuelProduct.values.length];
}

enum FuelZone { zone1, zone2 }

DateTime _fuelTimestamp(Object? value) {
  if (value is! int || value <= 0 || value > 9999999999) {
    throw const FormatException('Invalid fuel timestamp');
  }
  return marketTime(
    DateTime.fromMillisecondsSinceEpoch(value * 1000, isUtc: true),
  );
}

String fuelPrice(int value) => value.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (m) => '${m[1]}.',
);

String fuelExact(int value) => '${fuelPrice(value)} ₫';

String fuelSignedDelta(int delta) {
  final sign = delta > 0
      ? '+'
      : delta < 0
      ? '−'
      : '';
  return '$sign${fuelPrice(delta.abs())} ₫';
}

class FuelRangeStats {
  const FuelRangeStats({
    required this.low,
    required this.high,
    required this.lowPoint,
    required this.highPoint,
    required this.position,
  });

  final int low;
  final int high;
  final FuelPoint lowPoint;
  final FuelPoint highPoint;
  final double? position;

  static FuelRangeStats? compute(
    List<FuelPoint> points,
    FuelPoint latest, {
    FuelZone zone = FuelZone.zone1,
  }) {
    final valid = [
      for (final point in points)
        if (point.value(zone) != null) point,
    ];
    if (valid.isEmpty) return null;
    final current = latest.value(zone);
    if (current == null) return null;

    var lowPoint = valid.first;
    var highPoint = valid.first;
    for (final point in valid.skip(1)) {
      final v = point.value(zone)!;
      if (v < lowPoint.value(zone)!) lowPoint = point;
      if (v >= highPoint.value(zone)!) highPoint = point;
    }
    final low = current < lowPoint.value(zone)!
        ? current
        : lowPoint.value(zone)!;
    final high = current > highPoint.value(zone)!
        ? current
        : highPoint.value(zone)!;
    final span = high - low;
    return FuelRangeStats(
      low: low,
      high: high,
      lowPoint: lowPoint,
      highPoint: highPoint,
      position: span <= 0 ? null : ((current - low) / span).clamp(0.0, 1.0),
    );
  }
}

class FuelPoint {
  const FuelPoint(this.at, this.zone1, [this.zone2]);

  final DateTime at;
  final int zone1;
  final int? zone2;

  int? value(FuelZone zone) => zone == FuelZone.zone1 ? zone1 : zone2;
  int? get spread => zone2 == null ? null : zone2! - zone1;

  factory FuelPoint.parse(
    DateTime at,
    Map data, {
    bool requireZone2 = false,
  }) {
    final z1 = data['zone1'];
    final z2 = data['zone2'];
    if (z1 is! int || z1 < 1000 || z1 > 200000) {
      throw const FormatException('Invalid fuel zone1 quote');
    }
    if (z2 == null) {
      if (requireZone2) {
        throw const FormatException('Missing fuel zone2 quote');
      }
      return FuelPoint(at, z1);
    }
    if (z2 is! int || z2 < z1 || z2 > 250000) {
      throw const FormatException('Invalid fuel zone2 quote');
    }
    return FuelPoint(at, z1, z2);
  }
}

class FuelPrices {
  const FuelPrices({
    required this.product,
    required this.latest,
    required this.checkedAt,
    required this.intraday,
    required this.daily,
    this.adjustmentChange,
    this.zone2AdjustmentChange,
  });

  final FuelProduct product;
  final FuelPoint latest;
  final DateTime checkedAt;
  final List<FuelPoint> intraday;
  final List<FuelPoint> daily;
  final int? adjustmentChange;
  final int? zone2AdjustmentChange;

  int? adjustmentFor(FuelZone zone) =>
      zone == FuelZone.zone1 ? adjustmentChange : zone2AdjustmentChange;

  factory FuelPrices.fromJson(
    FuelProduct product,
    Map<String, Object?> json,
  ) {
    if (json['product'] != product.code ||
        json['source'] != 'giaxanghomnay.com' ||
        json['unit'] != 'VND/lit' ||
        json['latest'] is! Map ||
        json['daily'] is! List ||
        json['intraday'] is! List) {
      throw const FormatException('Invalid fuel response');
    }

    List<FuelPoint> parse(List rows, {required bool daily}) {
      final points = <DateTime, FuelPoint>{};
      for (final row in rows.whereType<Map>()) {
        try {
          final at = daily
              ? DateTime.parse('${row['date']}T00:00:00Z')
              : _fuelTimestamp(row['checkedAt']);
          if (daily && row['date'] != at.toIso8601String().substring(0, 10)) {
            continue;
          }
          points[at] = FuelPoint.parse(at, row);
        } on FormatException {
          continue;
        }
      }
      return points.values.toList()..sort((a, b) => a.at.compareTo(b.at));
    }

    final latestMap = json['latest'] as Map;
    final adj1 = latestMap['adjustmentChange'];
    final adj2 = latestMap['zone2AdjustmentChange'];

    return FuelPrices(
      product: product,
      latest: FuelPoint.parse(
        _fuelTimestamp(json['sourceAt']),
        latestMap,
        requireZone2: true,
      ),
      checkedAt: _fuelTimestamp(json['checkedAt']),
      adjustmentChange: adj1 is int ? adj1 : null,
      zone2AdjustmentChange: adj2 is int ? adj2 : null,
      daily: parse(json['daily'] as List, daily: true),
      intraday: parse(json['intraday'] as List, daily: false),
    );
  }

  List<FuelPoint> points(GoldPeriod period, DateTime now) {
    final today = marketMidnight(now);
    final first = today.subtract(Duration(days: period.days - 1));
    final end = today.add(const Duration(days: 1));
    return (period == GoldPeriod.day ? intraday : daily)
        .where((p) => !p.at.isBefore(first) && p.at.isBefore(end))
        .toList();
  }

  /// Fuel prices in Vietnam normally adjust once per week (Thursday 15:00),
  /// so staleness is evaluated against [checkedAt] rather than [latest.at].
  String? warning(DateTime now) {
    if (checkedAt.isBefore(marketMidnight(now))) return 'Giá gần nhất';
    if (now.difference(checkedAt) > const Duration(hours: 2)) {
      return 'Dữ liệu chậm';
    }
    return null;
  }
}
