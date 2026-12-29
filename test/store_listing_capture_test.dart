import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_management_center/app/bindings/app_binding.dart';
import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/controllers/home_controller.dart';
import 'package:app_management_center/app/models/auth_models.dart';
import 'package:app_management_center/app/models/api_tool.dart';
import 'package:app_management_center/app/modules/plan_studio/models/work_item.dart';
import 'package:app_management_center/app/modules/plan_studio/services/plan_studio_runtime.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:app_management_center/app/services/api_tool_repository_service.dart';
import 'package:app_management_center/main.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ScreenshotPaths extends PathProviderPlatform {
  ScreenshotPaths(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

void main() {
  testWidgets('Capture AMC Store workspaces', (tester) async {
    final output = Directory(Platform.environment['AMC_LISTING_CAPTURE_DIR']!);
    final demo = Directory.systemTemp.createTempSync('amc-store-preview-');
    final project = Directory('${demo.path}/Northstar Mobile')..createSync();
    File(
      '${project.path}/pubspec.yaml',
    ).writeAsStringSync('name: northstar_mobile\nversion: 1.4.0+1\n');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(2160, 1215);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
      Get.reset();
    });
    SharedPreferences.setMockInitialValues({
      'app_locale_code': 'en',
      'theme_choice': 'console',
      'shell_sidebar_expanded': true,
    });
    PathProviderPlatform.instance = ScreenshotPaths(demo.path);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (_) async => null,
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('amc/background'),
      (_) async => null,
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      PlanStudioRuntime.channel,
      (_) async => null,
    );
    final key = GlobalKey();
    final initialized = await tester.runAsync(() async {
      final iconLoader = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await iconLoader.load();
      final font = File(
        Platform.isWindows
            ? 'C:/Windows/Fonts/segoeui.ttf'
            : '/System/Library/Fonts/Supplemental/Arial.ttf',
      );
      final data = ByteData.sublistView(await font.readAsBytes());
      for (final family in [
        'Ahem',
        'Segoe UI Variable',
        'Segoe UI',
        'JetBrains Mono',
      ]) {
        await (FontLoader(family)..addFont(Future.value(data))).load();
      }
      await AppBinding.initServices();
      final auth = Get.find<AuthService>();
      auth.profile.value = CurrentUserProfile(
        uid: 'store-demo',
        email: 'demo@example.com',
        displayName: 'Alex Morgan',
        teamId: 'northstar',
        teamName: 'Northstar Studio',
        role: TeamRole.dev,
        sessionExpiresAt: DateTime(2030),
      );
      auth.authStatus.value = AuthStatus.authenticated;
      final api = Get.find<ApiToolRepositoryService>();
      final updated = DateTime(2026, 12, 29);
      await api.saveApiToolCollections([
        ApiToolCollectionRoot(
          id: 'northstar',
          name: 'Northstar API',
          updatedAt: updated,
        ),
        ApiToolCollectionRoot(
          id: 'status',
          name: 'Service Health',
          updatedAt: updated,
        ),
      ]);
      await api.saveApiToolRequests([
        for (final (name, method, path) in [
          ('List projects', ApiToolMethod.get, 'projects'),
          ('Create project', ApiToolMethod.post, 'projects'),
          ('List milestones', ApiToolMethod.get, 'milestones'),
        ])
          ApiToolRequest(
            id: name,
            name: name,
            method: method,
            url: 'https://api.example.com/v1/$path',
            collectionId: 'northstar',
            updatedAt: updated,
          ),
        ApiToolRequest(
          id: 'health',
          name: 'Health check',
          method: ApiToolMethod.get,
          url: 'https://api.example.com/health',
          collectionId: 'status',
          updatedAt: updated,
        ),
      ]);
      output.createSync(recursive: true);
      return true;
    });
    expect(initialized, true);
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: const AppManagementCenterApp(backendConfigured: true),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    final home = Get.find<HomeController>();
    await tester.runAsync(() => home.loadProject(project.path));
    await tester.pump(const Duration(seconds: 2));
    final shell = Get.find<AppShellController>();

    Future<void> screenshot(String name) async {
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.takeException(), isNull);
      final saved = await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '${output.path}/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
        return true;
      });
      expect(saved, true);
    }

    final runtime = await tester.runAsync(() async {
      final planStudio = await PlanStudioRuntime.open();
      final repo = planStudio.repository;
      final current = await repo.ensureProject(project.path);
      final items = [
        ('Customer onboarding refresh', WorkStatus.backlog, 'Design'),
        ('Plan migration documentation', WorkStatus.backlog, 'Planning'),
        ('Review the launch checklist', WorkStatus.ready, 'Planning'),
        ('Audit empty states', WorkStatus.ready, 'Design'),
        ('Improve offline sync', WorkStatus.inProgress, 'Mobile'),
        ('Add project export', WorkStatus.inProgress, 'Mobile'),
        ('Confirm partner API credentials', WorkStatus.blocked, 'API'),
        ('Review checkout accessibility', WorkStatus.review, 'QA'),
        ('Test upgrade from 1.3', WorkStatus.review, 'QA'),
        ('Update the project changelog', WorkStatus.done, 'Release'),
        ('Refresh onboarding copy', WorkStatus.done, 'Design'),
      ];
      for (final (index, row) in items.indexed) {
        await repo.save(
          WorkItem(
            id: 'store-demo-$index',
            projectId: current.id,
            title: row.$1,
            type: WorkType.task,
            status: row.$2,
            labels: [row.$3],
            priority: index == 1 ? 'P1' : 'P2',
            blockedReason: row.$2 == WorkStatus.blocked
                ? 'Waiting for sandbox access'
                : '',
          ),
        );
      }
      await planStudio.start(onOpen: (_) {}, theme: () => 'console');
      return planStudio;
    });
    shell.openTool('planStudio', planProject: project.path);
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    expect(find.text('Nhắc hẹn chưa khởi động.'), findsNothing);
    await screenshot('01-plan-studio');
    shell.showWorkspace(ShellWorkspace.projects);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Tasks & Git').first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await screenshot('02-project-workspace');
    shell.showWorkspace(ShellWorkspace.tools);
    await screenshot('03-tool-workspace');
    shell.openTool('apiTool');
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Northstar API').last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('List projects').first);
    await tester.pump(const Duration(milliseconds: 300));
    await screenshot('04-api-tool');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      runtime!.dispose();
      await runtime.repository.close();
    });
  });
}
