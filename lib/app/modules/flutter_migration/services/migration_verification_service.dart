import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/migration_models.dart';
import '../models/migration_profile.dart';
import 'managed_toolchain_service.dart';
import 'migration_diagnostics_parser.dart';
import 'migration_process_runner.dart';
import 'migration_workspace_applier.dart';

/// Executes user-selected verification steps per project using the profile's
/// isolated Flutter/Dart/JDK/Android SDK toolchain. Each project runs
/// independently so one failure never drops another project's results.
class MigrationVerificationService {
  MigrationVerificationService({
    required this.toolchainService,
    required this.workspaceApplier,
    MigrationProcessRunner? processRunner,
    MigrationDiagnosticsParser? diagnosticsParser,
    DateTime Function()? now,
  }) : _runner = processRunner ?? const IoMigrationProcessRunner(),
       _parser = diagnosticsParser ?? const MigrationDiagnosticsParser(),
       _now = now ?? DateTime.now;

  final ManagedToolchainService toolchainService;
  final MigrationWorkspaceApplier workspaceApplier;
  final MigrationProcessRunner _runner;
  final MigrationDiagnosticsParser _parser;
  final DateTime Function() _now;

  /// Verifies a single [inspection] with [selectedSteps].
  Future<MigrationVerificationReport> verifyProject({
    required MigrationProjectInspection inspection,
    required MigrationProfile profile,
    required ToolchainStatusSnapshot toolchain,
    required Set<MigrationVerificationStep> selectedSteps,
    bool verifyBuildOnStagingCopy = false,
    MigrationCancellationToken? cancellationToken,
    void Function(MigrationVerificationStep step, String line)? onStepOutput,
  }) async {
    final startedAt = _now();
    final stepResults = <MigrationStepResult>[];

    // Check blocking SDK/JDK project conflicts before build!
    final blockingConflicts = inspection.conflicts
        .where((c) => c.blocksBuild)
        .toList(growable: false);
    if (blockingConflicts.isNotEmpty) {
      final summary = blockingConflicts
          .map((c) => '${c.location}: ${c.reason}')
          .join('\n');
      return MigrationVerificationReport(
        projectPath: inspection.projectPath,
        projectName: inspection.projectName,
        startedAt: startedAt,
        finishedAt: _now(),
        stepResults: const [],
        haltedByConflict: true,
        conflictSummary: summary,
      );
    }

    final flutterExe = toolchain.flutterPath;
    final dartExe = toolchain.dartPath;
    if (flutterExe == null || flutterExe.isEmpty) {
      return MigrationVerificationReport(
        projectPath: inspection.projectPath,
        projectName: inspection.projectName,
        startedAt: startedAt,
        finishedAt: _now(),
        stepResults: [
          MigrationStepResult(
            step: MigrationVerificationStep.pubGet,
            label: 'Kiểm tra toolchain',
            commandDisplay: 'flutter --version',
            exitCode: -1,
            duration: Duration.zero,
            output:
                'Chưa có Flutter ${profile.flutterVersion} hợp lệ. '
                'Hãy chạy "Cài công cụ còn thiếu" trước khi xác minh.',
            diagnostics: const [
              MigrationDiagnostic(
                category: MigrationDiagnosticCategory.sdkOrToolchainConflict,
                severity: MigrationIssueSeverity.blocking,
                message: 'Thiếu Flutter SDK đúng phiên bản trong profile.',
              ),
            ],
          ),
        ],
      );
    }

    final flutterRoot = p.dirname(p.dirname(flutterExe));
    final envBundle = await toolchainService.buildIsolatedEnvironment(
      profile: profile,
      flutterRootPath: flutterRoot,
      jdkHomePath: toolchain.jdkHomePath,
      androidSdkPath: toolchain.androidSdkPath,
    );

    // Quick runtime verification of Flutter version in this isolated environment.
    final verProbe = await _runner.run(
      flutterExe,
      const ['--version'],
      workingDirectory: inspection.projectPath,
      environment: envBundle.environment,
      includeParentEnvironment: false,
      cancellationToken: cancellationToken,
      timeout: const Duration(seconds: 30),
    );
    final parsedVer = ManagedToolchainService.parseFlutterVersionOutput(
      verProbe.combinedOutput,
    );

    String verifiedJava = '';
    if (toolchain.jdkHomePath != null && toolchain.jdkHomePath!.isNotEmpty) {
      final javaProbe = await _runner.run(
        toolchainService.javaExecutableIn(toolchain.jdkHomePath!),
        const ['-version'],
        environment: envBundle.environment,
        includeParentEnvironment: false,
        cancellationToken: cancellationToken,
        timeout: const Duration(seconds: 15),
      );
      verifiedJava = ManagedToolchainService.parseJavaVersionString(
        javaProbe.combinedOutput,
      );
    }

    // Ordered pipeline matching real dependency order.
    const orderedSteps = [
      MigrationVerificationStep.pubGet,
      MigrationVerificationStep.genL10n,
      MigrationVerificationStep.dartFixDryRun,
      MigrationVerificationStep.dartFixApply,
      MigrationVerificationStep.analyze,
      MigrationVerificationStep.widgetTest,
      MigrationVerificationStep.buildApkDebug,
    ];

    var incidentalChanges = <IncidentalBuildFileChange>[];
    String? incidentalBackupRunId;
    var usedStagingCopy = false;

    for (final step in orderedSteps) {
      if (!selectedSteps.contains(step)) continue;
      if (cancellationToken?.isCancelled == true) break;

      if (step == MigrationVerificationStep.genL10n && !inspection.usesGenL10n) {
        stepResults.add(
          const MigrationStepResult(
            step: MigrationVerificationStep.genL10n,
            label: 'flutter gen-l10n',
            commandDisplay: 'flutter gen-l10n',
            exitCode: 0,
            duration: Duration.zero,
            output: 'Bỏ qua: project không cấu hình gen-l10n.',
            skipped: true,
            skipReason: 'Project không dùng gen-l10n',
          ),
        );
        continue;
      }

      if (step == MigrationVerificationStep.widgetTest &&
          !Directory(p.join(inspection.projectPath, 'test')).existsSync()) {
        stepResults.add(
          const MigrationStepResult(
            step: MigrationVerificationStep.widgetTest,
            label: 'flutter test',
            commandDisplay: 'flutter test',
            exitCode: 0,
            duration: Duration.zero,
            output: 'Bỏ qua: project không có thư mục test/.',
            skipped: true,
            skipReason: 'Không có thư mục test/',
          ),
        );
        continue;
      }

      // Snapshot before dart fix --apply so fixes are also selectively undoable.
      PreCommandFileSnapshot? preDartFixSnapshot;
      if (step == MigrationVerificationStep.dartFixApply) {
        final dartRelPaths = _listDartFilesRelative(inspection.projectPath);
        preDartFixSnapshot = await workspaceApplier.captureFileSnapshot(
          projectPath: inspection.projectPath,
          relativePaths: dartRelPaths,
        );
      }

      // Snapshot before flutter build apk --debug (or stage a copy) to handle
      // Flutter's 7 built-in Android ProjectMigrators cleanly.
      PreCommandFileSnapshot? preBuildSnapshot;
      Directory? stagingDir;
      var workDir = inspection.projectPath;

      if (step == MigrationVerificationStep.buildApkDebug) {
        if (verifyBuildOnStagingCopy) {
          stagingDir = await _createStagingCopy(inspection.projectPath);
          workDir = stagingDir.path;
          usedStagingCopy = true;
          // Ensure pub get has run inside staging copy if .dart_tool wasn't copied.
          await _runner.run(
            flutterExe,
            const ['pub', 'get'],
            workingDirectory: workDir,
            environment: envBundle.environment,
            includeParentEnvironment: false,
            cancellationToken: cancellationToken,
            onOutputLine: (line) => onStepOutput?.call(step, line),
          );
        } else {
          preBuildSnapshot = await workspaceApplier.captureFileSnapshot(
            projectPath: inspection.projectPath,
            relativePaths: _trackedBuildConfigPaths(inspection),
          );
        }
      }

      try {
        final spec = _commandForStep(
          step: step,
          flutterExe: flutterExe,
          dartExe: (dartExe != null && dartExe.isNotEmpty) ? dartExe : flutterExe,
        );
        final res = await _runner.run(
          spec.executable,
          spec.arguments,
          workingDirectory: workDir,
          environment: envBundle.environment,
          includeParentEnvironment: false,
          cancellationToken: cancellationToken,
          onOutputLine: (line) => onStepOutput?.call(step, line),
        );

        final diagnostics = _parser.parse(
          step: step,
          output: res.combinedOutput,
          exitCode: res.exitCode,
        );

        stepResults.add(
          MigrationStepResult(
            step: step,
            label: spec.label,
            commandDisplay: res.commandDisplay,
            exitCode: res.exitCode,
            duration: res.duration,
            output: res.combinedOutput,
            diagnostics: diagnostics,
          ),
        );

        if (preDartFixSnapshot != null) {
          await workspaceApplier.recordIncidentalChanges(
            before: preDartFixSnapshot,
            projectName: inspection.projectName,
            kind: 'dart_fix',
          );
        }

        if (preBuildSnapshot != null) {
          final recorded = await workspaceApplier.recordIncidentalChanges(
            before: preBuildSnapshot,
            projectName: inspection.projectName,
            kind: 'build_incidental',
          );
          incidentalChanges = recorded.changes;
          incidentalBackupRunId = recorded.backupRunId;
        }

        // If pub get fails, subsequent analyze/test/build steps will only produce
        // cascading missing-package noise — stop remaining steps for THIS project only.
        if (step == MigrationVerificationStep.pubGet && res.exitCode != 0) {
          break;
        }
      } finally {
        if (stagingDir != null && await stagingDir.exists()) {
          try {
            await stagingDir.delete(recursive: true);
          } catch (_) {}
        }
      }
    }

    return MigrationVerificationReport(
      projectPath: inspection.projectPath,
      projectName: inspection.projectName,
      startedAt: startedAt,
      finishedAt: _now(),
      stepResults: stepResults,
      incidentalBuildChanges: incidentalChanges,
      incidentalBackupRunId: incidentalBackupRunId,
      verifiedInStagingCopy: usedStagingCopy,
      verifiedFlutterVersion: parsedVer.flutterVersion,
      verifiedDartVersion: parsedVer.dartVersion,
      verifiedJavaVersion: verifiedJava,
    );
  }

