import 'dart:io';
import 'dart:async';
import 'package:app_management_center/app/modules/analytics/analytics_activity.dart';
import 'dart:convert';
import 'package:amc_remote_core/amc_remote_core.dart';
import 'package:amc_app_guard/amc_app_guard.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_remote_bridge.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_service.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_service_client.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_smoke.dart';
import 'package:app_management_center/app/modules/app_guard/views/app_guard_prompt_app.dart';
import 'package:app_management_center/app/modules/app_guard/views/app_guard_view.dart';
import 'package:app_management_center/app/services/remote_control_service.dart';
import 'package:app_management_center/app/modules/plan_studio/services/plan_studio_runtime.dart';
import 'package:app_management_center/app/modules/plan_studio/views/reminder_popup_view.dart';
import 'package:app_management_center/app/modules/plan_studio/views/plan_studio_view.dart';
import 'package:app_management_center/app/modules/plan_studio/views/today_view.dart';
import 'package:app_management_center/app/modules/gold_price/gold_widget_service.dart';
import 'package:app_management_center/app/modules/gold_price/gold_widget_window.dart';

import 'package:app_management_center/app/bindings/app_binding.dart';
import 'package:app_management_center/app/config/backend_config.dart';
import 'package:app_management_center/app/services/legacy_storage_migration_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/views/app_display_scale.dart';
import 'package:app_management_center/app/views/app_lock_gate.dart';
import 'package:app_management_center/app/views/auth_gate.dart';
import 'package:app_management_center/app/views/frame_pacing.dart';
import 'package:app_management_center/app/views/mobile_control_view.dart';
import 'package:app_management_center/app/views/pause_motion_when_inactive.dart';
import 'package:app_management_center/app/modules/swift_desk/views/swift_desk_probe_view.dart';
import 'package:app_management_center/app/modules/swift_desk/views/swift_desk_view.dart';
import 'package:app_management_center/app/modules/swift_desk/services/swift_desk_runtime.dart';
import 'package:app_management_center/app/modules/swift_desk/widgets/swift_desk_status.dart';
import 'package:app_management_center/app/modules/swift_desk/services/swift_desk_lan_smoke.dart';
import 'package:app_management_center/app/modules/swift_desk/services/swift_desk_cloud.dart';
import 'package:app_management_center/app/modules/swift_desk/services/swift_desk_public.dart';
import 'package:app_management_center/app/modules/swift_desk/services/swift_desk_public_smoke.dart';
import 'package:app_management_center/app/modules/swift_desk/services/swift_desk_cloud_smoke.dart';
import 'package:app_management_center/app/services/app_background_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

