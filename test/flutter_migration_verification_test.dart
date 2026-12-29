import 'dart:io';

import 'package:app_management_center/app/modules/flutter_migration/models/migration_models.dart';
import 'package:app_management_center/app/modules/flutter_migration/models/migration_profile.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/managed_toolchain_service.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/migration_process_runner.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/migration_verification_service.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/migration_workspace_applier.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/toolchain_catalog_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _ScriptedRunner implements MigrationProcessRunner {
  _ScriptedRunner(this.handler);

  final Future<MigrationProcessResult> Function(
    String executable,
    List<String> arguments,
    String? workingDirectory,
    Map<String, String>? environment,
  )
  handler;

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
    final res = await handler(executable, arguments, workingDirectory, environment);
    for (final line in res.combinedOutput.split('\n')) {
      if (line.isNotEmpty) onOutputLine?.call(line);
    }
    return res;
  }
}

void main() {
  const profile = MigrationProfileRegistry.flutter3503;
  late Directory tempRoot;
  late Directory storageDir;
  late Directory toolchainRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('amc_mig_verify_test_');
    storageDir = Directory(p.join(tempRoot.path, 'storage'))..createSync();
    toolchainRoot = Directory(p.join(tempRoot.path, 'toolchains'))..createSync();
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  ToolchainStatusSnapshot makeReadyToolchain() {
    final flutterExe = p.join(toolchainRoot.path, 'flutter', '3.50.3', 'bin', 'flutter');
    final dartExe = p.join(
      toolchainRoot.path,
      'flutter',
      '3.50.3',
      'bin',
      'cache',
      'dart-sdk',
      'bin',
      'dart',
    );
    final jdkHome = p.join(toolchainRoot.path, 'jdk', 'temurin-21');
    final sdkHome = p.join(toolchainRoot.path, 'android-sdk');
    return ToolchainStatusSnapshot(
      profileId: profile.id,
      checkedAt: DateTime(2026, 12, 29),
      managedRootPath: toolchainRoot.path,
      components: const [],
      requiredAndroidPackages: const ['platform-tools', 'platforms;android-36'],
      flutterPath: flutterExe,
      dartPath: dartExe,
      jdkHomePath: jdkHome,
      androidSdkPath: sdkHome,
    );
  }

  test('keeps project verification results isolated, parses material_ui mismatch, and halts conflicted project', () async {
    final projPass = Directory(p.join(tempRoot.path, 'proj_pass'))..createSync();
    Directory(p.join(projPass.path, 'test')).createSync();
    File(p.join(projPass.path, 'android', 'gradle.properties'))
      ..createSync(recursive: true)
      ..writeAsStringSync('android.useAndroidX=true\n');

    final projFail = Directory(p.join(tempRoot.path, 'proj_fail'))..createSync();
    Directory(p.join(projFail.path, 'test')).createSync();

    final projConflict = Directory(p.join(tempRoot.path, 'proj_conflict'))
      ..createSync();

    final runner = _ScriptedRunner((exe, args, cwd, env) async {
      if (args.contains('--version')) {
        return const MigrationProcessResult(
          exitCode: 0,
          commandDisplay: 'flutter --version',
          stdout: 'Flutter 3.50.3 • Tools • Dart 3.14.3',
        );
      }
      if (args.contains('-version')) {
        return const MigrationProcessResult(
          exitCode: 0,
          commandDisplay: 'java -version',
          stderr: 'openjdk version "21.0.8"',
        );
      }
      if (cwd == projFail.path && args.contains('analyze')) {
        return const MigrationProcessResult(
          exitCode: 1,
          commandDisplay: 'flutter analyze --no-pub',
          stdout:
              "error • The argument type 'ThemeData (where ThemeData is defined in package:material_ui/src/theme_data.dart)' can't be assigned to the parameter type 'ThemeData (where ThemeData is defined in package:flutter/src/material/theme_data.dart)' • lib/app.dart:42:18 • argument_type_not_assignable",
        );
      }
      return MigrationProcessResult(
        exitCode: 0,
        commandDisplay: '$exe ${args.join(' ')}',
        stdout: 'ok',
      );
    });

    final toolchainService = ManagedToolchainService(
      rootDirectory: toolchainRoot,
      processRunner: runner,
      host: const HostPlatformArch(
        os: MigrationHostOs.macos,
        arch: MigrationCpuArch.arm64,
      ),
      hostEnvironment: {'HOME': tempRoot.path, 'PATH': '/usr/bin'},
    );
    final applier = MigrationWorkspaceApplier(storageRoot: storageDir);
    final verifier = MigrationVerificationService(
      toolchainService: toolchainService,
      workspaceApplier: applier,
      processRunner: runner,
    );

    final tc = makeReadyToolchain();
    const steps = {
      MigrationVerificationStep.pubGet,
      MigrationVerificationStep.genL10n,
      MigrationVerificationStep.analyze,
      MigrationVerificationStep.widgetTest,
      MigrationVerificationStep.buildApkDebug,
    };

    final repPass = await verifier.verifyProject(
      inspection: MigrationProjectInspection(
        projectPath: projPass.path,
        projectName: 'proj_pass',
        profileId: profile.id,
        scannedAt: DateTime(2026),
        usesGenL10n: true,
      ),
      profile: profile,
      toolchain: tc,
      selectedSteps: steps,
    );

    final repFail = await verifier.verifyProject(
      inspection: MigrationProjectInspection(
        projectPath: projFail.path,
        projectName: 'proj_fail',
        profileId: profile.id,
        scannedAt: DateTime(2026),
      ),
      profile: profile,
      toolchain: tc,
      selectedSteps: steps,
    );

    final repConflict = await verifier.verifyProject(
      inspection: MigrationProjectInspection(
        projectPath: projConflict.path,
        projectName: 'proj_conflict',
        profileId: profile.id,
        scannedAt: DateTime(2026),
        conflicts: const [
          MigrationConflict(
            relativePath: 'android/gradle.properties',
            line: 1,
            settingName: 'org.gradle.java.home',
            foundValue: '/jdk-17',
            expectedValue: 'JDK 21',
            reason: 'Project pins JDK 17',
          ),
        ],
      ),
      profile: profile,
      toolchain: tc,
      selectedSteps: steps,
    );

    expect(repPass.allPassed, isTrue);
    expect(repPass.verifiedFlutterVersion, '3.50.3');
    expect(repPass.verifiedJavaVersion, '21.0.8');

    expect(repFail.hasFailures, isTrue);
    expect(
      repFail.allDiagnostics.any(
        (d) =>
            d.category == MigrationDiagnosticCategory.materialTypeMismatch &&
            d.filePath == 'lib/app.dart' &&
            d.line == 42,
      ),
      isTrue,
    );

    expect(repConflict.haltedByConflict, isTrue);
    expect(repConflict.stepResults, isEmpty);
  });

  test('detects and reverts incidental Flutter build-migrator edits, and supports staging-copy build', () async {
    final project = Directory(p.join(tempRoot.path, 'incidental_proj'))
      ..createSync();
    final gradleProps = File(p.join(project.path, 'android', 'gradle.properties'))
      ..createSync(recursive: true)
      ..writeAsStringSync('android.useAndroidX=true\n');

    final runner = _ScriptedRunner((exe, args, cwd, env) async {
      if (args.contains('--version')) {
        return const MigrationProcessResult(
          exitCode: 0,
          commandDisplay: 'flutter --version',
          stdout: 'Flutter 3.50.3 • Tools • Dart 3.14.3',
        );
      }
      if (args.contains('-version')) {
        return const MigrationProcessResult(
          exitCode: 0,
          commandDisplay: 'java -version',
          stderr: 'openjdk version "21.0.8"',
        );
      }
      if (args.contains('apk') && cwd != null) {
        // Simulate Flutter's built-in DisableBuiltInKotlinMigration editing gradle.properties!
        final f = File(p.join(cwd, 'android', 'gradle.properties'));
        f.writeAsStringSync(
          '${f.readAsStringSync()}# auto-migrated by flutter\nandroid.builtInKotlin=false\n',
        );
      }
      return MigrationProcessResult(
        exitCode: 0,
        commandDisplay: '$exe ${args.join(' ')}',
        stdout: 'Built build/app/outputs/flutter-apk/app-debug.apk',
      );
    });

    final toolchainService = ManagedToolchainService(
      rootDirectory: toolchainRoot,
      processRunner: runner,
      host: const HostPlatformArch(
        os: MigrationHostOs.macos,
        arch: MigrationCpuArch.arm64,
      ),
      hostEnvironment: {'HOME': tempRoot.path, 'PATH': '/usr/bin'},
    );
    final applier = MigrationWorkspaceApplier(storageRoot: storageDir);
    final verifier = MigrationVerificationService(
      toolchainService: toolchainService,
      workspaceApplier: applier,
      processRunner: runner,
    );
    final inspection = MigrationProjectInspection(
      projectPath: project.path,
      projectName: 'incidental_proj',
      profileId: profile.id,
      scannedAt: DateTime(2026),
    );

    // Mode 1: Staging copy leaves real workspace untouched!
    final stagingReport = await verifier.verifyProject(
      inspection: inspection,
      profile: profile,
      toolchain: makeReadyToolchain(),
      selectedSteps: const {MigrationVerificationStep.buildApkDebug},
      verifyBuildOnStagingCopy: true,
    );
    expect(stagingReport.allPassed, isTrue);
    expect(stagingReport.verifiedInStagingCopy, isTrue);
    expect(gradleProps.readAsStringSync(), 'android.useAndroidX=true\n');

    // Mode 2: Direct build captures incidental diff + backupRunId for 1-click revert!
    final directReport = await verifier.verifyProject(
      inspection: inspection,
      profile: profile,
      toolchain: makeReadyToolchain(),
      selectedSteps: const {MigrationVerificationStep.buildApkDebug},
      verifyBuildOnStagingCopy: false,
    );
    expect(directReport.allPassed, isTrue);
    expect(directReport.incidentalBuildChanges, hasLength(1));
    expect(
      directReport.incidentalBuildChanges.single.relativePath,
      'android/gradle.properties',
    );
    expect(directReport.incidentalBackupRunId, isNotNull);
    expect(gradleProps.readAsStringSync(), contains('android.builtInKotlin=false'));

    final undo = await applier.undoRun(
      runId: directReport.incidentalBackupRunId!,
      projectPath: project.path,
    );
    expect(undo.succeeded, isTrue);
    expect(gradleProps.readAsStringSync(), 'android.useAndroidX=true\n');
  });
}
