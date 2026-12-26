import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_management_center/app/data/amc_api_client.dart';
import 'package:app_management_center/app/modules/gold_price/gold_chart.dart';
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

final now = DateTime.utc(2026, 12, 14, 4, 10);
final epoch = now.millisecondsSinceEpoch ~/ 1000;

Map<String, Object?> data(String product, {int days = 30}) {
  final buy = product == 'SJ9999' ? 131800000 : 132000000;
  final sell = buy + 4000000;
  return {
    'product': product,
    'source': 'vang.today',
    'unit': 'VND/luong',
    'checkedAt': epoch,
    'sourceAt': epoch - 120,
    'latest': {'buy': buy, 'sell': sell},
    'daily': [
      for (int i = days - 1; i >= 0; i--)
        {
          'date': now
              .subtract(Duration(days: i))
              .toIso8601String()
              .substring(0, 10),
          'buy': buy - i * 100000,
          'sell': sell - i * 100000,
        },
    ],
    'intraday': [
      for (final seconds in [1800, 1500, 0])
        {'checkedAt': epoch - seconds, 'buy': buy, 'sell': sell},
    ],
  };
}

Future<GoldRepository> repository(
  Future<http.Response> Function(http.Request) responder,
) async {
  final api = AmcApiClient(
    baseUrl: Uri.parse('https://amc.test'),
    readToken: () async => 'test-token',
    httpClient: MockClient(responder),
  );
  return GoldRepository(api, await SharedPreferences.getInstance());
}

