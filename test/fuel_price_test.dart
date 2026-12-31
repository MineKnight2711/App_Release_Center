import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_management_center/app/data/amc_api_client.dart';
import 'package:app_management_center/app/modules/gold_price/fuel_chart.dart';
import 'package:app_management_center/app/modules/gold_price/fuel_controller.dart';
import 'package:app_management_center/app/modules/gold_price/fuel_prices.dart';
import 'package:app_management_center/app/modules/gold_price/gold_controller.dart';
import 'package:app_management_center/app/modules/gold_price/gold_dialog.dart';
import 'package:app_management_center/app/modules/gold_price/gold_prices.dart';
import 'package:app_management_center/app/modules/gold_price/gold_widget_service.dart';
import 'package:app_management_center/app/modules/gold_price/gold_widget_window.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 2026-12-16 11:10 UTC+7
final fuelNow = DateTime.utc(2026, 12, 16, 4, 10);
final fuelEpoch = fuelNow.millisecondsSinceEpoch ~/ 1000;

Map<String, Object?> fuelData(
  String product, {
  int days = 365,
  bool includeHistoricalZone2 = false,
}) {
  final (z1, z2, adj1, adj2) = switch (product) {
    'E5_RON92' => (17920, 18270, 80, 80),
    'RON95_V' => (21030, 21450, 150, 160),
    'DO_005S' => (23800, 24270, -980, -1000),
    _ => (18730, 19100, 150, 150),
  };
  return {
    'product': product,
    'source': 'giaxanghomnay.com',
    'unit': 'VND/lit',
    'checkedAt': fuelEpoch,
    // Last Thursday adjustment (6 days ago): must NOT trigger staleness warning.
    'sourceAt': fuelEpoch - 6 * 86400,
    'latest': {
      'zone1': z1,
      'zone2': z2,
      'adjustmentChange': adj1,
      'zone2AdjustmentChange': adj2,
    },
    'daily': [
      for (int i = days - 1; i >= 0; i--)
        {
          'date': marketTime(fuelNow)
              .subtract(Duration(days: i))
              .toIso8601String()
              .substring(0, 10),
          'zone1': z1 + (i % 14) * 40 - 200,
          'zone2': (i <= 1 || includeHistoricalZone2)
              ? z2 + (i % 14) * 40 - 200
              : null,
        },
    ],
    'intraday': [
      for (final seconds in [3600, 1800, 0])
        {'checkedAt': fuelEpoch - seconds, 'zone1': z1, 'zone2': z2},
    ],
  };
}

Map<String, Object?> goldData(String product, {int days = 365}) {
  final buy = product == 'SJ9999' ? 131800000 : 132000000;
  final sell = buy + 4000000;
  return {
    'product': product,
    'source': 'vang.today',
    'unit': 'VND/luong',
    'checkedAt': fuelEpoch,
    'sourceAt': fuelEpoch - 120,
    'latest': {'buy': buy, 'sell': sell},
    'daily': [
      for (int i = days - 1; i >= 0; i--)
        {
          'date': marketTime(fuelNow)
              .subtract(Duration(days: i))
              .toIso8601String()
              .substring(0, 10),
          'buy': buy - i * 50000,
          'sell': sell - i * 50000,
        },
    ],
    'intraday': [
      for (final seconds in [1800, 1500, 0])
        {'checkedAt': fuelEpoch - seconds, 'buy': buy, 'sell': sell},
    ],
  };
}

Future<(GoldRepository, FuelRepository)> createRepos(
  Future<http.Response> Function(http.Request) responder, {
  http.Client? directFallbackClient,
}) async {
  final api = AmcApiClient(
    baseUrl: Uri.parse('https://amc.test'),
    readToken: () async => 'test-token',
    httpClient: MockClient(responder),
  );
  final prefs = await SharedPreferences.getInstance();
  return (
    GoldRepository(api, prefs),
    FuelRepository(
      api,
      prefs,
      directFallbackClient: directFallbackClient,
      clock: () => fuelNow,
    ),
  );
}

