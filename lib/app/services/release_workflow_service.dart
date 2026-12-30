import 'dart:async';
import 'dart:io';
import '../modules/analytics/feature_analytics_service.dart';

import 'package:app_management_center/app/models/ch_play_version_snapshot.dart';
import 'package:app_management_center/app/models/release_fastlane_lane.dart';
import 'package:app_management_center/app/models/release_project.dart';
import 'package:app_management_center/app/models/release_script.dart';
import 'package:app_management_center/app/models/release_workflow.dart';
import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_auto_healer_service.dart';
import 'package:app_management_center/app/services/android_cicd_clone_service.dart';
import 'package:app_management_center/app/services/ch_play_project_inspector_service.dart';
import 'package:app_management_center/app/services/ch_play_version_check_service.dart';
import 'package:app_management_center/app/services/release_note_generation_service.dart';
import 'package:app_management_center/app/services/release_push_messages.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/services/script_catalog_service.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

class ReleaseWorkflowService extends GetxService {
  ReleaseWorkflowService({
    required this.runner,
    required this.catalog,
    required this.chPlayInspector,
    required this.chPlayVersionChecker,
    required this.releaseNotesGenerator,
    this.autoHealer,
    this.analytics,
    this.verificationInterval = const Duration(seconds: 15),
    this.verificationTimeout = const Duration(minutes: 5),
  });

  final ReleaseRunnerService runner;
  final ScriptCatalogService catalog;
  final ChPlayProjectInspectorService chPlayInspector;
  final ChPlayVersionCheckService chPlayVersionChecker;
  final ReleaseNoteGenerationService releaseNotesGenerator;
  final ReleaseAutoHealerService? autoHealer;
  final FeatureAnalyticsService? analytics;
  final Duration verificationInterval;
  final Duration verificationTimeout;

  final currentRun = Rxn<ReleaseWorkflowRun>();
  final isPreparing = false.obs;

  ReleaseWorkflowConfig? _config;
  ReleaseWorkflowPostProcessor? _postProcessor;
  bool _cancelRequested = false;
  bool _postProcessingCompleted = false;
  String? _postProcessingWarning;

  bool get isRunning => currentRun.value?.isRunning ?? false;
  bool get canRetry => currentRun.value?.retryableStep != null && !isRunning;

