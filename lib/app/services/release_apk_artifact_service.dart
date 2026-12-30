import 'dart:io';

import 'package:app_management_center/app/models/release_project.dart';
import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_auto_healer_service.dart';
import 'package:app_management_center/app/services/release_build_environment.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

abstract class ReleaseApkBuildExecutor {
  Future<int> buildReleaseApk(ReleaseProject project, {String? flavor});
}

class RunnerReleaseApkBuildExecutor implements ReleaseApkBuildExecutor {
  RunnerReleaseApkBuildExecutor(this.runner, {this.autoHealer});

  final ReleaseRunnerService runner;
  final ReleaseAutoHealerService? autoHealer;

  @override
  Future<int> buildReleaseApk(ReleaseProject project, {String? flavor}) async {
    Future<CommandRunResult> runBuild({required bool trackStep}) {
      return runner.runCommandWithOutput(
        workingDirectory: project.path,
        statusLabel: 'flutter build apk --release',
        activePath: 'deploy:build-release-apk',
        executable: runner.resolveFlutterExecutable(),
        arguments: [
          'build',
          'apk',
          '--release',
          if (flavor != null) ...['--flavor', flavor],
          ...ReleaseBuildEnvironment.flutterArguments(project.path),
        ],
        clearLog: false,
        projectName: project.name,
        allowDuringWorkflow: true,
        trackWorkflowStep: trackStep,
      );
    }

    final healer = autoHealer;
    if (healer == null) {
      return (await runBuild(trackStep: true)).exitCode;
    }

    final healed = await healer.runWithHealing<CommandRunResult>(
      context: ReleaseHealContext(
        projectPath: project.path,
        projectName: project.name,
        platform: ReleaseHealPlatform.android,
        flowSource: ReleaseHealFlowSource.apkBuild,
        stepLabel: 'Build APK Release',
        commandLabel: 'flutter build apk --release',
      ),
      execute: (attempt, state) async {
        final res = await runBuild(trackStep: attempt == 1);
        return HealedAttemptOutput<CommandRunResult>(
          succeeded: res.exitCode == 0,
          value: res,
          output: res.output,
          exitCode: res.exitCode,
          errorMessage: res.exitCode == 0
              ? null
              : 'Build APK lỗi, exit code ${res.exitCode}.',
        );
      },
    );
    return healed.succeeded ? 0 : (healed.lastExitCode ?? -1);
  }
}

class ReleaseApkArtifactService extends GetxService {
  ReleaseApkArtifactService({
    required ReleaseApkBuildExecutor buildExecutor,
    DateTime Function()? now,
  }) : _buildExecutor = buildExecutor,
       _now = now ?? DateTime.now;

  final ReleaseApkBuildExecutor _buildExecutor;
  final DateTime Function() _now;

  Future<ReleaseApkArtifact> buildAndRename({
    required ReleaseProject project,
    required String appDisplayName,
    String? flavor,
  }) async {
    _requiredPubspecVersion(project);

    final exitCode = await _buildExecutor.buildReleaseApk(
      project,
      flavor: flavor,
    );
    if (exitCode != 0) {
      throw ReleaseApkArtifactException(
        'Release APK build failed with exit code $exitCode.',
      );
    }

    final outputDirectory = _releaseApkOutputDirectory(project);
    final source = _findReleaseApk(outputDirectory, flavor);
    if (source == null) {
      throw ReleaseApkArtifactException(
        'Release APK was not found in ${outputDirectory.path}.',
      );
    }

    return _renameExistingApk(
      project: project,
      appDisplayName: appDisplayName,
      source: source,
      outputDirectory: outputDirectory,
      flavor: flavor,
    );
  }