Future<void> mountCombined(
  WidgetTester tester,
  GoldController goldController,
  FuelController fuelController, {
  MarketAsset? initialAsset,
  GoldWidgetService? widgetService,
  AppThemeChoice theme = AppThemeChoice.console,
  Size size = const Size(960, 760),
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppCyberTheme.themeData(theme),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: ColoredBox(
            color: AppCyberTheme.palette.base,
            child: GoldDialog(
              controller: goldController,
              fuelController: fuelController,
              initialAsset: initialAsset,
              widgetService: widgetService,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
  });
  tearDown(() {
    Get.reset();
    AppCyberTheme.activate(AppThemeChoice.console);
  });

  test('fuel model formatting, windows, validation and checkedAt staleness', () {
    expect(fuelPrice(18730), '18.730');
    expect(fuelExact(18730), '18.730 ₫');
    expect(fuelSignedDelta(150), '+150 ₫');
    expect(fuelSignedDelta(-980), '−980 ₫');
    expect(fuelSignedDelta(0), '0 ₫');

    final market = marketTime(fuelNow);
    final prices = FuelPrices.fromJson(
      FuelProduct.ron95iii,
      fuelData('RON95_III'),
    );
    expect(prices.points(GoldPeriod.day, market).length, 3);
    expect(prices.points(GoldPeriod.week, market).length, 7);
    expect(prices.points(GoldPeriod.month, market).length, 30);
    expect(prices.points(GoldPeriod.year, market).length, 365);
    expect(prices.latest.spread, 370);
    expect(prices.adjustmentChange, 150);

    // Price last adjusted 6 days ago, checked now -> fresh (no warning).
    expect(prices.warning(market), isNull);
    // Checked more than 2 hours ago -> stale.
    expect(
      prices.warning(market.add(const Duration(hours: 2, minutes: 5))),
      'Dữ liệu chậm',
    );
    // Checked before today's Vietnam midnight -> previous quote label.
    final nextDay = marketTime(DateTime.utc(2026, 12, 16, 17, 5));
    expect(prices.warning(nextDay), 'Giá gần nhất');

    // Invalid responses rejected strictly.
    for (final bad in [
      {'unit': 'USD'},
      {'product': 'E5_RON92'},
      {
        'latest': {'zone1': 20000, 'zone2': 19000},
      },
      {
        'latest': {'zone1': 18730},
      },
    ]) {
      expect(
        () => FuelPrices.fromJson(FuelProduct.ron95iii, {
          ...fuelData('RON95_III'),
          ...bad,
        }),
        throwsFormatException,
      );
    }
  });

  test('late fuel requests cannot overwrite a newly selected product', () async {
    final pending = Completer<http.Response>();
    final (_, fuelRepo) = await createRepos(
      (r) async => r.url.queryParameters['product'] == 'RON95_III'
          ? pending.future
          : http.Response(jsonEncode(fuelData('DO_005S')), 200),
    );
    final fc = FuelController(fuelRepo, clock: () => fuelNow);
    final loading = fc.reload();
    fc.selectProduct(FuelProduct.do005s);
    await fuelRepo.fetch(FuelProduct.do005s);
    pending.complete(http.Response(jsonEncode(fuelData('RON95_III')), 200));
    await loading;
    expect(fc.prices!.product, FuelProduct.do005s);
    expect(fuelRepo.product, FuelProduct.do005s);
  });

  test('direct fallback activates on 404 without bypassing 401 auth', () async {
    final directMock = MockClient((r) async {
      if (r.url.path.startsWith('/api/pvdate/')) {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              [
                {
                  'title': 'Xăng E10 RON 95 Mức 3',
                  'zone1_price': 18730,
                  'zone2_price': 19100,
                  'adjustment_change': 150,
                  'zone2_adjustment_change': 150,
                  'updated_at': '2026-12-15T17:00:05.000000Z',
                },
                {
                  'title': 'DO 0,05S Mức 2',
                  'zone1_price': 23800,
                  'zone2_price': 24270,
                  'adjustment_change': -980,
                  'zone2_adjustment_change': -1000,
                  'updated_at': '2026-12-15T17:00:05.000000Z',
                },
              ],
              [],
              [],
              [],
            ]),
          ),
          200,
          headers: const {'content-type': 'application/json'},
        );
      }
      return http.Response(
        jsonEncode([
          {'date': '2026-12-10', 'e': 18.73, 'c': 23.8},
          {'date': '2026-12-03', 'e': 18.58, 'c': 24.78},
        ]),
        200,
      );
    });

    // 401 must NEVER bypass AMC authentication.
    final (_, unauthRepo) = await createRepos(
      (_) async => http.Response('{"error":"unauthorized"}', 401),
      directFallbackClient: directMock,
    );
    await expectLater(
      unauthRepo.fetch(FuelProduct.ron95iii),
      throwsA(isA<AmcApiException>()),
    );

    // 404 (before Worker deployment) falls back seamlessly and caches all products.
    final (_, fallbackRepo) = await createRepos(
      (_) async => http.Response('{"error":"not-found"}', 404),
      directFallbackClient: directMock,
    );
    final ron95 = await fallbackRepo.fetch(FuelProduct.ron95iii);
    expect(ron95.latest.zone1, 18730);
    expect(ron95.latest.zone2, 19100);
    expect(ron95.adjustmentChange, 150);
    expect(ron95.daily.length, greaterThanOrEqualTo(3));
    expect(fallbackRepo.cached(FuelProduct.do005s)?.latest.zone1, 23800);
  });

  testWidgets(
    'dialog switches Gold <-> Fuel, filters zones, inspects chart and covers day/week/month/year',
    (tester) async {
      var fuelRequests = 0;
      final (goldRepo, fuelRepo) = await createRepos((r) async {
        if (r.url.path == '/v1/fuel') {
          fuelRequests++;
          return http.Response(
            jsonEncode(fuelData(r.url.queryParameters['product']!)),
            200,
          );
        }
        return http.Response(
          jsonEncode(goldData(r.url.queryParameters['product']!)),
          200,
        );
      });
      final gc = GoldController(goldRepo, clock: () => fuelNow);
      final fc = FuelController(fuelRepo, clock: () => fuelNow);
      await mountCombined(tester, gc, fc);

      // Starts on Gold, switcher is visible.
      expect(fuelRequests, 0, reason: 'fuel is still offstage');
      expect(find.text('Giá vàng'), findsOneWidget);
      expect(find.byKey(const Key('market-asset-fuel')), findsOneWidget);

      // Switch to Fuel tab.
      await tester.tap(find.byKey(const Key('market-asset-fuel')));
      await tester.pumpAndSettle();
      expect(find.text('Giá xăng dầu'), findsOneWidget);
      expect(find.text('18.730'), findsOneWidget);
      expect(find.text('19.100'), findsOneWidget);
      expect(find.text('370 ₫'), findsOneWidget);
      expect(fuelRequests, 1);

      // Cycle all 4 periods locally without extra network requests.
      for (final period in [
        GoldPeriod.day,
        GoldPeriod.week,
        GoldPeriod.year,
        GoldPeriod.month,
      ]) {
        await tester.tap(find.byKey(Key('fuel-period-${period.days}')));
        await tester.pumpAndSettle();
        expect(fc.period, period);
        expect(fuelRepo.period, period);
        expect(
          tester.widget<FuelChart>(find.byType(FuelChart)).points.length,
          period == GoldPeriod.day ? 3 : period.days,
        );
      }
      expect(fuelRequests, 1);

      // Toggle Zone 1 focus and back.
      await tester.tap(find.byKey(const Key('fuel-zone1')));
      await tester.pumpAndSettle();
      expect(fc.zone, FuelZone.zone1);
      await tester.tap(find.byKey(const Key('fuel-zone1')));
      await tester.pumpAndSettle();
      expect(fc.zone, isNull);

      // Hover and keyboard inspect FuelChart.
      final chart = find.byKey(const Key('fuel-chart'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await mouse.moveTo(tester.getCenter(chart));
      await tester.pump();
      expect(find.byKey(const Key('fuel-detail')), findsOneWidget);
      await tester.tap(chart);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pump();
      expect(find.byKey(const Key('fuel-detail')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const Key('fuel-detail')), findsNothing);
      await mouse.removePointer();

      // Switch Fuel product to Dầu DO.
      await tester.tap(find.byKey(const Key('fuel-product-DO_005S')));
      await tester.pumpAndSettle();
      expect(find.text('23.800'), findsOneWidget);
      expect(find.text('24.270'), findsOneWidget);
      expect(fuelRequests, 2);

      // Switch back to Gold tab seamlessly.
      await tester.tap(find.byKey(const Key('market-asset-gold')));
      await tester.pumpAndSettle();
      expect(find.text('Giá vàng'), findsOneWidget);

      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();
      expect(fuelRequests, 2, reason: 'the hidden fuel tab must not poll');
      await tester.tap(find.byKey(const Key('market-asset-fuel')));
      await tester.pumpAndSettle();
      expect(find.text('23.800'), findsOneWidget);
      await fc.reload();
      await tester.pumpAndSettle();
      expect(fuelRequests, 3, reason: 'manual refresh still fetches');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final theme in AppThemeChoice.values) {
    testWidgets(
      'fuel dialog responsive ${theme.name} at narrow width and 1.6x text scale',
      (tester) async {
        final (goldRepo, fuelRepo) = await createRepos((r) async {
          if (r.url.path == '/v1/fuel') {
            return http.Response(
              jsonEncode(fuelData(r.url.queryParameters['product']!)),
              200,
            );
          }
          return http.Response(
            jsonEncode(goldData(r.url.queryParameters['product']!)),
            200,
          );
        });
        await mountCombined(
          tester,
          GoldController(goldRepo, clock: () => fuelNow),
          FuelController(fuelRepo, clock: () => fuelNow),
          initialAsset: MarketAsset.fuel,
          theme: theme,
          size: const Size(320, 810),
          scale: 1.6,
        );
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.byKey(const Key('fuel-chart')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('fuel-chart')));
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'desktop widget service switches between Gold and Fuel, cycles fuel products and periods',
    (tester) async {
      final calls = <MethodCall>[];
      const channel = MethodChannel('amc/gold_fuel_widget_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      MarketAsset? openedAsset;
      final (goldRepo, fuelRepo) = await createRepos((r) async {
        if (r.url.path == '/v1/fuel') {
          return http.Response(
            jsonEncode(fuelData(r.url.queryParameters['product']!)),
            200,
          );
        }
        return http.Response(
          jsonEncode(goldData(r.url.queryParameters['product']!)),
          200,
        );
      });

      final service = GoldWidgetService(
        repository: goldRepo,
        fuelRepository: fuelRepo,
        channel: channel,
        clock: () => fuelNow,
        desktopSupported: true,
        onOpenAssetDialog: (asset) => openedAsset = asset,
      )..start();
      addTearDown(service.dispose);

      await service.setEnabled(true);

      Future<void> sendNative(String method, [Object? args]) async {
        final encoded = const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, args),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(channel.name, encoded, (_) {});
        await tester.pumpAndSettle();
      }

      // Switch widget from Gold -> Fuel.
      await sendNative('action', {'type': 'switchAsset'});
      expect(service.asset, MarketAsset.fuel);
      expect(goldRepo.widgetAsset, 'fuel');
      final fuelSnap = Map<String, Object?>.from(
        calls.lastWhere((m) => m.method == 'show').arguments as Map,
      );
      expect(fuelSnap['asset'], 'fuel');
      expect(fuelSnap['title'], 'Xăng dầu');
      expect(fuelSnap['product'], 'RON95_III');
      expect(fuelSnap['leftPrice'], '18.730');
      expect(fuelSnap['rightPrice'], '19.100');
      expect(fuelSnap['footerValue'], '+150 ₫');
      expect((fuelSnap['sparklinePrimary'] as List).length, 30);

      // Cycle Fuel product -> E5 RON 92.
      await sendNative('action', {'type': 'switchProduct'});
      expect(fuelRepo.product, FuelProduct.e5ron92);

      // Cycle Fuel period: month -> year -> day -> week.
      await sendNative('action', {'type': 'switchPeriod'});
      expect(fuelRepo.period, GoldPeriod.year);
      final yearSnap = Map<String, Object?>.from(
        calls.lastWhere((m) => m.method == 'show').arguments as Map,
      );
      expect(yearSnap['periodLabel'], 'Năm');
      expect((yearSnap['sparklinePrimary'] as List).length, 365);

      // Expanding floating widget opens dialog directly on Fuel tab.
      await sendNative('action', {'type': 'openDialog'});
      expect(openedAsset, MarketAsset.fuel);

      await service.setEnabled(false);
    },
  );

  for (final theme in AppThemeChoice.values) {
    testWidgets(
      'floating desktop widget card renders Fuel mode cleanly (${theme.name})',
      (tester) async {
        final actions = <String>[];
        var dragged = false;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(318, 192);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final (goldRepo, fuelRepo) = await createRepos((r) async {
          if (r.url.path == '/v1/fuel') {
            return http.Response(
              jsonEncode(fuelData(r.url.queryParameters['product']!)),
              200,
            );
          }
          return http.Response(
            jsonEncode(goldData(r.url.queryParameters['product']!)),
            200,
          );
        });
        await fuelRepo.fetch(FuelProduct.ron95iii);
        final service = GoldWidgetService(
          repository: goldRepo,
          fuelRepository: fuelRepo,
          clock: () => fuelNow,
          desktopSupported: true,
        );
        await service.switchAsset(MarketAsset.fuel);
        AppCyberTheme.activate(theme);
        final snapshot = {...service.buildSnapshot(), 'theme': theme.name};

        await tester.pumpWidget(
          MaterialApp(
            theme: AppCyberTheme.themeData(theme),
            home: Scaffold(
              backgroundColor: Colors.transparent,
              body: GoldDesktopWidgetCard(
                snapshot: snapshot,
                onStartDrag: () => dragged = true,
                onSwitchAsset: () => actions.add('asset'),
                onSwitchProduct: () => actions.add('product'),
                onSwitchPeriod: () => actions.add('period'),
                onToggleTopmost: () => actions.add('pin'),
                onOpenDialog: () => actions.add('expand'),
                onRefresh: () => actions.add('refresh'),
                onClose: () => actions.add('close'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Xăng dầu'), findsOneWidget);
        expect(find.text('18.730'), findsOneWidget);
        expect(find.text('19.100'), findsOneWidget);
        expect(find.text('Vùng 1'), findsOneWidget);
        expect(find.text('Vùng 2'), findsOneWidget);

        await tester.drag(find.text('Xăng dầu'), const Offset(20, 10));
        expect(dragged, isTrue);
        await tester.tap(find.byKey(const Key('gold-widget-asset')));
        await tester.tap(find.byKey(const Key('gold-widget-product')));
        await tester.tap(find.byKey(const Key('gold-widget-period')));
        await tester.tap(find.byKey(const Key('gold-widget-pin')));
        await tester.tap(find.byKey(const Key('gold-widget-expand')));
        await tester.tap(find.byKey(const Key('gold-widget-refresh')));
        await tester.tap(find.byKey(const Key('gold-widget-close')));
        expect(actions, [
          'asset',
          'product',
          'period',
          'pin',
          'expand',
          'refresh',
          'close',
        ]);

        service.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  final capture = Platform.environment['FUEL_CAPTURE'];
  if (capture != null) {
    testWidgets('render Gold Year and Fuel UI snapshots for visual review', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await icons.load();
        final macFont = File('/System/Library/Fonts/SFNS.ttf');
        if (await macFont.exists()) {
          final bytes = await macFont.readAsBytes();
          final loader = FontLoader('Segoe UI Variable')
            ..addFont(Future.value(ByteData.sublistView(bytes)));
          await loader.load();
        }
      });

      final (goldRepo, fuelRepo) = await createRepos((r) async {
        if (r.url.path == '/v1/fuel') {
          return http.Response(
            jsonEncode(fuelData(r.url.queryParameters['product']!, days: 365)),
            200,
          );
        }
        return http.Response(
          jsonEncode(goldData(r.url.queryParameters['product']!, days: 365)),
          200,
        );
      });

      Future<void> snap(GlobalKey key, String filename, double ratio) async {
        await tester.runAsync(() async {
          final render =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await render.toImage(pixelRatio: ratio);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$capture/$filename').writeAsBytes(
            bytes!.buffer.asUint8List(),
          );
          image.dispose();
        });
      }

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(880, 680);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await goldRepo.savePeriod(GoldPeriod.year);
      await fuelRepo.savePeriod(GoldPeriod.year);

      for (final (asset, theme, name) in [
        (MarketAsset.gold, AppThemeChoice.console, 'dialog-gold-year-console.png'),
        (MarketAsset.fuel, AppThemeChoice.console, 'dialog-fuel-year-console.png'),
        (MarketAsset.fuel, AppThemeChoice.cyber, 'dialog-fuel-year-cyber.png'),
        (MarketAsset.fuel, AppThemeChoice.defaultTheme, 'dialog-fuel-year-light.png'),
      ]) {
        final key = GlobalKey();
        AppCyberTheme.activate(theme);
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppCyberTheme.themeData(theme),
            home: RepaintBoundary(
              key: key,
              child: ColoredBox(
                color: AppCyberTheme.palette.base,
                child: GoldDialog(
                  controller: GoldController(goldRepo, clock: () => fuelNow),
                  fuelController: FuelController(fuelRepo, clock: () => fuelNow),
                  initialAsset: asset,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await snap(key, name, 1.5);
      }

      // Capture Floating Desktop Widgets (Gold & Fuel)
      await goldRepo.fetch(GoldProduct.bar);
      await fuelRepo.fetch(FuelProduct.ron95iii);
      final ws = GoldWidgetService(
        repository: goldRepo,
        fuelRepository: fuelRepo,
        clock: () => fuelNow,
        desktopSupported: true,
      );
      tester.view.physicalSize = const Size(338, 212);
      for (final (asset, theme, name) in [
        (MarketAsset.gold, AppThemeChoice.console, 'widget-gold-console.png'),
        (MarketAsset.fuel, AppThemeChoice.console, 'widget-fuel-console.png'),
        (MarketAsset.fuel, AppThemeChoice.cyber, 'widget-fuel-cyber.png'),
        (MarketAsset.fuel, AppThemeChoice.defaultTheme, 'widget-fuel-light.png'),
      ]) {
        await ws.switchAsset(asset);
        final key = GlobalKey();
        AppCyberTheme.activate(theme);
        final snapshot = {...ws.buildSnapshot(), 'theme': theme.name};
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppCyberTheme.themeData(theme),
            home: RepaintBoundary(
              key: key,
              child: ColoredBox(
                color: theme == AppThemeChoice.defaultTheme
                    ? const Color(0xFFE5EAF0)
                    : const Color(0xFF070A0F),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: GoldDesktopWidgetCard(snapshot: snapshot),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await snap(key, name, 2.0);
      }
      ws.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