  Future<ReleaseWorkflowRun> prepare(ReleaseWorkflowConfig config) async {
    if (isRunning || runner.isBusy) {
      throw const ReleaseWorkflowException(
        'Đợi lệnh đang chạy xong rồi chuẩn bị release.',
      );
    }

    isPreparing.value = true;
    _config = config;
    _postProcessor = null;
    _cancelRequested = false;
    _postProcessingCompleted = false;
    _postProcessingWarning = null;
    final createdAt = DateTime.now();
    try {
      final normalizedTrack = config.track.trim().toLowerCase();
      if (!_supportedTracks.contains(normalizedTrack)) {
        throw ReleaseWorkflowException(
          'Track CH Play không hỗ trợ: ${config.track}.',
        );
      }
      if (!config.credentials.hasGooglePlayJson) {
        throw const ReleaseWorkflowException(
          'Phải có thông tin service-account của Google Play.',
        );
      }
      if (config.playProject.applicationId.trim().isEmpty) {
        throw const ReleaseWorkflowException(
          'Dự án CH Play đang quản lý cần có application ID.',
        );
      }
      if (!config.project.androidDirectory.existsSync()) {
        throw const ReleaseWorkflowException(
          'Dự án đang chọn không có thư mục android.',
        );
      }

      final versionCodeScript = _requiredScript(
        config.project,
        ReleaseScriptKind.versionCode,
      );
      final versionNameScript = _requiredScript(
        config.project,
        ReleaseScriptKind.versionName,
      );
      final commitScript = _requiredScript(
        config.project,
        ReleaseScriptKind.commit,
      );
      if (!versionCodeScript.isShellScript ||
          !versionNameScript.isShellScript ||
          !commitScript.isShellScript) {
        throw const ReleaseWorkflowException(
          'Phần tự động version và commit phải dùng đúng các shell script được hỗ trợ.',
        );
      }

      final fastfile = File(
        p.join(config.project.path, 'android', 'fastlane', 'Fastfile'),
      );
      if (!fastfile.existsSync()) {
        throw const ReleaseWorkflowException(
          'Phải có android/fastlane/Fastfile mới release được.',
        );
      }

      final gitRoot = await _runGit(
        config.project.path,
        const ['rev-parse', '--show-toplevel'],
        failureMessage: 'Dự án đang chọn không phải Git repository.',
      );
      if (gitRoot.output.trim().isEmpty) {
        throw const ReleaseWorkflowException(
          'Dự án đang chọn không phải Git repository.',
        );
      }
      final branchResult = await _runGit(config.project.path, const [
        'rev-parse',
        '--abbrev-ref',
        'HEAD',
      ]);
      final branch = branchResult.output.trim();
      if (branch.isEmpty || branch == 'HEAD') {
        throw const ReleaseWorkflowException(
          'Release cần một branch Git có tên, không chạy ở detached HEAD.',
        );
      }
      await _runGit(
        config.project.path,
        const ['remote', 'get-url', 'origin'],
        failureMessage: 'Phải có remote origin trước khi release.',
      );

      final localVersion = await chPlayInspector.readLocalVersion(
        config.project.path,
      );
      if (localVersion == null) {
        throw const ReleaseWorkflowException(
          'Version trong pubspec.yaml phải theo dạng <versionName>+<versionCode>.',
        );
      }

      final trackedProject = config.playProject.copyWith(
        track: normalizedTrack,
      );
      final snapshot = await chPlayVersionChecker.refreshProject(
        project: trackedProject,
        credentials: config.credentials,
      );
      final storeCode = snapshot.storeVersionCode;
      if (storeCode == null) {
        throw ReleaseWorkflowException(
          snapshot.message.isEmpty
              ? 'Không đọc được version code hiện tại trên CH Play.'
              : snapshot.message,
        );
      }

      final next = _nextVersion(
        local: localVersion,
        storeCode: storeCode,
        lastRelease: await _lastAndroidRelease(config.project.path),
        config: config,
        track: normalizedTrack,
      );
      final nextName = next.name;
      final nextCode = next.code;
      final statusResult = await _runGit(config.project.path, const [
        'status',
        '--porcelain',
      ]);
      final changedFiles = statusResult.output
          .split(RegExp(r'\r?\n'))
          .map(
            (line) => line.length > 3 ? line.substring(3).trim() : line.trim(),
          )
          .where((line) => line.isNotEmpty)
          .toList(growable: false);
      final supportsSplit = await _supportsSplitBuildDeploy(fastfile);
      final androidFlavor = AndroidCicdCloneService.resolveReleaseFlavor(
        config.project.path,
      );
      if (!supportsSplit) {
        _requiredScript(config.project, ReleaseScriptKind.deploy);
      }

      final steps = <ReleaseWorkflowStepRun>[
        ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.preflight,
          label: 'Preflight',
          status: ReleaseStepStatus.succeeded,
          startedAt: createdAt,
          finishedAt: DateTime.now(),
          logLines: [
            'Branch Git: $branch',
            'Track: $normalizedTrack',
            if (androidFlavor != null) 'Android flavor: $androidFlavor',
            'Version hiện tại: ${localVersion.raw}',
            'Version code trên CH Play ($normalizedTrack): $storeCode',
            'Version kế tiếp: $nextName+$nextCode',
            next.reason,
            if (changedFiles.isEmpty)
              'Working tree sạch.'
            else
              '${changedFiles.length} thay đổi đang có sẽ được commit.',
            supportsSplit
                ? 'Fastlane hỗ trợ tách riêng build và upload.'
                : 'Fastlane kiểu cũ: build và deploy sẽ chạy gộp.',
          ],
        ),
        const ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.versionCode,
          label: 'Version code',
        ),
        const ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.versionName,
          label: 'Version name',
        ),
        const ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.releaseNotes,
          label: 'Release note',
        ),
        const ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.commit,
          label: 'Commit & push',
        ),
        if (supportsSplit) ...const [
          ReleaseWorkflowStepRun(
            kind: ReleaseWorkflowStepKind.build,
            label: 'Build AAB',
          ),
          ReleaseWorkflowStepRun(
            kind: ReleaseWorkflowStepKind.deploy,
            label: 'Deploy',
          ),
        ] else
          const ReleaseWorkflowStepRun(
            kind: ReleaseWorkflowStepKind.legacyBuildDeploy,
            label: 'Build & Deploy (kiểu cũ)',
          ),
        const ReleaseWorkflowStepRun(
          kind: ReleaseWorkflowStepKind.release,
          label: 'Release',
        ),
      ];

      final run = ReleaseWorkflowRun(
        id: 'release_${createdAt.microsecondsSinceEpoch}',
        projectPath: config.project.path,
        projectName: config.playProject.name,
        track: normalizedTrack,
        currentBranch: branch,
        currentVersion: localVersion.raw,
        proposedVersion: '$nextName+$nextCode',
        changedFiles: changedFiles,
        supportsSplitBuildDeploy: supportsSplit,
        androidFlavor: androidFlavor,
        steps: steps,
        createdAt: createdAt,
      );
      currentRun.value = run;
      return run;
    } catch (error) {
      final message = error.toString();
      currentRun.value = ReleaseWorkflowRun(
        id: 'release_${createdAt.microsecondsSinceEpoch}',
        projectPath: config.project.path,
        projectName: config.playProject.name,
        track: config.track,
        currentBranch: '',
        currentVersion: config.project.pubspecVersion ?? '-',
        proposedVersion: '-',
        changedFiles: const [],
        supportsSplitBuildDeploy: false,
        steps: [
          ReleaseWorkflowStepRun(
            kind: ReleaseWorkflowStepKind.preflight,
            label: 'Preflight',
            status: ReleaseStepStatus.failed,
            startedAt: createdAt,
            finishedAt: DateTime.now(),
            error: message,
            logLines: [message],
          ),
        ],
        createdAt: createdAt,
        finishedAt: DateTime.now(),
      );
      if (error is ReleaseWorkflowException) rethrow;
      throw ReleaseWorkflowException(message);
    } finally {
      isPreparing.value = false;
    }
  }

  Future<ReleaseWorkflowRun> start({
    ReleaseWorkflowPostProcessor? postProcessor,
    bool trackUsage = true,
    AnalyticsSource source = AnalyticsSource.module,
  }) async {
    final run = currentRun.value;
    final config = _config;
    if (run == null || config == null) {
      throw const ReleaseWorkflowException('Chuẩn bị release trước đã.');
    }
    if (run.steps.first.status != ReleaseStepStatus.succeeded) {
      throw const ReleaseWorkflowException(
        'Preflight phải qua thì mới release được.',
      );
    }
    if (isRunning || runner.isBusy) {
      throw const ReleaseWorkflowException('Đang có lệnh chạy rồi.');
    }

    _postProcessor = postProcessor;
    _cancelRequested = false;
    runner.clearLog();
    final pendingCount = run.steps
        .where((step) => step.status == ReleaseStepStatus.pending)
        .length;
    final extraPostSteps = config.postReleaseStepCount > 1
        ? config.postReleaseStepCount - 1
        : 0;
    runner.beginWorkflow(
      totalSteps: pendingCount + extraPostSteps,
      label: 'Release ${run.projectName} to ${run.track}',
    );
    currentRun.value = run.copyWith(
      startedAt: run.startedAt ?? DateTime.now(),
      clearFinishedAt: true,
    );
    final operation = trackUsage && pendingCount > 0
        ? analytics?.begin(source, feature: AnalyticsFeature.releaseAndroid)
        : null;
    return _runPendingSteps(operation);
  }

  Future<void> cancel() async {
    if (!isRunning) return;
    _cancelRequested = true;
    await runner.stop();
  }

  Future<ReleaseWorkflowRun> retryFailedStep({bool trackUsage = true}) async {
    final run = currentRun.value;
    if (run == null || run.retryableStep == null) {
      throw const ReleaseWorkflowException('Không có bước nào để chạy lại.');
    }
    if (isRunning || runner.isBusy) {
      throw const ReleaseWorkflowException('Đang có lệnh chạy rồi.');
    }

    final retryIndex = run.steps.indexOf(run.retryableStep!);
    final steps = run.steps.toList();
    for (var index = retryIndex; index < steps.length; index++) {
      if (steps[index].status == ReleaseStepStatus.succeeded ||
          steps[index].status == ReleaseStepStatus.skipped) {
        continue;
      }
      steps[index] = steps[index].copyWith(
        status: ReleaseStepStatus.pending,
        clearStartedAt: true,
        clearFinishedAt: true,
        clearExitCode: true,
        logLines: const [],
        clearError: true,
        retryable: false,
        clearErrorCategory: true,
        errorExcluded: false,
        healAttempts: const [],
      );
    }
    currentRun.value = run.copyWith(steps: steps, clearFinishedAt: true);
    return start(
      postProcessor: _postProcessor,
      trackUsage: trackUsage,
      source: AnalyticsSource.retry,
    );
  }

  Future<ReleaseWorkflowRun> resume() => retryFailedStep();

  Future<ReleaseWorkflowRun> _runPendingSteps(
    AnalyticsOperation? operation,
  ) async {
    var succeeded = true;
    final initialRun = currentRun.value!;
    try {
      for (var index = 0; index < initialRun.steps.length; index++) {
        final step = currentRun.value!.steps[index];
        if (step.status != ReleaseStepStatus.pending) continue;
        if (_cancelRequested) {
          _updateStep(
            index,
            step.copyWith(
              status: ReleaseStepStatus.canceled,
              startedAt: DateTime.now(),
              finishedAt: DateTime.now(),
              error: 'Đã huỷ release.',
            ),
          );
          succeeded = false;
          break;
        }

        final outcome = await _executeStep(index, step.kind);
        if (outcome == ReleaseStepStatus.failed ||
            outcome == ReleaseStepStatus.canceled) {
          succeeded = false;
          break;
        }
      }
    } finally {
      final next = currentRun.value!;
      final completed =
          succeeded &&
          next.steps.every(
            (step) =>
                step.status == ReleaseStepStatus.succeeded ||
                step.status == ReleaseStepStatus.warning ||
                step.status == ReleaseStepStatus.skipped,
          );
      currentRun.value = next.copyWith(finishedAt: DateTime.now());
      runner.finishWorkflow(success: completed);
      if (_cancelRequested) {
        analytics?.cancel(operation);
      } else if (completed) {
        analytics?.succeed(
          operation,
          result: next.hasWarning
              ? AnalyticsResult.warning
              : AnalyticsResult.succeeded,
        );
      } else {
        analytics?.fail(operation, AnalyticsFailure.workflow);
      }
      // A release someone stopped on purpose needs no buzz.
      if (!_cancelRequested) {
        runner.notifyRelease(
          androidReleasePush(currentRun.value!, completed: completed),
        );
      }
    }
    return currentRun.value!;
  }

  Future<ReleaseStepStatus> _executeStep(
    int index,
    ReleaseWorkflowStepKind kind,
  ) async {
    final startedAt = DateTime.now();
    final original = currentRun.value!.steps[index];
    _updateStep(
      index,
      original.copyWith(
        status: ReleaseStepStatus.running,
        startedAt: startedAt,
        clearFinishedAt: true,
        clearError: true,
      ),
    );

    try {
      final result = await switch (kind) {
        ReleaseWorkflowStepKind.versionCode => _updateVersionCode(),
        ReleaseWorkflowStepKind.versionName => _updateVersionName(),
        ReleaseWorkflowStepKind.releaseNotes => _generateReleaseNotes(),
        ReleaseWorkflowStepKind.commit => _commitAndPush(),
        ReleaseWorkflowStepKind.build => _buildAab(),
        ReleaseWorkflowStepKind.deploy => _deployBuiltAab(),
        ReleaseWorkflowStepKind.legacyBuildDeploy => _legacyBuildAndDeploy(),
        ReleaseWorkflowStepKind.release => _verifyAndPostProcess(),
        ReleaseWorkflowStepKind.preflight => Future.value(const _StepResult()),
      };

      if (_cancelRequested) {
        _updateStep(
          index,
          currentRun.value!.steps[index].copyWith(
            status: ReleaseStepStatus.canceled,
            finishedAt: DateTime.now(),
            exitCode: result.exitCode,
            logLines: result.logLines,
            error: 'Đã huỷ release.',
            artifactPath: result.artifactPath,
          ),
        );
        return ReleaseStepStatus.canceled;
      }

      final status = result.warning == null
          ? ReleaseStepStatus.succeeded
          : ReleaseStepStatus.warning;
      _updateStep(
        index,
        currentRun.value!.steps[index].copyWith(
          status: status,
          finishedAt: DateTime.now(),
          exitCode: result.exitCode,
          logLines: result.logLines,
          error: result.warning,
          artifactPath: result.artifactPath,
          retryable: result.warning != null && result.retryableWarning,
          errorCategory: result.errorCategory,
          healAttempts: result.healAttempts,
        ),
      );
      if (result.artifactPath != null) {
        currentRun.value = currentRun.value!.copyWith(
          artifactPath: result.artifactPath,
        );
      }
      return status;
    } catch (error) {
      final healedError = error is _HealedWorkflowException ? error : null;
      final message = healedError?.message ?? error.toString();
      _updateStep(
        index,
        currentRun.value!.steps[index].copyWith(
          status: _cancelRequested
              ? ReleaseStepStatus.canceled
              : ReleaseStepStatus.failed,
          finishedAt: DateTime.now(),
          exitCode: healedError?.exitCode,
          error: message,
          logLines: [
            ...currentRun.value!.steps[index].logLines,
            if (healedError != null) ...healedError.logLines,
            message,
          ],
          errorCategory: healedError?.diagnosis?.category.name,
          errorExcluded: healedError?.diagnosis?.isExcluded ?? false,
          healAttempts: healedError?.healAttempts ?? const [],
        ),
      );
      runner.appendSystemLog(message);
      return _cancelRequested
          ? ReleaseStepStatus.canceled
          : ReleaseStepStatus.failed;
    }
  }

  Future<_StepResult> _updateVersionCode() async {
    final config = _config!;
    final run = currentRun.value!;
    final parts = run.proposedVersion.split('+');
    final nextName = parts.first;
    final nextCode = parts.last;
    final nextCodeInt = int.tryParse(nextCode);
    final script = _requiredScript(
      config.project,
      ReleaseScriptKind.versionCode,
    );

    return _withPlayEnvironment((environment) async {
      Future<CommandRunResult> runScript({required bool trackStep}) {
        return runner.runWithOutput(
          project: config.project,
          script: script,
          args: ['manual', nextCode],
          environment: environment,
          clearLog: false,
          allowDuringWorkflow: true,
          trackWorkflowStep: trackStep,
        );
      }

      final healer = autoHealer;
      if (healer == null) {
        final result = await runScript(trackStep: true);
        _requireSuccess(result, 'Cập nhật version code');
        return _StepResult(
          exitCode: result.exitCode,
          logLines: _outputLines(result.output),
        );
      }

      final healed = await healer.runWithHealing<CommandRunResult>(
        context: ReleaseHealContext(
          projectPath: config.project.path,
          projectName: config.playProject.name,
          platform: ReleaseHealPlatform.android,
          flowSource: ReleaseHealFlowSource.androidWorkflow,
          stepLabel: 'Version code',
          commandLabel: 'bash ${script.fileName} manual $nextCode',
          enableAutoHeal: config.enableAutoHeal,
          currentVersionCode: nextCodeInt,
          targetVersionName: nextName,
          targetVersionCode: nextCodeInt,
          geminiApiKeyOverride: config.geminiApiKey,
        ),
        isCanceled: () => _cancelRequested,
        requestApproval: config.onApproveFix,
        execute: (attempt, state) async {
          if (state.directVersionSynced && nextCodeInt != null) {
            final verified = await chPlayInspector.readLocalVersion(
              config.project.path,
            );
            if (verified != null && verified.code == nextCodeInt) {
              const msg =
                  '[Auto-Heal] Đã đồng bộ trực tiếp versionCode trong pubspec.yaml.';
              runner.appendSystemLog(msg);
              return const HealedAttemptOutput<CommandRunResult>(
                succeeded: true,
                value: CommandRunResult(exitCode: 0, output: '$msg\n'),
                output: '$msg\n',
                exitCode: 0,
              );
            }
          }
          final res = await runScript(trackStep: attempt == 1);
          return HealedAttemptOutput<CommandRunResult>(
            succeeded: res.exitCode == 0,
            value: res,
            output: res.output,
            exitCode: res.exitCode,
            errorMessage: res.exitCode == 0
                ? null
                : 'Cập nhật version code lỗi, exit code ${res.exitCode}.',
          );
        },
      );

      if (!healed.succeeded || healed.value == null) {
        throw _HealedWorkflowException(
          healed.lastErrorMessage ??
              'Cập nhật version code lỗi, exit code ${healed.lastExitCode ?? -1}.',
          exitCode: healed.lastExitCode,
          logLines: _outputLines(healed.lastOutput),
          diagnosis: healed.diagnosis,
          healAttempts: healed.attemptSummaries,
        );
      }

      return _StepResult(
        exitCode: healed.value!.exitCode,
        logLines: _outputLines(healed.value!.output),
        errorCategory: healed.diagnosis?.category.name,
        healAttempts: healed.attemptSummaries,
      );
    });
  }

  Future<_StepResult> _updateVersionName() async {
    final config = _config!;
    final run = currentRun.value!;
    final parts = run.proposedVersion.split('+');
    final nextName = parts.first;
    final nextCodeInt = int.tryParse(parts.last);
    final script = _requiredScript(
      config.project,
      ReleaseScriptKind.versionName,
    );

    Future<CommandRunResult> runScript({required bool trackStep}) {
      return runner.runWithOutput(
        project: config.project,
        script: script,
        args: ['manual', nextName],
        environment: _baseEnvironment,
        clearLog: false,
        allowDuringWorkflow: true,
        trackWorkflowStep: trackStep,
      );
    }

    final healer = autoHealer;
    if (healer == null) {
      final result = await runScript(trackStep: true);
      _requireSuccess(result, 'Cập nhật version name');
      return _StepResult(
        exitCode: result.exitCode,
        logLines: _outputLines(result.output),
      );
    }

    final healed = await healer.runWithHealing<CommandRunResult>(
      context: ReleaseHealContext(
        projectPath: config.project.path,
        projectName: config.playProject.name,
        platform: ReleaseHealPlatform.android,
        flowSource: ReleaseHealFlowSource.androidWorkflow,
        stepLabel: 'Version name',
        commandLabel: 'bash ${script.fileName} manual $nextName',
        enableAutoHeal: config.enableAutoHeal,
        currentVersionCode: nextCodeInt,
        targetVersionName: nextName,
        targetVersionCode: nextCodeInt,
        geminiApiKeyOverride: config.geminiApiKey,
      ),
      isCanceled: () => _cancelRequested,
      requestApproval: config.onApproveFix,
      execute: (attempt, state) async {
        if (state.directVersionSynced) {
          final verified = await chPlayInspector.readLocalVersion(
            config.project.path,
          );
          if (verified != null && verified.name == nextName) {
            const msg =
                '[Auto-Heal] Đã đồng bộ trực tiếp versionName trong pubspec.yaml.';
            runner.appendSystemLog(msg);
            return const HealedAttemptOutput<CommandRunResult>(
              succeeded: true,
              value: CommandRunResult(exitCode: 0, output: '$msg\n'),
              output: '$msg\n',
              exitCode: 0,
            );
          }
        }
        final res = await runScript(trackStep: attempt == 1);
        return HealedAttemptOutput<CommandRunResult>(
          succeeded: res.exitCode == 0,
          value: res,
          output: res.output,
          exitCode: res.exitCode,
          errorMessage: res.exitCode == 0
              ? null
              : 'Cập nhật version name lỗi, exit code ${res.exitCode}.',
        );
      },
    );

    if (!healed.succeeded || healed.value == null) {
      throw _HealedWorkflowException(
        healed.lastErrorMessage ??
            'Cập nhật version name lỗi, exit code ${healed.lastExitCode ?? -1}.',
        exitCode: healed.lastExitCode,
        logLines: _outputLines(healed.lastOutput),
        diagnosis: healed.diagnosis,
        healAttempts: healed.attemptSummaries,
      );
    }

    return _StepResult(
      exitCode: healed.value!.exitCode,
      logLines: _outputLines(healed.value!.output),
      errorCategory: healed.diagnosis?.category.name,
      healAttempts: healed.attemptSummaries,
    );
  }

  Future<_StepResult> _generateReleaseNotes() async {
    final config = _config!;
    runner.beginWorkflowStep('Tạo release note');
    var succeeded = false;
    try {
      final refreshedProject = await catalog.inspect(config.project.path);
      final proposedVersionName = normalizeReleaseVersionName(
        currentRun.value!.proposedVersion,
      );
      final appDisplayName = await resolveReleaseNoteAppName(refreshedProject);
      final trimmedApiKey = config.geminiApiKey.trim();
      final hasGeminiKey = trimmedApiKey.isNotEmpty;
      final hasWorkersAi = releaseNotesGenerator.hasFallbackModel;

      String notes;
      String source;
      if (hasGeminiKey || hasWorkersAi) {
        try {
          final generated = await releaseNotesGenerator.generate(
            project: refreshedProject,
            apiKey: trimmedApiKey,
            customPrompt: config.releaseNotePrompt,
            releaseVersionName: proposedVersionName,
          );
          notes = generated.notes;
          final writer = !hasGeminiKey
              ? 'Workers AI (chưa có Gemini key)'
              : generated.usedQuotaFallback
              ? 'Gemini hết quota; Workers AI'
              : 'Gemini';
          source =
              '$writer tạo từ ${generated.gitRangeLabel} (${generated.commitCount} commit).';
        } catch (primaryError) {
          GeneratedReleaseNotes? fallbackGenerated;
          Object? fallbackError;
          if (hasGeminiKey &&
              hasWorkersAi &&
              primaryError is! GeminiQuotaExceededException &&
              !primaryError.toString().contains('Workers AI')) {
            try {
              fallbackGenerated = await releaseNotesGenerator.generate(
                project: refreshedProject,
                apiKey: '',
                customPrompt: config.releaseNotePrompt,
                releaseVersionName: proposedVersionName,
              );
            } catch (error) {
              fallbackError = error;
            }
          }

          if (fallbackGenerated != null) {
            notes = fallbackGenerated.notes;
            source =
                'Gemini lỗi ($primaryError); Workers AI đã tạo thay từ '
                '${fallbackGenerated.gitRangeLabel} (${fallbackGenerated.commitCount} commit).';
          } else {
            notes = buildSafeFallbackReleaseNote(
              appDisplayName,
              versionName: proposedVersionName,
            );
            final detail = fallbackError == null
                ? '$primaryError'
                : '$primaryError | Workers AI dự phòng lỗi: $fallbackError';
            source =
                'AI tạo release note lỗi ($detail); đã dùng mẫu release note an toàn thay vì commit thô.';
          }
        }
      } else {
        notes = buildSafeFallbackReleaseNote(
          appDisplayName,
          versionName: proposedVersionName,
        );
        source =
            'Chưa có Gemini API key và chưa có Workers AI; đã dùng mẫu release note an toàn thay vì commit thô.';
      }
      notes = _limitPlayReleaseNotes(notes);
      final code = int.parse(currentRun.value!.proposedVersion.split('+').last);
      await _writeChangelogs(config.project.path, code, notes);
      currentRun.value = currentRun.value!.copyWith(releaseNotes: notes);
      runner.appendSystemLog(source);
      runner.appendSystemLog(
        'Đã chuẩn bị changelog CH Play cho version code $code.',
      );
      succeeded = true;
      return _StepResult(logLines: [source, notes]);
    } finally {
      runner.completeWorkflowStep(success: succeeded);
    }
  }

  Future<_StepResult> _commitAndPush() async {
    final config = _config!;
    final run = currentRun.value!;
    final status = await _runGit(config.project.path, const [
      'status',
      '--porcelain',
    ]);
    final isPushOnly = status.output.trim().isEmpty;
    final commitScript = isPushOnly
        ? null
        : _requiredScript(config.project, ReleaseScriptKind.commit);
    final message = 'chore(release): v${run.proposedVersion}';

    Future<CommandRunResult> runCommitStep({required bool trackStep}) {
      if (isPushOnly) {
        return runner.runCommandWithOutput(
          workingDirectory: config.project.path,
          statusLabel: 'git push origin ${run.currentBranch}',
          activePath: 'release:git-push',
          executable: 'git',
          arguments: ['push', 'origin', run.currentBranch],
          clearLog: false,
          allowDuringWorkflow: true,
          trackWorkflowStep: trackStep,
        );
      }
      return runner.runWithOutput(
        project: config.project,
        script: commitScript!,
        args: [
          '--yes',
          message,
          run.currentBranch,
          'Release Android tự động lên ${run.track}.',
        ],
        environment: _baseEnvironment,
        clearLog: false,
        allowDuringWorkflow: true,
        trackWorkflowStep: trackStep,
      );
    }

    final healer = autoHealer;
    if (healer == null) {
      final result = await runCommitStep(trackStep: true);
      _requireSuccess(result, isPushOnly ? 'Git push' : 'Commit và push');
      return _StepResult(
        exitCode: result.exitCode,
        logLines: _outputLines(result.output),
      );
    }

    final healed = await healer.runWithHealing<CommandRunResult>(
      context: ReleaseHealContext(
        projectPath: config.project.path,
        projectName: config.playProject.name,
        platform: ReleaseHealPlatform.android,
        flowSource: ReleaseHealFlowSource.androidWorkflow,
        stepLabel: 'Commit & push',
        commandLabel: isPushOnly
            ? 'git push origin ${run.currentBranch}'
            : 'bash ${commitScript!.fileName}',
        enableAutoHeal: config.enableAutoHeal,
        currentVersionCode: _currentProposedVersionCode(),
        geminiApiKeyOverride: config.geminiApiKey,
      ),
      isCanceled: () => _cancelRequested,
      requestApproval: config.onApproveFix,
      execute: (attempt, state) async {
        final res = await runCommitStep(trackStep: attempt == 1);
        return HealedAttemptOutput<CommandRunResult>(
          succeeded: res.exitCode == 0,
          value: res,
          output: res.output,
          exitCode: res.exitCode,
          errorMessage: res.exitCode == 0
              ? null
              : '${isPushOnly ? 'Git push' : 'Commit và push'} lỗi, exit code ${res.exitCode}.',
        );
      },
    );

    if (!healed.succeeded || healed.value == null) {
      throw _HealedWorkflowException(
        healed.lastErrorMessage ??
            '${isPushOnly ? 'Git push' : 'Commit và push'} lỗi, exit code ${healed.lastExitCode ?? -1}.',
        exitCode: healed.lastExitCode,
        logLines: _outputLines(healed.lastOutput),
        diagnosis: healed.diagnosis,
        healAttempts: healed.attemptSummaries,
      );
    }

    return _StepResult(
      exitCode: healed.value!.exitCode,
      logLines: _outputLines(healed.value!.output),
      errorCategory: healed.diagnosis?.category.name,
      healAttempts: healed.attemptSummaries,
    );
  }

  Future<_StepResult> _buildAab() async {
    final config = _config!;
    final lane = _requiredLane(config.project, 'build_aab');
    final flavor = currentRun.value!.androidFlavor;

    Future<CommandRunResult> runBuildLane({required bool trackStep}) {
      return runner.runFastlaneLaneWithOutput(
        project: config.project,
        lane: lane,
        args: [if (flavor != null) 'flavor:$flavor'],
        environment: {
          ..._baseEnvironment,
          // ignore: use_null_aware_elements
          if (flavor != null) 'ANDROID_FLAVOR': flavor,
        },
        clearLog: false,
        allowDuringWorkflow: true,
        trackWorkflowStep: trackStep,
      );
    }

    final healer = autoHealer;
    if (healer == null) {
      final result = await runBuildLane(trackStep: true);
      _requireSuccess(result, 'Build AAB');
      final artifact =
          _artifactFromOutput(result.output) ??
          _findNewestAab(config.project.path)?.path;
      if (artifact == null) {
        throw const ReleaseWorkflowException(
          'Build AAB xong nhưng không tìm thấy artifact.',
        );
      }
      runner.appendSystemLog('AAB đã sẵn sàng: $artifact');
      return _StepResult(
        exitCode: result.exitCode,
        logLines: _outputLines(result.output),
        artifactPath: artifact,
      );
    }

    final healed = await healer.runWithHealing<CommandRunResult>(
      context: ReleaseHealContext(
        projectPath: config.project.path,
        projectName: config.playProject.name,
        platform: ReleaseHealPlatform.android,
        flowSource: ReleaseHealFlowSource.androidWorkflow,
        stepLabel: 'Build AAB',
        commandLabel: lane.command,
        enableAutoHeal: config.enableAutoHeal,
        currentVersionCode: _currentProposedVersionCode(),
        geminiApiKeyOverride: config.geminiApiKey,
      ),
      isCanceled: () => _cancelRequested,
      requestApproval: config.onApproveFix,
      onMutationApplied: (mutation) async {
        if (mutation.modifiedFiles.isNotEmpty) {
          await _syncHealedGitChanges(
            mutation.proposal.ruleId,
            mutation.modifiedFiles,
          );
        }
      },
      execute: (attempt, state) async {
        final res = await runBuildLane(trackStep: attempt == 1);
        return HealedAttemptOutput<CommandRunResult>(
          succeeded: res.exitCode == 0,
          value: res,
          output: res.output,
          exitCode: res.exitCode,
          errorMessage: res.exitCode == 0
              ? null
              : 'Build AAB lỗi, exit code ${res.exitCode}.',
        );
      },
    );

    if (!healed.succeeded || healed.value == null) {
      throw _HealedWorkflowException(
        healed.lastErrorMessage ??
            'Build AAB lỗi, exit code ${healed.lastExitCode ?? -1}.',
        exitCode: healed.lastExitCode,
        logLines: _outputLines(healed.lastOutput),
        diagnosis: healed.diagnosis,
        healAttempts: healed.attemptSummaries,
      );
    }

    final result = healed.value!;
    final artifact =
        _artifactFromOutput(result.output) ??
        _findNewestAab(config.project.path)?.path;
    if (artifact == null) {
      throw const ReleaseWorkflowException(
        'Build AAB xong nhưng không tìm thấy artifact.',
      );
    }
    runner.appendSystemLog('AAB đã sẵn sàng: $artifact');
    return _StepResult(
      exitCode: result.exitCode,
      logLines: _outputLines(result.output),
      artifactPath: artifact,
      errorCategory: healed.diagnosis?.category.name,
      healAttempts: healed.attemptSummaries,
    );
  }

  Future<_StepResult> _deployBuiltAab() async {
    final config = _config!;
    final lane = _requiredLane(config.project, 'upload_to_chplay');
    final flavor = currentRun.value!.androidFlavor;

    return _withPlayEnvironment((environment) async {
      Future<CommandRunResult> runDeployLane({required bool trackStep}) {
        return runner.runFastlaneLaneWithOutput(
          project: config.project,
          lane: lane,
          args: [
            'track:${currentRun.value!.track}',
            'skip_build:true',
            if (flavor != null) 'flavor:$flavor',
            if (currentRun.value!.releaseNotes.isNotEmpty)
              'update_description:${currentRun.value!.releaseNotes}',
          ],
          environment: {
            ...environment,
            'SKIP_PLAY_BUILD': '1',
            'UPLOAD_PLAY_IMAGES': config.uploadListingImages ? '1' : '0',
            if (!config.validateListingImages) 'SKIP_PLAY_IMAGE_CHECK': '1',
            // ignore: use_null_aware_elements
            if (flavor != null) 'ANDROID_FLAVOR': flavor,
          },
          clearLog: false,
          allowDuringWorkflow: true,
          trackWorkflowStep: trackStep,
        );
      }

      final healer = autoHealer;
      if (healer == null) {
        final result = await runDeployLane(trackStep: true);
        _requireSuccess(result, 'Deploy CH Play');
        return _StepResult(
          exitCode: result.exitCode,
          logLines: _outputLines(result.output),
          artifactPath: currentRun.value!.artifactPath,
        );
      }

      String? updatedArtifact = currentRun.value!.artifactPath;
      final healed = await healer.runWithHealing<CommandRunResult>(
        context: ReleaseHealContext(
          projectPath: config.project.path,
          projectName: config.playProject.name,
          platform: ReleaseHealPlatform.android,
          flowSource: ReleaseHealFlowSource.androidWorkflow,
          stepLabel: 'Deploy CH Play',
          commandLabel: lane.command,
          isUploadStep: true,
          enableAutoHeal: config.enableAutoHeal,
          currentVersionCode: _currentProposedVersionCode(),
          geminiApiKeyOverride: config.geminiApiKey,
          queryLatestAndroidVersionCode: () async {
            final snapshot = await chPlayVersionChecker.refreshProject(
              project: config.playProject.copyWith(
                track: currentRun.value!.track,
              ),
              credentials: config.credentials,
              clearLog: false,
              allowDuringWorkflow: true,
              trackWorkflowStep: false,
            );
            return snapshot.storeVersionCode;
          },
        ),
        isCanceled: () => _cancelRequested,
        requestApproval: config.onApproveFix,
        onMutationApplied: (mutation) async {
          final newCode = mutation.proposal.newVersionCode;
          if (newCode != null) {
            await _applyBumpedAndroidVersion(newCode);
            await _syncHealedGitChanges(
              mutation.proposal.ruleId,
              mutation.modifiedFiles,
            );
            final buildLane = _requiredLane(config.project, 'build_aab');
            runner.appendSystemLog(
              '[Auto-Heal] Đang build lại AAB với versionCode $newCode…',
            );
            final rebuild = await runner.runFastlaneLaneWithOutput(
              project: config.project,
              lane: buildLane,
              args: [if (flavor != null) 'flavor:$flavor'],
              environment: {
                ..._baseEnvironment,
                // ignore: use_null_aware_elements
                if (flavor != null) 'ANDROID_FLAVOR': flavor,
              },
              clearLog: false,
              allowDuringWorkflow: true,
              trackWorkflowStep: false,
            );
            _requireSuccess(rebuild, 'Rebuild AAB sau khi tăng versionCode');
            updatedArtifact =
                _artifactFromOutput(rebuild.output) ??
                _findNewestAab(config.project.path)?.path ??
                updatedArtifact;
          } else if (mutation.modifiedFiles.isNotEmpty) {
            await _syncHealedGitChanges(
              mutation.proposal.ruleId,
              mutation.modifiedFiles,
            );
          }
        },
        execute: (attempt, state) async {
          final res = await runDeployLane(trackStep: attempt == 1);
          return HealedAttemptOutput<CommandRunResult>(
            succeeded: res.exitCode == 0,
            value: res,
            output: res.output,
            exitCode: res.exitCode,
            errorMessage: res.exitCode == 0
                ? null
                : 'Deploy CH Play lỗi, exit code ${res.exitCode}.',
          );
        },
      );

      if (!healed.succeeded || healed.value == null) {
        throw _HealedWorkflowException(
          healed.lastErrorMessage ??
              'Deploy CH Play lỗi, exit code ${healed.lastExitCode ?? -1}.',
          exitCode: healed.lastExitCode,
          logLines: _outputLines(healed.lastOutput),
          diagnosis: healed.diagnosis,
          healAttempts: healed.attemptSummaries,
        );
      }

      return _StepResult(
        exitCode: healed.value!.exitCode,
        logLines: _outputLines(healed.value!.output),
        artifactPath: updatedArtifact,
        errorCategory: healed.diagnosis?.category.name,
        healAttempts: healed.attemptSummaries,
      );
    });
  }

  Future<_StepResult> _legacyBuildAndDeploy() async {
    final config = _config!;
    final flavor = currentRun.value!.androidFlavor;
    final deployScript = _requiredScript(
      config.project,
      ReleaseScriptKind.deploy,
    );
    return _withPlayEnvironment((environment) async {
      Future<CommandRunResult> runLegacy({required bool trackStep}) {
        return runner.runWithOutput(
          project: config.project,
          script: deployScript,
          args: [
            if (config.project.hasLegacyDistributionPrompt) 'no',
            'yes',
            if (currentRun.value!.releaseNotes.isNotEmpty)
              currentRun.value!.releaseNotes,
          ],
          environment: {
            ...environment,
            'ANDROID_FLAVOR': ?flavor,
            if (config.project.hasLegacyDistributionPrompt)
              'DEPLOY_LEGACY_ARGS': '1',
            'UPLOAD_PLAY_IMAGES': config.uploadListingImages ? '1' : '0',
            if (!config.validateListingImages) 'SKIP_PLAY_IMAGE_CHECK': '1',
          },
          clearLog: false,
          allowDuringWorkflow: true,
          trackWorkflowStep: trackStep,
        );
      }

      final healer = autoHealer;
      if (healer == null) {
        final result = await runLegacy(trackStep: true);
        _requireSuccess(result, 'Build và deploy kiểu cũ');
        final artifact = _findNewestAab(config.project.path)?.path;
        return _StepResult(
          exitCode: result.exitCode,
          logLines: [
            'Chế độ tương thích: lệnh deploy kiểu cũ đã build và upload AAB cùng lúc.',
            ..._outputLines(result.output),
          ],
          artifactPath: artifact,
        );
      }

      final healed = await healer.runWithHealing<CommandRunResult>(
        context: ReleaseHealContext(
          projectPath: config.project.path,
          projectName: config.playProject.name,
          platform: ReleaseHealPlatform.android,
          flowSource: ReleaseHealFlowSource.androidWorkflow,
          stepLabel: 'Build & Deploy (kiểu cũ)',
          commandLabel: deployScript.fileName,
          isUploadStep: true,
          enableAutoHeal: config.enableAutoHeal,
          currentVersionCode: _currentProposedVersionCode(),
          geminiApiKeyOverride: config.geminiApiKey,
          queryLatestAndroidVersionCode: () async {
            final snapshot = await chPlayVersionChecker.refreshProject(
              project: config.playProject.copyWith(
                track: currentRun.value!.track,
              ),
              credentials: config.credentials,
              clearLog: false,
              allowDuringWorkflow: true,
              trackWorkflowStep: false,
            );
            return snapshot.storeVersionCode;
          },
        ),
        isCanceled: () => _cancelRequested,
        requestApproval: config.onApproveFix,
        onMutationApplied: (mutation) async {
          final newCode = mutation.proposal.newVersionCode;
          if (newCode != null) {
            await _applyBumpedAndroidVersion(newCode);
          }
          if (mutation.modifiedFiles.isNotEmpty) {
            await _syncHealedGitChanges(
              mutation.proposal.ruleId,
              mutation.modifiedFiles,
            );
          }
        },
        execute: (attempt, state) async {
          final res = await runLegacy(trackStep: attempt == 1);
          return HealedAttemptOutput<CommandRunResult>(
            succeeded: res.exitCode == 0,
            value: res,
            output: res.output,
            exitCode: res.exitCode,
            errorMessage: res.exitCode == 0
                ? null
                : 'Build và deploy kiểu cũ lỗi, exit code ${res.exitCode}.',
          );
        },
      );

      if (!healed.succeeded || healed.value == null) {
        throw _HealedWorkflowException(
          healed.lastErrorMessage ??
              'Build và deploy kiểu cũ lỗi, exit code ${healed.lastExitCode ?? -1}.',
          exitCode: healed.lastExitCode,
          logLines: _outputLines(healed.lastOutput),
          diagnosis: healed.diagnosis,
          healAttempts: healed.attemptSummaries,
        );
      }

      final artifact = _findNewestAab(config.project.path)?.path;
      return _StepResult(
        exitCode: healed.value!.exitCode,
        logLines: [
          'Chế độ tương thích: lệnh deploy kiểu cũ đã build và upload AAB cùng lúc.',
          ..._outputLines(healed.value!.output),
        ],
        artifactPath: artifact,
        errorCategory: healed.diagnosis?.category.name,
        healAttempts: healed.attemptSummaries,
      );
    });
  }

  int? _currentProposedVersionCode() {
    final parts = currentRun.value?.proposedVersion.split('+');
    if (parts == null || parts.length != 2) return null;
    return int.tryParse(parts.last);
  }

  Future<void> _applyBumpedAndroidVersion(int newCode) async {
    final run = currentRun.value;
    final config = _config;
    if (run == null || config == null) return;
    final versionName = run.proposedVersion.split('+').first;
    final updatedVersion = '$versionName+$newCode';
    currentRun.value = run.copyWith(proposedVersion: updatedVersion);
    if (run.releaseNotes.trim().isNotEmpty) {
      await _writeChangelogs(config.project.path, newCode, run.releaseNotes);
    }
    runner.appendSystemLog(
      '[Auto-Heal] Đã cập nhật version kế tiếp thành $updatedVersion.',
    );
  }

  Future<void> _syncHealedGitChanges(
    String ruleId,
    List<String> modifiedFiles,
  ) async {
    final healer = autoHealer;
    final config = _config;
    final run = currentRun.value;
    if (healer == null ||
        config == null ||
        run == null ||
        !healer.settings.value.autoCommitHealedAndroidChanges) {
      return;
    }
    final commitStepDone = run.steps.any(
      (step) =>
          step.kind == ReleaseWorkflowStepKind.commit &&
          step.status == ReleaseStepStatus.succeeded,
    );
    if (!commitStepDone) return;

    try {
      final status = await _runGit(config.project.path, const [
        'status',
        '--porcelain',
      ]);
      if (status.output.trim().isEmpty) return;

      final filesToStage = modifiedFiles.isNotEmpty
          ? modifiedFiles
          : const ['pubspec.yaml'];
      await _runGit(config.project.path, ['add', '--', ...filesToStage]);
      await _runGit(config.project.path, [
        'commit',
        '-m',
        'chore(release): auto-heal $ruleId (v${run.proposedVersion})',
      ]);
      await runner.runCommandWithOutput(
        workingDirectory: config.project.path,
        statusLabel: 'Auto-Heal: git push origin ${run.currentBranch}',
        activePath: 'auto-heal:git-push',
        executable: 'git',
        arguments: ['push', 'origin', run.currentBranch],
        clearLog: false,
        allowDuringWorkflow: true,
        trackWorkflowStep: false,
      );
    } catch (error) {
      runner.appendSystemLog(
        '[Auto-Heal] Không đồng bộ được commit tự sửa lên Git (vẫn tiếp tục release): $error',
      );
    }
  }

  Future<_StepResult> _verifyAndPostProcess() async {
    final config = _config!;
    final run = currentRun.value!;
    runner.beginWorkflowStep('Kiểm tra lại bản trên CH Play');
    final expectedCode = int.parse(run.proposedVersion.split('+').last);
    final trackedProject = config.playProject.copyWith(track: run.track);
    final deadline = DateTime.now().add(verificationTimeout);
    String? verificationWarning;
    var verified = false;

    while (!_cancelRequested) {
      final snapshot = await chPlayVersionChecker.refreshProject(
        project: trackedProject,
        credentials: config.credentials,
        clearLog: false,
        allowDuringWorkflow: true,
        trackWorkflowStep: false,
      );
      if ((snapshot.storeVersionCode ?? -1) >= expectedCode) {
        verified = true;
        runner.appendSystemLog(
          'CH Play xác nhận version code ${snapshot.storeVersionCode} trên ${run.track}.',
        );
        break;
      }
      if (DateTime.now().isAfter(deadline) ||
          verificationTimeout == Duration.zero) {
        verificationWarning =
            'Upload thành công nhưng sau ${verificationTimeout.inMinutes} phút CH Play vẫn chưa hiện version code $expectedCode.';
        runner.appendSystemLog(verificationWarning);
        break;
      }
      await Future<void>.delayed(verificationInterval);
    }

    String? postWarning;
    String? artifactPath = currentRun.value!.artifactPath;
    final postProcessor = _postProcessor;
    if (!_cancelRequested &&
        postProcessor != null &&
        !_postProcessingCompleted) {
      final refreshedProject = await catalog.inspect(config.project.path);
      final postResult = await postProcessor(
        ReleaseWorkflowPostContext(
          project: refreshedProject,
          appDisplayName: config.playProject.name,
          fullVersion: run.proposedVersion,
          releaseNotes: currentRun.value!.releaseNotes,
          androidFlavor: run.androidFlavor,
        ),
      );
      artifactPath = postResult.artifactPath ?? artifactPath;
      postWarning = postResult.warning;
      _postProcessingCompleted = true;
      _postProcessingWarning = postWarning;
    } else if (_postProcessingCompleted) {
      postWarning = _postProcessingWarning;
      runner.appendSystemLog(
        'Các bước hậu kỳ đã chạy xong; lần kiểm tra lại này sẽ không gửi lại artifact.',
      );
    }
    runner.completeWorkflowStep(success: true);

    final warnings = [?verificationWarning, ?postWarning];
    return _StepResult(
      logLines: [
        verified
            ? 'Đã xác nhận bản release trên ${run.track} của CH Play.'
            : verificationWarning ?? 'Đã huỷ bước kiểm tra lại release.',
        ?postWarning,
      ],
      artifactPath: artifactPath,
      warning: warnings.isEmpty ? null : warnings.join('\n'),
      retryableWarning: verificationWarning != null,
    );
  }

  Future<T> _withPlayEnvironment<T>(
    Future<T> Function(Map<String, String> environment) action,
  ) async {
    final config = _config!;
    final tempDirectory = await Directory.systemTemp.createTemp(
      'app_management_center_workflow_',
    );
    try {
      final jsonFile = File(p.join(tempDirectory.path, 'google-play-key.json'));
      await jsonFile.writeAsString(config.credentials.googlePlayJson!.trim());
      return await action({
        ..._baseEnvironment,
        'FASTLANE_KEY_PATH': jsonFile.path,
        'ANDROID_PACKAGE_NAME': config.playProject.applicationId.trim(),
        'PLAY_TRACK': currentRun.value?.track ?? config.track,
      });
    } finally {
      if (tempDirectory.existsSync()) {
        await tempDirectory.delete(recursive: true);
      }
    }
  }

  void _updateStep(int index, ReleaseWorkflowStepRun step) {
    final run = currentRun.value!;
    final steps = run.steps.toList();
    steps[index] = step;
    currentRun.value = run.copyWith(steps: steps);
  }

  ReleaseScript _requiredScript(
    ReleaseProject project,
    ReleaseScriptKind kind,
  ) {
    for (final script in project.scripts) {
      if (script.kind == kind) return script;
    }
    throw ReleaseWorkflowException('Thiếu script tự động hoá ${kind.name}.');
  }

  ReleaseFastlaneLane _requiredLane(ReleaseProject project, String name) {
    for (final lane in project.fastlaneLanes) {
      if (lane.name == name) return lane;
    }
    throw ReleaseWorkflowException('Thiếu lane Fastlane: $name.');
  }

  Future<bool> _supportsSplitBuildDeploy(File fastfile) async {
    final source = await fastfile.readAsString();
    return RegExp(r'lane\s+:build_aab\b').hasMatch(source) &&
        RegExp(r'(skip_build|SKIP_PLAY_BUILD)').hasMatch(source);
  }

  /// Picks the version this release ships. A pubspec version whose code is
  /// still unused (set by hand, or by an iOS release) ships as it is; only a
  /// code CH Play or an earlier Android release already took gets bumped.
  ({String name, int code, String reason}) _nextVersion({
    required ChPlayLocalVersion local,
    required int storeCode,
    required ChPlayLocalVersion? lastRelease,
    required ReleaseWorkflowConfig config,
    required String track,
  }) {
    final manualName = config.versionName?.trim();
    final manualCode = config.versionCode;
    final releasedCode = lastRelease?.code ?? 0;
    final usedCode = releasedCode > storeCode ? releasedCode : storeCode;
    final unused = local.code > usedCode;
    // The name already moved since the last Android release: someone set it.
    final nameMoved = lastRelease != null && lastRelease.name != local.name;

    final code = manualCode ?? (unused ? local.code : usedCode + 1);
    final name = manualName != null && manualName.isNotEmpty
        ? manualName
        : unused || nameMoved
        ? local.name
        : _bumpVersionName(local.name);

    if (code <= storeCode) {
      throw ReleaseWorkflowException(
        'Version code $code phải lớn hơn version code $storeCode đang có trên CH Play ($track).',
      );
    }
    if (code > _maxPlayVersionCode) {
      throw const ReleaseWorkflowException(
        'Version code vượt quá giới hạn $_maxPlayVersionCode của CH Play.',
      );
    }
    if (!RegExp(r'^[^\s+]+$').hasMatch(name)) {
      throw ReleaseWorkflowException('Version name "$name" không hợp lệ.');
    }

    final String reason;
    if (manualCode != null || (manualName != null && manualName.isNotEmpty)) {
      reason = 'Version tự nhập.';
    } else if (unused) {
      reason =
          'Giữ nguyên version trong pubspec: version code ${local.code} chưa được dùng.';
    } else {
      final usedBy = releasedCode > storeCode
          ? 'bản Android gần nhất ${lastRelease!.display}'
          : 'CH Play';
      reason = [
        'Version code ${local.code} đã dùng ($usedBy) nên tăng lên $code.',
        if (nameMoved)
          'Giữ version name ${local.name} vì đã khác bản Android gần nhất (${lastRelease.name}).',
      ].join(' ');
    }
    return (name: name, code: code, reason: reason);
  }

  /// The version of the newest release commit this flow pushed, if any.
  Future<ChPlayLocalVersion?> _lastAndroidRelease(String projectPath) async {
    try {
      final result = await _runGit(projectPath, const [
        'log',
        '-n',
        '1',
        '--format=%s',
        '--grep=^chore(release): v',
      ]);
      final match = RegExp(
        r'^chore\(release\): v(\S+)',
      ).firstMatch(result.output.trim());
      return match == null ? null : ChPlayLocalVersion.parse(match.group(1)!);
    } on ReleaseWorkflowException {
      return null;
    }
  }

  String _bumpVersionName(String current) {
    final match = RegExp(r'^(.*_)?([0-9]+(?:\.[0-9]+)*)$').firstMatch(current);
    if (match == null) {
      throw ReleaseWorkflowException(
        'Không tự tăng được version name "$current".',
      );
    }
    final prefix = match.group(1) ?? '';
    final parts = match.group(2)!.split('.').map(int.parse).toList();
    parts[parts.length - 1]++;
    return '$prefix${parts.join('.')}';
  }

  Future<_GitResult> _runGit(
    String workingDirectory,
    List<String> arguments, {
    String? failureMessage,
  }) async {
    try {
      final result = await Process.run(
        'git',
        arguments,
        workingDirectory: workingDirectory,
        runInShell: false,
      );
      final output = '${result.stdout}${result.stderr}'.trim();
      if (result.exitCode != 0) {
        throw ReleaseWorkflowException(
          failureMessage ?? 'Lệnh Git lỗi: $output',
        );
      }
      return _GitResult(exitCode: result.exitCode, output: output);
    } on ProcessException catch (error) {
      throw ReleaseWorkflowException(
        failureMessage ?? 'Chạy Git lỗi: ${error.message}',
      );
    }
  }

  String _limitPlayReleaseNotes(String notes) {
    final normalized = notes.trim().replaceAll(RegExp(r'\n{3,}'), '\n\n');
    if (normalized.length <= _playReleaseNoteLimit) return normalized;

    // Preserve opening + closing lines by dropping trailing bullets first.
    final lines = normalized
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.length >= 4 &&
        lines.any((line) => line.startsWith('- ')) &&
        !lines.last.startsWith('- ')) {
      final working = List<String>.from(lines);
      while (working.length > 3 &&
          working.join('\n').length > _playReleaseNoteLimit) {
        final lastBulletIndex = working.lastIndexWhere(
          (line) => line.startsWith('- '),
        );
        if (lastBulletIndex <= 0) break;
        working.removeAt(lastBulletIndex);
      }
      final candidate = working.join('\n');
      if (candidate.length <= _playReleaseNoteLimit) return candidate;
    }

    final truncated = normalized.substring(0, _playReleaseNoteLimit - 1);
    final lastBreak = truncated.lastIndexOf('\n');
    return '${lastBreak > 100 ? truncated.substring(0, lastBreak) : truncated}…';
  }

  Future<void> _writeChangelogs(
    String projectPath,
    int versionCode,
    String notes,
  ) async {
    final directory = Directory(
      p.join(
        projectPath,
        'android',
        'fastlane',
        'metadata',
        'android',
        'vi',
        'changelogs',
      ),
    );
    await directory.create(recursive: true);
    await File(
      p.join(directory.path, '$versionCode.txt'),
    ).writeAsString('$notes\n');
    await File(p.join(directory.path, 'default.txt')).writeAsString('$notes\n');
  }

  String? _artifactFromOutput(String output) {
    final matches = RegExp(
      r'ARC_AAB_PATH:(.+)',
      multiLine: true,
    ).allMatches(output);
    if (matches.isEmpty) return null;
    final path = matches.last.group(1)?.trim();
    return path == null || path.isEmpty ? null : path;
  }

  File? _findNewestAab(String projectPath) {
    final root = Directory(
      p.join(projectPath, 'build', 'app', 'outputs', 'bundle'),
    );
    if (!root.existsSync()) return null;
    final flavor = currentRun.value?.androidFlavor?.toLowerCase();
    final files =
        root
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) {
              final name = p.basename(file.path).toLowerCase();
              return name.endsWith('.aab') &&
                  (flavor == null ||
                      name == 'app-$flavor-release.aab' ||
                      p.basename(file.parent.path).toLowerCase() ==
                          '${flavor}release');
            })
            .toList()
          ..sort(
            (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
          );
    return files.isEmpty ? null : files.first;
  }

  void _requireSuccess(CommandRunResult result, String label) {
    if (result.exitCode != 0) {
      throw _HealedWorkflowException(
        '$label lỗi, exit code ${result.exitCode}.',
        exitCode: result.exitCode,
        logLines: _outputLines(result.output),
      );
    }
  }

  List<String> _outputLines(String output) {
    return output
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n')
        .map((line) => line.trimRight())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
  }
}