Future<void> main(List<String> args) async {
  if (Platform.isAndroid || Platform.isIOS) {
    WidgetsFlutterBinding.ensureInitialized();
  } else {
    PacedFramesBinding.ensureInitialized();
  }
  final backgroundSmoke = args
      .where((a) => a.startsWith('--swiftdesk-background-smoke-report='))
      .firstOrNull;
  if (backgroundSmoke != null) {
    final path = backgroundSmoke.substring(
      '--swiftdesk-background-smoke-report='.length,
    );
    final service = AppBackgroundService.shared;
    service.register(
      'remoteHost',
      shutdown: () async {
        await File(path).writeAsString(
          jsonEncode({
            'outcome': 'passed',
            'shutdownCallbackRan': true,
            'backgroundReasonRetained': service.enabled,
            'checkedAt': DateTime.now().toUtc().toIso8601String(),
            'noNetworkListener': true,
          }),
        );
      },
    );
    await service.reason('remoteHost', true);
    final nativeState = await service.channel.invokeMapMethod<String, dynamic>(
      'state',
    );
    await File('$path.started').writeAsString(jsonEncode(nativeState));
    // The computer-use surface cannot bind an app without a visible window.
    // Restore only this disposable diagnostic window after its close check.
    Timer(const Duration(seconds: 12), () => unawaited(service.restore()));
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              'AMC · Kiểm tra chạy nền\nĐóng cửa sổ để thử menu bar, rồi Thoát AMC.',
            ),
          ),
        ),
      ),
    );
    return;
  }
  final publicSmoke = args
      .where((a) => a.startsWith('--swiftdesk-public-smoke-report='))
      .firstOrNull;
  if (publicSmoke != null) {
    final mode = args
        .where((a) => a.startsWith('--swiftdesk-public-smoke-mode='))
        .firstOrNull;
    runApp(
      SwiftDeskPublicSmokeApp(
        reportPath: publicSmoke.substring(
          '--swiftdesk-public-smoke-report='.length,
        ),
        mode: parseRemoteConnectionMode(
          mode?.substring('--swiftdesk-public-smoke-mode='.length),
        ),
      ),
    );
    return;
  }
  final cloudSmoke = args
      .where((a) => a.startsWith('--swiftdesk-cloud-smoke-api='))
      .firstOrNull;
  if (cloudSmoke != null) {
    final report = args
        .where((a) => a.startsWith('--swiftdesk-cloud-smoke-report='))
        .first;
    final mode = args
        .where((a) => a.startsWith('--swiftdesk-cloud-smoke-mode='))
        .firstOrNull;
    runApp(
      SwiftDeskCloudSmokeApp(
        api: Uri.parse(
          cloudSmoke.substring('--swiftdesk-cloud-smoke-api='.length),
        ),
        reportPath: report.substring('--swiftdesk-cloud-smoke-report='.length),
        mode: parseRemoteConnectionMode(
          mode?.substring('--swiftdesk-cloud-smoke-mode='.length),
        ),
      ),
    );
    return;
  }
  final lanSmoke = args
      .where((a) => a.startsWith('--swiftdesk-lan-smoke-report='))
      .firstOrNull;
  if (lanSmoke != null) {
    runApp(
      SwiftDeskLanSmokeApp(
        reportPath: lanSmoke.substring('--swiftdesk-lan-smoke-report='.length),
      ),
    );
    return;
  }
  if (args.contains('--swiftdesk-lan')) {
    runApp(const SwiftDeskLanApp());
    return;
  }
  if (args.contains('--swiftdesk-spike')) {
    final reportArg = args
        .where((arg) => arg.startsWith('--swiftdesk-smoke-report='))
        .firstOrNull;
    runApp(
      SwiftDeskProbeApp(
        smokeReportPath: reportArg?.substring(
          '--swiftdesk-smoke-report='.length,
        ),
      ),
    );
    return;
  }
  if (args.contains('--plan-reminder-window')) {
    runApp(const ReminderPopupApp());
    return;
  }
  if (args.contains('--gold-widget-window')) {
    runApp(const GoldDesktopWidgetApp());
    return;
  }
  final goldWidgetSmoke = args
      .where((a) => a.startsWith('--gold-widget-smoke-report='))
      .firstOrNull;
  if (goldWidgetSmoke != null) {
    final reportPath = goldWidgetSmoke.substring(
      '--gold-widget-smoke-report='.length,
    );
    const channel = GoldWidgetService.defaultChannel;
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: Text('AMC · Kiểm tra Gold Desktop Widget')),
        ),
      ),
    );
    unawaited(() async {
      Map<String, Object?>? shownState;
      Map<String, Object?>? unpinnedState;
      Map<String, Object?>? hiddenState;
      String? failure;
      try {
        await channel.invokeMethod<void>('show', {
          'theme': 'cyber',
          'topmost': true,
          'loading': false,
          'hasData': true,
          'product': 'SJL1L10',
          'productLabel': 'Miếng SJC',
          'productSubtitle': '1L – 10L · 99,99%',
          'periodLabel': 'Tháng',
          'buy': '132,80',
          'sell': '136,30',
          'spread': '3,50',
          'buyChange': '+3,43%',
          'sellChange': '+3,02%',
          'buyTrend': 1,
          'sellTrend': 1,
          'updatedAt': '16:40 · 14/12',
          'sparklineSell': [134000000, 135200000, 136300000],
          'sparklineBuy': [130500000, 131700000, 132800000],
        });
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          final raw = await channel.invokeMapMethod<String, Object?>('state');
          if (raw != null && raw['visible'] == true && raw['ready'] == true) {
            shownState = raw;
            break;
          }
          shownState = raw;
        }
        await channel.invokeMethod<void>('show', {
          'theme': 'console',
          'topmost': false,
          'loading': false,
          'hasData': true,
          'product': 'SJ9999',
          'productLabel': 'Nhẫn SJC',
          'buy': '131,80',
          'sell': '135,80',
          'spread': '4,00',
          'buyChange': '+2,10%',
          'sellChange': '+2,05%',
          'buyTrend': 1,
          'sellTrend': 1,
          'updatedAt': '16:40 · 14/12',
          'sparklineSell': [133000000, 134500000, 135800000],
          'sparklineBuy': [129500000, 130800000, 131800000],
        });
        await Future<void>.delayed(const Duration(milliseconds: 250));
        unpinnedState = await channel.invokeMapMethod<String, Object?>('state');
        await channel.invokeMethod<void>('hide');
        await Future<void>.delayed(const Duration(milliseconds: 150));
        hiddenState = await channel.invokeMapMethod<String, Object?>('state');
      } catch (e) {
        failure = '$e';
      }
      await File(reportPath).writeAsString(
        jsonEncode({
          'outcome':
              failure == null &&
                  shownState?['visible'] == true &&
                  shownState?['topmost'] == true &&
                  unpinnedState?['visible'] == true &&
                  unpinnedState?['topmost'] == false &&
                  hiddenState?['visible'] == false
              ? 'passed'
              : 'failed',
          'failure': failure,
          'shownState': shownState,
          'unpinnedState': unpinnedState,
          'hiddenState': hiddenState,
        }),
      );
      await AppBackgroundService.shared.channel.invokeMethod<void>('quitNow');
    }());
    return;
  }
  // A console App Guard service (testing) names its own pipe.
  AppGuardServiceClient.configureFromArgs(args);
  if (args.contains('--app-guard-prompt-standalone')) {
    // Started by the App Guard service in this session for one frozen app.
    const holdFlag = '--app-guard-hold=';
    final hold = args
        .where((a) => a.startsWith(holdFlag))
        .map((a) => int.tryParse(a.substring(holdFlag.length)))
        .firstOrNull;
    runApp(
      AppGuardPromptApp(
        link: ServicePromptLink(
          client: AppGuardServiceClient(),
          holdId: hold ?? 0,
        ),
      ),
    );
    return;
  }
  if (args.contains('--app-guard-prompt')) {
    runApp(const AppGuardPromptApp());
    return;
  }
  String? argValue(String name) => args
      .where((a) => a.startsWith('$name='))
      .map((a) => a.substring(name.length + 1))
      .firstOrNull;
  final guardTarget =
      argValue('--app-guard-smoke-target') ??
      r'C:\Windows\System32\charmap.exe';
  final guardSmoke = argValue('--app-guard-smoke-report');
  if (guardSmoke != null) {
    runApp(
      AppGuardNativeSmokeApp(
        reportPath: guardSmoke,
        target: guardTarget,
        holdSeconds:
            int.tryParse(argValue('--app-guard-smoke-hold-seconds') ?? '') ?? 2,
      ),
    );
    return;
  }
  final guardE2e = argValue('--app-guard-e2e-report');
  if (guardE2e != null) {
    runApp(
      AppGuardPromptSmokeApp(
        reportPath: guardE2e,
        target: guardTarget,
        password: argValue('--app-guard-e2e-password') ?? '2468',
      ),
    );
    return;
  }
  if (runWebViewTitleBarWidget(args)) {
    return;
  }
  // Must run before any service reads preferences or secure storage.
  await const LegacyStorageMigrationService().migrateIfNeeded();
  BackendConfig? backendConfig;
  String? backendConfigurationError;
  try {
    backendConfig = await BackendConfig.load();
  } on FormatException catch (error) {
    backendConfigurationError = error.message;
  }
  await AppBinding.initServices(backendConfig: backendConfig);
  runApp(
    AppManagementCenterApp(
      backendConfigured: backendConfig != null,
      backendConfigurationError: backendConfigurationError,
    ),
  );
  if (Platform.isWindows || Platform.isMacOS) {
    AppBackgroundService.shared.register(
      'remoteHost',
      open: () => unawaited(_openSwiftDesk()),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (Platform.isWindows) unawaited(_startPlanStudio());
      unawaited(_restoreSwiftDesk());
      unawaited(_startAppGuard());
      if (Get.isRegistered<GoldWidgetService>()) {
        Get.find<GoldWidgetService>().start();
      }
    });
  }
}