  ({String executable, List<String> arguments, String label}) _commandForStep({
    required MigrationVerificationStep step,
    required String flutterExe,
    required String dartExe,
  }) {
    return switch (step) {
      MigrationVerificationStep.pubGet => (
        executable: flutterExe,
        arguments: const ['pub', 'get'],
        label: 'flutter pub get',
      ),
      MigrationVerificationStep.genL10n => (
        executable: flutterExe,
        arguments: const ['gen-l10n'],
        label: 'flutter gen-l10n',
      ),
      MigrationVerificationStep.dartFixDryRun => (
        executable: dartExe,
        arguments: const ['fix', '--dry-run'],
        label: 'dart fix --dry-run',
      ),
      MigrationVerificationStep.dartFixApply => (
        executable: dartExe,
        arguments: const ['fix', '--apply'],
        label: 'dart fix --apply',
      ),
      MigrationVerificationStep.analyze => (
        executable: flutterExe,
        arguments: const ['analyze', '--no-pub'],
        label: 'flutter analyze',
      ),
      MigrationVerificationStep.widgetTest => (
        executable: flutterExe,
        arguments: const ['test', '--no-pub'],
        label: 'flutter test',
      ),
      MigrationVerificationStep.buildApkDebug => (
        executable: flutterExe,
        arguments: const ['build', 'apk', '--debug'],
        label: 'flutter build apk --debug',
      ),
    };
  }