  Future<ReleaseApkArtifact?> findExistingAndRename({
    required ReleaseProject project,
    required String appDisplayName,
    String? flavor,
  }) async {
    final outputDirectory = _releaseApkOutputDirectory(project);
    var source = _findReleaseApk(outputDirectory, flavor);
    if (source == null && flavor != null) {
      final versionName = _requiredPubspecVersion(
        project,
      ).split('+').first.trim();
      final existing = File(
        p.join(
          outputDirectory.path,
          _apkFileName(appDisplayName, versionName, _now(), flavor),
        ),
      );
      if (existing.existsSync()) source = existing;
    }
    if (source == null) return null;

    return _renameExistingApk(
      project: project,
      appDisplayName: appDisplayName,
      source: source,
      outputDirectory: outputDirectory,
      flavor: flavor,
    );
  }

  Directory _releaseApkOutputDirectory(ReleaseProject project) {
    return Directory(
      p.join(project.path, 'build', 'app', 'outputs', 'flutter-apk'),
    );
  }

  Future<ReleaseApkArtifact> _renameExistingApk({
    required ReleaseProject project,
    required String appDisplayName,
    required File source,
    required Directory outputDirectory,
    required String? flavor,
  }) async {
    final version = _requiredPubspecVersion(project);

    final versionName = version.split('+').first.trim();
    final buildDate = _now();
    final fileName = _apkFileName(
      appDisplayName,
      versionName,
      buildDate,
      flavor,
    );
    final target = File(p.join(outputDirectory.path, fileName));
    if (!p.equals(source.path, target.path)) {
      if (target.existsSync()) {
        await target.delete();
      }
      await source.rename(target.path);
    }

    return ReleaseApkArtifact(
      file: target,
      appDisplayName: appDisplayName.trim(),
      fullVersion: version,
      versionName: versionName,
      buildDate: buildDate,
    );
  }

  String _requiredPubspecVersion(ReleaseProject project) {
    final version = project.pubspecVersion?.trim();
    if (version == null || version.isEmpty) {
      throw const ReleaseApkArtifactException(
        'Project pubspec version is required to name the APK.',
      );
    }
    return version;
  }

  String _apkFileName(
    String appDisplayName,
    String versionName,
    DateTime buildDate,
    String? flavor,
  ) {
    final flavorSuffix = flavor == null ? '' : '_${_safeFileSegment(flavor)}';
    return '${_safeFileSegment(appDisplayName)}${flavorSuffix}_v'
        '${_safeFileSegment(versionName)}_${_dateLabel(buildDate)}.apk';
  }

  File? _findReleaseApk(Directory outputDirectory, String? flavor) {
    final name = flavor == null
        ? 'app-release.apk'
        : 'app-${flavor.toLowerCase()}-release.apk';
    final standard = File(p.join(outputDirectory.path, name));
    if (standard.existsSync()) return standard;
    if (flavor != null || !outputDirectory.existsSync()) return null;

    final candidates =
        outputDirectory.listSync().whereType<File>().where((file) {
          final name = p.basename(file.path).toLowerCase();
          return name.endsWith('.apk') &&
              !name.contains('debug') &&
              !name.contains('profile');
        }).toList()..sort((a, b) {
          return b.lastModifiedSync().compareTo(a.lastModifiedSync());
        });
    return candidates.isEmpty ? null : candidates.first;
  }

  String _safeFileSegment(String value) {
    final sanitized = value
        .trim()
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^[._]+|[._]+$'), '');
    if (sanitized.isEmpty) {
      throw const ReleaseApkArtifactException(
        'App name and version must contain valid filename characters.',
      );
    }
    return sanitized;
  }

  String _dateLabel(DateTime value) {
    final day = value.day.toString().padLeft(2, '0');
    final month = value.month.toString().padLeft(2, '0');
    return '${day}_${month}_${value.year}';
  }
}

class ReleaseApkArtifact {
  const ReleaseApkArtifact({
    required this.file,
    required this.appDisplayName,
    required this.fullVersion,
    required this.versionName,
    required this.buildDate,
  });

  final File file;
  final String appDisplayName;
  final String fullVersion;
  final String versionName;
  final DateTime buildDate;
}

class ReleaseApkArtifactException implements Exception {
  const ReleaseApkArtifactException(this.message);

  final String message;

  @override
  String toString() => message;
}