class _StepResult {
  const _StepResult({
    this.exitCode,
    this.logLines = const [],
    this.artifactPath,
    this.warning,
    this.retryableWarning = false,
    this.errorCategory,
    this.healAttempts = const [],
  });

  final int? exitCode;
  final List<String> logLines;
  final String? artifactPath;
  final String? warning;
  final bool retryableWarning;
  final String? errorCategory;
  final List<ReleaseHealAttemptSummary> healAttempts;
}

class _HealedWorkflowException extends ReleaseWorkflowException {
  const _HealedWorkflowException(
    super.message, {
    this.exitCode,
    this.logLines = const [],
    this.diagnosis,
    this.healAttempts = const [],
  });

  final int? exitCode;
  final List<String> logLines;
  final ReleaseErrorDiagnosis? diagnosis;
  final List<ReleaseHealAttemptSummary> healAttempts;
}

class _GitResult {
  const _GitResult({required this.exitCode, required this.output});

  final int exitCode;
  final String output;
}

const _supportedTracks = {'internal', 'alpha', 'beta', 'production'};
const _playReleaseNoteLimit = 500;
const _maxPlayVersionCode = 2100000000;
const _baseEnvironment = {
  'FASTLANE_SKIP_SCREEN': '1',
  'TTY_SCREEN_WIDTH': '120',
  'TTY_SCREEN_HEIGHT': '40',
};