/// Starts App Guard whether or not anyone is signed in to AMC: the lock is
/// about this computer, not the AMC account.
Future<void> _startAppGuard() async {
  final guard = Get.put(
    AppGuardService(
      platform: MethodChannelAppGuard.instance,
      // The SYSTEM service guards when it is installed; AMC falls back to
      // its in-process watcher when it is not.
      serviceClient: Platform.isWindows ? AppGuardServiceClient() : null,
    ),
    permanent: true,
  );
  AppBackgroundService.shared.quitGuard = confirmAppGuardQuit;
  try {
    await guard.start();
  } catch (e) {
    debugPrint('App Guard could not start: $e');
  }
  // Phase 2C: alerts to trusted phones, and their answers to frozen apps,
  // ride on the remote-control agent.
  if (guard.ready && Get.isRegistered<RemoteControlService>()) {
    Get.put(
      AppGuardRemoteBridge(
        guard: guard,
        remote: Get.find<RemoteControlService>(),
      ),
      permanent: true,
    ).attach();
  }
}

Future<void> _openSwiftDesk() async {
  final context = Get.key.currentContext;
  if (context != null) await showSwiftDesk(context);
}

Future<void> _restoreSwiftDesk() async {
  final preferences = await SharedPreferences.getInstance();
  if (preferences.getBool('swift_desk.restoreHost') != true) return;
  try {
    final runtime = await SwiftDeskRuntime.open();
    if (runtime.hostEnabled && runtime.settings.flag('restorePublic')) {
      await SwiftDeskPublic.open(runtime).start();
    }
    if (runtime.hostEnabled && runtime.settings.flag('restoreInternet')) {
      await (await SwiftDeskCloud.open(runtime)).start();
    }
  } catch (e) {
    debugPrint('SwiftDesk could not restore: ${e.runtimeType}');
  }
}

