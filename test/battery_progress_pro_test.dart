import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/models/pro_entitlement.dart';
import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:app_management_center/app/services/pro_subscription_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/theme/battery_progress_painter.dart';
import 'package:app_management_center/app/theme/battery_progress_style.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/views/app_settings_view.dart';
import 'package:app_management_center/app/views/battery_progress_track.dart';
import 'package:app_management_center/app/views/home_view.dart';
import 'package:app_management_center/app/views/pause_motion_when_inactive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _dock = Key('global-command-battery-track');

BatteryProgressPainter _painter(WidgetTester tester, Key key) =>
    tester.widget<CustomPaint>(find.byKey(key)).painter!
        as BatteryProgressPainter;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
  });

  tearDown(() {
    Get.reset();
    Get.testMode = false;
    AppCyberTheme.activate(AppThemeChoice.console);
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
  });

  test('auto maps all themes and Free always resolves to Classic', () {
    const expected = {
      AppThemeChoice.console: BatteryProgressStyle.quantumPulse,
      AppThemeChoice.cyber: BatteryProgressStyle.electricCharge,
      AppThemeChoice.defaultTheme: BatteryProgressStyle.minimalSilk,
      AppThemeChoice.clayLight: BatteryProgressStyle.claySculpted,
      AppThemeChoice.clayDark: BatteryProgressStyle.claySculpted,
      AppThemeChoice.glassLight: BatteryProgressStyle.liquidWave,
      AppThemeChoice.glassDark: BatteryProgressStyle.liquidWave,
      AppThemeChoice.proBasicLight: BatteryProgressStyle.minimalSilk,
      AppThemeChoice.proBasicDark: BatteryProgressStyle.minimalSilk,
    };
    expect(expected.keys, unorderedEquals(AppThemeChoice.values));
    for (final theme in AppThemeChoice.values) {
      for (final preference in BatteryProgressStyle.values) {
        expect(
          resolveEffectiveBatteryStyle(
            preference: preference,
            theme: theme,
            hasProVisualAccess: false,
          ),
          BatteryProgressStyle.classic,
        );
        expect(
          resolveEffectiveBatteryStyle(
            preference: preference,
            theme: theme,
            hasProVisualAccess: true,
          ),
          preference == BatteryProgressStyle.auto
              ? expected[theme]
              : preference,
        );
      }
    }
  });

  test(
    'persists the latest style, supports reset and parses legacy values',
    () async {
      for (final invalid in ['removedStyle', 12]) {
        SharedPreferences.setMockInitialValues({
          AppSettingsService.batteryProgressStyleKey: invalid,
        });
        final settings = await AppSettingsService().init();
        expect(settings.batteryProgressStyle.value, BatteryProgressStyle.auto);
      }
      final settings = await AppSettingsService().init();
      await Future.wait([
        settings.setBatteryProgressStyle(BatteryProgressStyle.electricCharge),
        settings.setBatteryProgressStyle(BatteryProgressStyle.hyperCharge),
      ]);
      expect(
        (await AppSettingsService().init()).batteryProgressStyle.value,
        BatteryProgressStyle.hyperCharge,
      );
      await settings.resetBatteryProgressStyle();
      expect(
        (await AppSettingsService().init()).batteryProgressStyle.value,
        BatteryProgressStyle.auto,
      );
    },
  );

  testWidgets('paints all settings on every theme and at both charge limits', (
    tester,
  ) async {
    for (final theme in AppThemeChoice.values) {
      final palette = AppCyberTheme.paletteFor(theme);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                for (final style in BatteryProgressStyle.values)
                  Row(
                    children: [
                      for (final progress in [0.0, 0.68, 1.0])
                        Expanded(
                          child: BatteryProgressTrack(
                            style: resolveEffectiveBatteryStyle(
                              preference: style,
                              theme: theme,
                              hasProVisualAccess: true,
                            ),
                            palette: palette,
                            status: BatteryProgressStatus.running,
                            progress: progress,
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull, reason: theme.name);
    }
  });

  testWidgets(
    'pauses running motion and the completed burst settles in 650 ms',
    (tester) async {
      final runner = ReleaseRunnerService();
      final store = await ProjectStoreService().init();
      final theme = Get.put(await ThemeService().init());
      final pro = Get.put(
        ProSubscriptionService(
          auth: AuthService(sessionStore: store),
          theme: theme,
        ),
      );
      pro.entitlement.value = const ProEntitlement(
        tier: ProTier.founderLifetime,
      );

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => PauseMotionWhenInactive(child: child!),
          home: Scaffold(
            bottomNavigationBar: GlobalCommandProgress(runner: runner),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);

      runner.beginWorkflow(label: 'Build', totalSteps: 2);
      runner.beginWorkflowStep('Archive');
      await tester.pump();
      expect(_painter(tester, _dock).charge, isNotNull);
      expect(tester.binding.hasScheduledFrame, isTrue);

      runner.completeWorkflowStep(success: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(_painter(tester, _dock).progress, 0.5);
      expect(_painter(tester, _dock).charge, isNull);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isTrue);

      runner.finishWorkflow(success: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final completed = _painter(tester, _dock);
      expect(completed.status, BatteryProgressStatus.completed);
      expect(completed.charge, isNull);
      expect(completed.completion!.value, allOf(greaterThan(0), lessThan(1)));
      await tester.pump(const Duration(milliseconds: 450));
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(completed.completion!.value, 1);

      runner.beginWorkflow(label: 'Failed command', totalSteps: 1);
      runner.beginWorkflowStep('Run');
      await tester.pump();
      runner.finishWorkflow(success: false);
      await tester.pumpAndSettle();
      final failed = _painter(tester, _dock);
      expect(failed.status, BatteryProgressStatus.failed);
      expect(failed.progress, 1);
      expect(failed.completion!.value, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    },
  );

  testWidgets(
    'Free can preview from the paywall, with temporary choices and a timed fallback',
    (tester) async {
      tester.view.physicalSize = const Size(1120, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = await ProjectStoreService().init();
      final theme = Get.put(await ThemeService().init());
      final settings = Get.put(await AppSettingsService().init());
      await settings.setBatteryProgressStyle(
        BatteryProgressStyle.electricCharge,
      );
      final pro = Get.put(
        await ProSubscriptionService(
          auth: AuthService(sessionStore: store),
          theme: theme,
        ).init(),
      );
      Get.put(AppShellController(store: store));
      final runner = ReleaseRunnerService();

      await tester.pumpWidget(
        Obx(
          () => MaterialApp(
            theme: AppCyberTheme.themeData(theme.choice.value),
            home: Scaffold(
              body: AppSettingsView(onClose: () {}),
              bottomNavigationBar: GlobalCommandProgress(runner: runner),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final hybrid = find.byKey(const Key('battery-style-hyperCharge'));
      expect(tester.widget<InkWell>(hybrid).onTap, isNull);
      expect(_painter(tester, _dock).style, BatteryProgressStyle.classic);

      final unlock = find.byKey(const Key('unlock-battery-progress'));
      await tester.ensureVisible(unlock);
      await tester.tap(unlock);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro-paywall-dialog')), findsOneWidget);

      await tester.tap(find.byKey(const Key('pro-try-preview-30s')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(pro.hasProVisualAccess, isTrue);
      expect(pro.isPro, isFalse);
      expect(tester.widget<InkWell>(hybrid).onTap, isNotNull);
      expect(
        _painter(tester, _dock).style,
        BatteryProgressStyle.electricCharge,
      );
      expect(_painter(tester, _dock).progress, 0.68);

      await tester.ensureVisible(hybrid);
      await tester.tap(hybrid);
      await tester.pump();
      expect(_painter(tester, _dock).style, BatteryProgressStyle.hyperCharge);
      expect(
        settings.batteryProgressStyle.value,
        BatteryProgressStyle.electricCharge,
      );

      final auto = find.byKey(const Key('battery-style-auto'));
      await tester.ensureVisible(auto);
      await tester.tap(auto);
      await tester.pump();
      expect(_painter(tester, _dock).style, BatteryProgressStyle.liquidWave);

      runner.beginWorkflow(label: 'Real build', totalSteps: 1);
      await tester.pump();
      expect(_painter(tester, _dock).progress, 0);
      runner.finishWorkflow(success: true);
      await tester.pump();

      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(pro.hasProVisualAccess, isFalse);
      expect(pro.previewBatteryStyle, isNull);
      expect(theme.choice.value, AppThemeChoice.console);
      expect(_painter(tester, _dock).style, BatteryProgressStyle.classic);
      expect(_painter(tester, _dock).status, BatteryProgressStatus.completed);
      expect(tester.widget<InkWell>(hybrid).onTap, isNull);

      await pro.startPreview(AppThemeChoice.glassLight);
      pro.stopPreview();
      await tester.pumpAndSettle();
      expect(_painter(tester, _dock).style, BatteryProgressStyle.classic);

      pro.entitlement.value = const ProEntitlement(tier: ProTier.proLifetime);
      await tester.pumpAndSettle();
      expect(
        _painter(tester, _dock).style,
        BatteryProgressStyle.electricCharge,
      );
      await tester.ensureVisible(hybrid);
      await tester.tap(hybrid);
      await tester.pumpAndSettle();
      expect(
        settings.batteryProgressStyle.value,
        BatteryProgressStyle.hyperCharge,
      );
      expect(_painter(tester, _dock).style, BatteryProgressStyle.hyperCharge);

      const previewKey = Key('battery-settings-preview-track');
      final running = find.byKey(const Key('battery-preview-running'));
      await tester.ensureVisible(running);
      await tester.tap(running);
      await tester.pump();
      expect(
        _painter(tester, previewKey).status,
        BatteryProgressStatus.running,
      );
      expect(_painter(tester, previewKey).progress, 0.68);

      final slider = find.byKey(const Key('battery-preview-slider'));
      await tester.ensureVisible(slider);
      await tester.tapAt(tester.getCenter(slider));
      await tester.pump();
      expect(_painter(tester, previewKey).progress, closeTo(0.5, 0.02));

      final idle = find.byKey(const Key('battery-preview-idle'));
      await tester.ensureVisible(idle);
      await tester.tap(idle);
      await tester.pumpAndSettle();
      expect(_painter(tester, previewKey).status, BatteryProgressStatus.idle);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
