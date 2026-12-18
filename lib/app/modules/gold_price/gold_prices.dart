enum GoldProduct {
  bar('SJL1L10', 'Miếng SJC', '1L – 10L · 99,99%'),
  ring('SJ9999', 'Nhẫn SJC', 'Nhẫn trơn · 99,99%');

  const GoldProduct(this.code, this.label, this.subtitle);
  final String code;
  final String label;
  final String subtitle;
}

enum GoldPeriod {
  day(1, 'Ngày'),
  week(7, 'Tuần'),
  month(30, 'Tháng'),
  year(365, 'Năm');

  const GoldPeriod(this.days, this.label);
  final int days;
  final String label;
}

enum GoldSide { buy, sell }

// UTC DateTime fields represent the market clock throughout this module.
// Never apply the device's timezone to these fields.
DateTime marketTime(DateTime time) =>
    time.toUtc().add(const Duration(hours: 7));
DateTime marketMidnight(DateTime t) => DateTime.utc(t.year, t.month, t.day);
DateTime _timestamp(Object? value) {
  if (value is! int || value <= 0 || value > 9999999999) {
    throw const FormatException('Invalid gold timestamp');
  }
  return marketTime(
    DateTime.fromMillisecondsSinceEpoch(value * 1000, isUtc: true),
  );
}

String _two(int n) => n.toString().padLeft(2, '0');
String goldDate(DateTime d) => '${_two(d.day)}/${_two(d.month)}';
String goldFullDate(DateTime d) => '${goldDate(d)}/${d.year}';
String goldMonthYear(DateTime d) =>
    '${_two(d.month)}/${(d.year % 100).toString().padLeft(2, '0')}';
String goldClock(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';
String goldMillions(int value) {
  final fraction = (value % 1000000)
      .toString()
      .padLeft(6, '0')
      .replaceFirst(RegExp(r'0+$'), '')
      .padRight(2, '0');
  return '${value ~/ 1000000},$fraction';
}

String goldExact(int value) =>
    '${value.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}.')} ₫';

double? goldPercentDelta(int latest, int? first) =>
    first == null || first <= 0 ? null : 100 * (latest - first) / first;

String goldPercentLabel(double? delta) => delta == null
    ? '—'
    : '${delta > 0
          ? '+'
          : delta < 0
          ? '−'
          : ''}${delta.abs().toStringAsFixed(2).replaceAll('.', ',')}%';

String goldSignedMillions(int delta) {
  final sign = delta > 0
      ? '+'
      : delta < 0
      ? '−'
      : '';
  return '$sign${goldMillions(delta.abs())} tr';
}

class GoldRangeStats {
  const GoldRangeStats({
    required this.low,
    required this.high,
    required this.lowPoint,
    required this.highPoint,
    required this.position,
  });

  final int low;
  final int high;
  final GoldPoint lowPoint;
  final GoldPoint highPoint;
  final double? position;

  static GoldRangeStats? compute(
    List<GoldPoint> points,
    GoldPoint latest, {
    GoldSide side = GoldSide.sell,
  }) {
    if (points.isEmpty) return null;
    var lowPoint = points.first;
    var highPoint = points.first;
    for (final point in points.skip(1)) {
      if (point.value(side) < lowPoint.value(side)) lowPoint = point;
      if (point.value(side) >= highPoint.value(side)) highPoint = point;
    }
    final current = latest.value(side);
    final low = current < lowPoint.value(side) ? current : lowPoint.value(side);
    final high = current > highPoint.value(side)
        ? current
        : highPoint.value(side);
    final span = high - low;
    return GoldRangeStats(
      low: low,
      high: high,
      lowPoint: lowPoint,
      highPoint: highPoint,
      position: span <= 0 ? null : ((current - low) / span).clamp(0.0, 1.0),
    );
  }
}

class GoldPoint {
  const GoldPoint(this.at, this.buy, this.sell);
  final DateTime at;
  final int buy, sell;
  int value(GoldSide side) => side == GoldSide.buy ? buy : sell;
  int get spread => sell - buy;

  factory GoldPoint.parse(DateTime at, Map data) {
    final buy = data['buy'], sell = data['sell'];
    if (buy is! int || sell is! int || buy <= 0 || sell < buy) {
      throw const FormatException('Invalid gold quote');
    }
    return GoldPoint(at, buy, sell);
  }
}

class GoldPrices {
  const GoldPrices({
    required this.product,
    required this.latest,
    required this.checkedAt,
    required this.intraday,
    required this.daily,
  });
  final GoldProduct product;
  final GoldPoint latest;
  final DateTime checkedAt;
  final List<GoldPoint> intraday, daily;

  factory GoldPrices.fromJson(GoldProduct product, Map<String, Object?> json) {
    if (json['product'] != product.code ||
        json['source'] != 'vang.today' ||
        json['unit'] != 'VND/luong' ||
        json['latest'] is! Map ||
        json['daily'] is! List ||
        json['intraday'] is! List) {
      throw const FormatException('Invalid gold response');
    }
    List<GoldPoint> parse(List rows, {required bool daily}) {
      final points = <DateTime, GoldPoint>{};
      for (final row in rows.whereType<Map>()) {
        try {
          final at = daily
              ? DateTime.parse('${row['date']}T00:00:00Z')
              : _timestamp(row['checkedAt']);
          if (daily && row['date'] != at.toIso8601String().substring(0, 10)) {
            continue;
          }
          points[at] = GoldPoint.parse(at, row);
        } on FormatException {
          // One malformed history point must not hide a valid latest quote.
          continue;
        }
      }
      return points.values.toList()..sort((a, b) => a.at.compareTo(b.at));
    }

    return GoldPrices(
      product: product,
      latest: GoldPoint.parse(
        _timestamp(json['sourceAt']),
        json['latest'] as Map,
      ),
      checkedAt: _timestamp(json['checkedAt']),
      daily: parse(json['daily'] as List, daily: true),
      intraday: parse(json['intraday'] as List, daily: false),
    );
  }

  List<GoldPoint> points(GoldPeriod period, DateTime now) {
    final today = marketMidnight(now);
    final first = today.subtract(Duration(days: period.days - 1));
    final end = today.add(const Duration(days: 1));
    return (period == GoldPeriod.day ? intraday : daily)
        .where((p) => !p.at.isBefore(first) && p.at.isBefore(end))
        .toList();
  }

  /// Merges supplemental daily history (e.g. older dates beyond 30 days)
  /// without overwriting any daily point already returned by the AMC server.
  GoldPrices mergeDaily(List<GoldPoint> supplemental) {
    if (supplemental.isEmpty) return this;
    final byDate = <DateTime, GoldPoint>{
      for (final point in supplemental) point.at: point,
      for (final point in daily) point.at: point,
    };
    final merged = byDate.values.toList()
      ..sort((a, b) => a.at.compareTo(b.at));
    return GoldPrices(
      product: product,
      latest: latest,
      checkedAt: checkedAt,
      intraday: intraday,
      daily: merged,
    );
  }

  String? warning(DateTime now) {
    if (latest.at.isBefore(marketMidnight(now))) return 'Giá gần nhất';
    if (now.difference(checkedAt) > const Duration(minutes: 15) ||
        now.difference(latest.at) > const Duration(hours: 1)) {
      return 'Dữ liệu chậm';
    }
    return null;
  }
}