Future<void> _startPlanStudio() async {
  try {
    final runtime = await PlanStudioRuntime.open();
    await runtime.start(
      theme: () => Get.find<ThemeService>().choice.value.name,
      onOpen: (id) {
        final context = Get.key.currentContext;
        if (context == null) return;
        if (id == null) {
          Get.key.currentState?.push(
            MaterialPageRoute<void>(
              builder: (_) => TodayView(repository: runtime.repository),
            ),
          );
        } else {
          showPlanStudio(context, initialItemId: id);
        }
      },
    );
  } catch (e) {
    PlanStudioRuntime.startupError.value = 'Không khởi động được nhắc hẹn: $e';
    debugPrint('Plan Studio reminders could not start: $e');
  }
}

class AppManagementCenterApp extends StatelessWidget {
  const AppManagementCenterApp({
    super.key,
    required this.backendConfigured,
    this.backendConfigurationError,
  });

  final bool backendConfigured;
  final String? backendConfigurationError;

  @override
  Widget build(BuildContext context) {
    final themeService = Get.find<ThemeService>();

    return GetMaterialApp(
      title: 'App Management Center',
      debugShowCheckedModeBanner: false,
      initialBinding: AppBinding(),
      theme: themeService.themeData,
      builder: (context, child) => PauseMotionWhenInactive(
        child: AppDisplayScale(
          settings: Get.find<AppSettingsService>(),
          child: AnalyticsActivity(
            child: Stack(
              children: [
                Column(
                  children: [
                    Expanded(child: child ?? const SizedBox.shrink()),
                    SwiftDeskGlobalStatus(
                      onOpen: () {
                        final runtime = SwiftDeskRuntime.current.value;
                        if (runtime != null) {
                          Get.key.currentState?.push(
                            MaterialPageRoute<void>(
                              builder: (_) => SwiftDeskView(runtime: runtime),
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
                const GoldWidgetFallbackOverlay(),
              ],
            ),
          ),
        ),
      ),
      home: Platform.isAndroid || Platform.isIOS
          ? const AppLockGate(child: MobileControlView())
          : AuthGate(
              backendConfigured: backendConfigured,
              backendConfigurationError: backendConfigurationError,
            ),
    );
  }
}
