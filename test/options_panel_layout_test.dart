import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/controllers/home_controller.dart';
import 'package:app_management_center/app/data/release_center_connect.dart';
import 'package:app_management_center/app/models/api_tool.dart';
import 'package:app_management_center/app/models/auth_models.dart';
import 'package:app_management_center/app/models/app_store_credentials.dart';
import 'package:app_management_center/app/models/app_store_project.dart';
import 'package:app_management_center/app/models/ch_play_project.dart';
import 'package:app_management_center/app/models/cicd_dependency.dart';
import 'package:app_management_center/app/models/ios_release.dart';
import 'package:app_management_center/app/models/release_fastlane_lane.dart';
import 'package:app_management_center/app/models/release_project.dart';
import 'package:app_management_center/app/models/release_script.dart';
import 'package:app_management_center/app/models/release_workflow.dart';
import 'package:app_management_center/app/models/resource_catalog.dart';
import 'package:app_management_center/app/services/android_cicd_clone_service.dart';
import 'package:app_management_center/app/services/android_keystore_generation_service.dart';
import 'package:app_management_center/app/services/api_tool_service.dart';
import 'package:app_management_center/app/services/app_store_credential_store_service.dart';
import 'package:app_management_center/app/services/app_store_project_inspector_service.dart';
import 'package:app_management_center/app/services/app_store_version_check_service.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:app_management_center/app/services/pro_subscription_service.dart';
import 'package:app_management_center/app/services/ios_release_workflow_service.dart';
import 'package:app_management_center/app/services/remote_ios_release_service.dart';
import 'package:app_management_center/app/services/ch_play_credential_store_service.dart';
import 'package:app_management_center/app/services/ch_play_project_inspector_service.dart';
import 'package:app_management_center/app/services/ch_play_version_check_service.dart';
import 'package:app_management_center/app/services/cicd_dependency_doctor_service.dart';
import 'package:app_management_center/app/services/cicd_dependency_installer_service.dart';
import 'package:app_management_center/app/services/command_notification_service.dart';
import 'package:app_management_center/app/services/gemini_env_service.dart';
import 'package:app_management_center/app/services/git_inspector_service.dart';
import 'package:app_management_center/app/services/google_drive_credential_store_service.dart';
import 'package:app_management_center/app/services/google_drive_release_upload_service.dart';
import 'package:app_management_center/app/services/mobile_control_credential_store_service.dart';
import 'package:app_management_center/app/services/notification_credential_store_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/release_apk_artifact_service.dart';
import 'package:app_management_center/app/services/release_installer_artifact_service.dart';
import 'package:app_management_center/app/services/release_note_generation_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/services/resource_catalog_crypto_service.dart';
import 'package:app_management_center/app/services/resource_catalog_excel_service.dart';
import 'package:app_management_center/app/services/resource_catalog_password_store_service.dart';
import 'package:app_management_center/app/services/remote_control_service.dart';
import 'package:app_management_center/app/services/script_catalog_service.dart';
import 'package:app_management_center/app/services/telegram_credential_store_service.dart';
import 'package:app_management_center/app/services/telegram_release_notification_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/services/window_chrome_service.dart';
import 'package:app_management_center/app/theme/clay_painter.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/theme/glass_painter.dart';
import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/views/app_display_scale.dart';
import 'package:app_management_center/app/views/home_view.dart';
import 'package:app_management_center/app/views/window_chrome.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late _Harness harness;

  setUp(() async {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(1280, 720);
    view.devicePixelRatio = 1;
    SharedPreferences.setMockInitialValues({});
    harness = await _Harness.create();
    Get.put(await AppSettingsService().init());
  });

  tearDown(() {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
    harness.dispose();
    Get.reset();
  });

  group('releases run from the phone', () {
    Future<T> async<T>(WidgetTester tester, Future<T> Function() task) async {
      Object? failure;
      final result = await tester.runAsync(() async {
        try {
          return await task();
        } catch (error) {
          failure = error;
          return null;
        }
      });
      if (failure != null) throw failure!;
      return result as T;
    }

    testWidgets('the phone sees the projects the desktop can release', (
      tester,
    ) async {
      final releases = Get.find<RemoteControlService>().releaseHandler!;
      harness.controller.chPlayProjects.assignAll([
        ChPlayProject(
          id: 'play',
          path: harness.projectDirectory.path,
          displayName: 'Demo Play',
          applicationId: 'com.example.demo',
          track: 'Production',
        ),
      ]);
      harness.controller.appStoreProjects.assignAll([
        AppStoreProject(
          id: 'ios',
          path: harness.projectDirectory.path,
          displayName: 'Demo iOS',
          bundleId: 'com.example.ios',
        ),
      ]);

      final overview = await async(tester, releases.overview);
      expect((overview['android']! as List).single, {
        'path': harness.projectDirectory.path,
        'name': 'Demo Play',
        'applicationId': 'com.example.demo',
        'track': 'production',
      });
      expect(((overview['ios']! as List).single as Map)['id'], 'ios');
      expect(overview['androidRun'], isNull);
      expect(overview['iosHost'], isNotEmpty, reason: 'this harness is a Mac');

      final project = await async(tester, () => releases.iosProject('ios'));
      expect(project['projectId'], 'ios');
      expect(project['runs'], isEmpty);
    });

    testWidgets('only releases what the desktop has, production confirmed', (
      tester,
    ) async {
      final releases = Get.find<RemoteControlService>().releaseHandler!;
      await expectLater(
        async(
          tester,
          () => releases.run({
            'platform': 'android',
            'action': 'prepare',
            'projectPath': 'C:/not/a/play/project',
            'track': 'internal',
          }),
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('không có trong mục CH Play'),
          ),
        ),
      );

      harness.controller.releaseWorkflow.currentRun.value = ReleaseWorkflowRun(
        id: 'r1',
        projectPath: harness.projectDirectory.path,
        projectName: 'Demo',
        track: 'production',
        currentBranch: 'main',
        currentVersion: '1.0.0+1',
        proposedVersion: '1.0.1+2',
        changedFiles: const [],
        supportsSplitBuildDeploy: false,
        steps: const [],
        createdAt: DateTime(2026, 10, 15),
      );
      await expectLater(
        async(
          tester,
          () => releases.run({'platform': 'android', 'action': 'start'}),
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('production'),
          ),
        ),
      );
      expect(
        (releases.live!['androidRun']! as Map)['track'],
        'production',
        reason: 'the phone sees the run it tried to start',
      );
    });
  });

  group('App Store private key selection on macOS', () {
    late FilePickerMacOS picker;
    List<String>? selectedPaths;
    MethodCall? pickerCall;

    setUp(() {
      picker = FilePickerMacOS();
      FilePicker.platform = picker;
      selectedPaths = null;
      pickerCall = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(picker.methodChannel, (call) async {
            pickerCall = call;
            return selectedPaths;
          });
    });

    tearDown(() {
      FilePickerMacOS.registerWith();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(picker.methodChannel, null);
    });

    test('imports .p8 without a native content-type filter', () async {
      final key = File('${harness.projectDirectory.path}/AuthKey_TEST.P8');
      const content =
          '-----BEGIN PRIVATE KEY-----\nAQID\n-----END PRIVATE KEY-----\n';
      await key.writeAsString(content);
      selectedPaths = [key.path];

      expect(await harness.controller.pickAppStoreP8Content(), content);
      expect(pickerCall!.method, 'pickFiles');
      expect(pickerCall!.arguments['allowedExtensions'], isEmpty);
      expect(pickerCall!.arguments['allowMultiple'], isFalse);
    });

    test('imports a PEM key with the Finder-hidden .txt extension', () async {
      final key = File('${harness.projectDirectory.path}/AuthKey_TEST.p8.txt');
      const content =
          '-----BEGIN PRIVATE KEY-----\nAQID\n-----END PRIVATE KEY-----\n';
      await key.writeAsString(content);
      selectedPaths = [key.path];

      expect(await harness.controller.pickAppStoreP8Content(), content);
    });

    test('rejects invalid content even with a .p8.txt filename', () async {
      final key = File('${harness.projectDirectory.path}/AuthKey_TEST.p8.txt');
      await key.writeAsString('{}');
      selectedPaths = [key.path];

      await expectLater(
        harness.controller.pickAppStoreP8Content(),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects another extension and handles cancellation', () async {
      final json = File('${harness.projectDirectory.path}/credentials.json');
      await json.writeAsString('{}');
      selectedPaths = [json.path];

      await expectLater(
        harness.controller.pickAppStoreP8Content(),
        throwsA(isA<FormatException>()),
      );

      selectedPaths = null;
      expect(await harness.controller.pickAppStoreP8Content(), isNull);
    });
  }, skip: !Platform.isMacOS);

  testWidgets('keeps command input dock visible on desktop', (tester) async {
    await _pumpHome(tester, harness);

    expect(find.text('Gửi cho script'), findsOneWidget);
    expect(find.byKey(const Key('clear-home-log')), findsOneWidget);
    expect(find.byTooltip('Xoá log'), findsOneWidget);
    expect(find.text('Dừng'), findsOneWidget);
  });

  testWidgets('opens iOS release setup for a project without auto scripts', (
    tester,
  ) async {
    final ios = AppStoreProject(
      id: 'ios-ui',
      path: harness.projectDirectory.path,
      displayName: 'iOS UI demo',
      bundleId: 'com.example.ui',
    );
    harness.controller.appStoreProjects.assignAll([ios]);
    await _pumpHome(tester, harness);
    await _openIosRelease(tester, harness, ios);

    expect(find.byKey(const Key('ios-release-dialog')), findsOneWidget);
    expect(find.text('Release iOS — iOS UI demo'), findsOneWidget);
    expect(find.text('Chuẩn bị release iOS'), findsOneWidget);
    expect(find.byKey(const Key('ios-release-source')), findsOneWidget);
    expect(find.text('Marketing version'), findsOneWidget);
    expect(find.byKey(const Key('ios-release-notes')), findsOneWidget);
    expect(find.byKey(const Key('ios-review-release')), findsOneWidget);
    // Build settings live in their own dialog, not on the release screen.
    expect(find.text('Entrypoint'), findsNothing);
    expect(find.text('vi-VN'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ios-release-settings')));
    await tester.pumpAndSettle();
    final settingsDialog = find.byKey(const Key('ios-release-settings-dialog'));
    expect(settingsDialog, findsOneWidget);
    expect(find.text('Xuất script iOS'), findsOneWidget);
    expect(find.text('Locale release notes'), findsOneWidget);
    final defaultLocale = find.widgetWithText(
      CheckboxListTile,
      'Dùng ngôn ngữ mặc định của App Store',
    );
    expect(tester.widget<CheckboxListTile>(defaultLocale).value, isFalse);
    await tester.ensureVisible(defaultLocale);
    await tester.tap(defaultLocale);
    await tester.pumpAndSettle();
    expect(find.text('Locale release notes'), findsNothing);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('save-ios-release-settings')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(settingsDialog, findsNothing);
    expect(find.text('Ngôn ngữ chính App Store'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('hide-ios-release')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ios-release-dialog')), findsNothing);
  });

  testWidgets('asks for the platform when the project ships iOS too', (
    tester,
  ) async {
    harness.controller.appStoreProjects.assignAll([
      AppStoreProject(
        id: 'ios-choice',
        path: harness.projectDirectory.path,
        displayName: 'Dual app',
        bundleId: 'com.example.dual',
      ),
    ]);
    await _pumpHome(tester, harness);

    await tester.tap(find.byKey(const Key('run-release-workflow')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('release-target-dialog')), findsOneWidget);
    expect(find.byKey(const Key('release-target-ios')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('release-target-ios')),
        matching: find.text('com.example.dual'),
      ),
      findsOneWidget,
    );
    expect(find.text('RUNNING'), findsNothing);

    await tester.tap(find.byKey(const Key('release-target-android')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('release-target-dialog')), findsNothing);
    expect(find.byKey(const Key('release-workflow-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('hide-release-workflow')));
    await tester.pumpAndSettle();
  });

  testWidgets('sends the iOS build to a paired Mac when chosen', (
    tester,
  ) async {
    final ios = AppStoreProject(
      id: 'ios-remote',
      path: harness.projectDirectory.path,
      displayName: 'iOS remote demo',
      bundleId: 'com.example.remote',
    );
    harness.controller.appStoreProjects.assignAll([ios]);
    await _pumpHome(tester, harness);
    await _openIosRelease(tester, harness, ios);

    // At a Mac the release builds here until told otherwise.
    expect(find.byKey(const Key('ios-build-machine')), findsOneWidget);
    expect(find.byKey(const Key('ios-link-build-host')), findsNothing);

    // Switching reloads settings and reads git for real.
    await tester.runAsync(() async {
      await tester.tap(find.text('MAC QUA RELAY'));
      for (var tick = 0; tick < 100; tick++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
        if (find
            .byKey(const Key('ios-link-build-host'))
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ios-link-build-host')), findsOneWidget);
    expect(find.textContaining('Chưa ghép Mac'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ios-link-build-host')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ios-build-host-link-dialog')), findsOneWidget);
    expect(find.byKey(const Key('ios-build-host-code')), findsOneWidget);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();

    // Files the Mac needs and the commit cannot carry are set per project.
    await tester.tap(find.byKey(const Key('ios-release-settings')));
    await tester.pumpAndSettle();
    expect(find.text('File gửi kèm khi build trên Mac'), findsOneWidget);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('hide-ios-release')));
    await tester.pumpAndSettle();
  });

  testWidgets('offers the next iOS release step for a saved run', (
    tester,
  ) async {
    final ios = AppStoreProject(
      id: 'ios-monitor',
      path: harness.projectDirectory.path,
      displayName: 'iOS monitor demo',
      bundleId: 'com.example.monitor',
    );
    final directory = Directory(
      '${harness.projectDirectory.parent.path}/ios_history/1',
    );
    Future<void> saveReadyRun() async {
      await directory.create(recursive: true);
      final run = IosReleaseRun(
        id: '1',
        project: ios,
        settings: const IosReleaseSettings(
          teamId: 'TEAM',
          groups: ['QA'],
          notes: 'Sửa lỗi đăng nhập',
        ),
        version: '2.1.13',
        buildNumber: 46,
        directory: directory.path,
        commit: 'abc1234def',
        dirty: false,
        createdAt: DateTime(2026, 10, 13, 9, 30),
        status: IosReleaseStatus.ready,
        ipaPath: '${directory.path}/app.ipa',
        uploadAttempted: true,
      );
      await File(
        '${directory.path}/manifest.json',
      ).writeAsString(jsonEncode(run.toJson()));
    }

    await tester.runAsync(saveReadyRun);
    harness.controller.appStoreProjects.assignAll([ios]);
    await _pumpHome(tester, harness);
    await _openIosRelease(tester, harness, ios);

    expect(find.text('TESTFLIGHT'), findsOneWidget);
    expect(
      find.byKey(const Key('release-workflow-step-motion-ios-appStore')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('ios-action-draft')), findsOneWidget);
    expect(find.byKey(const Key('ios-action-distribute')), findsOneWidget);
    expect(find.text('Sửa lỗi đăng nhập'), findsOneWidget);

    // App Store actions always show what will be sent before running.
    await tester.tap(find.byKey(const Key('ios-action-draft')));
    await tester.pumpAndSettle();
    expect(find.text('Chuẩn bị App Store?'), findsOneWidget);
    expect(find.text('2.1.13+46'), findsWidgets);
    await tester.tap(find.text('Hủy'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('ios-release-more')));
    await tester.pumpAndSettle();
    expect(find.text('Làm mới trạng thái Apple'), findsOneWidget);
    await tester.tap(find.text('Release mới'));
    await tester.pumpAndSettle();
    expect(find.text('Chuẩn bị release iOS'), findsOneWidget);
    await tester.tap(find.text('Quay lại theo dõi'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ios-action-draft')), findsOneWidget);

    await tester.tap(find.byKey(const Key('hide-ios-release')));
    await tester.pumpAndSettle();

    // History is kept in memory once loaded; fail the same run in place.
    final run = harness.controller.iosRelease.history.single
      ..status = IosReleaseStatus.failed
      ..lastAction = 'submit'
      ..steps = [
        {'action': 'submit', 'status': 'failed', 'error': 'Mạng lỗi.'},
      ];
    harness.controller.iosRelease.history.refresh();
    await _openIosRelease(tester, harness, ios);
    expect(
      run.stageStatuses()[IosReleaseStage.review],
      ReleaseStepStatus.failed,
    );
    expect(find.text('FAILED'), findsWidgets);
    expect(find.text('Mạng lỗi.'), findsOneWidget);
    expect(find.byKey(const Key('ios-action-submit')), findsOneWidget);
    expect(find.text('Chạy lại bước lỗi'), findsOneWidget);
    expect(find.byKey(const Key('ios-action-new')), findsOneWidget);

    await tester.tap(find.byKey(const Key('hide-ios-release')));
    await tester.pumpAndSettle();
  });

  testWidgets('keeps global command progress dock visible', (tester) async {
    await _pumpHome(tester, harness);

    expect(find.byKey(const Key('global-command-progress')), findsOneWidget);
    expect(
      find.byKey(const Key('global-command-battery-track')),
      findsOneWidget,
    );
    expect(find.text('Sẵn sàng'), findsOneWidget);
    expect(find.text('SẴN SÀNG  |  0%'), findsOneWidget);
  });

  testWidgets('stops drawing frames once idle with a project selected', (
    tester,
  ) async {
    // The cyber theme pulses active cards; a selection used to pulse forever.
    Get.find<ThemeService>().choice.value = AppThemeChoice.cyber;
    addTearDown(() => AppCyberTheme.activate(AppThemeChoice.console));
    harness.controller.recentPaths.assignAll([harness.projectDirectory.path]);

    await _pumpHome(tester, harness);

    expect(AppCyberTheme.isCyber, isTrue);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('builds only the on-screen rows of a long log', (tester) async {
    // One text of the whole log re-laid out every line on each chunk of
    // output, so a long build got slower the longer it ran.
    harness.controller.runner.logLines.assignAll([
      for (var index = 0; index < 1500; index++) 'build line $index',
    ]);

    await _pumpHome(tester, harness);

    expect(find.text('build line 1499'), findsOneWidget);
    expect(find.text('build line 0'), findsNothing);
    expect(find.textContaining('build line ').evaluate().length, lessThan(100));

    // New output shows up without a scroll animation to catch up with it.
    harness.controller.runner.appendSystemLog('build line 1500');
    await tester.pump();
    expect(find.text('build line 1500'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);

    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText =
                (call.arguments as Map<Object?, Object?>)['text'] as String?;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.tap(find.byKey(const Key('copy-home-log')));
    await tester.pump();
    expect(copiedText, startsWith('build line 1\n'));
    expect(copiedText, endsWith('build line 1500'));
  });

  testWidgets('updates charging progress during a workflow', (tester) async {
    await _pumpHome(tester, harness);

    harness.controller.runner.beginWorkflow(
      totalSteps: 3,
      label: 'Build and upload APK',
    );
    harness.controller.runner.beginWorkflowStep('Build release APK');
    await tester.pump();

    expect(
      tester
          .widget<Text>(find.byKey(const Key('global-command-progress-label')))
          .data,
      contains('Build release APK'),
    );
    expect(find.text('BƯỚC 1/3  |  0%'), findsOneWidget);

    harness.controller.runner.completeWorkflowStep(success: true);
    harness.controller.runner.beginWorkflowStep('Upload APK lên Drive');
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      tester
          .widget<Text>(find.byKey(const Key('global-command-progress-label')))
          .data,
      contains('Upload APK lên Drive'),
    );
    expect(find.text('BƯỚC 2/3  |  33%'), findsOneWidget);

    harness.controller.runner.finishWorkflow(success: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('BƯỚC 3/3  |  100%'), findsOneWidget);
  });

  testWidgets('keeps the global top bar to search, release, status and toggles', (
    tester,
  ) async {
    await _pumpHome(tester, harness);

    expect(find.text('App Management Center'), findsNothing);
    expect(find.byKey(const Key('shell-top-bar')), findsOneWidget);
    expect(find.byKey(const Key('shell-activity-rail')), findsOneWidget);
    expect(find.byKey(const Key('open-command-palette')), findsOneWidget);
    expect(find.byKey(const Key('run-release-workflow')), findsOneWidget);
    expect(find.text('Chờ'), findsOneWidget);
    expect(find.byKey(const Key('toggle-project-panel')), findsOneWidget);
    expect(find.byKey(const Key('toggle-options-panel')), findsOneWidget);
    expect(find.byKey(const Key('automation-menu')), findsNothing);
  });

  testWidgets(
    'shows standalone modules in Tools Hub, pins on Activity Rail, and tasks in Tác vụ & Git',
    (tester) async {
      await _pumpHome(tester, harness);

      // Pinned shortcuts live directly on the Activity Rail.
      expect(find.byKey(const Key('rail-tool-planStudio')), findsOneWidget);
      expect(find.byKey(const Key('rail-tool-bundleCheck')), findsOneWidget);
      expect(find.byKey(const Key('rail-tool-apiTool')), findsOneWidget);
      expect(find.byKey(const Key('open-app-settings')), findsOneWidget);

      // Tools Hub replaces the old overflowing dropdown with categorized cards.
      await tester.tap(find.byKey(const Key('rail-workspace-tools')));
      await tester.pumpAndSettle();

      final toolsHub = find.byKey(const Key('tools-hub-view'));
      expect(toolsHub, findsOneWidget);
      expect(
        find.descendant(of: toolsHub, matching: find.text('API Tool')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: toolsHub, matching: find.text('API Monitor')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: toolsHub, matching: find.text('FlowFin')),
        findsOneWidget,
      );
      expect(find.text('Đổi sang giao diện Default'), findsNothing);

      // Pinning/unpinning FlowFin updates the Activity Rail immediately.
      await tester.ensureVisible(find.byKey(const Key('tools-hub-pin-flowFin')));
      await tester.tap(find.byKey(const Key('tools-hub-pin-flowFin')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('rail-tool-flowFin')), findsOneWidget);

      // Back to Projects workspace -> Tác vụ & Git holds all 7 project tasks.
      await tester.tap(find.byKey(const Key('tools-hub-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('flow-tab-projectTasks')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('project-tasks-panel')), findsOneWidget);
      expect(find.text('Tạo Android JKS'), findsOneWidget);
      expect(find.text('Flutter clean'), findsOneWidget);
      expect(find.text('Flutter pub get'), findsOneWidget);
    },
  );

  testWidgets('toggles project and options sidebars from the global top bar', (
    tester,
  ) async {
    await _pumpHome(tester, harness);
    final shell = Get.find<AppShellController>();

    expect(shell.isProjectPanelVisible.value, isTrue);
    expect(shell.isOptionsPanelVisible.value, isTrue);

    await tester.tap(find.byKey(const Key('toggle-project-panel')));
    await tester.pumpAndSettle();
    expect(shell.isProjectPanelVisible.value, isFalse);
    expect(find.text('Chọn thư mục'), findsNothing);

    await tester.tap(find.byKey(const Key('toggle-options-panel')));
    await tester.pumpAndSettle();
    expect(shell.isOptionsPanelVisible.value, isFalse);
    expect(find.byKey(const Key('options-tab-release')), findsNothing);

    // Navigating via showOptionsTab automatically restores the hidden panel.
    shell.showOptionsTab(ShellOptionsTab.resources);
    await tester.pumpAndSettle();
    expect(shell.isOptionsPanelVisible.value, isTrue);
    expect(find.byKey(const Key('resource-options')), findsOneWidget);
  });

  testWidgets(
    'renders Release tab Upload CH Play controls and accordions cleanly',
    (tester) async {
      await _pumpHome(tester, harness);

      // SegmentedButton renders single-line choices without mid-word wrapping.
      expect(find.text('Upload CH Play'), findsOneWidget);
      expect(find.text('Hỏi'), findsOneWidget);
      expect(find.text('Upload'), findsOneWidget);
      expect(find.text('Bỏ qua'), findsOneWidget);
      expect(
        find.byKey(const Key('quick-generate-release-notes')),
        findsOneWidget,
      );

      // Gemini AI config accordion toggles its API key and prompt fields.
      expect(
        find.byKey(const Key('toggle-ai-config-accordion')),
        findsOneWidget,
      );
      expect(find.text('GEMINI AI'), findsOneWidget);
      expect(find.text('Gemini API key'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const Key('toggle-ai-config-accordion')),
      );
      await tester.tap(find.byKey(const Key('toggle-ai-config-accordion')));
      await tester.pumpAndSettle();
      expect(find.text('Gemini API key'), findsNothing);
      await tester.tap(find.byKey(const Key('toggle-ai-config-accordion')));
      await tester.pumpAndSettle();
      expect(find.text('Gemini API key'), findsOneWidget);

      // Google Drive OAuth accordion starts collapsed and expands on demand.
      expect(find.text('Google OAuth Client ID'), findsNothing);
      await tester.ensureVisible(
        find.byKey(const Key('toggle-drive-oauth-accordion')),
      );
      await tester.tap(find.byKey(const Key('toggle-drive-oauth-accordion')));
      await tester.pumpAndSettle();
      expect(find.text('Google OAuth Client ID'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Phase 2 options tabs provide health summary, section filters and smart accordions',
    (tester) async {
      await _pumpHome(tester, harness);

      // 1. Setup tab: Doctor health summary + actionable filter + selector toggle
      await tester.tap(find.byKey(const Key('options-tab-setup')).hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cicd-doctor-check')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cicd-health-summary')), findsOneWidget);
      expect(find.byKey(const Key('cicd-filter-actionable')), findsOneWidget);
      await tester.tap(find.byKey(const Key('cicd-filter-actionable')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('toggle-cicd-selector')));
      await tester.tap(find.byKey(const Key('toggle-cicd-selector')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cicd-option-git')), findsNothing);

      // 2. Resources tab: All / Tài nguyên / Mật khẩu filter bar
      await tester.tap(
        find.byKey(const Key('options-tab-resources')).hitTestable(),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await harness.controller.upsertResourceCatalogItem(
          ResourceCatalogItem(
            id: 'res-p2',
            kind: ResourceCatalogKind.figma,
            title: 'Design System',
            url: 'https://figma.com/file/demo',
            updatedAt: DateTime.utc(2026, 8, 3),
          ),
        );
        await harness.controller.upsertResourcePasswordEntry(
          ResourcePasswordEntry(
            id: 'pwd-p2',
            secretKey: 'pwd-p2-key',
            site: 'Console Login',
            username: 'ops@example.com',
            updatedAt: DateTime.utc(2026, 8, 3),
          ),
          password: 'hidden',
        );
      });
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('resource-view-filter')), findsOneWidget);
      expect(find.text('Design System'), findsOneWidget);
      expect(find.text('Console Login'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('resource-filter-resources')),
      );
      await tester.tap(find.byKey(const Key('resource-filter-resources')));
      await tester.pumpAndSettle();
      expect(find.text('Design System'), findsOneWidget);
      expect(find.text('Console Login'), findsNothing);

      await tester.ensureVisible(
        find.byKey(const Key('resource-filter-passwords')),
      );
      await tester.tap(find.byKey(const Key('resource-filter-passwords')));
      await tester.pumpAndSettle();
      expect(find.text('Design System'), findsNothing);
      expect(find.text('Console Login'), findsOneWidget);

      // 3. Telegram tab: smart Bot & Chat accordion collapses/expands cleanly
      await tester.tap(
        find.byKey(const Key('options-tab-telegram')).hitTestable(),
      );
      await tester.pumpAndSettle();
      expect(find.text('Telegram bot token'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const Key('toggle-telegram-config-accordion')),
      );
      await tester.tap(
        find.byKey(const Key('toggle-telegram-config-accordion')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Telegram bot token'), findsNothing);

      // 4. Notifications tab: smart Server accordion collapses/expands cleanly
      await tester.tap(find.byKey(const Key('options-tab-push')).hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Serverless endpoint'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const Key('toggle-notification-server-accordion')),
      );
      await tester.tap(
        find.byKey(const Key('toggle-notification-server-accordion')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Serverless endpoint'), findsNothing);

      // 5. Remote Control tab: grouped cards render cleanly with zero overflow
      await tester.tap(
        find.byKey(const Key('options-tab-remote')).hitTestable(),
      );
      await tester.pumpAndSettle();
      expect(find.text('QUYỀN ĐIỀU KHIỂN'), findsOneWidget);
      expect(find.text('Ghép app điều khiển'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'embeds sidebar tools inside workspace host while preserving rail, top bar, and project state',
    (tester) async {
      await _pumpHome(tester, harness);
      final shell = Get.find<AppShellController>();
      final selectedProject = harness.controller.project.value;

      // Pick a non-default flow tab on Projects so we can confirm keep-alive.
      await tester.tap(find.byKey(const Key('flow-tab-projectTasks')));
      await tester.pumpAndSettle();
      expect(shell.flowTab.value, ShellFlowTab.projectTasks);

      // Open API Tool directly from the Activity Rail -> embedded beside rail.
      await tester.tap(find.byKey(const Key('rail-tool-apiTool')));
      await tester.pumpAndSettle();
      expect(shell.workspace.value, ShellWorkspace.tool);
      expect(shell.activeToolId.value, 'apiTool');
      expect(shell.mountedToolIds, contains('apiTool'));
      expect(find.byKey(const Key('shell-activity-rail')), findsOneWidget);
      expect(find.byKey(const Key('shell-top-bar')), findsOneWidget);
      expect(find.byKey(const Key('api-tool-dialog')), findsOneWidget);

      // Open API Monitor -> embedded beside rail with editable URL bar.
      await tester.tap(find.byKey(const Key('rail-tool-apiMonitor')));
      await tester.pumpAndSettle();
      expect(shell.activeToolId.value, 'apiMonitor');
      expect(find.byKey(const Key('shell-activity-rail')), findsOneWidget);
      expect(find.byKey(const Key('api-monitor-dialog')), findsOneWidget);
      expect(find.byKey(const Key('api-monitor-url-field')), findsOneWidget);

      // Open Disk Cleaner & AAB Checker -> embedded beside rail.
      await tester.tap(find.byKey(const Key('rail-tool-diskCleaner')));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pumpAndSettle();
      expect(shell.activeToolId.value, 'diskCleaner');
      expect(find.byKey(const Key('shell-activity-rail')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('rail-tool-bundleCheck')));
      await tester.tap(find.byKey(const Key('rail-tool-bundleCheck')));
      await tester.pumpAndSettle();
      expect(shell.activeToolId.value, 'bundleCheck');
      expect(find.byKey(const Key('shell-activity-rail')), findsOneWidget);

      // Open Két sắt -> transient (never cached in mountedToolIds).
      await tester.ensureVisible(find.byKey(const Key('rail-tool-safe')));
      await tester.tap(find.byKey(const Key('rail-tool-safe')));
      await tester.pumpAndSettle();
      expect(shell.activeToolId.value, 'safe');
      expect(shell.mountedToolIds, isNot(contains('safe')));
      expect(find.byKey(const Key('shell-activity-rail')), findsOneWidget);

      // Open Settings from the sidebar footer -> embedded full-frame Settings.
      await tester.tap(find.byKey(const Key('rail-workspace-settings')));
      await tester.pumpAndSettle();
      expect(shell.workspace.value, ShellWorkspace.settings);
      expect(find.byKey(const Key('app-settings-view')), findsOneWidget);
      expect(find.byKey(const Key('shell-activity-rail')), findsOneWidget);

      // Return to Projects -> selected project and flow tab remain intact.
      await tester.tap(find.byKey(const Key('rail-workspace-projects')));
      await tester.pumpAndSettle();
      expect(shell.workspace.value, ShellWorkspace.projects);
      expect(harness.controller.project.value, selectedProject);
      expect(shell.flowTab.value, ShellFlowTab.projectTasks);
      expect(find.byKey(const Key('project-tasks-panel')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'toggles Activity Rail expanded mode and persists to ProjectStoreService',
    (tester) async {
      await _pumpHome(tester, harness);
      final shell = Get.find<AppShellController>();
      final store = Get.find<ProjectStoreService>();

      expect(shell.isSidebarExpanded.value, isFalse);
      expect(store.shellSidebarExpanded, isFalse);
      expect(
        tester.getSize(find.byKey(const Key('shell-activity-rail'))).width,
        closeTo(86, 0.5),
      );

      await tester.tap(find.byKey(const Key('rail-toggle-expand')));
      await tester.pumpAndSettle();
      expect(shell.isSidebarExpanded.value, isTrue);
      expect(store.shellSidebarExpanded, isTrue);
      expect(
        tester.getSize(find.byKey(const Key('shell-activity-rail'))).width,
        closeTo(216, 0.5),
      );
      expect(find.text('KHÔNG GIAN'), findsOneWidget);

      await tester.tap(find.byKey(const Key('rail-toggle-expand')));
      await tester.pumpAndSettle();
      expect(shell.isSidebarExpanded.value, isFalse);
      expect(store.shellSidebarExpanded, isFalse);
      expect(
        tester.getSize(find.byKey(const Key('shell-activity-rail'))).width,
        closeTo(86, 0.5),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'renders 2-column Desktop Settings across themes, viewport sizes and 140% scale without overflow',
    (tester) async {
      await _pumpHome(tester, harness);
      final settings = Get.find<AppSettingsService>();
      final theme = Get.find<ThemeService>();

      await tester.tap(find.byKey(const Key('rail-workspace-settings')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-settings-view')), findsOneWidget);

      // Switch across all 4 sections.
      for (final section in ShellSettingsSection.values) {
        await tester.tap(find.byKey(Key('settings-section-${section.name}')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      // Return to Appearance and test all themes + 140% scale + 3 viewports.
      await tester.tap(find.byKey(const Key('settings-section-appearance')));
      await tester.pumpAndSettle();
      for (final choice in AppThemeChoice.values) {
        final themeCard = find.byKey(Key('settings-theme-${choice.name}'));
        await tester.ensureVisible(themeCard);
        await tester.tap(themeCard);
        await tester.pumpAndSettle();
        expect(theme.choice.value, choice);
        expect(tester.takeException(), isNull);
      }

      await tester.runAsync(() async {
        await settings.setFontScale(1.4);
        await settings.setInterfaceScale(1.4);
      });
      await tester.pumpAndSettle();

      for (final size in const [
        Size(1600, 900),
        Size(1280, 720),
        Size(960, 640),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'renders redesigned CH Play and App Store cards with labeled buttons >= 34px across all themes',
    (tester) async {
      final path = harness.projectDirectory.path;
      harness.controller.chPlayProjects.assignAll([
        ChPlayProject(
          id: 'play-card-check',
          path: path,
          displayName: 'Card Play',
          applicationId: 'com.example.card.play',
          track: 'production',
          hasSavedGooglePlayJson: true,
        ),
      ]);
      harness.controller.appStoreProjects.assignAll([
        AppStoreProject(
          id: 'ios-card-check',
          path: path,
          displayName: 'Card iOS',
          bundleId: 'com.example.card.ios',
          hasSavedP8PrivateKey: true,
        ),
      ]);

      await _pumpHome(tester, harness);
      tester.view.physicalSize = const Size(1440, 960);
      await tester.pumpAndSettle();
      final theme = Get.find<ThemeService>();

      for (final choice in AppThemeChoice.values) {
        await tester.runAsync(() => theme.setChoice(choice));
        await tester.pumpAndSettle();

        final playCard = find.byKey(
          const Key('store-version-chplay-play-card-check'),
        );
        final iosCard = find.byKey(
          const Key('store-version-appstore-ios-card-check'),
        );
        expect(playCard, findsOneWidget);
        expect(iosCard, findsOneWidget);

        for (final label in const ['Làm mới', 'Key', 'Sửa']) {
          final button = find.descendant(
            of: playCard,
            matching: find.widgetWithText(OutlinedButton, label),
          );
          expect(button, findsOneWidget);
          expect(tester.getSize(button).height, greaterThanOrEqualTo(34));
        }

        final releaseButton = find.descendant(
          of: iosCard,
          matching: find.widgetWithText(FilledButton, 'Release'),
        );
        expect(releaseButton, findsOneWidget);
        expect(tester.getSize(releaseButton).height, greaterThanOrEqualTo(34));
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'renders Clay Sáng and Clay Tối 3D inner rims and preview badges cleanly',
    (tester) async {
      await _pumpHome(tester, harness);
      final theme = Get.find<ThemeService>();

      // Console default should not paint ClayInnerRimPainter.
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              (w.painter is ClayInnerRimPainter ||
                  w.foregroundPainter is ClayInnerRimPainter),
        ),
        findsNothing,
      );

      for (final clayChoice in const [
        AppThemeChoice.clayLight,
        AppThemeChoice.clayDark,
      ]) {
        await tester.runAsync(() => theme.setChoice(clayChoice));
        await tester.pumpAndSettle();
        expect(AppCyberTheme.palette.isClay, isTrue);
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is CustomPaint &&
                (w.painter is ClayInnerRimPainter ||
                    w.foregroundPainter is ClayInnerRimPainter),
          ),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
      }

      // Open Settings and verify both Clay 3D preview cards show the 3D badge.
      await tester.tap(find.byKey(const Key('rail-workspace-settings')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings-theme-clayLight')), findsOneWidget);
      expect(find.byKey(const Key('settings-theme-clayDark')), findsOneWidget);
      expect(find.text('3D'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'renders Glass Sáng and Glass Tối frosted BackdropFilter, crystal rims and preview badges cleanly',
    (tester) async {
      await _pumpHome(tester, harness);
      final theme = Get.find<ThemeService>();

      // Console default should not create BackdropFilter or GlassEdgePainter.
      expect(find.byType(BackdropFilter), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              (w.painter is GlassEdgePainter ||
                  w.foregroundPainter is GlassEdgePainter),
        ),
        findsNothing,
      );

      for (final glassChoice in const [
        AppThemeChoice.glassLight,
        AppThemeChoice.glassDark,
      ]) {
        await tester.runAsync(() => theme.setChoice(glassChoice));
        await tester.pumpAndSettle();
        expect(AppCyberTheme.palette.isGlass, isTrue);
        expect(find.byType(BackdropFilter), findsWidgets);
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is CustomPaint &&
                (w.painter is GlassEdgePainter ||
                    w.foregroundPainter is GlassEdgePainter),
          ),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
      }

      // Open Settings and verify both Glass preview cards show the GLASS badge.
      await tester.tap(find.byKey(const Key('rail-workspace-settings')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings-theme-glassLight')), findsOneWidget);
      expect(find.byKey(const Key('settings-theme-glassDark')), findsOneWidget);
      expect(find.text('GLASS'), findsNWidgets(2));

      // Tune glass transparency, gloss and blur live via UI controls.
      final settings = Get.find<AppSettingsService>();
      final ultraClear = find.byKey(const Key('glass-preset-ultra-clear'));
      await tester.ensureVisible(ultraClear);
      await tester.tap(ultraClear);
      await tester.pumpAndSettle();
      expect(settings.glassTransparency.value, closeTo(0.78, 0.001));
      expect(settings.glassGloss.value, closeTo(0.85, 0.001));
      expect(settings.glassBlur.value, closeTo(12, 0.001));
      expect(AppCyberTheme.glassPanelAlpha, closeTo(0.22, 0.001));

      // Select a built-in workspace wallpaper and verify it renders behind shell.
      final auroraPreset = find.byKey(
        const Key('wallpaper-preset-auroraBoreal'),
      );
      await tester.ensureVisible(auroraPreset);
      await tester.tap(auroraPreset);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('workspace-preset-wallpaper-auroraBoreal')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('wallpaper-dim-slider')), findsOneWidget);

      // Apply a custom local wallpaper PNG file and then clear it.
      final wallpaperFile = File(
        '${harness.projectDirectory.path}/custom_bg.png',
      );
      // Minimal valid 1x1 PNG bytes
      wallpaperFile.writeAsBytesSync(const <int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
        0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
        0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
        0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00, 0x00,
        0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
      ]);
      unawaited(settings.setCustomWallpaper(wallpaperFile.path));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('workspace-custom-wallpaper-image')),
        findsOneWidget,
      );

      final clearBtn = find.byKey(const Key('clear-wallpaper-image'));
      await tester.ensureVisible(clearBtn);
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('workspace-custom-wallpaper-image')),
        findsNothing,
      );
      expect(settings.wallpaperPreset.value, WorkspaceWallpaperPreset.none);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'renders luxury PRO badge on Account HUD for Founder Pro and Upgrade pill + Preview banner for Free accounts',
    (tester) async {
      final theme = Get.find<ThemeService>();
      final auth = Get.put(AuthService(sessionStore: harness.controller.store));
      auth.profile.value = CurrentUserProfile(
        uid: 'owner-uid',
        email: 'dattommy@vipmail.com',
        displayName: 'Dat',
        teamId: 'team-1',
        teamName: 'ÉCO TEAM',
        role: TeamRole.admin,
        sessionExpiresAt: DateTime.utc(2030, 1, 1),
      );
      final pro = Get.put(
        await ProSubscriptionService(
          auth: auth,
          theme: theme,
        ).init(),
      );

      await _pumpHome(tester, harness);
      expect(find.byKey(const Key('account-hud-pro-badge')), findsOneWidget);
      expect(find.byKey(const Key('account-hud-upgrade-pro')), findsNothing);
      expect(find.byKey(const Key('pro-preview-banner')), findsNothing);
      expect(tester.takeException(), isNull);

      // Switch to a Free user -> shows Upgrade PRO pill and supports 30s live preview banner
      auth.profile.value = CurrentUserProfile(
        uid: 'free-uid',
        email: 'free@test.invalid',
        displayName: 'Free User',
        teamId: 'team-1',
        teamName: 'FREE TEAM',
        role: TeamRole.dev,
        sessionExpiresAt: DateTime.utc(2030, 1, 1),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('account-hud-pro-badge')), findsNothing);
      expect(find.byKey(const Key('account-hud-upgrade-pro')), findsOneWidget);

      unawaited(pro.startPreview(AppThemeChoice.glassDark));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro-preview-banner')), findsOneWidget);
      expect(theme.choice.value, AppThemeChoice.glassDark);

      await tester.tap(find.byKey(const Key('pro-preview-stop-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro-preview-banner')), findsNothing);
      expect(theme.choice.value, AppThemeChoice.console);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'renders unified themed window chrome on macOS & Windows top bar without overflow',
    (tester) async {
      const chromeChannel = WindowChromeService.defaultChannel;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(chromeChannel, (call) async {
            if (call.method == 'initialize') {
              return <String, Object?>{
                'supported': true,
                'maximized': false,
                'fullScreen': false,
                'focused': true,
              };
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(chromeChannel, null),
      );

      final theme = Get.find<ThemeService>();
      // Test Windows custom caption controls inside _ShellTopBar at 1280x720 and narrow 960x640
      Get.put(
        await WindowChromeService(
          theme: theme,
          platformOverride: WindowChromePlatform.windows,
        ).init(),
      );
      await _pumpHome(tester, harness);
      expect(find.byKey(const Key('window-drag-area')), findsOneWidget);
      expect(find.byKey(const Key('windows-caption-buttons')), findsOneWidget);
      expect(find.byKey(const Key('window-close-btn')), findsOneWidget);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(960, 640);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('window-close-btn')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Switch to macOS custom traffic-light inset on Glass Dark theme
      Get.delete<WindowChromeService>(force: true);
      Get.put(
        await WindowChromeService(
          theme: theme,
          platformOverride: WindowChromePlatform.macOS,
        ).init(),
      );
      await theme.setChoice(AppThemeChoice.glassDark);
      await _pumpHome(tester, harness);
      expect(find.byKey(const Key('windows-caption-buttons')), findsNothing);
      expect(
        tester.getSize(find.byKey(const Key('macos-traffic-light-inset'))).width,
        kMacOsTrafficLightsWidth,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('opens the command palette with Ctrl+K and closes it with Esc', (
    tester,
  ) async {
    await _pumpHome(tester, harness);

    expect(find.byKey(const Key('command-palette')), findsNothing);

    await _pressPaletteShortcut(tester);
    expect(find.byKey(const Key('command-palette')), findsOneWidget);
    expect(find.byKey(const Key('command-palette-query')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('command-palette')), findsNothing);
  });

  testWidgets('opens global settings and scales the home layout', (
    tester,
  ) async {
    await _pumpHome(tester, harness);
    final selectedProject = harness.controller.project.value;
    await tester.tap(find.byKey(const Key('open-app-settings')));
    await tester.pumpAndSettle();
    expect(find.text('Cỡ chữ · 100%'), findsOneWidget);
    expect(find.text('Kích thước giao diện · 100%'), findsOneWidget);
    final increaseInterface = find.byKey(const Key('interface-scale-increase'));
    await tester.ensureVisible(increaseInterface);
    await tester.tap(increaseInterface);
    await tester.pumpAndSettle();
    final settings = Get.find<AppSettingsService>();
    expect(settings.interfaceScale.value, 1.05);
    unawaited(settings.setFontScale(AppSettingsService.maxFontScale));
    unawaited(settings.setInterfaceScale(AppSettingsService.maxInterfaceScale));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Đóng'));
    await tester.pumpAndSettle();
    expect(harness.controller.project.value, selectedProject);
    expect(find.byKey(const Key('open-app-settings')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opens the command palette from the header search bar', (
    tester,
  ) async {
    await _pumpHome(tester, harness);

    await tester.tap(find.byKey(const Key('open-command-palette')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('command-palette')), findsOneWidget);
  });

  testWidgets('filters commands and runs the highlighted one with Enter', (
    tester,
  ) async {
    await _pumpHome(tester, harness);
    final shell = Get.find<AppShellController>();
    expect(shell.optionsTab.value, ShellOptionsTab.release);

    await _pressPaletteShortcut(tester);
    await tester.enterText(
      find.byKey(const Key('command-palette-query')),
      'tuy chon tai nguyen',
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('command-palette-item-goto.options:resources')),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('command-palette')), findsNothing);
    expect(shell.optionsTab.value, ShellOptionsTab.resources);
  });

  testWidgets('matches palette commands typed without diacritics', (
    tester,
  ) async {
    await _pumpHome(tester, harness);

    await _pressPaletteShortcut(tester);
    // "Tài nguyên" typed the way a Vietnamese keyboard-less search actually
    // arrives.
    await tester.enterText(
      find.byKey(const Key('command-palette-query')),
      'tai nguyen',
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('command-palette-item-goto.options:resources')),
      findsOneWidget,
    );
  });

  testWidgets(
    'reaches standalone tools from the activity rail, tools hub and palette',
    (tester) async {
      await _pumpHome(tester, harness);

      // Pinned shortcuts sit on the left Activity Rail.
      expect(find.byKey(const Key('rail-tool-planStudio')), findsOneWidget);
      expect(find.byKey(const Key('rail-tool-bundleCheck')), findsOneWidget);

      await _pressPaletteShortcut(tester);
      await tester.enterText(
        find.byKey(const Key('command-palette-query')),
        'AAB',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('command-palette-item-tool.bundleCheck')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('rail-workspace-tools')));
      await tester.pumpAndSettle();
      expect(
        find.text('Soi chữ ký, env & cài thử AAB'),
        findsOneWidget,
      );
    },
  );

  testWidgets('lists project-scoped Fastlane lanes as commands', (
    tester,
  ) async {
    await _pumpHome(tester, harness);
    harness.controller.project.value = ReleaseProject(
      path: harness.projectDirectory.path,
      scripts: const [],
      fastlaneLanes: const [
        ReleaseFastlaneLane(name: 'deploy_internal', platform: 'android'),
      ],
      hasLegacyDistributionPrompt: true,
      hasPlayReleaseTools: true,
      pubspecVersion: '1.0.0+1',
    );
    await tester.pump();

    await _pressPaletteShortcut(tester);
    await tester.enterText(
      find.byKey(const Key('command-palette-query')),
      'deploy internal',
    );
    await tester.pumpAndSettle();

    expect(find.text('Fastlane: Deploy Internal'), findsOneWidget);
    expect(find.text('fastlane android deploy_internal'), findsOneWidget);
  });

  testWidgets('greys out commands that cannot run and says why', (
    tester,
  ) async {
    await _pumpHome(tester, harness);

    await _pressPaletteShortcut(tester);
    await tester.enterText(
      find.byKey(const Key('command-palette-query')),
      'dung lenh dang chay',
    );
    await tester.pumpAndSettle();

    expect(find.text('Dừng lệnh đang chạy'), findsOneWidget);
    expect(find.text('Không có lệnh nào đang chạy'), findsOneWidget);
  });

  testWidgets('opens on the commands used most recently', (tester) async {
    await _pumpHome(tester, harness);
    final shell = Get.find<AppShellController>();

    await _pressPaletteShortcut(tester);
    await tester.enterText(
      find.byKey(const Key('command-palette-query')),
      'di toi lenh fastlane',
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(shell.flowTab.value, ShellFlowTab.fastlaneCommand);
    expect(shell.recentCommandIds.first, 'goto.flow:fastlaneCommand');
    expect(
      harness.controller.store.recentCommandIds.first,
      'goto.flow:fastlaneCommand',
    );

    // Reopening with an empty query puts it above the entry that normally
    // leads the list.
    await _pressPaletteShortcut(tester);
    final recentTop = tester
        .getTopLeft(
          find.byKey(
            const Key('command-palette-item-goto.flow:fastlaneCommand'),
          ),
        )
        .dy;
    final defaultFirstTop = tester
        .getTopLeft(
          find.byKey(const Key('command-palette-item-project.choose')),
        )
        .dy;
    expect(recentTop, lessThan(defaultFirstTop));
  });

  testWidgets('opens project setup wizard from project summary', (
    tester,
  ) async {
    await _pumpHome(tester, harness);

    await tester.ensureVisible(find.byKey(const Key('project-setup-stores')));
    await tester.tap(find.byKey(const Key('project-setup-stores')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('project-setup-chplay')), findsOneWidget);
    expect(find.byKey(const Key('project-setup-appstore')), findsOneWidget);
    expect(
      find.byKey(const Key('project-setup-clone-android-cicd')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('project-setup-start')), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Bỏ qua'));
    await tester.pumpAndSettle();
  });

  testWidgets('Store Versions shows only stores for the selected project', (
    tester,
  ) async {
    await _pumpHome(tester, harness);
    final otherProjectPath =
        '${harness.projectDirectory.parent.path}${Platform.pathSeparator}'
        'other_release_app';

    harness.controller.chPlayProjects.assignAll([
      ChPlayProject(
        id: 'selected-play',
        path: harness.projectDirectory.path,
        displayName: 'Selected Play',
        applicationId: 'com.example.selected.play',
        track: 'production',
      ),
      ChPlayProject(
        id: 'other-play',
        path: otherProjectPath,
        displayName: 'Other Play',
        applicationId: 'com.example.other.play',
        track: 'internal',
      ),
    ]);
    harness.controller.appStoreProjects.assignAll([
      AppStoreProject(
        id: 'selected-ios',
        path: harness.projectDirectory.path,
        displayName: 'Selected iOS',
        bundleId: 'com.example.selected.ios',
      ),
      AppStoreProject(
        id: 'other-ios',
        path: otherProjectPath,
        displayName: 'Other iOS',
        bundleId: 'com.example.other.ios',
      ),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Thêm CH Play'), findsNothing);
    expect(find.text('Thêm App Store'), findsNothing);
    expect(
      find.byKey(const Key('store-version-chplay-selected-play')),
      findsOneWidget,
    );
    expect(find.text('com.example.selected.play'), findsOneWidget);
    expect(
      find.byKey(const Key('store-version-chplay-other-play')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('store-version-appstore-other-ios')),
      findsNothing,
    );
    expect(find.text('com.example.other.play'), findsNothing);
    expect(find.text('com.example.other.ios'), findsNothing);

    // The cards list scrolls, so the App Store card is built only once the
    // list reaches it.
    await tester.drag(
      find.byKey(const Key('store-version-chplay-selected-play')),
      const Offset(0, -260),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('store-version-appstore-selected-ios')),
      findsOneWidget,
    );
    expect(find.text('com.example.selected.ios'), findsOneWidget);
    expect(
      find.byKey(const Key('store-version-appstore-other-ios')),
      findsNothing,
    );
    expect(find.text('com.example.other.ios'), findsNothing);
  });

  testWidgets('Setup tab scans dependencies and previews install steps', (
    tester,
  ) async {
    await _pumpHome(tester, harness);

    await tester.tap(find.byKey(const Key('options-tab-setup')).hitTestable());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cicd-doctor-check')), findsOneWidget);

    await tester.tap(find.byKey(const Key('cicd-doctor-check')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cicd-check-git')), findsOneWidget);
    expect(find.byKey(const Key('cicd-option-git')), findsOneWidget);
    expect(find.byKey(const Key('cicd-option-jdk')), findsOneWidget);
    expect(find.byKey(const Key('cicd-option-fastlane')), findsOneWidget);
    expect(find.byKey(const Key('cicd-step-install-git')), findsOneWidget);
    expect(find.textContaining('winget install --id Git.Git'), findsOneWidget);
    expect(find.byKey(const Key('cicd-step-install-github-cli')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('cicd-option-github-cli')));
    await tester.tap(find.byKey(const Key('cicd-option-github-cli')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('cicd-step-install-github-cli')),
      findsOneWidget,
    );

    await tester.ensureVisible(find.byKey(const Key('cicd-run-install-git')));
    await tester.tap(find.byKey(const Key('cicd-run-install-git')));
    await tester.pumpAndSettle();
    expect(find.text('Xem trước lệnh'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Chạy'),
      ),
    );
    await tester.pumpAndSettle();

    expect(harness.cicdInstaller.runStepIds, contains('install-git'));
    expect(harness.cicdDoctor.checkCalls, greaterThanOrEqualTo(2));
    expect(find.textContaining('fake install install-git'), findsWidgets);
  });

  testWidgets('opens API tool and sends a request', (tester) async {
    final apiTool = _FakeApiToolService();
    Get.put<ApiToolService>(apiTool);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('api-tool-dialog')), findsOneWidget);
    expect(find.byKey(const Key('api-tool-url')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      'https://example.com/users',
    );

    await _openApiToolTab(tester, 'api-tool-settings-tab');
    expect(find.byKey(const Key('api-tool-timeout-seconds')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('api-tool-timeout-seconds')),
      '120',
    );

    await _openApiToolTab(tester, 'api-tool-headers-tab');
    expect(find.byKey(const Key('api-tool-header-name-0')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('api-tool-header-name-0')),
      'x-test',
    );
    await tester.enterText(
      find.byKey(const Key('api-tool-header-value-0')),
      'demo',
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('api-tool-send')));
    await tester.pumpAndSettle();

    expect(apiTool.requests, hasLength(1));
    expect(apiTool.timeouts.single, const Duration(seconds: 120));
    expect(apiTool.requests.single.url, 'https://example.com/users');
    expect(apiTool.requests.single.enabledHeaders['x-test'], 'demo');
    expect(harness.controller.store.apiToolTimeoutSeconds, 120);
    expect(find.text('200'), findsOneWidget);
    expect(find.textContaining('"ok": true'), findsOneWidget);

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool saves authorization and headers per request', (
    tester,
  ) async {
    final apiTool = _FakeApiToolService();
    Get.put<ApiToolService>(apiTool);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('api-tool-name')),
      'Authorized Demo',
    );
    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      'https://example.com/private',
    );
    await _openApiToolTab(tester, 'api-tool-headers-tab');
    await tester.enterText(
      find.byKey(const Key('api-tool-header-name-0')),
      'X-Request-ID',
    );
    await tester.enterText(
      find.byKey(const Key('api-tool-header-value-0')),
      'request-123',
    );

    await tester.tap(find.byKey(const Key('api-tool-authorization-tab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('api-tool-authorization-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bearer Token').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('api-tool-auth-token')),
      'demo-token',
    );

    await tester.tap(find.byKey(const Key('api-tool-save')));
    await tester.pump(const Duration(milliseconds: 300));

    final saved = harness.controller.store.apiToolRequests.single;
    expect(saved.enabledHeaders['X-Request-ID'], 'request-123');
    expect(saved.authorization.type, ApiToolAuthorizationType.bearer);
    expect(saved.authorization.token, 'demo-token');

    await tester.tap(find.byKey(const Key('api-tool-new')));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Authorized Demo').first);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.byKey(const Key('api-tool-send')));
    await tester.pump(const Duration(milliseconds: 500));

    expect(apiTool.requests, hasLength(1));
    expect(
      apiTool.requests.single.enabledHeaders['X-Request-ID'],
      'request-123',
    );
    expect(
      apiTool.requests.single.enabledHeaders['Authorization'],
      'Bearer demo-token',
    );

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool sends multipart text fields from body tab', (
    tester,
  ) async {
    final apiTool = _FakeApiToolService();
    Get.put<ApiToolService>(apiTool);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      'https://example.com/upload',
    );

    await tester.tap(find.byKey(const Key('api-tool-body-tab')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('api-tool-body-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('form-data').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('api-tool-multipart-name-0')),
      'name',
    );
    await tester.enterText(
      find.byKey(const Key('api-tool-multipart-value-0')),
      'Demo',
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('api-tool-send')));
    await tester.pumpAndSettle();

    expect(apiTool.requests, hasLength(1));
    expect(apiTool.requests.single.bodyMode, ApiToolBodyMode.multipart);
    expect(apiTool.requests.single.multipartFields.single.name, 'name');
    expect(apiTool.requests.single.multipartFields.single.value, 'Demo');

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool sends x-www-form-urlencoded fields', (tester) async {
    final apiTool = _FakeApiToolService();
    Get.put<ApiToolService>(apiTool);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      'https://example.com/token',
    );
    await tester.tap(find.byKey(const Key('api-tool-body-tab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('api-tool-body-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('x-www-form-urlencoded').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('api-tool-urlencoded-name-0')),
      'grant_type',
    );
    await tester.enterText(
      find.byKey(const Key('api-tool-urlencoded-value-0')),
      'client credentials',
    );

    await tester.tap(find.byKey(const Key('api-tool-send')));
    await tester.pump(const Duration(milliseconds: 500));

    expect(apiTool.requests, hasLength(1));
    expect(apiTool.requests.single.bodyMode, ApiToolBodyMode.urlEncoded);
    expect(apiTool.requests.single.urlEncodedFields.single.name, 'grant_type');
    expect(
      apiTool.requests.single.urlEncodedFields.single.value,
      'client credentials',
    );

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'API tool runs a confirmed Quick Request with active environment',
    (tester) async {
      final apiTool = _FakeApiToolService();
      Get.put<ApiToolService>(apiTool);
      final now = DateTime(2026, 8, 17);
      await harness.controller.store.saveApiToolCollections([
        ApiToolCollectionRoot(
          id: 'collection-quick',
          name: 'Sandbox',
          activeEnvironmentId: 'environment-quick',
          environments: [
            ApiToolEnvironment(
              id: 'environment-quick',
              name: 'Ở máy',
              variables: const [
                ApiToolEnvironmentVariable(
                  id: 'variable-url',
                  name: 'BASE_URL',
                  value: 'https://sandbox.example.com',
                ),
                ApiToolEnvironmentVariable(
                  id: 'variable-token',
                  name: 'TOKEN',
                  value: 'quick-secret',
                ),
              ],
              updatedAt: now,
            ),
          ],
          updatedAt: now,
        ),
      ]);
      await harness.controller.store.saveApiToolQuickRequests([
        ApiToolQuickRequest(
          id: 'quick-reset',
          name: 'Reset sandbox',
          collectionId: 'collection-quick',
          request: ApiToolRequest(
            id: 'quick-reset',
            name: 'Reset sandbox',
            method: ApiToolMethod.post,
            url: '{{BASE_URL}}/reset',
            collectionId: 'collection-quick',
            authorization: const ApiToolAuthorization(
              type: ApiToolAuthorizationType.bearer,
              token: '{{TOKEN}}',
            ),
            updatedAt: now,
          ),
          requiresConfirmation: true,
          updatedAt: now,
        ),
      ]);
      await _pumpHome(tester, harness);

      await _openAutomationMenuItem(tester, 'API Tool');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('api-tool-quick-requests-tab')));
      await tester.pumpAndSettle();
      expect(find.text('Reset sandbox'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('api-tool-run-quick-request-quick-reset')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('api-tool-confirm-run-quick-request')),
        findsOneWidget,
      );
      expect(apiTool.requests, isEmpty);

      await tester.tap(
        find.byKey(const Key('api-tool-confirm-run-quick-request')),
      );
      await tester.pump(const Duration(milliseconds: 500));

      expect(apiTool.requests, hasLength(1));
      expect(apiTool.requests.single.url, 'https://sandbox.example.com/reset');
      expect(
        apiTool.requests.single.enabledHeaders['Authorization'],
        'Bearer quick-secret',
      );
      expect(harness.controller.store.apiToolHistory, hasLength(1));

      await tester.tap(find.byKey(const Key('close-api-tool')));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'API tool creates, edits, duplicates, and deletes Quick Requests',
    (tester) async {
      Get.put<ApiToolService>(_FakeApiToolService());
      await _pumpHome(tester, harness);

      await _openAutomationMenuItem(tester, 'API Tool');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('api-tool-quick-requests-tab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('api-tool-new-quick-request')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('api-tool-quick-name')),
        'Health check',
      );
      await tester.enterText(
        find.byKey(const Key('api-tool-quick-url')),
        'https://example.com/health',
      );
      await tester.tap(find.byKey(const Key('api-tool-save-quick-request')));
      await tester.pump(const Duration(milliseconds: 400));

      expect(harness.controller.store.apiToolQuickRequests, hasLength(1));
      final quickId = harness.controller.store.apiToolQuickRequests.single.id;

      await tester.tap(find.byKey(Key('api-tool-quick-request-menu-$quickId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sửa').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('api-tool-quick-name')),
        'Health check updated',
      );
      await tester.tap(find.byKey(const Key('api-tool-save-quick-request')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        harness.controller.store.apiToolQuickRequests.single.name,
        'Health check updated',
      );

      await tester.tap(find.byKey(Key('api-tool-quick-request-menu-$quickId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nhân bản').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('api-tool-save-quick-request')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(harness.controller.store.apiToolQuickRequests, hasLength(2));

      await tester.tap(find.byTooltip('Quản lý Quick Request').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Xoá').last);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('api-tool-confirm-delete-quick-request')),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(harness.controller.store.apiToolQuickRequests, hasLength(1));

      await tester.tap(find.byKey(const Key('close-api-tool')));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('API tool copies the current draft into a Quick Request', (
    tester,
  ) async {
    Get.put<ApiToolService>(_FakeApiToolService());
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('api-tool-name')),
      'Current draft',
    );
    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      'https://example.com/call-now',
    );
    await _openApiToolTab(tester, 'api-tool-headers-tab');
    await tester.enterText(
      find.byKey(const Key('api-tool-header-name-0')),
      'X-Source',
    );
    await tester.enterText(
      find.byKey(const Key('api-tool-header-value-0')),
      'quick-copy',
    );
    await tester.tap(find.byKey(const Key('api-tool-quick-requests-tab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('api-tool-copy-to-quick-request')));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<TextField>(find.byKey(const Key('api-tool-quick-name')))
          .controller
          ?.text,
      'Current draft',
    );
    await tester.tap(find.byKey(const Key('api-tool-save-quick-request')));
    await tester.pump(const Duration(milliseconds: 400));

    final saved = harness.controller.store.apiToolQuickRequests.single;
    expect(saved.request.url, 'https://example.com/call-now');
    expect(saved.request.enabledHeaders['X-Source'], 'quick-copy');

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool blocks Quick Requests with missing variables', (
    tester,
  ) async {
    final apiTool = _FakeApiToolService();
    Get.put<ApiToolService>(apiTool);
    final now = DateTime(2026, 8, 17);
    await harness.controller.store.saveApiToolCollections([
      ApiToolCollectionRoot(
        id: 'collection-missing-variable',
        name: 'Missing variable',
        updatedAt: now,
      ),
    ]);
    await harness.controller.store.saveApiToolQuickRequests([
      ApiToolQuickRequest(
        id: 'quick-missing-variable',
        name: 'Broken quick call',
        collectionId: 'collection-missing-variable',
        request: ApiToolRequest(
          id: 'quick-missing-variable',
          name: 'Broken quick call',
          method: ApiToolMethod.post,
          url: 'https://example.com/reset',
          collectionId: 'collection-missing-variable',
          headers: const [
            ApiToolHeader(
              id: 'missing-header',
              name: 'X-Token',
              value: '{{MISSING_TOKEN}}',
            ),
          ],
          updatedAt: now,
        ),
        updatedAt: now,
      ),
    ]);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('api-tool-quick-requests-tab')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(
        const Key('api-tool-run-quick-request-quick-missing-variable'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(apiTool.requests, isEmpty);
    expect(find.textContaining('MISSING_TOKEN'), findsOneWidget);

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool saves requests inside nested collection folders', (
    tester,
  ) async {
    Get.put<ApiToolService>(_FakeApiToolService());
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    await _openApiToolMenu(tester, 'api-tool-new-menu');
    await tester.tap(find.byKey(const Key('api-tool-add-collection')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Tên collection'),
      'CRM',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Tạo'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    await _openApiToolMenu(tester, 'api-tool-new-menu');
    await tester.tap(find.byKey(const Key('api-tool-add-folder')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Tên folder'),
      'Auth',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Tạo'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    await _openApiToolMenu(tester, 'api-tool-new-menu');
    await tester.tap(find.byKey(const Key('api-tool-add-subfolder')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Tên folder'),
      'OAuth',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Tạo'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(
      find.byKey(const Key('api-tool-name')),
      'Token Request',
    );
    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      'https://example.com/token',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('api-tool-save')));
    await tester.pump(const Duration(milliseconds: 300));

    final folders = harness.controller.store.apiToolFolders;
    final request = harness.controller.store.apiToolRequests.singleWhere(
      (entry) => entry.name == 'Token Request',
    );
    final oauthFolder = folders.singleWhere((entry) => entry.name == 'OAuth');
    expect(
      harness.controller.store.apiToolCollections.map((entry) => entry.name),
      contains('CRM'),
    );
    expect(folders, hasLength(2));
    expect(oauthFolder.parentFolderId, isNotEmpty);
    expect(request.folderId, oauthFolder.id);
    // 'Auth' is also the request workbench tab label, so scope to the tree.
    expect(
      find.descendant(
        of: find.byKey(const Key('api-tool-collection-list')),
        matching: find.text('Auth'),
      ),
      findsOneWidget,
    );
    expect(find.text('OAuth'), findsOneWidget);

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool groups collection actions behind New and overflow', (
    tester,
  ) async {
    Get.put<ApiToolService>(_FakeApiToolService());
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    final toolbar = find.byKey(const Key('api-tool-collection-toolbar'));
    final toolbarRect = tester.getRect(toolbar);
    for (final key in const ['api-tool-new-menu', 'api-tool-more-menu']) {
      final trigger = find.byKey(Key(key));
      expect(trigger, findsOneWidget);
      final triggerRect = tester.getRect(trigger);
      expect(triggerRect.left, greaterThanOrEqualTo(toolbarRect.left));
      expect(triggerRect.right, lessThanOrEqualTo(toolbarRect.right));
    }

    await _openApiToolMenu(tester, 'api-tool-new-menu');
    for (final key in const [
      'api-tool-new-request',
      'api-tool-add-folder',
      'api-tool-add-subfolder',
      'api-tool-add-collection',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await _openApiToolMenu(tester, 'api-tool-more-menu');
    for (final key in const [
      'api-tool-environments',
      'api-tool-import-postman',
      'api-tool-import-postman-environment',
      'api-tool-delete-collection',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool reveals requests only after expanding their branch', (
    tester,
  ) async {
    Get.put<ApiToolService>(_FakeApiToolService());
    final now = DateTime(2026, 8, 17);
    await harness.controller.store.saveApiToolCollections([
      ApiToolCollectionRoot(
        id: 'collection-tree',
        name: 'Tree API',
        updatedAt: now,
      ),
    ]);
    await harness.controller.store.saveApiToolFolders([
      ApiToolCollectionFolder(
        id: 'folder-users',
        collectionId: 'collection-tree',
        name: 'Users',
        updatedAt: now,
      ),
    ]);
    await harness.controller.store.saveApiToolRequests([
      ApiToolRequest(
        id: 'request-root',
        name: 'Health Check',
        method: ApiToolMethod.get,
        url: 'https://example.com/health',
        collectionId: 'collection-tree',
        updatedAt: now,
      ),
      ApiToolRequest(
        id: 'request-users',
        name: 'List Users',
        method: ApiToolMethod.get,
        url: 'https://example.com/users',
        collectionId: 'collection-tree',
        folderId: 'folder-users',
        updatedAt: now,
      ),
    ]);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    final collection = find.byKey(
      const Key('api-tool-root-folder-collection-tree'),
    );
    const folderKey = Key('api-tool-folder-folder-users');
    const rootRequestKey = Key('api-tool-collection-request-root');
    const folderRequestKey = Key('api-tool-collection-request-users');
    expect(collection, findsOneWidget);
    expect(find.byKey(folderKey), findsNothing);
    expect(find.byKey(rootRequestKey), findsNothing);
    expect(find.byKey(folderRequestKey), findsNothing);

    await tester.tap(collection);
    await tester.pumpAndSettle();
    expect(find.byKey(folderKey), findsOneWidget);
    expect(find.byKey(rootRequestKey), findsOneWidget);
    expect(find.byKey(folderRequestKey), findsNothing);

    await tester.tap(find.byKey(folderKey));
    await tester.pumpAndSettle();
    expect(find.byKey(folderRequestKey), findsOneWidget);

    await tester.tap(find.byKey(folderKey));
    await tester.pumpAndSettle();
    expect(find.byKey(folderRequestKey), findsNothing);

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool deletes a collection and all linked data', (
    tester,
  ) async {
    Get.put<ApiToolService>(_FakeApiToolService());
    final now = DateTime(2026, 8, 17);
    await harness.controller.store.saveApiToolCollections([
      ApiToolCollectionRoot(
        id: 'collection-delete',
        name: 'Temporary API',
        updatedAt: now,
      ),
    ]);
    await harness.controller.store.saveApiToolFolders([
      ApiToolCollectionFolder(
        id: 'folder-delete',
        collectionId: 'collection-delete',
        name: 'Temporary Folder',
        updatedAt: now,
      ),
    ]);
    await harness.controller.store.saveApiToolRequests([
      ApiToolRequest(
        id: 'request-delete',
        name: 'Temporary Request',
        method: ApiToolMethod.get,
        url: 'https://example.com/temporary',
        collectionId: 'collection-delete',
        folderId: 'folder-delete',
        updatedAt: now,
      ),
    ]);
    await harness.controller.store.saveApiToolQuickRequests([
      ApiToolQuickRequest(
        id: 'quick-delete',
        name: 'Temporary Reset',
        collectionId: 'collection-delete',
        request: ApiToolRequest(
          id: 'quick-delete',
          name: 'Temporary Reset',
          method: ApiToolMethod.post,
          url: 'https://example.com/reset',
          collectionId: 'collection-delete',
          updatedAt: now,
        ),
        updatedAt: now,
      ),
    ]);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();
    await _openApiToolMenu(tester, 'api-tool-more-menu');
    await tester.tap(find.byKey(const Key('api-tool-delete-collection')));
    await tester.pumpAndSettle();

    expect(find.text('Xoá collection?'), findsOneWidget);
    expect(
      find.textContaining(
        '1 folder, 1 request đã lưu và 1 Quick Request sẽ bị xoá',
      ),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const Key('api-tool-confirm-delete-collection')),
    );
    await tester.pumpAndSettle();

    expect(
      harness.controller.store.apiToolCollections.single.displayName,
      'Collection mặc định',
    );
    expect(harness.controller.store.apiToolFolders, isEmpty);
    expect(harness.controller.store.apiToolRequests, isEmpty);
    expect(harness.controller.store.apiToolQuickRequests, isEmpty);
    expect(
      find.textContaining('Đã xoá collection "Temporary API"'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool applies active collection environment variables', (
    tester,
  ) async {
    final apiTool = _FakeApiToolService();
    Get.put<ApiToolService>(apiTool);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    await _openApiToolMenu(tester, 'api-tool-more-menu');
    await tester.tap(find.byKey(const Key('api-tool-environments')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('api-tool-add-environment')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('api-tool-environment-name')),
      'Ở máy',
    );
    await tester.enterText(
      find.byKey(const Key('api-tool-env-var-name-0')),
      'BASE_URL',
    );
    await tester.enterText(
      find.byKey(const Key('api-tool-env-var-value-0')),
      'https://local.example.com',
    );
    await tester.tap(find.byKey(const Key('api-tool-save-environments')));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      '{{BASE_URL}}/users',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('api-tool-send')));
    await tester.pumpAndSettle();

    expect(apiTool.requests, hasLength(1));
    expect(apiTool.requests.single.url, 'https://local.example.com/users');
    expect(
      harness
          .controller
          .store
          .apiToolCollections
          .single
          .activeEnvironment
          ?.enabledVariables['BASE_URL'],
      'https://local.example.com',
    );

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool drags environment tokens into request fields', (
    tester,
  ) async {
    final apiTool = _FakeApiToolService();
    Get.put<ApiToolService>(apiTool);
    final now = DateTime.now();
    await harness.controller.store.saveApiToolCollections([
      ApiToolCollectionRoot(
        id: 'collection-1',
        name: 'CRM',
        activeEnvironmentId: 'env-1',
        environments: [
          ApiToolEnvironment(
            id: 'env-1',
            name: 'Ở máy',
            updatedAt: now,
            variables: const [
              ApiToolEnvironmentVariable(
                id: 'var-base-url',
                name: 'Base Url',
                value: 'https://local.example.com',
              ),
              ApiToolEnvironmentVariable(
                id: 'var-token',
                name: 'TOKEN',
                value: 'Bearer demo-token',
              ),
              ApiToolEnvironmentVariable(
                id: 'var-user-id',
                name: 'USER_ID',
                value: '42',
              ),
            ],
          ),
        ],
        updatedAt: now,
      ),
    ]);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    await _dragEnvToken(tester, 'Base Url', const Key('api-tool-url'));
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('api-tool-url')))
          .controller
          ?.text,
      '{{Base Url}}',
    );
    final urlHighlight = _highlightSpanForText(
      tester,
      const Key('api-tool-url'),
      '{{Base Url}}',
    );
    expect(urlHighlight?.style?.backgroundColor, isNotNull);
    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      '{{Base Url}}/users',
    );
    await _openApiToolTab(tester, 'api-tool-headers-tab');
    await tester.enterText(
      find.byKey(const Key('api-tool-header-name-0')),
      'authorization',
    );
    await _dragEnvToken(tester, 'TOKEN', const Key('api-tool-header-value-0'));
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('api-tool-header-value-0')))
          .controller
          ?.text,
      '{{TOKEN}}',
    );

    await tester.tap(find.byKey(const Key('api-tool-body-tab')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('api-tool-body-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('form-data').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('api-tool-multipart-name-0')),
      'user_id',
    );
    await _dragEnvToken(
      tester,
      'USER_ID',
      const Key('api-tool-multipart-value-0'),
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const Key('api-tool-multipart-value-0')),
          )
          .controller
          ?.text,
      '{{USER_ID}}',
    );

    await tester.tap(find.byKey(const Key('api-tool-send')));
    await tester.pumpAndSettle();

    expect(apiTool.requests, hasLength(1));
    expect(apiTool.requests.single.url, 'https://local.example.com/users');
    expect(
      apiTool.requests.single.enabledHeaders['authorization'],
      'Bearer demo-token',
    );
    expect(apiTool.requests.single.bodyMode, ApiToolBodyMode.multipart);
    expect(apiTool.requests.single.multipartFields.single.value, '42');

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool reports URL environment problems before sending', (
    tester,
  ) async {
    final apiTool = _FakeApiToolService();
    Get.put<ApiToolService>(apiTool);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      '{{Base Url}}/users',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('api-tool-send')));
    await tester.pumpAndSettle();

    expect(apiTool.requests, isEmpty);
    expect(
      find.textContaining('Thiếu biến môi trường: Base Url.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();

    final now = DateTime.now();
    await harness.controller.store.saveApiToolCollections([
      ApiToolCollectionRoot(
        id: 'collection-1',
        name: 'CRM',
        activeEnvironmentId: 'env-1',
        environments: [
          ApiToolEnvironment(
            id: 'env-1',
            name: 'Ở máy',
            updatedAt: now,
            variables: const [
              ApiToolEnvironmentVariable(
                id: 'var-base-url',
                name: 'Base Url',
                value: 'local.example.com',
              ),
            ],
          ),
        ],
        updatedAt: now,
      ),
    ]);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      '{{Base Url}}/users',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('api-tool-send')));
    await tester.pumpAndSettle();

    expect(apiTool.requests, isEmpty);
    expect(
      find.textContaining(
        'URL sau khi thay biến phải là http hoặc https hợp lệ.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('saves, reloads, records history, and deletes API requests', (
    tester,
  ) async {
    Get.put<ApiToolService>(_FakeApiToolService());
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('api-tool-name')),
      'Saved Demo',
    );
    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      'https://example.com/saved',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('api-tool-save')));
    await tester.pump(const Duration(milliseconds: 250));

    expect(harness.controller.store.apiToolRequests, hasLength(1));
    expect(find.text('Saved Demo'), findsWidgets);

    await tester.tap(find.byKey(const Key('api-tool-new')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('api-tool-url')))
          .controller
          ?.text,
      isEmpty,
    );

    await tester.tap(find.text('Saved Demo').first);
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('api-tool-url')))
          .controller
          ?.text,
      'https://example.com/saved',
    );

    await tester.tap(find.byKey(const Key('api-tool-send')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(harness.controller.store.apiToolHistory, hasLength(1));

    await tester.tap(find.byKey(const Key('api-tool-history-tab')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    final historyTile = find.descendant(
      of: find.byKey(const Key('api-tool-history-list')),
      matching: find.text('Saved Demo'),
    );
    expect(historyTile, findsOneWidget);
    await tester.tap(historyTile);
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('api-tool-url')))
          .controller
          ?.text,
      'https://example.com/saved',
    );

    await tester.tap(find.byKey(const Key('api-tool-delete')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(harness.controller.store.apiToolRequests, isEmpty);

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool filters saved requests from the sidebar search', (
    tester,
  ) async {
    Get.put<ApiToolService>(_FakeApiToolService());
    final now = DateTime(2026, 8, 10);
    await harness.controller.store.saveApiToolCollections([
      ApiToolCollectionRoot(
        id: 'collection-1',
        name: 'Collection mặc định',
        updatedAt: now,
      ),
    ]);
    await harness.controller.store.saveApiToolRequests([
      ApiToolRequest(
        id: 'request-alpha',
        name: 'Alpha Login',
        method: ApiToolMethod.post,
        url: 'https://example.com/auth/login',
        collectionId: 'collection-1',
        updatedAt: now,
      ),
      ApiToolRequest(
        id: 'request-billing',
        name: 'Billing Status',
        method: ApiToolMethod.get,
        url: 'https://example.com/billing/status',
        collectionId: 'collection-1',
        updatedAt: now.subtract(const Duration(minutes: 1)),
      ),
    ]);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('api-tool-root-folder-collection-1')),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('api-tool-request-search')), findsOneWidget);
    expect(find.text('Alpha Login'), findsOneWidget);
    expect(find.text('Billing Status'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('api-tool-request-search')),
      'billing',
    );
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Billing Status'), findsOneWidget);
    expect(find.text('Alpha Login'), findsNothing);

    await tester.tap(find.byKey(const Key('api-tool-clear-request-search')));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Alpha Login'), findsOneWidget);
    expect(find.text('Billing Status'), findsOneWidget);

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool keeps the Params tab in sync with the URL', (
    tester,
  ) async {
    final apiTool = _FakeApiToolService();
    Get.put<ApiToolService>(apiTool);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    // URL -> rows.
    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      'https://example.com/users?page=2&role=admin',
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('api-tool-param-name-0')))
          .controller
          ?.text,
      'page',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('api-tool-param-value-1')))
          .controller
          ?.text,
      'admin',
    );

    // Rows -> URL.
    await tester.enterText(
      find.byKey(const Key('api-tool-param-value-0')),
      '7',
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('api-tool-url')))
          .controller
          ?.text,
      'https://example.com/users?page=7&role=admin',
    );

    await tester.tap(find.byKey(const Key('api-tool-send')));
    await tester.pumpAndSettle();
    expect(
      apiTool.requests.single.url,
      'https://example.com/users?page=7&role=admin',
    );

    // A separator typed into a value re-splits the query; must not throw even
    // though the focused row's controller gets rebuilt underneath.
    await tester.enterText(
      find.byKey(const Key('api-tool-param-value-1')),
      'admin&extra=1',
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('api-tool-param-name-2')))
          .controller
          ?.text,
      'extra',
    );

    await tester.tap(find.byKey(const Key('api-tool-clear-params')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('api-tool-url')))
          .controller
          ?.text,
      'https://example.com/users',
    );

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool beautifies the raw body and copies it as cURL', (
    tester,
  ) async {
    Get.put<ApiToolService>(_FakeApiToolService());
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      'https://example.com/users',
    );
    await _openApiToolTab(tester, 'api-tool-headers-tab');
    await tester.enterText(
      find.byKey(const Key('api-tool-header-name-0')),
      'content-type',
    );
    await tester.enterText(
      find.byKey(const Key('api-tool-header-value-0')),
      'application/json',
    );
    await _openApiToolTab(tester, 'api-tool-body-tab');
    await tester.enterText(
      find.byKey(const Key('api-tool-body')),
      '{"name":"Demo","tags":[1,2]}',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('api-tool-beautify-json')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('api-tool-body')))
          .controller
          ?.text,
      '{\n  "name": "Demo",\n  "tags": [\n    1,\n    2\n  ]\n}',
    );

    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText =
                (call.arguments as Map<Object?, Object?>)['text'] as String?;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    debugPrint(
      'DBG view=${TestWidgetsFlutterBinding.instance.platformDispatcher.views.first.physicalSize} '
      'dialog=${tester.getRect(find.byKey(const Key('api-tool-dialog')))} '
      'btn=${tester.getRect(find.byKey(const Key('api-tool-copy-curl')))}',
    );
    await tester.tap(find.byKey(const Key('api-tool-copy-curl')));
    await tester.pumpAndSettle();
    expect(copiedText, contains("curl -X GET 'https://example.com/users'"));
    expect(copiedText, contains("-H 'content-type: application/json'"));
    expect(copiedText, contains('--data-raw'));

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool sends with the keyboard shortcut', (tester) async {
    final apiTool = _FakeApiToolService();
    Get.put<ApiToolService>(apiTool);
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      'https://example.com/shortcut',
    );
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(apiTool.requests, hasLength(1));
    expect(apiTool.requests.single.url, 'https://example.com/shortcut');

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool response inspector splits payload across tabs', (
    tester,
  ) async {
    Get.put<ApiToolService>(_FakeApiToolService());
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      'https://example.com/users',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('api-tool-send')));
    await tester.pumpAndSettle();

    // Hero keeps the status code and reason phrase as separate glances.
    expect(find.text('200'), findsOneWidget);
    expect(find.text('OK'), findsOneWidget);
    expect(find.textContaining('B'), findsWidgets);
    expect(find.byKey(const Key('api-tool-response-body')), findsOneWidget);

    await tester.tap(find.byKey(const Key('api-tool-response-headers-tab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('api-tool-response-headers')), findsOneWidget);
    expect(find.text('content-type'), findsOneWidget);

    await tester.tap(find.byKey(const Key('api-tool-response-request-tab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('api-tool-sent-request-line')), findsOneWidget);
    expect(find.textContaining('GET https://example.com/users'), findsWidgets);

    await tester.tap(find.byKey(const Key('api-tool-expand-response')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('api-tool-response-focus')), findsOneWidget);
    await tester.tap(find.byKey(const Key('api-tool-close-response-focus')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool lays out without overflow across window sizes', (
    tester,
  ) async {
    Get.put<ApiToolService>(_FakeApiToolService());
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;

    for (final size in const [
      Size(1600, 900),
      Size(1280, 720),
      Size(1000, 700),
      Size(880, 640),
    ]) {
      view.physicalSize = size;
      await _pumpHome(tester, harness);
      await tester.pumpAndSettle();
      await _openAutomationMenuItem(tester, 'API Tool');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('api-tool-dialog')),
        findsOneWidget,
        reason: 'dialog should render at $size',
      );

      for (final tab in const [
        'api-tool-params-tab',
        'api-tool-headers-tab',
        'api-tool-authorization-tab',
        'api-tool-body-tab',
        'api-tool-settings-tab',
      ]) {
        await _openApiToolTab(tester, tab);
      }

      await tester.tap(find.byKey(const Key('close-api-tool')));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('API tool resizes its panels from the splitters', (tester) async {
    Get.put<ApiToolService>(_FakeApiToolService());
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    // Send once so the response panel has measurable content.
    await tester.enterText(
      find.byKey(const Key('api-tool-url')),
      'https://example.com/users',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('api-tool-send')));
    await tester.pumpAndSettle();

    double widthOf(Key key) => tester.getSize(find.byKey(key)).width;
    const sidebarKey = Key('api-tool-sidebar');
    const requestKey = Key('api-tool-name');
    const responseKey = Key('api-tool-response-body');

    // Two horizontal splitters: sidebar | workbench | response.
    final sidebarSplitter = find.byKey(const Key('api-tool-sidebar-splitter'));
    final workspaceSplitter = find.byKey(
      const Key('api-tool-workspace-splitter'),
    );
    expect(sidebarSplitter, findsOneWidget);
    expect(workspaceSplitter, findsOneWidget);

    final sidebarBefore = widthOf(sidebarKey);
    final requestBefore = widthOf(requestKey);
    final responseBefore = widthOf(responseKey);

    // Widen the sidebar; the workbench gives up the space.
    await tester.drag(sidebarSplitter, const Offset(80, 0));
    await tester.pumpAndSettle();
    expect(widthOf(sidebarKey), greaterThan(sidebarBefore + 60));
    expect(widthOf(requestKey), lessThan(requestBefore));

    // Drag it back and the sidebar returns to where it started.
    await tester.drag(sidebarSplitter, const Offset(-80, 0));
    await tester.pumpAndSettle();
    expect(widthOf(sidebarKey), closeTo(sidebarBefore, 1));

    // Give the response panel room at the request panel's expense.
    await tester.drag(workspaceSplitter, const Offset(-70, 0));
    await tester.pumpAndSettle();
    expect(widthOf(requestKey), lessThan(requestBefore - 50));
    expect(widthOf(responseKey), greaterThan(responseBefore + 50));

    // A drag far past the minimum stops at it rather than collapsing a panel.
    await tester.drag(workspaceSplitter, const Offset(-4000, 0));
    await tester.pumpAndSettle();
    expect(widthOf(requestKey), greaterThan(200));

    // Restore the shared layout so later tests start from the default split.
    await tester.drag(workspaceSplitter, const Offset(4000, 0));
    await tester.pumpAndSettle();
    await tester.drag(
      workspaceSplitter,
      Offset(requestBefore - widthOf(requestKey), 0),
    );
    await tester.pumpAndSettle();
    expect(widthOf(requestKey), closeTo(requestBefore, 1));

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('API tool stacks resizable panels on a narrow window', (
    tester,
  ) async {
    Get.put<ApiToolService>(_FakeApiToolService());
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(880, 1100);
    await _pumpHome(tester, harness);
    await tester.pumpAndSettle();
    await _openAutomationMenuItem(tester, 'API Tool');
    await tester.pumpAndSettle();

    final sidebarSplitter = find.byKey(const Key('api-tool-sidebar-splitter'));
    expect(sidebarSplitter, findsOneWidget);
    expect(
      find.byKey(const Key('api-tool-workspace-splitter')),
      findsOneWidget,
    );

    double heightOf(Key key) => tester.getSize(find.byKey(key)).height;
    const sidebarKey = Key('api-tool-sidebar');
    final sidebarBefore = heightOf(sidebarKey);

    await tester.drag(sidebarSplitter, const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(heightOf(sidebarKey), greaterThan(sidebarBefore + 40));

    await tester.drag(sidebarSplitter, const Offset(0, -60));
    await tester.pumpAndSettle();
    expect(heightOf(sidebarKey), closeTo(sidebarBefore, 1));

    await tester.tap(find.byKey(const Key('close-api-tool')));
    await tester.pumpAndSettle();
  });

  testWidgets('opens the responsive release workflow preflight popup', (
    tester,
  ) async {
    await _pumpHome(tester, harness);

    expect(find.byKey(const Key('run-release-workflow')), findsOneWidget);
    await tester.tap(find.byKey(const Key('run-release-workflow')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('release-workflow-dialog')), findsOneWidget);
    expect(find.byKey(const Key('release-track-selector')), findsOneWidget);
    expect(find.text('Chuẩn bị release'), findsOneWidget);
    expect(find.text('Track CH Play'), findsOneWidget);
    expect(find.byKey(const Key('review-release-workflow')), findsOneWidget);

    expect(find.byKey(const Key('release-version-mode')), findsOneWidget);
    expect(find.byKey(const Key('release-version-name')), findsNothing);
    await tester.tap(find.text('TỰ NHẬP'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('release-version-name')))
          .controller!
          .text,
      '1.0.0',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('release-version-code')))
          .controller!
          .text,
      '1',
    );

    await tester.tap(find.byKey(const Key('hide-release-workflow')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('release-workflow-dialog')), findsNothing);

    await tester.tap(find.byKey(const Key('run-release-workflow')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('release-workflow-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('hide-release-workflow')));
    await tester.pumpAndSettle();
  });

  testWidgets('requires explicit confirmation for production releases', (
    tester,
  ) async {
    await _pumpHome(tester, harness);
    await tester.tap(find.byKey(const Key('run-release-workflow')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('PRODUCTION'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('production-release-confirmation')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('review-release-workflow')),
          )
          .onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const Key('production-release-confirmation')));
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('review-release-workflow')),
          )
          .onPressed,
      isNotNull,
    );

    await tester.tap(find.byKey(const Key('hide-release-workflow')));
    await tester.pumpAndSettle();
  });

  testWidgets('honors reduced motion while a release step is active', (
    tester,
  ) async {
    final now = DateTime(2026, 7, 27, 10);
    harness.controller.releaseWorkflow.currentRun.value = ReleaseWorkflowRun(
      id: 'reduced-motion-release',
      projectPath: harness.projectDirectory.path,
      projectName: 'Demo App',
      track: 'internal',
      currentBranch: 'main',
      currentVersion: '1.0.0+1',
      proposedVersion: '1.0.1+2',
      changedFiles: const [],
      supportsSplitBuildDeploy: true,
      steps: [
        ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.build,
          label: 'Build AAB',
          status: ReleaseStepStatus.running,
          startedAt: now,
        ),
      ],
      createdAt: now,
      startedAt: now,
    );
    await _pumpHome(tester, harness, reduceMotion: true);

    await tester.tap(find.byKey(const Key('run-release-workflow')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('release-workflow-dialog')), findsOneWidget);
    expect(find.text('RUNNING'), findsWidgets);
    expect(
      MediaQuery.of(
        tester.element(find.text('RUNNING').first),
      ).disableAnimations,
      isTrue,
    );
    final motionFinder = find.byKey(
      const Key('release-workflow-step-motion-build'),
    );
    final before = tester
        .widget<Transform>(motionFinder)
        .transform
        .storage
        .toList();
    await tester.pump(const Duration(milliseconds: 500));
    final after = tester
        .widget<Transform>(motionFinder)
        .transform
        .storage
        .toList();
    expect(after, before);

    await tester.tap(find.byKey(const Key('hide-release-workflow')));
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('renders desktop monitor with log tabs and hidden running run', (
    tester,
  ) async {
    final now = DateTime(2026, 7, 27, 10);
    harness.controller.releaseWorkflow.currentRun.value = ReleaseWorkflowRun(
      id: 'desktop-monitor-release',
      projectPath: harness.projectDirectory.path,
      projectName: 'Demo App',
      track: 'beta',
      currentBranch: 'main',
      currentVersion: '1.0.0+1',
      proposedVersion: '1.0.1+2',
      changedFiles: const ['pubspec.yaml'],
      supportsSplitBuildDeploy: true,
      steps: [
        ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.preflight,
          label: 'Preflight',
          status: ReleaseStepStatus.succeeded,
          startedAt: now,
          finishedAt: now,
          logLines: const ['Preflight ok.'],
        ),
        ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.build,
          label: 'Build AAB',
          status: ReleaseStepStatus.running,
          startedAt: now,
        ),
        const ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.deploy,
          label: 'Deploy',
        ),
      ],
      createdAt: now,
      startedAt: now,
    );
    harness.controller.runner.logLines.assignAll(['Building release AAB...']);
    await _pumpHome(tester, harness, reduceMotion: true);

    await tester.tap(find.byKey(const Key('run-release-workflow')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.byKey(const Key('release-workflow-timeline-horizontal')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('release-log-view-toggle')), findsOneWidget);
    expect(find.text('RUNNING'), findsWidgets);
    expect(find.byKey(const Key('stop-release-workflow')), findsOneWidget);
    expect(find.text('Building release AAB...'), findsWidgets);

    await tester.tap(find.text('Tất cả'));
    await tester.pump();
    expect(find.text('Toàn bộ log'), findsOneWidget);
    expect(find.textContaining('Preflight ok.'), findsOneWidget);

    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText =
                (call.arguments as Map<Object?, Object?>)['text'] as String?;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.tap(find.byKey(const Key('copy-release-workflow-log')));
    await tester.pump();
    expect(copiedText, contains('Building release AAB...'));

    Navigator.of(
      tester.element(find.byKey(const Key('release-workflow-dialog'))),
      rootNavigator: true,
    ).pop();
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('shows retry and artifact controls for failed releases', (
    tester,
  ) async {
    final now = DateTime(2026, 7, 27, 10);
    harness.controller.releaseWorkflow.currentRun.value = ReleaseWorkflowRun(
      id: 'failed-release',
      projectPath: harness.projectDirectory.path,
      projectName: 'Demo App',
      track: 'internal',
      currentBranch: 'main',
      currentVersion: '1.0.0+1',
      proposedVersion: '1.0.1+2',
      changedFiles: const [],
      supportsSplitBuildDeploy: true,
      steps: [
        ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.build,
          label: 'Build AAB',
          status: ReleaseStepStatus.failed,
          startedAt: now,
          finishedAt: now.add(const Duration(seconds: 4)),
          logLines: const ['Build failed.'],
          error: 'Gradle exited 1',
          artifactPath: 'build/app/outputs/bundle/release/app-release.aab',
          retryable: true,
        ),
      ],
      createdAt: now,
      startedAt: now,
      finishedAt: now.add(const Duration(seconds: 4)),
      artifactPath: 'build/app/outputs/bundle/release/app-release.aab',
    );
    await _pumpHome(tester, harness);

    await tester.tap(find.byKey(const Key('run-release-workflow')));
    await tester.pumpAndSettle();

    expect(find.text('FAILED'), findsWidgets);
    expect(find.byKey(const Key('retry-release-workflow')), findsOneWidget);
    expect(find.byKey(const Key('open-release-artifact')), findsOneWidget);
    expect(find.byKey(const Key('stop-release-workflow')), findsNothing);

    await tester.tap(find.byKey(const Key('hide-release-workflow')));
    await tester.pumpAndSettle();
  });

  testWidgets('renders a completed release timeline on a narrow window', (
    tester,
  ) async {
    await _pumpHome(tester, harness);
    final now = DateTime(2026, 7, 27, 10);
    harness.controller.releaseWorkflow.currentRun.value = ReleaseWorkflowRun(
      id: 'widget-release',
      projectPath: harness.projectDirectory.path,
      projectName: 'Demo App',
      track: 'internal',
      currentBranch: 'main',
      currentVersion: '1.0.0+1',
      proposedVersion: '1.0.1+2',
      changedFiles: const ['pubspec.yaml'],
      supportsSplitBuildDeploy: true,
      steps: [
        ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.preflight,
          label: 'Preflight',
          status: ReleaseStepStatus.succeeded,
          startedAt: now,
          finishedAt: now,
        ),
        ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.release,
          label: 'Release',
          status: ReleaseStepStatus.succeeded,
          startedAt: now,
          finishedAt: now.add(const Duration(seconds: 5)),
          logLines: const ['CH Play release verified.'],
        ),
      ],
      createdAt: now,
      startedAt: now,
      finishedAt: now.add(const Duration(seconds: 5)),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('run-release-workflow')));
    await tester.pumpAndSettle();

    final view = tester.view;
    view.physicalSize = const Size(880, 900);
    view.devicePixelRatio = 1;
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('release-workflow-progress')), findsOneWidget);
    expect(
      find.byKey(const Key('release-workflow-timeline-vertical')),
      findsOneWidget,
    );
    expect(find.text('Preflight'), findsWidgets);
    expect(find.text('Release'), findsWidgets);
    expect(find.text('Release mới'), findsOneWidget);
    await tester.tap(find.byKey(const Key('hide-release-workflow')));
    await tester.pumpAndSettle();
  });

  testWidgets('pull branch offers the repo remotes and preselects upstream', (
    tester,
  ) async {
    await _pumpHome(tester, harness);
    final inspector =
        Get.find<GitInspectorService>() as _FakeGitInspectorService;
    inspector.options = const GitBranchOptions(
      remotes: ['origin', 'backup'],
      branchesByRemote: {
        'origin': ['develop', 'main'],
        'backup': ['mirror'],
      },
      currentBranch: 'develop',
      suggestedRemote: 'origin',
      suggestedBranch: 'develop',
    );

    await _openAutomationMenuItem(tester, 'Pull branch từ remote');

    expect(inspector.inspectedPaths, [harness.projectDirectory.path]);
    expect(find.byKey(const Key('pull-branch-remote')), findsOneWidget);
    expect(find.byKey(const Key('pull-branch-branch')), findsOneWidget);
    // Nothing to type: the upstream is already selected.
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const Key('pull-branch-remote')),
          )
          .initialValue,
      'origin',
    );
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const Key('pull-branch-branch')),
          )
          .initialValue,
      'develop',
    );
    expect(find.text('Đang ở branch develop'), findsOneWidget);

    await tester.tap(find.byKey(const Key('pull-branch-remote')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('backup').last);
    await tester.pumpAndSettle();

    // Switching remote re-picks a branch that actually exists on it.
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const Key('pull-branch-branch')),
          )
          .initialValue,
      'mirror',
    );

    // Confirming here would start a real git pull, whose spinner never
    // settles; the selection above is what this test is about.
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pull-branch-confirm')), findsNothing);
  });

  testWidgets('pull branch falls back to text when git says nothing', (
    tester,
  ) async {
    await _pumpHome(tester, harness);
    (Get.find<GitInspectorService>() as _FakeGitInspectorService).options =
        const GitBranchOptions();

    await _openAutomationMenuItem(tester, 'Pull branch từ remote');

    expect(find.byKey(const Key('pull-branch-remote')), findsNothing);
    expect(find.byKey(const Key('pull-branch-remote-text')), findsOneWidget);
    expect(find.byKey(const Key('pull-branch-branch-text')), findsOneWidget);
    expect(
      find.text('Không đọc được remote từ dự án này, hãy nhập tay.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
  });

  testWidgets('shows Android JKS generation in extended actions', (
    tester,
  ) async {
    await _pumpHome(tester, harness);

    await _openAutomationMenuItem(tester, 'Tạo Android JKS');
    expect(find.widgetWithText(TextField, 'Mật khẩu JKS'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Mật khẩu JKS'),
      'manual-menu-pass',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Tạo').last);
    await tester.pump();

    expect(harness.androidKeystores.calls, hasLength(1));
    expect(
      harness.androidKeystores.calls.single.storePassword,
      'manual-menu-pass',
    );
  });

  testWidgets('switches right panel feature tabs', (tester) async {
    await _pumpHome(tester, harness);

    expect(find.text('Release note'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('options-tab-resources')));
    await tester.tap(
      find.byKey(const Key('options-tab-resources')).hitTestable(),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('resource-options')), findsOneWidget);
    // Collecting env files and keys moved to the safe's folder scan.
    expect(find.byKey(const Key('resource-safe-hint')), findsOneWidget);
    expect(find.text('Thu gom'), findsNothing);
    expect(
      find.byKey(const Key('resource-catalog-add-resource')),
      findsOneWidget,
    );

    await tester.tap(find.text('Telegram'));
    await tester.pumpAndSettle();
    expect(find.text('Telegram bot token'), findsOneWidget);
    expect(find.text('Tự động gửi cập nhật release'), findsOneWidget);
    expect(find.byKey(const Key('installer-telegram-options')), findsOneWidget);
    final installerButton = find.byKey(const Key('build-send-installer'));
    expect(installerButton, findsOneWidget);
    expect(tester.widget<FilledButton>(installerButton).onPressed, isNull);

    await tester.tap(find.text('Thông báo'));
    await tester.pumpAndSettle();
    expect(find.text('Thông báo trạng thái lệnh'), findsOneWidget);
    expect(find.text('Serverless endpoint'), findsOneWidget);

    await tester.tap(find.text('Điều khiển'));
    await tester.pumpAndSettle();
    expect(find.text('Trung chuyển lệnh từ điện thoại'), findsOneWidget);
    expect(find.text('Ghép app điều khiển'), findsOneWidget);
    expect(find.text('Gửi cho script'), findsOneWidget);
  });

  testWidgets('shows resource catalog and masks passwords by default', (
    tester,
  ) async {
    await _pumpHome(tester, harness);

    await tester.ensureVisible(find.byKey(const Key('options-tab-resources')));
    await tester.tap(
      find.byKey(const Key('options-tab-resources')).hitTestable(),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.runAsync(() async {
      await harness.controller.upsertResourceCatalogItem(
        ResourceCatalogItem(
          id: 'resource-1',
          kind: ResourceCatalogKind.googleSheet,
          title: 'Task tracker',
          url: 'https://docs.google.com/spreadsheets/d/demo',
          updatedAt: DateTime.utc(2026, 8, 3),
        ),
      );
      await harness.controller.upsertResourcePasswordEntry(
        ResourcePasswordEntry(
          id: 'password-1',
          secretKey: 'secret-key-1',
          site: 'Admin portal',
          loginUrl: 'https://admin.example.com',
          username: 'release@example.com',
          updatedAt: DateTime.utc(2026, 8, 3),
        ),
        password: 'top-secret-pass',
      );
    });
    await tester.pump();

    expect(find.text('Task tracker'), findsOneWidget);
    expect(find.text('Admin portal'), findsOneWidget);
    expect(find.text('release@example.com'), findsOneWidget);
    expect(find.textContaining('top-secret-pass'), findsNothing);
    expect(find.text('********'), findsWidgets);

    await tester.runAsync(
      () => harness.controller.revealResourcePassword(
        harness.controller.resourcePasswordEntries.single,
      ),
    );
    await tester.pump();
    expect(find.text('top-secret-pass'), findsOneWidget);
  });

  testWidgets('updates command dock running and prompt states', (tester) async {
    await _pumpHome(tester, harness);

    expect(_stdinField(tester, harness.controller).enabled, isFalse);

    harness.controller.runner.isRunning.value = true;
    await tester.pump();
    expect(_stdinField(tester, harness.controller).enabled, isTrue);

    harness.controller.runner.yesNoPrompt.value = 'Continue release?';
    await tester.pump();
    expect(find.text('Continue release?'), findsOneWidget);
    expect(find.text('Có'), findsOneWidget);
    expect(find.text('Không'), findsOneWidget);
    expect(_hasStdinField(tester, harness.controller), isFalse);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    testWidgets('command dock sends menu input without stopping on $platform', (
      tester,
    ) async {
      await _pumpHome(tester, harness);

      final runner = harness.controller.runner;
      final auto = Directory(p.join(harness.projectDirectory.path, 'auto'))
        ..createSync();
      final script = File(p.join(auto.path, 'input.sh'))
        ..writeAsStringSync(r'''
set -euo pipefail
read -r -p "Update version? [Y/n] " answer
read -r -p "Choose (1/2/3): " choice
echo "SELECTED_CODE:$choice"
read -r -p "Next input: " next
echo "NEXT_INPUT:$next"
''');

      late Future<int> running;
      await tester.runAsync(() async {
        running = runner.run(
          project: harness.controller.project.value!,
          script: ReleaseScript(
            path: script.path,
            kind: ReleaseScriptKind.shell,
          ),
        );
      });
      addTearDown(() async {
        if (runner.isRunning.value) await runner.stop();
        await running.timeout(const Duration(seconds: 5));
      });

      await _waitForCommandDock(tester, () => runner.yesNoPrompt.value != null);
      await tester.tap(find.widgetWithText(FilledButton, 'Có'));
      await _waitForCommandDock(
        tester,
        () => runner.logLines.any((line) => line.contains('Choose (1/2/3):')),
      );

      final input = find.widgetWithText(TextField, 'Gửi cho script');
      await tester.enterText(input, '1');
      await tester.tap(find.byKey(const Key('command-input-send')));
      await _waitForCommandDock(
        tester,
        () => runner.logLines.any((line) => line.contains('Next input:')),
      );
      expect(runner.logLines.join('\n'), contains('SELECTED_CODE:1'));
      expect(runner.isRunning.value, isTrue);
      expect(harness.controller.stdinController.text, isEmpty);
      expect(
        _stdinField(tester, harness.controller).focusNode!.hasFocus,
        isTrue,
      );

      await tester.enterText(input, 'done');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(
        _stdinField(tester, harness.controller).focusNode!.hasFocus,
        isTrue,
      );
      final code = await tester.runAsync(() => running);
      await tester.pump();
      expect(code, 0);
      expect(runner.logLines.join('\n'), contains('NEXT_INPUT:done'));
      expect(
        runner.logLines.join('\n'),
        isNot(contains('Đang dừng tiến trình')),
      );
    }, variant: TargetPlatformVariant({platform}));
  }

  testWidgets('generates JKS from CH Play credentials dialog', (tester) async {
    await _pumpHome(tester, harness);
    harness.controller.chPlayProjects.assignAll([
      ChPlayProject(
        id: 'chp-1',
        path: harness.projectDirectory.path,
        displayName: 'Release App',
        applicationId: 'com.example.release',
      ),
    ]);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Thông tin đăng nhập'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Mật khẩu JKS'),
      'manual-dialog-pass',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Tạo'));
    await tester.pump();
    for (var attempt = 0; attempt < 50; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      final jksPath = _textFieldByLabel(
        tester,
        'JKS keystore',
      ).controller?.text;
      if (jksPath != null && jksPath.isNotEmpty) break;
    }
    await tester.pump(const Duration(milliseconds: 100));

    expect(harness.androidKeystores.calls, hasLength(1));
    expect(
      harness.androidKeystores.calls.single.storePassword,
      'manual-dialog-pass',
    );
    expect(
      _textFieldByLabel(tester, 'JKS keystore').controller?.text,
      endsWith(
        'android${Platform.pathSeparator}fastlane'
        '${Platform.pathSeparator}keys${Platform.pathSeparator}release.jks',
      ),
    );
    expect(_textFieldByLabel(tester, 'Key alias').controller?.text, 'release');
    expect(
      _textFieldByLabel(tester, 'Mật khẩu store').controller?.text,
      'manual-dialog-pass',
    );

    await tester.tap(find.text('Mật khẩu key trùng mật khẩu store'));
    await tester.pump();
    expect(
      _textFieldByLabel(tester, 'Mật khẩu key').controller?.text,
      'manual-dialog-pass',
    );
  });

  group('ARF local iOS build option in Store Versions panel', () {
    testWidgets(
      'hides ARF local build card when selected project has App Store P8 configured',
      (tester) async {
        harness.controller.appStoreProjects.assignAll([
          AppStoreProject(
            id: 'ios-configured',
            path: harness.projectDirectory.path,
            displayName: 'Configured iOS',
            bundleId: 'com.example.configured',
            hasSavedP8PrivateKey: true,
            hasSavedKeyId: true,
            hasSavedIssuerId: true,
          ),
        ]);

        await _pumpHome(tester, harness);

        expect(
          find.byKey(const Key('store-version-appstore-ios-configured')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('store-version-arf-ios-card')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'shows ARF local build card when App Store project exists without P8 credentials',
      (tester) async {
        harness.controller.appStoreProjects.assignAll([
          AppStoreProject(
            id: 'ios-no-p8',
            path: harness.projectDirectory.path,
            displayName: 'iOS Without P8',
            bundleId: 'com.example.nop8',
          ),
        ]);

        await _pumpHome(tester, harness);

        expect(
          find.byKey(const Key('store-version-appstore-ios-no-p8')),
          findsOneWidget,
        );
        final storeScrollable = find
            .ancestor(
              of: find.byKey(const Key('store-version-appstore-ios-no-p8')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('store-version-arf-ios-card')),
          120,
          scrollable: storeScrollable,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('store-version-arf-ios-card')),
          findsOneWidget,
        );
        expect(
          find.text('Chưa có key P8 App Store · Build iOS local qua ARF'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'disables ARF local build button and explains requirement when ARF script is missing',
      (tester) async {
        harness.controller.chPlayProjects.assignAll([
          ChPlayProject(
            id: 'play-only',
            path: harness.projectDirectory.path,
            displayName: 'Play Only',
            applicationId: 'com.example.playonly',
          ),
        ]);

        await _pumpHome(tester, harness);
        await tester.ensureVisible(
          find.byKey(const Key('store-version-arf-ios-local-build')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('store-version-arf-ios-card')),
          findsOneWidget,
        );
        expect(find.text('Tính năng cần ARF build script'), findsOneWidget);
        final button = tester.widget<FilledButton>(
          find.byKey(const Key('store-version-arf-ios-local-build')),
        );
        expect(button.onPressed, isNull);
      },
    );

    testWidgets(
      'shows ARF local build option even when project has no stores configured yet',
      (tester) async {
        await _pumpHome(tester, harness);

        expect(
          find.byKey(const Key('store-versions-setup-current-project')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('store-version-arf-ios-card')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'disables ARF local build when ARF exists but project has no ios directory',
      (tester) async {
        harness.controller.arfExecutablePath.value = '/opt/homebrew/bin/arf';
        await _pumpHome(tester, harness);

        final button = tester.widget<FilledButton>(
          find.byKey(const Key('store-version-arf-ios-local-build')),
        );
        expect(button.onPressed, isNull);
        expect(
          find.text('Dự án chưa có thư mục ios để build archive.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'enables ARF local build across all themes and runs arf release --build-only --ios-only --open',
      (tester) async {
        final fakeRunner = _RecordingArfRunner();
        await tester.runAsync(() async {
          Get.reset();
          harness.dispose();
          harness = await _Harness.create(
            arfRunner: fakeRunner,
            resolveArfExecutable: () async => '/opt/homebrew/bin/arf',
          );
          Get.put(await AppSettingsService().init());
          await Directory(
            p.join(harness.projectDirectory.path, 'ios'),
          ).create(recursive: true);
          await File(
            p.join(harness.projectDirectory.path, 'pubspec.yaml'),
          ).writeAsString('name: demo_app\nversion: 2.8.2+105\n');
        });
        harness.controller.chPlayProjects.assignAll([
          ChPlayProject(
            id: 'play-only-arf',
            path: harness.projectDirectory.path,
            displayName: 'FizaHUB',
            applicationId: 'vn.fizahub.app',
          ),
        ]);

        await _pumpHome(tester, harness);
        tester.view.physicalSize = const Size(1440, 960);
        await tester.pumpAndSettle();

        final theme = Get.find<ThemeService>();
        for (final choice in AppThemeChoice.values) {
          await tester.runAsync(() => theme.setChoice(choice));
          await tester.pumpAndSettle();

          final card = find.byKey(const Key('store-version-arf-ios-card'));
          final buttonFinder = find.byKey(
            const Key('store-version-arf-ios-local-build'),
          );
          expect(card, findsOneWidget);
          expect(buttonFinder, findsOneWidget);
          expect(
            tester.getSize(buttonFinder).height,
            greaterThanOrEqualTo(34),
          );
          expect(tester.widget<FilledButton>(buttonFinder).onPressed, isNotNull);
          expect(tester.takeException(), isNull);
        }

        await tester.ensureVisible(
          find.byKey(const Key('store-version-arf-ios-local-build')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('store-version-arf-ios-local-build')),
        );
        await tester.pumpAndSettle();

        expect(fakeRunner.calls, hasLength(1));
        final call = fakeRunner.calls.single;
        expect(call.executable, '/opt/homebrew/bin/arf');
        expect(call.workingDirectory, harness.projectDirectory.path);
        expect(call.activePath, HomeController.arfLocalIosBuildActivePath);
        expect(call.arguments, [
          'release',
          harness.projectDirectory.path,
          '--build-only',
          '--ios-only',
          '--no-smoke',
          '--open',
          '-v',
        ]);
        expect(
          fakeRunner.logLines.join('\n'),
          contains('Đã build iOS local xong và mở Xcode Organizer'),
        );
      },
    );

    testWidgets(
      'runs ARF local iOS build in parallel while Android release workflow is busy',
      (tester) async {
        final arfGate = Completer<int>();
        final fakeArfRunner = _BlockingArfRunner(arfGate);
        await tester.runAsync(() async {
          Get.reset();
          harness.dispose();
          harness = await _Harness.create(
            arfRunner: fakeArfRunner,
            resolveArfExecutable: () async => '/opt/homebrew/bin/arf',
          );
          Get.put(await AppSettingsService().init());
          await Directory(
            p.join(harness.projectDirectory.path, 'ios'),
          ).create(recursive: true);
          await File(
            p.join(harness.projectDirectory.path, 'pubspec.yaml'),
          ).writeAsString('name: demo_app\nversion: 2.8.2+105\n');
        });
        harness.controller.chPlayProjects.assignAll([
          ChPlayProject(
            id: 'play-parallel',
            path: harness.projectDirectory.path,
            displayName: 'FizaHUB',
            applicationId: 'vn.fizahub.app',
          ),
        ]);

        await _pumpHome(tester, harness);
        tester.view.physicalSize = const Size(1440, 960);
        await tester.pumpAndSettle();

        // Simulate Android Release actively running on the primary runner.
        harness.controller.runner.beginWorkflow(
          totalSteps: 4,
          label: 'Release FizaHUB to production',
        );
        harness.controller.runner.isRunning.value = true;
        await tester.pump();

        final arfButtonFinder = find.byKey(
          const Key('store-version-arf-ios-local-build'),
        );
        expect(
          tester.widget<FilledButton>(arfButtonFinder).onPressed,
          isNotNull,
          reason: 'ARF Build First must stay enabled during Android release.',
        );

        await tester.ensureVisible(arfButtonFinder);
        await tester.pump();
        await tester.tap(arfButtonFinder);
        await tester.pump();

        expect(fakeArfRunner.calls, hasLength(1));
        expect(fakeArfRunner.isRunning.value, isTrue);
        expect(harness.controller.runner.isRunning.value, isTrue);
        expect(
          find.byKey(const Key('global-parallel-arf-pill')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('log-channel-switcher')), findsOneWidget);

        // Stopping ARF kills ONLY arfRunner, leaving Android release running.
        await harness.controller.runArfLocalIosBuildStop();
        expect(fakeArfRunner.stopCalled, isTrue);
        expect(harness.controller.runner.isRunning.value, isTrue);

        arfGate.complete(0);
        await tester.pump();

        // Now reverse direction: while ARF is running, Release button stays enabled.
        harness.controller.runner.isRunning.value = false;
        harness.controller.runner.finishWorkflow(success: true);
        fakeArfRunner.isRunning.value = true;
        await tester.pump();

        final releaseButton = find.byKey(const Key('run-release-workflow'));
        expect(releaseButton, findsOneWidget);
        expect(
          tester.widget<FilledButton>(releaseButton).onPressed,
          isNotNull,
          reason: 'Android release must stay enabled while ARF iOS is building.',
        );
        fakeArfRunner.isRunning.value = false;
        await tester.pump();
      },
    );
  });

  group('App Store 1-click shared P8 credentials UI', () {
    testWidgets(
      'shows 1-click share button on App Store card and supports dialog detach',
      (tester) async {
        await tester.runAsync(() async {
          Get.reset();
          harness.dispose();
          harness = await _Harness.create(
            runner: _InstantNoopCommandRunner(),
          );
          Get.put(await AppSettingsService().init());

          final vnetripDir = await Directory(
            p.join(harness.projectDirectory.parent.path, 'vnetrip_app'),
          ).create(recursive: true);
          await File(
            p.join(vnetripDir.path, 'pubspec.yaml'),
          ).writeAsString('name: vnetrip_app\nversion: 1.0.0+1\n');
          await File(
            p.join(harness.projectDirectory.path, 'pubspec.yaml'),
          ).writeAsString('name: autobis_app\nversion: 1.0.0+1\n');

          final vnetrip = AppStoreProject(
            id: 'aps_vnetrip',
            path: vnetripDir.path,
            displayName: 'VNeTrip',
            bundleId: 'vn.vnetrip.app',
          );
          final autobis = AppStoreProject(
            id: 'aps_autobis',
            path: harness.projectDirectory.path,
            displayName: 'Autobis',
            bundleId: 'vn.autobis.app',
          );

          await harness.controller.saveAppStoreProject(vnetrip);
          await harness.controller.saveAppStoreCredentials(
            project: vnetrip,
            credentials: const AppStoreCredentials(
              p8PrivateKey:
                  '-----BEGIN PRIVATE KEY-----\nSHARED_KEY\n-----END PRIVATE KEY-----',
              keyId: 'KEYVNETRIP',
              issuerId: 'issuer-company',
              teamId: 'TEAMCORP',
            ),
            saveSecurely: true,
          );
          await harness.controller.saveAppStoreProject(autobis);
        });

        await _pumpHome(tester, harness);
        await tester.pumpAndSettle();

        final shareBtn = find.byKey(
          const Key('appstore-quick-share-p8-aps_autobis'),
        );
        expect(shareBtn, findsOneWidget);

        // 1-click link Autobis -> VNeTrip.
        await tester.ensureVisible(shareBtn);
        await tester.pumpAndSettle();
        await tester.tap(shareBtn);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(
          harness.controller
              .findAppStoreProjectById('aps_autobis')!
              .sharedCredentialsProjectId,
          'aps_vnetrip',
        );
        expect(find.textContaining('Dùng chung P8 với VNeTrip'), findsOneWidget);
        expect(shareBtn, findsNothing);

        // Open Key dialog -> shows shared banner & detach buttons.
        final keyButton = find.descendant(
          of: find.byKey(const Key('store-version-appstore-aps_autobis')),
          matching: find.text('Key'),
        );
        await tester.ensureVisible(keyButton);
        await tester.pumpAndSettle();
        await tester.tap(keyButton);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('appstore-shared-credentials-banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('appstore-detach-keep-copy')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('appstore-detach-new-key')),
          findsOneWidget,
        );

        // Detach and keep copy -> banner disappears, independent credentials kept.
        final detachBtn = find.byKey(const Key('appstore-detach-keep-copy'));
        await tester.ensureVisible(detachBtn);
        await tester.pumpAndSettle();
        await tester.tap(detachBtn);
        await _waitForCommandDock(
          tester,
          () => find
              .byKey(const Key('appstore-shared-credentials-banner'))
              .evaluate()
              .isEmpty,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('appstore-shared-credentials-banner')),
          findsNothing,
        );
        expect(
          harness.controller
              .findAppStoreProjectById('aps_autobis')!
              .usesSharedCredentials,
          isFalse,
        );
      },
    );
  });

  group('Link Git repo into Release & Setup Stores', () {
    testWidgets(
      'links local numbala git repo from Project Panel and opens Setup Stores wizard',
      (tester) async {
        late Directory numbalaDir;
        await tester.runAsync(() async {
          Get.reset();
          harness.dispose();
          harness = await _Harness.create(
            runner: _InstantNoopCommandRunner(),
          );
          Get.put(await AppSettingsService().init());

          numbalaDir = await Directory(
            p.join(harness.projectDirectory.parent.path, 'numbala_sandbox'),
          ).create(recursive: true);
          final gitDir = await Directory(
            p.join(numbalaDir.path, '.git'),
          ).create();
          await File(p.join(gitDir.path, 'config')).writeAsString('''
[remote "origin"]
\turl = https://github.com/escovietnam-vn/numbala_sandbox.git
''');
          await File(
            p.join(numbalaDir.path, 'pubspec.yaml'),
          ).writeAsString('name: numbala_sandbox\nversion: 1.0.0+1\n');
          await Directory(p.join(numbalaDir.path, 'android')).create();
          await Directory(p.join(numbalaDir.path, 'ios')).create();
        });

        await _pumpHome(tester, harness);
        await tester.pumpAndSettle();

        final linkBtn = find.byKey(const Key('project-link-git-repo'));
        expect(linkBtn, findsOneWidget);
        await tester.ensureVisible(linkBtn);
        await tester.pumpAndSettle();
        await tester.tap(linkBtn);
        await _waitForCommandDock(
          tester,
          () => find
              .byKey(const Key('link-git-repo-dialog'))
              .evaluate()
              .isNotEmpty,
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('link-git-repo-search')),
          'numbala_sandbox',
        );
        await tester.pumpAndSettle();

        final linkAction = find.byKey(
          const Key(
            'link-git-repo-action-github.com/escovietnam-vn/numbala_sandbox',
          ),
        );
        expect(linkAction, findsOneWidget);
        await tester.tap(linkAction);
        await _waitForCommandDock(
          tester,
          () => find
              .byKey(const Key('project-setup-start'))
              .evaluate()
              .isNotEmpty,
        );
        await tester.pumpAndSettle();

        expect(
          p.normalize(harness.controller.project.value!.path),
          p.normalize(numbalaDir.path),
        );
        expect(find.byKey(const Key('project-setup-chplay')), findsOneWidget);
        expect(find.byKey(const Key('project-setup-appstore')), findsOneWidget);
        expect(
          find.byKey(const Key('project-setup-clone-android-cicd')),
          findsOneWidget,
        );

        await tester.tap(find.widgetWithText(OutlinedButton, 'Bỏ qua'));
        await tester.pumpAndSettle();
      },
    );
  });
}

class _InstantNoopCommandRunner extends ReleaseRunnerService {
  @override
  Future<CommandRunResult> runCommandWithOutput({
    required String workingDirectory,
    required String statusLabel,
    required String activePath,
    required String executable,
    List<String> arguments = const [],
    List<String>? displayArguments,
    Map<String, String> environment = const {},
    bool clearLog = true,
    String? projectName,
    bool allowDuringWorkflow = false,
    bool trackWorkflowStep = true,
  }) async {
    return const CommandRunResult(exitCode: 1, output: '');
  }
}

Future<void> _waitForCommandDock(
  WidgetTester tester,
  bool Function() ready,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    if (ready()) return;
  }
  fail('Timed out waiting for the script input prompt.');
}

Future<void> _pumpHome(
  WidgetTester tester,
  _Harness harness, {
  bool reduceMotion = false,
}) async {
  harness.controller.project.value = ReleaseProject(
    path: harness.projectDirectory.path,
    scripts: const [],
    fastlaneLanes: const [],
    hasLegacyDistributionPrompt: true,
    hasPlayReleaseTools: true,
    pubspecVersion: '1.0.0+1',
  );

  await tester.pumpWidget(
    GetMaterialApp(
      theme: Get.find<ThemeService>().themeData,
      builder: (context, child) => AppDisplayScale(
        settings: Get.find<AppSettingsService>(),
        child: reduceMotion
            ? MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              )
            : child!,
      ),
      home: const HomeView(),
    ),
  );
  await tester.pumpAndSettle();
}

/// Opens the iOS release dialog; history and settings load from disk, which
/// needs the real event loop.
Future<void> _openIosRelease(
  WidgetTester tester,
  _Harness harness,
  AppStoreProject project,
) async {
  await tester.runAsync(() async {
    // Let a previously closed dialog finish its real-zone cleanup first.
    await Future<void>.delayed(Duration.zero);
    showIosReleaseDialog(
      tester.element(find.byType(HomeView)),
      harness.controller,
      project,
    );
    await tester.pump();
    await harness.controller.iosRelease.load();
    await harness.controller.iosRelease.readSettings(project);
    await harness.controller.appStoreInspector.readLocalVersion(project.path);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await tester.pumpAndSettle();
}

TextField _stdinField(WidgetTester tester, HomeController controller) {
  return tester
      .widgetList<TextField>(find.byType(TextField))
      .firstWhere((field) => field.controller == controller.stdinController);
}

bool _hasStdinField(WidgetTester tester, HomeController controller) {
  return tester
      .widgetList<TextField>(find.byType(TextField))
      .any((field) => field.controller == controller.stdinController);
}

/// Ctrl+K is bound at the scaffold, so the shortcut works without focusing any
/// particular field first.
Future<void> _pressPaletteShortcut(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

/// Opens a standalone module through the Tools Hub or a project technical task
/// through the dedicated "Tác vụ & Git" tab.
Future<void> _openAutomationMenuItem(WidgetTester tester, String label) async {
  const projectTaskLabels = {
    'Clone Android CI/CD',
    'Clone Android CI/CD fallback',
    'Tạo Android JKS',
    'Pull branch từ remote',
    'Kiểm tra và cập nhật Fastlane',
    'Flutter clean',
    'Flutter pub get',
  };

  if (projectTaskLabels.contains(label)) {
    await tester.tap(find.byKey(const Key('flow-tab-projectTasks')));
    await tester.pumpAndSettle();
    final target = find.descendant(
      of: find.byKey(const Key('project-tasks-panel')),
      matching: find.text(label),
    );
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
    return;
  }

  await tester.tap(find.byKey(const Key('rail-workspace-tools')));
  await tester.pumpAndSettle();
  final target = find.descendant(
    of: find.byKey(const Key('tools-hub-view')),
    matching: find.text(label),
  );
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// The request workbench opens on the Params tab; most assertions need a
/// different tab first.
Future<void> _openApiToolTab(WidgetTester tester, String tabKey) async {
  await tester.tap(find.byKey(Key(tabKey)));
  await tester.pumpAndSettle();
}

/// Sidebar create/overflow actions now live behind the `New` and `...` menus.
Future<void> _openApiToolMenu(WidgetTester tester, String menuKey) async {
  await tester.tap(find.byKey(Key(menuKey)));
  await tester.pumpAndSettle();
}

TextField _textFieldByLabel(WidgetTester tester, String label) {
  return tester
      .widgetList<TextField>(find.byType(TextField))
      .firstWhere((field) => field.decoration?.labelText == label);
}

TextSpan? _highlightSpanForText(
  WidgetTester tester,
  Key fieldKey,
  String text,
) {
  final finder = find.byKey(fieldKey);
  final field = tester.widget<TextField>(finder);
  final span = field.controller?.buildTextSpan(
    context: tester.element(finder),
    style: const TextStyle(),
    withComposing: false,
  );
  for (final child in span?.children ?? const <InlineSpan>[]) {
    if (child is TextSpan && child.text == text) {
      return child;
    }
  }
  return null;
}

Future<void> _dragEnvToken(
  WidgetTester tester,
  String name,
  Key targetKey,
) async {
  final source = find.byKey(Key('api-tool-env-token-$name'));
  final target = find.byKey(targetKey);
  if (source.evaluate().isEmpty) {
    await tester.tap(find.byKey(const Key('api-tool-env-vars-menu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }
  expect(source, findsOneWidget);
  expect(target, findsOneWidget);

  await tester.drag(
    source,
    tester.getCenter(target) - tester.getCenter(source),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

class _Harness {
  _Harness({
    required this.controller,
    required this.projectDirectory,
    required this.androidKeystores,
    required this.cicdDoctor,
    required this.cicdInstaller,
  });

  final HomeController controller;
  final Directory projectDirectory;
  final _FakeAndroidKeystoreGenerationService androidKeystores;
  final _FakeCiCdDoctorService cicdDoctor;
  final _FakeCiCdInstallerService cicdInstaller;

  static Future<_Harness> create({
    ReleaseRunnerService? runner,
    ReleaseRunnerService? arfRunner,
    Future<String?> Function()? resolveArfExecutable,
  }) async {
    final root = await Directory.systemTemp.createTemp('arc_options_panel_');
    final projectDirectory = await Directory(
      '${root.path}${Platform.pathSeparator}release_app',
    ).create();
    await Directory(
      '${projectDirectory.path}${Platform.pathSeparator}android',
    ).create();
    final secureStore = _MemorySecureKeyValueStore();
    final store = await ProjectStoreService().init();
    final theme = await ThemeService().init();
    final catalog = ScriptCatalogService();
    final androidCicdCloner = AndroidCicdCloneService();
    final androidKeystores = _FakeAndroidKeystoreGenerationService();
    final cicdDoctor = _FakeCiCdDoctorService();
    final cicdInstaller = _FakeCiCdInstallerService();
    final connect = ReleaseCenterConnect();
    final geminiEnv = GeminiEnvService(rootDirectory: root);
    final notificationCredentials = NotificationCredentialStoreService(
      secureStore: secureStore,
    );
    final notifications = CommandNotificationService(
      store: store,
      credentialStore: notificationCredentials,
      httpClient: _NoopNotificationHttpClient(),
    );
    final resolvedRunner =
        runner ?? ReleaseRunnerService(notificationService: notifications);
    final telegramCredentials = TelegramCredentialStoreService(
      secureStore: secureStore,
    );
    final telegramNotifications = TelegramReleaseNotificationService(
      store: store,
      credentialStore: telegramCredentials,
      httpClient: _NoopTelegramHttpClient(),
    );
    final googleDriveCredentials = GoogleDriveCredentialStoreService(
      secureStore: secureStore,
    );
    final googleDriveUploads = GoogleDriveReleaseUploadService(
      store: store,
      credentialStore: googleDriveCredentials,
    );
    final releaseApkArtifacts = ReleaseApkArtifactService(
      buildExecutor: RunnerReleaseApkBuildExecutor(resolvedRunner),
    );
    final releaseInstallerArtifacts = ReleaseInstallerArtifactService(
      buildExecutor: _NoopReleaseInstallerBuildExecutor(),
      isWindows: () => true,
    );
    final remote = RemoteControlService(
      store: store,
      catalog: catalog,
      runner: resolvedRunner,
      connect: connect,
      credentialStore: notificationCredentials,
      mobileCredentialStore: MobileControlCredentialStoreService(
        secureStore: secureStore,
      ),
    );
    final chPlayInspector = ChPlayProjectInspectorService();
    final chPlayCredentialStore = ChPlayCredentialStoreService(
      secureStore: secureStore,
    );
    final appStoreInspector = AppStoreProjectInspectorService();
    final appStoreCredentialStore = AppStoreCredentialStoreService(
      secureStore: secureStore,
    );
    final resourceCatalogPasswords = ResourceCatalogPasswordStoreService(
      secureStore: secureStore,
    );
    final resourceCatalogCrypto = ResourceCatalogCryptoService(env: geminiEnv);
    final resourceCatalogExcel = ResourceCatalogExcelService(
      crypto: resourceCatalogCrypto,
      passwordStore: resourceCatalogPasswords,
    );

    Get.put<ProjectStoreService>(store);
    Get.put<ThemeService>(theme);
    Get.put<ScriptCatalogService>(catalog);
    Get.put<AndroidCicdCloneService>(androidCicdCloner);
    Get.put<AndroidKeystoreGenerationService>(androidKeystores);
    Get.put<CiCdDependencyDoctorService>(cicdDoctor);
    Get.put<CiCdDependencyInstallerService>(cicdInstaller);
    Get.put<ReleaseCenterConnect>(connect);
    Get.put<GeminiEnvService>(geminiEnv);
    Get.put<ReleaseNoteGenerationService>(ReleaseNoteGenerationService());
    Get.put<TelegramCredentialStoreService>(telegramCredentials);
    Get.put<TelegramReleaseNotificationService>(telegramNotifications);
    Get.put<GoogleDriveCredentialStoreService>(googleDriveCredentials);
    Get.put<GoogleDriveReleaseUploadService>(googleDriveUploads);
    Get.put<NotificationCredentialStoreService>(notificationCredentials);
    Get.put<CommandNotificationService>(notifications);
    Get.put<ReleaseRunnerService>(resolvedRunner);
    Get.put<ReleaseApkArtifactService>(releaseApkArtifacts);
    Get.put<ReleaseInstallerArtifactService>(releaseInstallerArtifacts);
    Get.put<RemoteControlService>(remote);
    Get.put<ChPlayProjectInspectorService>(chPlayInspector);
    Get.put<ChPlayCredentialStoreService>(chPlayCredentialStore);
    Get.put<ChPlayVersionCheckService>(
      ChPlayVersionCheckService(
        inspector: chPlayInspector,
        runner: resolvedRunner,
      ),
    );
    Get.put<AppStoreProjectInspectorService>(appStoreInspector);
    Get.put<AppStoreCredentialStoreService>(appStoreCredentialStore);
    Get.put<AppStoreVersionCheckService>(
      AppStoreVersionCheckService(
        inspector: appStoreInspector,
        runner: resolvedRunner,
      ),
    );
    Get.put<ResourceCatalogPasswordStoreService>(resourceCatalogPasswords);
    Get.put<ResourceCatalogCryptoService>(resourceCatalogCrypto);
    Get.put<ResourceCatalogExcelService>(resourceCatalogExcel);

    Get.put<GitInspectorService>(_FakeGitInspectorService());
    Get.put<AppShellController>(AppShellController(store: store));

    final controller = Get.put<HomeController>(
      HomeController(
        store: store,
        catalog: catalog,
        androidCicdCloner: androidCicdCloner,
        androidKeystores: androidKeystores,
        runner: resolvedRunner,
        arfRunner: arfRunner,
        connect: connect,
        notifications: notifications,
        geminiEnv: Get.find<GeminiEnvService>(),
        releaseNotesGenerator: Get.find<ReleaseNoteGenerationService>(),
        releaseApkArtifacts: releaseApkArtifacts,
        releaseInstallerArtifacts: releaseInstallerArtifacts,
        telegramReleaseNotifications: telegramNotifications,
        googleDriveReleaseUploads: googleDriveUploads,
        chPlayInspector: chPlayInspector,
        chPlayCredentialStore: chPlayCredentialStore,
        chPlayVersionChecker: Get.find<ChPlayVersionCheckService>(),
        appStoreInspector: appStoreInspector,
        appStoreCredentialStore: appStoreCredentialStore,
        appStoreVersionChecker: Get.find<AppStoreVersionCheckService>(),
        // These tests sit at a Mac; building elsewhere has its own test.
        iosRelease: IosReleaseWorkflowService(
          runner: resolvedRunner,
          credentials: appStoreCredentialStore.read,
          root: Directory('${root.path}/ios_history'),
          isMacOS: () => true,
        ),
        remoteIosRelease: RemoteIosReleaseService(
          store: store,
          connect: connect,
          credentials: appStoreCredentialStore.read,
          secureStore: _MemorySecureKeyValueStore(),
        ),
        resourceCatalogPasswords: resourceCatalogPasswords,
        resourceCatalogExcel: resourceCatalogExcel,
        cicdDoctor: cicdDoctor,
        cicdInstaller: cicdInstaller,
        resolveArfExecutable: resolveArfExecutable ?? () async => null,
      ),
    );

    return _Harness(
      controller: controller,
      projectDirectory: projectDirectory,
      androidKeystores: androidKeystores,
      cicdDoctor: cicdDoctor,
      cicdInstaller: cicdInstaller,
    );
  }

  void dispose() {
    final root = projectDirectory.parent;
    if (root.existsSync()) {
      root.deleteSync(recursive: true);
    }
  }
}

class _FakeGitInspectorService extends GitInspectorService {
  GitBranchOptions options = const GitBranchOptions();
  final inspectedPaths = <String>[];

  @override
  Future<GitBranchOptions> readBranchOptions(String projectPath) async {
    inspectedPaths.add(projectPath);
    return options;
  }
}

class _RecordedArfCommand {
  const _RecordedArfCommand({
    required this.workingDirectory,
    required this.statusLabel,
    required this.activePath,
    required this.executable,
    required this.arguments,
  });

  final String workingDirectory;
  final String statusLabel;
  final String activePath;
  final String executable;
  final List<String> arguments;
}

class _RecordingArfRunner extends ReleaseRunnerService {
  final calls = <_RecordedArfCommand>[];

  @override
  Future<int> runCommand({
    required String workingDirectory,
    required String statusLabel,
    required String activePath,
    required String executable,
    List<String> arguments = const [],
    List<String>? displayArguments,
    Map<String, String> environment = const {},
    bool clearLog = false,
    String? projectName,
    bool allowDuringWorkflow = false,
    bool trackWorkflowStep = true,
  }) async {
    calls.add(
      _RecordedArfCommand(
        workingDirectory: workingDirectory,
        statusLabel: statusLabel,
        activePath: activePath,
        executable: executable,
        arguments: List<String>.from(arguments),
      ),
    );
    return 0;
  }
}

class _BlockingArfRunner extends _RecordingArfRunner {
  _BlockingArfRunner(this._gate);

  final Completer<int> _gate;
  bool stopCalled = false;

  @override
  Future<void> stop() async {
    stopCalled = true;
  }

  @override
  Future<int> runCommand({
    required String workingDirectory,
    required String statusLabel,
    required String activePath,
    required String executable,
    List<String> arguments = const [],
    List<String>? displayArguments,
    Map<String, String> environment = const {},
    bool clearLog = false,
    String? projectName,
    bool allowDuringWorkflow = false,
    bool trackWorkflowStep = true,
  }) async {
    isRunning.value = true;
    activeScriptPath.value = activePath;
    calls.add(
      _RecordedArfCommand(
        workingDirectory: workingDirectory,
        statusLabel: statusLabel,
        activePath: activePath,
        executable: executable,
        arguments: List<String>.from(arguments),
      ),
    );
    try {
      return await _gate.future;
    } finally {
      isRunning.value = false;
      activeScriptPath.value = '';
    }
  }
}

class _MemorySecureKeyValueStore implements SecureKeyValueStore {
  final values = <String, String>{};

  @override
  Future<String?> read({required String key}) async => values[key];

  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

class _NoopNotificationHttpClient implements NotificationHttpClient {
  @override
  Future<NotificationHttpResponse> deleteJson(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    return const NotificationHttpResponse(statusCode: 200, body: {});
  }

  @override
  Future<NotificationHttpResponse> getJson(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    return const NotificationHttpResponse(
      statusCode: 200,
      body: {'devices': []},
    );
  }

  @override
  Future<NotificationHttpResponse> postJson(
    String url,
    Map<String, Object?> body, {
    Map<String, String> headers = const {},
  }) async {
    return const NotificationHttpResponse(statusCode: 200, body: {});
  }
}

class _NoopTelegramHttpClient implements TelegramHttpClient {
  @override
  Future<TelegramHttpResponse> postJson(
    Uri url,
    Map<String, Object?> body,
  ) async {
    return const TelegramHttpResponse(statusCode: 200, body: {'ok': true});
  }

  @override
  Future<TelegramHttpResponse> postMultipartFile(
    Uri url, {
    required Map<String, String> fields,
    required String fileField,
    required File file,
    required String fileName,
    required String contentType,
  }) async {
    return const TelegramHttpResponse(statusCode: 200, body: {'ok': true});
  }
}

class _FakeCiCdDoctorService extends CiCdDependencyDoctorService {
  int checkCalls = 0;

  @override
  Future<CiCdDependencySnapshot> checkAll({String? projectPath}) async {
    checkCalls += 1;
    return CiCdDependencySnapshot(
      platform: CiCdSetupPlatform.windows,
      checkedAt: DateTime(2026, 8, 10, 9, 30),
      projectPath: projectPath ?? '',
      checks: const [
        CiCdDependencyCheck(
          id: 'winget',
          label: 'Windows Package Manager',
          group: CiCdSetupGroup.core,
          status: CiCdDependencyStatus.installed,
          version: '1.9.0',
        ),
        CiCdDependencyCheck(
          id: 'git',
          label: 'Git',
          group: CiCdSetupGroup.core,
          status: CiCdDependencyStatus.missing,
          detail: 'git was not found on PATH.',
        ),
        CiCdDependencyCheck(
          id: 'flutter',
          label: 'Flutter SDK',
          group: CiCdSetupGroup.core,
          status: CiCdDependencyStatus.installed,
          version: '3.35.1',
        ),
        CiCdDependencyCheck(
          id: 'jdk',
          label: 'JDK 17',
          group: CiCdSetupGroup.android,
          status: CiCdDependencyStatus.installed,
          version: '17.0.11',
        ),
        CiCdDependencyCheck(
          id: 'android-licenses',
          label: 'Android SDK licenses',
          group: CiCdSetupGroup.android,
          status: CiCdDependencyStatus.manual,
          detail: 'Run sdkmanager --licenses once after SDK setup.',
        ),
        CiCdDependencyCheck(
          id: 'fastlane',
          label: 'Fastlane',
          group: CiCdSetupGroup.rubyFastlane,
          status: CiCdDependencyStatus.missing,
          detail: 'fastlane was not found on PATH.',
        ),
        CiCdDependencyCheck(
          id: 'github-cli',
          label: 'GitHub CLI',
          group: CiCdSetupGroup.optionalTools,
          status: CiCdDependencyStatus.missing,
          detail: 'gh was not found on PATH.',
        ),
      ],
    );
  }
}

class _FakeCiCdInstallerService extends CiCdDependencyInstallerService {
  final runStepIds = <String>[];

  @override
  Future<int> runInstallStep({
    required CiCdInstallStep step,
    required ReleaseRunnerService runner,
  }) async {
    runStepIds.add(step.id);
    runner.appendSystemLog('fake install ${step.id}');
    return 0;
  }
}

class _FakeAndroidKeystoreGenerationService
    extends AndroidKeystoreGenerationService {
  final calls = <_GenerateKeystoreCall>[];

  @override
  Future<AndroidKeystoreGenerationResult> generate({
    required String projectPath,
    String keyAlias = defaultAndroidKeyAlias,
    String? storePassword,
    bool forceRecreate = false,
    String? distinguishedName,
  }) async {
    final alias = keyAlias.trim().isEmpty
        ? defaultAndroidKeyAlias
        : keyAlias.trim();
    calls.add(
      _GenerateKeystoreCall(
        projectPath: projectPath,
        keyAlias: alias,
        storePassword: storePassword?.trim() ?? '',
        forceRecreate: forceRecreate,
      ),
    );

    final keystorePath =
        '$projectPath${Platform.pathSeparator}android'
        '${Platform.pathSeparator}fastlane${Platform.pathSeparator}keys'
        '${Platform.pathSeparator}$alias.jks';
    final password = (storePassword?.trim().isEmpty ?? true)
        ? 'dialog-secret'
        : storePassword!.trim();
    return AndroidKeystoreGenerationResult(
      keystorePath: keystorePath,
      envPropertiesPath:
          '$projectPath${Platform.pathSeparator}android'
          '${Platform.pathSeparator}env.properties',
      keyPropertiesPath:
          '$projectPath${Platform.pathSeparator}android'
          '${Platform.pathSeparator}key.properties',
      keyAlias: alias,
      storePassword: password,
      keyPassword: password,
      envKeystorePath: 'fastlane/keys/$alias.jks',
      keyPropertiesStoreFile: '../fastlane/keys/$alias.jks',
    );
  }
}

class _GenerateKeystoreCall {
  const _GenerateKeystoreCall({
    required this.projectPath,
    required this.keyAlias,
    required this.storePassword,
    required this.forceRecreate,
  });

  final String projectPath;
  final String keyAlias;
  final String storePassword;
  final bool forceRecreate;
}

class _NoopReleaseInstallerBuildExecutor
    implements ReleaseInstallerBuildExecutor {
  @override
  Future<int> buildWindowsRelease(ReleaseProject project) async => 0;

  @override
  Future<int> packageWindowsInstaller({
    required ReleaseProject project,
    required String versionName,
  }) async {
    return 0;
  }
}

class _FakeApiToolService extends ApiToolService {
  final requests = <ApiToolRequest>[];
  final timeouts = <Duration?>[];

  @override
  Future<ApiToolResponse> send(
    ApiToolRequest request, {
    Duration? timeout,
    ApiToolCancellationToken? cancelToken,
  }) async {
    requests.add(request);
    timeouts.add(timeout);
    return const ApiToolResponse(
      statusCode: 200,
      reasonPhrase: 'OK',
      headers: {
        'content-type': ['application/json'],
      },
      body: '{\n  "ok": true\n}',
      bodyTruncated: false,
      durationMs: 18,
    );
  }
}
