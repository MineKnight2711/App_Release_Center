import 'dart:io';

import 'package:app_management_center/app/modules/flutter_migration/controllers/flutter_migration_controller.dart';
import 'package:app_management_center/app/modules/flutter_migration/models/migration_models.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/managed_toolchain_service.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/migration_process_runner.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/migration_project_source.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/migration_workspace_applier.dart';
import 'package:app_management_center/app/modules/flutter_migration/views/flutter_migration_view.dart';
import 'package:app_management_center/app/services/app_locale_service.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _StubProjectSource extends MigrationProjectSource {
  _StubProjectSource(this._items);

  final List<MigrationProjectCandidate> _items;

  @override
  Future<List<MigrationProjectCandidate>> loadCandidates() async => _items;
}

class _NoopProcessRunner implements MigrationProcessRunner {
  @override
  Future<MigrationProcessResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    String? stdinInput,
    Duration timeout = const Duration(minutes: 15),
    MigrationCancellationToken? cancellationToken,
    void Function(String line)? onOutputLine,
  }) async {
    return const MigrationProcessResult(
      exitCode: 0,
      commandDisplay: 'noop',
      stdout: 'Flutter 3.50.3 • Tools • Dart 3.14.3',
    );
  }
}

void main() {
  late Directory tempRoot;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
    tempRoot = await Directory.systemTemp.createTemp('amc_mig_widget_test_');
  });

  tearDown(() async {
    Get.reset();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  Directory createFixtureProject(String name) {
    final dir = Directory(p.join(tempRoot.path, name))..createSync();
    File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync('''
name: $name
environment:
  sdk: ^3.11.4
dependencies:
  flutter:
    sdk: flutter
''');
    File(
      p.join(dir.path, 'android/gradle/wrapper/gradle-wrapper.properties'),
    )
      ..createSync(recursive: true)
      ..writeAsStringSync(
        'distributionUrl=https\\://services.gradle.org/distributions/gradle-9.1.0-bin.zip\n',
      );
    File(p.join(dir.path, 'android/settings.gradle.kts'))
      ..createSync(recursive: true)
      ..writeAsStringSync('''
plugins {
    id("com.android.application") version "9.0.1" apply false
    id("org.jetbrains.kotlin.android") version "2.3.20" apply false
}
''');
    File(p.join(dir.path, 'android/app/build.gradle.kts'))
      ..createSync(recursive: true)
      ..writeAsStringSync('android { compileSdk = 37 }\n');
    File(p.join(dir.path, 'lib/main.dart'))
      ..createSync(recursive: true)
      ..writeAsStringSync("import 'package:flutter/material.dart';\n");
    return dir;
  }

  testWidgets('multi-project scan, diff preview, apply, rescan, and step switching render cleanly without overflow', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final p1 = createFixtureProject('tom360_copy');
    final p2 = createFixtureProject('second_app');

    final controller = FlutterMigrationController(
      projectSource: _StubProjectSource([
        MigrationProjectCandidate(
          path: p1.path,
          name: 'tom360_copy',
          origin: MigrationProjectOrigin.active,
        ),
        MigrationProjectCandidate(
          path: p2.path,
          name: 'second_app',
          origin: MigrationProjectOrigin.recent,
        ),
      ]),
      toolchainService: ManagedToolchainService(
        rootDirectory: Directory(p.join(tempRoot.path, 'tc')),
        processRunner: _NoopProcessRunner(),
        hostEnvironment: {'HOME': tempRoot.path, 'PATH': '/usr/bin'},
      ),
      workspaceApplier: MigrationWorkspaceApplier(
        storageRoot: Directory(p.join(tempRoot.path, 'store')),
      ),
      macStoreMode: false,
    );
    addTearDown(controller.dispose);

    await tester.runAsync(() => controller.initialize());
    await tester.pumpWidget(
      MaterialApp(
        theme: AppCyberTheme.themeData(AppThemeChoice.console),
        home: FlutterMigrationView(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    // Profile 3.50.3 and both projects are shown
    expect(find.text('Flutter 3.50.3'), findsWidgets);
    expect(find.byKey(const Key('migration-project-row-tom360_copy')), findsOneWidget);
    expect(find.byKey(const Key('migration-project-row-second_app')), findsOneWidget);

    // Select second project as well (first active project is auto-selected)
    await tester.tap(find.byKey(const Key('migration-project-row-second_app')));
    await tester.pumpAndSettle();

    // Scan selected projects -> switches to Diff & Apply step
    await tester.runAsync(() => controller.scanSelectedProjects());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('migration-apply-all')), findsOneWidget);
    expect(find.byKey(const Key('migration-diff-proj-tom360_copy')), findsOneWidget);
    expect(find.byKey(const Key('migration-diff-proj-second_app')), findsOneWidget);

    // Apply patches to both projects
    await tester.runAsync(() => controller.applySelectedProjects());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('migration-undo-project')), findsOneWidget);

    // Re-scan -> confirms all automated rules are satisfied!
    await tester.runAsync(
      () => controller.scanSelectedProjects(navigateToDiff: false),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Các quy tắc tự động cho project này đã hoàn thành.'),
      findsOneWidget,
    );

    // Navigate to Toolchain and Verify steps cleanly
    await tester.tap(find.byKey(const Key('migration-step-toolchain')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('migration-toolchain-install')), findsOneWidget);

    await tester.tap(find.byKey(const Key('migration-step-verify')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('migration-verify-run')), findsOneWidget);

    // Narrow viewport check (960x640) in English -> zero overflow!
    final localeSvc = Get.put(await AppLocaleService().init());
    await localeSvc.setLanguage(AppLanguage.en);
    tester.view.physicalSize = const Size(960, 640);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Mac App Store mode displays sandbox notice and disables local toolchain install', (tester) async {
    tester.view.physicalSize = const Size(1200, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final controller = FlutterMigrationController(
      projectSource: _StubProjectSource(const []),
      toolchainService: ManagedToolchainService(
        rootDirectory: Directory(p.join(tempRoot.path, 'tc')),
        processRunner: _NoopProcessRunner(),
      ),
      workspaceApplier: MigrationWorkspaceApplier(
        storageRoot: Directory(p.join(tempRoot.path, 'store')),
      ),
      macStoreMode: true,
    );
    addTearDown(controller.dispose);

    await tester.runAsync(() => controller.initialize());
    await tester.pumpWidget(
      MaterialApp(
        theme: AppCyberTheme.themeData(AppThemeChoice.console),
        home: FlutterMigrationView(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('migration-mac-store-banner')), findsOneWidget);

    await tester.tap(find.byKey(const Key('migration-step-toolchain')));
    await tester.pumpAndSettle();
    final installButton = tester.widget<FilledButton>(
      find.byKey(const Key('migration-toolchain-install')),
    );
    expect(installButton.onPressed, isNull);
  });
}