Future<void> mount(
  WidgetTester tester,
  GoldController controller, {
  AppThemeChoice theme = AppThemeChoice.console,
  Size size = const Size(960, 730),
  double scale = 1,
  GlobalKey? capture,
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
          child: RepaintBoundary(
            key: capture,
            child: ColoredBox(
              color: AppCyberTheme.palette.base,
              child: GoldDialog(controller: controller),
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
  test('retains integer VND precision, UTC+7 dates and correct windows', () {
    expect(goldMillions(132000000), '132,00');
    expect(goldMillions(135812500), '135,8125');
    expect(goldExact(135812500), '135.812.500 ₫');
    final market = marketTime(now);
    final prices = GoldPrices.fromJson(GoldProduct.bar, data('SJL1L10'));
    expect(prices.points(GoldPeriod.day, market).length, 3);
    expect(prices.points(GoldPeriod.week, market).length, 7);
    expect(prices.points(GoldPeriod.month, market).length, 30);
    final yearPrices = GoldPrices.fromJson(
      GoldProduct.bar,
      data('SJL1L10', days: 365),
    );
    expect(yearPrices.points(GoldPeriod.year, market).length, 365);
    expect(goldMonthYear(DateTime.utc(2026, 12, 16)), '12/26');
    expect(goldFullDate(DateTime.utc(2026, 12, 16)), '16/12/2026');
    expect(prices.latest.spread, 4000000);
    expect(prices.warning(market), isNull);
    expect(
      prices.warning(market.add(const Duration(minutes: 16))),
      'Dữ liệu chậm',
    );
    final next = marketTime(DateTime.utc(2026, 12, 14, 17));
    expect(prices.warning(next), 'Giá gần nhất');
    expect(prices.points(GoldPeriod.day, next), isEmpty);
    expect(prices.points(GoldPeriod.week, next).length, 6);
  });
  test(
    'rejects wrong product, units and bogus values without fabricating missing history',
    () {
      for (final entry in [
        {'unit': 'USD'},
        {'product': 'SJ9999'},
        {
          'latest': {'buy': 1, 'sell': 0},
        },
      ]) {
        expect(
          () => GoldPrices.fromJson(GoldProduct.bar, {
            ...data('SJL1L10'),
            ...entry,
          }),
          throwsFormatException,
        );
      }
      final prices = GoldPrices.fromJson(GoldProduct.bar, {
        ...data('SJL1L10'),
        'daily': [
          {'buy': null, 'sell': 3, 'date': '2026-12-13'},
          {'buy': 1, 'sell': 2, 'date': '2026-12-12'},
        ],
      });
      expect(prices.daily.length, 1);
    },
  );
  test('late requests cannot overwrite a new product', () async {
    final pending = Completer<http.Response>();
    final repo = await repository(
      (r) async => r.url.queryParameters['product'] == 'SJL1L10'
          ? pending.future
          : http.Response(jsonEncode(data('SJ9999')), 200),
    );
    final c = GoldController(repo);
    final loading = c.reload();
    c.selectProduct(GoldProduct.ring);
    await repo.fetch(GoldProduct.ring);
    pending.complete(http.Response(jsonEncode(data('SJL1L10')), 200));
    await loading;
    expect(c.prices!.product, GoldProduct.ring);
    expect(repo.product, GoldProduct.ring);
  });
  testWidgets(
    'periods are local, quotes focus one side, mouse and keys inspect the chart',
    (tester) async {
      var count = 0;
      final repo = await repository((r) async {
        count++;
        expect(r.headers['Authorization'], 'Bearer test-token');
        expect(r.url.path, '/v1/gold');
        return http.Response(
          jsonEncode(data(r.url.queryParameters['product']!)),
          200,
        );
      });
      final c = GoldController(repo, clock: () => now);
      await mount(tester, c);
      expect(find.text('132,00'), findsOneWidget);
      expect(find.text('136,00'), findsOneWidget);
      expect(find.text('4,00'), findsOneWidget);
      expect(find.text('+2,25%'), findsOneWidget);
      for (final period in [
        GoldPeriod.week,
        GoldPeriod.day,
        GoldPeriod.year,
        GoldPeriod.month,
      ]) {
        await tester.tap(find.byKey(Key('gold-period-${period.days}')));
        await tester.pumpAndSettle();
        expect(c.period, period);
        expect(repo.period, period);
        expect(
          tester.widget<GoldChart>(find.byType(GoldChart)).points.length,
          period == GoldPeriod.day
              ? 3
              : (period == GoldPeriod.year ? 30 : period.days),
        );
      }
      await tester.tap(find.byKey(const Key('gold-buy')));
      await tester.pumpAndSettle();
      expect(c.side, GoldSide.buy);
      await tester.tap(find.byKey(const Key('gold-buy')));
      await tester.pumpAndSettle();
      expect(c.side, isNull);
      expect(count, 1);
      final chart = find.byKey(const Key('gold-chart'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await mouse.moveTo(tester.getCenter(chart));
      await tester.pump();
      expect(find.byKey(const Key('gold-detail')), findsOneWidget);
      await tester.tap(chart);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pump();
      expect(find.text('132.000.000 ₫'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(find.text('131.900.000 ₫'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const Key('gold-detail')), findsNothing);
      await mouse.removePointer();
      await tester.tap(find.byKey(const Key('gold-product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nhẫn SJC').last);
      await tester.pumpAndSettle();
      expect(find.text('131,80'), findsOneWidget);
      expect(count, 2);
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();
      expect(count, 3);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(minutes: 5));
      expect(count, 3);
    },
  );
  testWidgets(
    'retry, preserve the last valid price on failure, empty and one-point charts',
    (tester) async {
      var count = 0;
      final repo = await repository((r) async {
        count++;
        if (count != 2) return http.Response('{}', 503);
        return http.Response(
          jsonEncode({
            ...data('SJL1L10'),
            'daily': [],
            'intraday': [
              {'checkedAt': epoch, 'buy': 132000000, 'sell': 136000000},
            ],
          }),
          200,
        );
      });
      final c = GoldController(repo, clock: () => now);
      await mount(tester, c);
      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();
      expect(find.text('Chưa có lịch sử'), findsOneWidget);
      await tester.tap(find.text('Ngày'));
      await tester.pumpAndSettle();
      expect(find.text('Đang tích lũy dữ liệu'), findsOneWidget);
      await tester.tap(find.byTooltip('Làm mới'));
      await tester.pumpAndSettle();
      expect(find.text('Dữ liệu chậm'), findsOneWidget);
      expect(find.text('132,00'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final theme in AppThemeChoice.values) {
    testWidgets('responsive ${theme.name} at narrow width and large text', (
      tester,
    ) async {
      final repo = await repository(
        (_) async => http.Response(jsonEncode(data('SJL1L10')), 200),
      );
      await mount(
        tester,
        GoldController(repo, clock: () => now),
        theme: theme,
        size: const Size(320, 810),
        scale: 1.6,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('gold-chart')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('gold year option plots 365 days with full-year date range', (
    tester,
  ) async {
    var count = 0;
    final repo = await repository((r) async {
      count++;
      return http.Response(
        jsonEncode(data(r.url.queryParameters['product']!, days: 365)),
        200,
      );
    });
    final c = GoldController(repo, clock: () => now);
    await mount(tester, c);
    await tester.tap(find.byKey(const Key('gold-period-365')));
    await tester.pumpAndSettle();
    expect(c.period, GoldPeriod.year);
    expect(repo.period, GoldPeriod.year);
    expect(
      tester.widget<GoldChart>(find.byType(GoldChart)).points.length,
      365,
    );
    expect(find.textContaining('2025 – '), findsOneWidget);
    expect(count, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'empty intraday state lets the user jump directly to the 7-day week view',
    (tester) async {
      final nextMidnight = DateTime.utc(2026, 12, 14, 17, 5);
      final repo = await repository(
        (_) async => http.Response(jsonEncode(data('SJL1L10')), 200),
      );
      final c = GoldController(repo, clock: () => nextMidnight);
      await mount(tester, c);
      await tester.tap(find.byKey(const Key('gold-period-1')));
      await tester.pumpAndSettle();
      expect(find.text('Chưa có mốc giá hôm nay'), findsOneWidget);
      await tester.tap(find.text('Xem theo Tuần'));
      await tester.pumpAndSettle();
      expect(c.period, GoldPeriod.week);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'desktop widget toggle syncs Windows/macOS MethodChannel, persistence and actions',
    (tester) async {
      final calls = <MethodCall>[];
      const widgetChannel = MethodChannel('amc/gold_widget_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(widgetChannel, (call) async {
            calls.add(call);
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(widgetChannel, null);
      });

      var openedDialogCount = 0;
      var requests = 0;
      final repo = await repository((r) async {
        requests++;
        return http.Response(
          jsonEncode(data(r.url.queryParameters['product']!)),
          200,
        );
      });
      final service = GoldWidgetService(
        repository: repo,
        channel: widgetChannel,
        clock: () => now,
        desktopSupported: true,
        onOpenDialog: () => openedDialogCount++,
      )..start();
      addTearDown(service.dispose);

      final c = GoldController(repo, clock: () => now);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppCyberTheme.themeData(AppThemeChoice.console),
          home: ColoredBox(
            color: AppCyberTheme.palette.base,
            child: GoldDialog(controller: c, widgetService: service),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('TẮT'), findsOneWidget);
      expect(service.enabled, isFalse);

      // Turn ON widget from GoldDialog toggle button
      await tester.tap(find.byKey(const Key('gold-widget-toggle')));
      await tester.pumpAndSettle();
      expect(service.enabled, isTrue);
      expect(repo.widgetEnabled, isTrue);
      expect(find.text('BẬT'), findsOneWidget);

      final showCalls = calls.where((m) => m.method == 'show').toList();
      expect(showCalls, hasLength(1));
      expect(requests, 1, reason: 'the chart already fetched this quote');
      final lastPayload = Map<String, Object?>.from(
        showCalls.last.arguments as Map,
      );
      expect(lastPayload['product'], 'SJL1L10');
      expect(lastPayload['buy'], '132,00');
      expect(lastPayload['sell'], '136,00');
      expect(lastPayload['spread'], '4,00');
      expect((lastPayload['sparklineSell'] as List).length, 30);

      // Simulate native Windows/macOS widget actions coming back over MethodChannel
      Future<void> sendNative(String method, [Object? args]) async {
        final encoded = const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, args),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              widgetChannel.name,
              encoded,
              (_) {},
            );
        await tester.pumpAndSettle();
      }

      await sendNative('action', {'type': 'toggleTopmost'});
      expect(service.topmost, isFalse);
      expect(repo.widgetTopmost, isFalse);
      expect(calls.where((m) => m.method == 'show'), hasLength(2));

      await sendNative('action', {'type': 'switchProduct'});
      expect(repo.product, GoldProduct.ring);
      final ringShow = Map<String, Object?>.from(
        calls.lastWhere((m) => m.method == 'show').arguments as Map,
      );
      expect(ringShow['product'], 'SJ9999');
      expect(ringShow['buy'], '131,80');

      await sendNative('action', {'type': 'openDialog'});
      expect(openedDialogCount, 1);

      // Closing the floating widget from desktop updates GoldDialog toggle to TẮT
      await sendNative('action', {'type': 'close'});
      expect(service.enabled, isFalse);
      expect(repo.widgetEnabled, isFalse);
      expect(find.text('TẮT'), findsOneWidget);
      expect(calls.last.method, 'hide');

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'hot-reload fallback overlay renders floating widget immediately when native channel is absent',
    (tester) async {
      final repo = await repository(
        (r) async => http.Response(
          jsonEncode(data(r.url.queryParameters['product']!)),
          200,
        ),
      );
      const unregistered = MethodChannel('amc/unregistered_native_channel');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            unregistered,
            (_) async => throw MissingPluginException(),
          );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(unregistered, null);
      });
      final service = GoldWidgetService(
        repository: repo,
        channel: unregistered,
        clock: () => now,
        desktopSupported: true,
      )..start();
      addTearDown(service.dispose);

      final c = GoldController(repo, clock: () => now);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppCyberTheme.themeData(AppThemeChoice.cyber),
          builder: (context, child) => Stack(
            children: [
              child ?? const SizedBox.shrink(),
              GoldWidgetFallbackOverlay(service: service),
            ],
          ),
          home: ColoredBox(
            color: AppCyberTheme.palette.base,
            child: GoldDialog(controller: c, widgetService: service),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('gold-desktop-widget')), findsNothing);
      await tester.tap(find.byKey(const Key('gold-widget-toggle')));
      await tester.pumpAndSettle();

      expect(service.enabled, isTrue);
      expect(service.inAppFallback, isTrue);
      expect(find.byKey(const Key('gold-desktop-widget')), findsOneWidget);

      // Dragging moves the floating fallback widget smoothly
      final beforePos = tester.getTopLeft(
        find.byKey(const Key('gold-desktop-widget')),
      );
      await tester.drag(
        find.byKey(const Key('gold-desktop-widget')),
        const Offset(-80, 40),
      );
      await tester.pumpAndSettle();
      final afterPos = tester.getTopLeft(
        find.byKey(const Key('gold-desktop-widget')),
      );
      expect(afterPos.dx, lessThan(beforePos.dx));
      expect(afterPos.dy, greaterThan(beforePos.dy));

      // Clicks outside the floating widget still pass straight through to GoldDialog
      await tester.tap(find.byKey(const Key('gold-buy')));
      await tester.pumpAndSettle();
      expect(c.side, GoldSide.buy);

      // Close directly from the floating fallback widget's close button
      await tester.tap(find.byKey(const Key('gold-widget-close')));
      await tester.pumpAndSettle();
      expect(service.enabled, isFalse);
      expect(find.byKey(const Key('gold-desktop-widget')), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final theme in AppThemeChoice.values) {
    testWidgets('floating desktop widget card renders and dispatches actions (${theme.name})', (
      tester,
    ) async {
      final actions = <String>[];
      var dragged = false;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(318, 192);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = await repository(
        (_) async => http.Response(jsonEncode(data('SJL1L10')), 200),
      );
      await repo.fetch(GoldProduct.bar);
      final service = GoldWidgetService(
        repository: repo,
        clock: () => now,
        desktopSupported: true,
      );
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
              onSwitchProduct: () => actions.add('product'),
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
      expect(find.text('132,00'), findsOneWidget);
      expect(find.text('136,00'), findsOneWidget);

      await tester.drag(find.text('Vàng SJC'), const Offset(20, 10));
      expect(dragged, isTrue);
      await tester.tap(find.byKey(const Key('gold-widget-product')));
      await tester.tap(find.byKey(const Key('gold-widget-pin')));
      await tester.tap(find.byKey(const Key('gold-widget-expand')));
      await tester.tap(find.byKey(const Key('gold-widget-refresh')));
      await tester.tap(find.byKey(const Key('gold-widget-close')));
      expect(actions, ['product', 'pin', 'expand', 'refresh', 'close']);

      service.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('gold year option plots 365 days with full-year date range', (
    tester,
  ) async {
    var count = 0;
    final repo = await repository((r) async {
      count++;
      return http.Response(
        jsonEncode(data(r.url.queryParameters['product']!, days: 365)),
        200,
      );
    });
    final c = GoldController(repo, clock: () => now);
    await mount(tester, c);
    await tester.tap(find.byKey(const Key('gold-period-365')));
    await tester.pumpAndSettle();
    expect(c.period, GoldPeriod.year);
    expect(repo.period, GoldPeriod.year);
    expect(
      tester.widget<GoldChart>(find.byType(GoldChart)).points.length,
      365,
    );
    expect(find.textContaining('2025 – '), findsOneWidget);
    expect(count, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  final capture = Platform.environment['GOLD_CAPTURE'];
  if (capture != null) {
    testWidgets('render verified Worker response for visual review', (
      tester,
    ) async {
      final response = File('$capture/prices.json').readAsStringSync();
      final snapshot = jsonDecode(response) as Map;
      await tester.runAsync(() async {
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await icons.load();
        final font = File('C:/Windows/Fonts/segoeui.ttf');
        if (await font.exists()) {
          final bytes = await font.readAsBytes();
          final loader = FontLoader('Segoe UI Variable')
            ..addFont(Future.value(ByteData.sublistView(bytes)));
          await loader.load();
        }
      });
      final repo = await repository((_) async => http.Response(response, 200));
      final clock = DateTime.fromMillisecondsSinceEpoch(
        snapshot['checkedAt'] * 1000,
        isUtc: true,
      );
      for (final theme in AppThemeChoice.values) {
        final key = GlobalKey();
        await mount(
          tester,
          GoldController(repo, clock: () => clock),
          theme: theme,
          size: const Size(860, 620),
          capture: key,
        );
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final render =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await render.toImage(pixelRatio: 1.5);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final suffix = theme == AppThemeChoice.console ? '' : '-${theme.name}';
          await File(
            '$capture/gold-amc$suffix.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      // Also capture the Floating Desktop Widget for visual review
      final widgetKey = GlobalKey();
      final widgetService = GoldWidgetService(
        repository: repo,
        clock: () => clock,
        desktopSupported: true,
      );
      tester.view.physicalSize = const Size(338, 212);
      AppCyberTheme.activate(AppThemeChoice.cyber);
      final widgetSnap = {
        ...widgetService.buildSnapshot(),
        'theme': AppThemeChoice.cyber.name,
      };
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppCyberTheme.themeData(AppThemeChoice.cyber),
          home: RepaintBoundary(
            key: widgetKey,
            child: ColoredBox(
              color: const Color(0xFF070A0F),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: GoldDesktopWidgetCard(snapshot: widgetSnap),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final render =
            widgetKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: 2.0);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '$capture/gold-widget.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      widgetService.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('gold year option plots 365 days with full-year date range', (
    tester,
  ) async {
    var count = 0;
    final repo = await repository((r) async {
      count++;
      return http.Response(
        jsonEncode(data(r.url.queryParameters['product']!, days: 365)),
        200,
      );
    });
    final c = GoldController(repo, clock: () => now);
    await mount(tester, c);
    await tester.tap(find.byKey(const Key('gold-period-365')));
    await tester.pumpAndSettle();
    expect(c.period, GoldPeriod.year);
    expect(repo.period, GoldPeriod.year);
    expect(
      tester.widget<GoldChart>(find.byType(GoldChart)).points.length,
      365,
    );
    expect(find.textContaining('2025 – '), findsOneWidget);
    expect(count, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