  List<String> _trackedBuildConfigPaths(MigrationProjectInspection inspection) {
    final paths = <String>{
      'pubspec.yaml',
      'l10n.yaml',
      'android/gradle.properties',
      'android/gradle/wrapper/gradle-wrapper.properties',
      'android/settings.gradle',
      'android/settings.gradle.kts',
      'android/build.gradle',
      'android/build.gradle.kts',
      'android/app/build.gradle',
      'android/app/build.gradle.kts',
      'android/app/CMakeLists.txt',
      'android/CMakeLists.txt',
      for (final plugin in inspection.internalPlugins) plugin.androidBuildFile,
    };
    return paths.toList()..sort();
  }

  List<String> _listDartFilesRelative(String projectPath) {
    final result = <String>[];
    for (final sub in const ['lib', 'test', 'integration_test']) {
      final dir = Directory(p.join(projectPath, sub));
      if (!dir.existsSync()) continue;
      for (final entity in dir.listSync(recursive: true, followLinks: false)) {
        if (entity is File && entity.path.endsWith('.dart')) {
          result.add(
            p.relative(entity.path, from: projectPath).replaceAll(r'\', '/'),
          );
        }
      }
    }
    return result;
  }

  Future<Directory> _createStagingCopy(String projectPath) async {
    final staging = await Directory.systemTemp.createTemp('amc_mig_verify_');
    const excludedDirs = {
      '.git',
      '.dart_tool',
      '.gradle',
      'build',
      'Pods',
      'DerivedData',
      '.symlinks',
    };

    Future<void> copyDir(Directory src, Directory dst) async {
      await dst.create(recursive: true);
      await for (final entity in src.list(followLinks: false)) {
        final name = p.basename(entity.path);
        if (entity is Directory) {
          if (excludedDirs.contains(name)) continue;
          await copyDir(entity, Directory(p.join(dst.path, name)));
        } else if (entity is File) {
          await entity.copy(p.join(dst.path, name));
        }
      }
    }

    await copyDir(Directory(projectPath), staging);
    return staging;
  }
}
