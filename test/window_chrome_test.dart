import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/services/window_chrome_service.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/views/window_chrome.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = WindowChromeService.defaultChannel;
  late List<MethodCall> calls;

  void installFakeNativeChannel({
    bool supported = true,
    bool maximized = false,
    bool fullScreen = false,
    bool focused = true,
  }) {
    calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'initialize') {
            return <String, Object?>{
              'supported': supported,
              'maximized': maximized,
              'fullScreen': fullScreen,
              'focused': focused,
            };
          }
          return null;
        });
  }

  Future<void> pushNativeState({
    bool? maximized,
    bool? fullScreen,
    bool? focused,
  }) async {
    final encoded = const StandardMethodCodec().encodeMethodCall(
      MethodCall('stateChanged', <String, Object?>{
        'maximized': ?maximized,
        'fullScreen': ?fullScreen,
        'focused': ?focused,
      }),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(channel.name, encoded, (_) {});
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
    calls = <MethodCall>[];
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    Get.reset();
  });

  group('WindowChromeService', () {
    test(
      'initializes, syncs all 7 AMC themes to native chrome, and handles state updates',
      () async {
        installFakeNativeChannel(maximized: true, focused: true);
        final theme = await ThemeService().init();
        final settings = await AppSettingsService().init();
        final chrome = await WindowChromeService(
          theme: theme,
          settings: settings,
          platformOverride: WindowChromePlatform.windows,
        ).init();

        expect(chrome.isCustomChromeActive.value, isTrue);
        expect(chrome.isWindowsChrome, isTrue);
        expect(chrome.isMacOsChrome, isFalse);
        expect(chrome.isMaximized.value, isTrue);
        expect(calls.first.method, 'initialize');

        // Verify every single AMC theme pushes its matching brightness & colors
        for (final choice in AppThemeChoice.values) {
          calls.clear();
          await theme.setChoice(choice);
          await Future<void>.delayed(Duration.zero);
          final palette = AppCyberTheme.paletteFor(choice);
          if (calls.isEmpty) {
            // Console was already active on first iteration; trigger sync directly
            await chrome.syncTheme();
          }
          expect(calls.last.method, 'applyTheme');
          final args = Map<String, Object?>.from(calls.last.arguments as Map);
          expect(args['isDark'], palette.isDark);
          expect(args['isGlass'], palette.isGlass);
          expect(args['isClay'], palette.isClay);
          expect(args['backgroundColor'], palette.base.toARGB32());
        }

        // Native state push updates observables reactively
        await pushNativeState(maximized: false, fullScreen: true, focused: false);
        expect(chrome.isMaximized.value, isFalse);
        expect(chrome.isFullScreen.value, isTrue);
        expect(chrome.isFocused.value, isFalse);

        // Window actions invoke exact MethodChannel calls
        calls.clear();
        await chrome.startDrag();
        await chrome.minimize();
        await chrome.toggleMaximize();
        await chrome.close();
        await chrome.showSystemMenu();
        expect(
          calls.map((c) => c.method).toList(),
          ['startDrag', 'minimize', 'toggleMaximize', 'close', 'showSystemMenu'],
        );

        chrome.onClose();
      },
    );

    test('stays gracefully inactive when native plugin is absent', () async {
      final theme = await ThemeService().init();
      final chrome = await WindowChromeService(
        theme: theme,
        platformOverride: WindowChromePlatform.macOS,
      ).init();

      expect(chrome.isCustomChromeActive.value, isFalse);
      expect(chrome.isMacOsChrome, isFalse);
      // Calling methods while inactive is a safe no-op
      await chrome.startDrag();
      await chrome.toggleMaximize();
      chrome.onClose();
    });
  });

  group('Window Chrome widgets', () {
    testWidgets(
      'macOS reserves traffic light inset, collapses in fullscreen, and supports drag & double-tap zoom',
      (tester) async {
        installFakeNativeChannel(fullScreen: false);
        final theme = Get.put(await ThemeService().init());
        final chrome = Get.put(
          await WindowChromeService(
            theme: theme,
            platformOverride: WindowChromePlatform.macOS,
          ).init(),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppCyberTheme.themeData(AppThemeChoice.glassDark),
            home: const Scaffold(
              body: Column(
                children: [
                  StandaloneWindowTitleBar(),
                  Expanded(child: SizedBox.expand()),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('standalone-window-title-bar')), findsOneWidget);
        expect(find.byKey(const Key('windows-caption-buttons')), findsNothing);
        expect(
          tester.getSize(find.byKey(const Key('macos-traffic-light-inset'))).width,
          kMacOsTrafficLightsWidth,
        );

        // Enter macOS fullscreen -> traffic-light inset collapses to 0
        await pushNativeState(fullScreen: true);
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byKey(const Key('macos-traffic-light-inset'))).width,
          0,
        );

        // Double-tap empty drag area invokes toggleMaximize
        calls.clear();
        final dragFinder = find.byKey(const Key('window-drag-area'));
        await tester.tap(dragFinder);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(dragFinder);
        await tester.pumpAndSettle();
        expect(calls.any((c) => c.method == 'toggleMaximize'), isTrue);

        // Secondary click on macOS does not call Windows system menu
        calls.clear();
        await tester.tap(dragFinder, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        expect(calls.any((c) => c.method == 'showSystemMenu'), isFalse);

        chrome.onClose();
      },
    );

    testWidgets(
      'Windows renders theme-matched Minimize/Maximize/Close controls across all 7 themes and wires actions',
      (tester) async {
        installFakeNativeChannel(maximized: false, focused: true);
        final theme = Get.put(await ThemeService().init());
        final chrome = Get.put(
          await WindowChromeService(
            theme: theme,
            platformOverride: WindowChromePlatform.windows,
          ).init(),
        );

        await tester.pumpWidget(
          Obx(() {
            final choice = theme.choice.value;
            return MaterialApp(
              theme: AppCyberTheme.themeData(choice),
              home: const Scaffold(
                body: Column(
                  children: [
                    StandaloneWindowTitleBar(),
                    Expanded(child: SizedBox.expand()),
                  ],
                ),
              ),
            );
          }),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('windows-caption-buttons')), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const Key('macos-traffic-light-inset'))).width,
          0,
        );
        expect(find.byTooltip('Phóng to'), findsOneWidget);

        // Verify all 7 themes render caption buttons with zero exceptions
        for (final choice in AppThemeChoice.values) {
          await theme.setChoice(choice);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('window-minimize-btn')), findsOneWidget);
          expect(find.byKey(const Key('window-maximize-btn')), findsOneWidget);
          expect(find.byKey(const Key('window-close-btn')), findsOneWidget);
          expect(tester.takeException(), isNull);
        }

        // Toggle maximized state from native -> tooltip updates to "Khôi phục cửa sổ"
        await pushNativeState(maximized: true);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Khôi phục cửa sổ'), findsOneWidget);

        // Tap Minimize, Maximize, Close and right-click System Menu
        calls.clear();
        await tester.tap(find.byKey(const Key('window-minimize-btn')));
        await tester.tap(find.byKey(const Key('window-maximize-btn')));
        await tester.tap(find.byKey(const Key('window-close-btn')));
        await tester.tap(
          find.byKey(const Key('window-drag-area')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();

        expect(
          calls.map((c) => c.method).toList(),
          ['minimize', 'toggleMaximize', 'close', 'showSystemMenu'],
        );

        chrome.onClose();
      },
    );
  });
}
