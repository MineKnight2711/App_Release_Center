import 'dart:async';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_ai_fix_provider.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_error_classifier.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_error_ledger_store.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_log_sanitizer.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_playbooks.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_workspace_guard.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

typedef MaintenanceCommandExecutor =
    Future<CommandRunResult> Function(
      String projectPath,
      ReleaseMaintenanceCommand command,
    );

/// Central orchestrator for AMC's Release Self-Healing Engine.
///
/// Sits across Android Release Workflow, iOS Release Workflow, and standalone
/// Fastlane/Script runs to:
/// 1. Classify every build/upload failure (Exclusion Guard runs FIRST so store
///    permission & signing issues are recorded and NEVER auto-fixed).
/// 2. Run Tier 1 deterministic playbooks automatically (duplicate store builds,
///    Gradle cache/OOM, Podfile sync, Flutter pub sync, Bundler, changelog trim).
/// 3. Escalate remaining source/config failures to Tier 2 AI (Gemini API or
///    optional local CLI coding agent) with risk-tiered confirmation & per-file
///    snapshot rollback protection.
/// 4. Persist every incident & remediation attempt to [ReleaseErrorLedgerStore].
class ReleaseAutoHealerService extends GetxService {
  ReleaseAutoHealerService({
    required this.runner,
    required this.ledger,
    ProjectStoreService? store,
    ReleaseErrorClassifier? classifier,
    ReleasePlaybookRegistry? playbooks,
    ReleaseWorkspaceGuard? workspaceGuard,
    List<ReleaseAiFixProvider>? aiProviders,
    MaintenanceCommandExecutor? maintenanceExecutor,
    Duration transientBackoff = const Duration(seconds: 5),
    DateTime Function()? now,
  }) : _store = store,
       classifier = classifier ?? const ReleaseErrorClassifier(),
       playbooks = playbooks ?? const ReleasePlaybookRegistry(),
       workspaceGuard = workspaceGuard ?? ReleaseWorkspaceGuard(),
       _aiProviders = {
         for (final provider in aiProviders ?? const <ReleaseAiFixProvider>[])
           provider.kind: provider,
       },
       _maintenanceExecutor = maintenanceExecutor,
       _transientBackoff = transientBackoff,
       _now = now ?? DateTime.now {
    final saved = _store?.releaseHealerSettings;
    if (saved != null) {
      settings.value = saved;
    }
  }

  final ReleaseRunnerService runner;
  final ReleaseErrorLedgerStore ledger;
  final ProjectStoreService? _store;
  final ReleaseErrorClassifier classifier;
  final ReleasePlaybookRegistry playbooks;
  final ReleaseWorkspaceGuard workspaceGuard;
  final Map<ReleaseAiFixProviderKind, ReleaseAiFixProvider> _aiProviders;
  final MaintenanceCommandExecutor? _maintenanceExecutor;
  final Duration _transientBackoff;
  final DateTime Function() _now;

  final settings = const ReleaseHealerSettings().obs;
  final isHealing = false.obs;
  final healingStatus = ''.obs;
  final lastIncident = Rxn<ReleaseErrorRecord>();

  Future<void> updateSettings(ReleaseHealerSettings next) async {
    settings.value = next;
    await _store?.saveReleaseHealerSettings(next);
  }

  void registerAiProvider(ReleaseAiFixProvider provider) {
    _aiProviders[provider.kind] = provider;
  }

  /// Runs [execute] under self-healing supervision.
  ///
  /// On failure, classifies the error, enforces the Exclusion Guard, records the
  /// incident in [ledger], attempts Tier 1 playbooks then Tier 2 AI fixes (as
  /// permitted by autonomy settings), and retries up to [maxRetriesPerStep].
  Future<HealedExecutionResult<T>> runWithHealing<T>({
    required ReleaseHealContext context,
    required Future<HealedAttemptOutput<T>> Function(
      int attempt,
      ReleaseHealRuntimeState state,
    )
    execute,
    Future<void> Function(ReleaseHealMutation mutation)? onMutationApplied,
    ReleaseFixApprovalCallback? requestApproval,
    bool Function()? isCanceled,
  }) async {
    await ledger.ensureLoaded();
    final activeSettings = settings.value;
    final enabled = context.enableAutoHeal ?? activeSettings.enabled;
    final autonomy = context.autonomyOverride ?? activeSettings.autonomyMode;
    final maxHeals = enabled && autonomy != ReleaseHealAutonomyMode.diagnoseOnly
        ? activeSettings.effectiveMaxRetries
        : 0;

    final runtimeState = ReleaseHealRuntimeState(
      versionCode: context.currentVersionCode,
      buildNumber: context.currentBuildNumber,
    );
    final appliedRules = <String>{};
    final attemptRecords = <ReleaseHealAttemptRecord>[];
    String? activeAiSnapshotId;
    var usedUserApproval = false;

    final recordId = 'err_${_now().microsecondsSinceEpoch}';
    ReleaseErrorDiagnosis? initialDiagnosis;
    ReleaseErrorDiagnosis? latestDiagnosis;
    String initialLogExcerpt = '';
    int? initialExitCode;
    ReleaseFixProposal? savedPendingProposal;

    var executionCount = 0;

    while (true) {
      if (isCanceled?.call() == true) {
        final record = initialDiagnosis == null
            ? null
            : await _persistIncident(
                id: recordId,
                context: context,
                diagnosis: initialDiagnosis,
                logExcerpt: initialLogExcerpt,
                exitCode: initialExitCode,
                attempts: attemptRecords,
                outcome: ReleaseErrorFinalOutcome.canceled,
              );
        return HealedExecutionResult<T>(
          succeeded: false,
          attemptsRun: executionCount,
          diagnosis: latestDiagnosis,
          errorRecord: record,
          healAttempts: attemptRecords,
          lastErrorMessage: 'Đã huỷ tiến trình.',
        );
      }

      executionCount++;
      final result = await execute(executionCount, runtimeState);

      if (result.succeeded) {
        ReleaseErrorRecord? record;
        if (initialDiagnosis != null) {
          if (attemptRecords.isNotEmpty) {
            final lastIdx = attemptRecords.length - 1;
            attemptRecords[lastIdx] = attemptRecords[lastIdx].copyWith(
              outcome: ReleaseHealAttemptOutcome.fixed,
            );
          }
          record = await _persistIncident(
            id: recordId,
            context: context,
            diagnosis: initialDiagnosis,
            logExcerpt: initialLogExcerpt,
            exitCode: initialExitCode,
            attempts: attemptRecords,
            outcome: usedUserApproval
                ? ReleaseErrorFinalOutcome.fixedWithApproval
                : ReleaseErrorFinalOutcome.autoFixed,
          );
          runner.appendSystemLog(
            '[Auto-Heal] Đã khắc phục lỗi "${initialDiagnosis.title}" sau '
            '${attemptRecords.length} lượt tự sửa.',
          );
        }
        return HealedExecutionResult<T>(
          succeeded: true,
          attemptsRun: executionCount,
          value: result.value,
          lastOutput: result.output,
          lastExitCode: result.exitCode ?? 0,
          diagnosis: initialDiagnosis,
          errorRecord: record,
          healAttempts: attemptRecords,
        );
      }

      // Previous AI attempt failed on retry -> rollback if configured.
      if (activeAiSnapshotId != null &&
          attemptRecords.isNotEmpty &&
          activeSettings.rollbackOnFailedAiRetry) {
        await _rollbackActiveSnapshot(activeAiSnapshotId, attemptRecords);
        activeAiSnapshotId = null;
      } else if (attemptRecords.isNotEmpty &&
          attemptRecords.last.outcome ==
              ReleaseHealAttemptOutcome.appliedNeedsRetry) {
        final lastIdx = attemptRecords.length - 1;
        attemptRecords[lastIdx] = attemptRecords[lastIdx].copyWith(
          outcome: ReleaseHealAttemptOutcome.failed,
          errorMessage: result.errorMessage,
        );
      }

      // Classify the failure.
      final diagnosis = classifier.classify(
        output: result.output,
        platform: context.platform,
        stepLabel: context.stepLabel,
        command: context.commandLabel,
        exitCode: result.exitCode,
        errorMessage: result.errorMessage,
      );
      initialDiagnosis ??= diagnosis;
      latestDiagnosis = diagnosis;
      if (initialLogExcerpt.isEmpty) {
        initialLogExcerpt = ReleaseLogSanitizer.extractErrorExcerpt(
          [
            if (result.errorMessage != null && result.errorMessage!.isNotEmpty)
              result.errorMessage!,
            result.output,
          ].join('\n'),
        );
        initialExitCode = result.exitCode;
      }

      runner.appendSystemLog(
        '[Chẩn đoán lỗi] ${diagnosis.category.shortCode} (${diagnosis.ruleId}): '
        '${diagnosis.title}',
      );

      // 1. EXCLUSION GUARD: Record and stop immediately!
      if (!diagnosis.autoFixAllowed) {
        final reason =
            diagnosis.exclusionReason ??
            'Loại lỗi này nằm trong danh sách loại trừ tự sửa.';
        runner.appendSystemLog('[Auto-Heal · LOẠI TRỪ] $reason');
        attemptRecords.add(
          ReleaseHealAttemptRecord(
            attemptNumber: attemptRecords.length + 1,
            strategy: ReleaseHealStrategy.none,
            ruleId: diagnosis.ruleId,
            summary: reason,
            outcome: ReleaseHealAttemptOutcome.skippedExcluded,
            timestamp: _now(),
          ),
        );
        final record = await _persistIncident(
          id: recordId,
          context: context,
          diagnosis: diagnosis,
          logExcerpt: initialLogExcerpt,
          exitCode: result.exitCode,
          attempts: attemptRecords,
          outcome: ReleaseErrorFinalOutcome.excludedNoFix,
        );
        return HealedExecutionResult<T>(
          succeeded: false,
          attemptsRun: executionCount,
          lastOutput: result.output,
          lastExitCode: result.exitCode,
          lastErrorMessage:
              result.errorMessage ?? '${diagnosis.title}: $reason',
          diagnosis: diagnosis,
          errorRecord: record,
          healAttempts: attemptRecords,
        );
      }

      // 2. Check retry budget & enabled state.
      if (attemptRecords.length >= maxHeals) {
        final record = await _persistIncident(
          id: recordId,
          context: context,
          diagnosis: initialDiagnosis,
          logExcerpt: initialLogExcerpt,
          exitCode: result.exitCode,
          attempts: attemptRecords,
          outcome: ReleaseErrorFinalOutcome.unresolved,
          pendingProposal: savedPendingProposal,
        );
        return HealedExecutionResult<T>(
          succeeded: false,
          attemptsRun: executionCount,
          lastOutput: result.output,
          lastExitCode: result.exitCode,
          lastErrorMessage: result.errorMessage,
          diagnosis: diagnosis,
          errorRecord: record,
          healAttempts: attemptRecords,
        );
      }

      // 3. Build remediation proposal: Tier 1 Playbook first, then Tier 2 AI.
      isHealing.value = true;
      healingStatus.value = 'Đang phân tích hướng tự sửa (${diagnosis.title})…';
      final attemptStart = _now();
      try {
        var proposal = await playbooks.matchAndBuildProposal(
          diagnosis: diagnosis,
          context: context,
          alreadyAppliedRules: appliedRules,
        );

        final isTier1 = proposal != null;
        if (proposal == null &&
            activeSettings.aiProvider != ReleaseAiFixProviderKind.disabled) {
          final provider = _aiProviders[activeSettings.aiProvider];
          if (provider != null) {
            healingStatus.value =
                'Đang nhờ ${activeSettings.aiProvider.displayLabel} phân tích bản vá…';
            runner.appendSystemLog(
              '[Auto-Heal · Tier 2] Đang gọi ${activeSettings.aiProvider.displayLabel} '
              'để phân tích lỗi ${diagnosis.category.shortCode}…',
            );
            try {
              proposal = await provider.diagnoseAndPropose(
                context: context,
                diagnosis: diagnosis,
                rawOutput: result.output,
                settings: activeSettings,
              );
            } catch (error) {
              runner.appendSystemLog(
                '[Auto-Heal · Tier 2] AI không tạo được bản vá: $error',
              );
              attemptRecords.add(
                ReleaseHealAttemptRecord(
                  attemptNumber: attemptRecords.length + 1,
                  strategy: activeSettings.aiProvider.isCli
                      ? ReleaseHealStrategy.cliAgent
                      : ReleaseHealStrategy.geminiApi,
                  ruleId: 'ai_provider_error',
                  summary: 'Gọi AI phân tích lỗi thất bại.',
                  outcome: ReleaseHealAttemptOutcome.failed,
                  timestamp: _now(),
                  durationMs: _now().difference(attemptStart).inMilliseconds,
                  errorMessage: error.toString(),
                ),
              );
              break;
            }
          }
        }

        if (proposal == null || !proposal.isActionable) {
          final reason =
              proposal?.cannotAutoFixReason ??
              'Chưa có playbook hay bản vá tự động phù hợp.';
          runner.appendSystemLog('[Auto-Heal] $reason');
          attemptRecords.add(
            ReleaseHealAttemptRecord(
              attemptNumber: attemptRecords.length + 1,
              strategy: proposal?.strategy ?? ReleaseHealStrategy.none,
              ruleId: proposal?.ruleId ?? diagnosis.ruleId,
              summary: reason,
              outcome: ReleaseHealAttemptOutcome.noAction,
              timestamp: _now(),
              durationMs: _now().difference(attemptStart).inMilliseconds,
            ),
          );
          break;
        }

        // Guard against repeating identical rules/patches.
        final proposalKey = '${proposal.ruleId}:${proposal.diffPreview.hashCode}';
        if (!appliedRules.add(proposal.ruleId) &&
            !appliedRules.add(proposalKey)) {
          runner.appendSystemLog(
            '[Auto-Heal] Bản vá ${proposal.ruleId} đã được thử trước đó; dừng tránh lặp vô hạn.',
          );
          break;
        }
        appliedRules.add(proposalKey);

        // 4. Autonomy / Approval gate for Tier 2 mutations.
        var shouldRetryAfterApply = true;
        if (!isTier1) {
          final canAutoApplyTier2 =
              autonomy == ReleaseHealAutonomyMode.fullAuto &&
              proposal.confidence >= activeSettings.minFullAutoConfidence;
          if (!canAutoApplyTier2) {
            if (requestApproval == null) {
              // Headless (e.g. phone-triggered) cannot open a desktop diff modal.
              // If CLI agent already mutated files, roll them back safely and save proposal.
              if (proposal.alreadyAppliedSnapshotId != null) {
                await workspaceGuard.rollbackSnapshot(
                  proposal.alreadyAppliedSnapshotId!,
                );
              }
              savedPendingProposal = _detachedProposal(proposal);
              runner.appendSystemLog(
                '[Auto-Heal · Tier 2] Đã lưu bản vá đề xuất vào Sổ lỗi để duyệt trên desktop '
                '(chế độ hiện tại yêu cầu xác nhận trước khi áp dụng).',
              );
              attemptRecords.add(
                ReleaseHealAttemptRecord(
                  attemptNumber: attemptRecords.length + 1,
                  strategy: proposal.strategy,
                  ruleId: proposal.ruleId,
                  summary:
                      'Chờ người dùng duyệt bản vá trên desktop: ${proposal.diagnosisSummary}',
                  outcome: ReleaseHealAttemptOutcome.rejectedByUser,
                  timestamp: _now(),
                  diffPreview: proposal.diffPreview,
                  durationMs: _now().difference(attemptStart).inMilliseconds,
                ),
              );
              break;
            }

            final decision = await requestApproval(diagnosis, proposal);
            if (decision == ReleaseFixApprovalDecision.reject) {
              if (proposal.alreadyAppliedSnapshotId != null) {
                await workspaceGuard.rollbackSnapshot(
                  proposal.alreadyAppliedSnapshotId!,
                );
              }
              savedPendingProposal = _detachedProposal(proposal);
              runner.appendSystemLog(
                '[Auto-Heal] Người dùng bỏ qua bản vá ${proposal.ruleId}.',
              );
              attemptRecords.add(
                ReleaseHealAttemptRecord(
                  attemptNumber: attemptRecords.length + 1,
                  strategy: proposal.strategy,
                  ruleId: proposal.ruleId,
                  summary: proposal.diagnosisSummary,
                  outcome: ReleaseHealAttemptOutcome.rejectedByUser,
                  timestamp: _now(),
                  diffPreview: proposal.diffPreview,
                  durationMs: _now().difference(attemptStart).inMilliseconds,
                ),
              );
              break;
            }
            usedUserApproval = true;
            shouldRetryAfterApply =
                decision == ReleaseFixApprovalDecision.applyAndRetry;
          }
        }

        // 5. Execute the remediation (delete cache dirs -> apply patches -> run maintenance commands).
        final appliedOutcome = await _applyProposal(
          context: context,
          diagnosis: diagnosis,
          proposal: proposal,
          runtimeState: runtimeState,
          onMutationApplied: onMutationApplied,
          attemptNumber: attemptRecords.length + 1,
          attemptStart: attemptStart,
        );
        attemptRecords.add(appliedOutcome.record);

        if (!appliedOutcome.appliedOk) {
          break;
        }
        if (!isTier1 && appliedOutcome.snapshotId != null) {
          activeAiSnapshotId = appliedOutcome.snapshotId;
        }
        if (!shouldRetryAfterApply) {
          break;
        }
        if (proposal.ruleId == 'pb_transient_network_retry' &&
            _transientBackoff > Duration.zero) {
          runner.appendSystemLog(
            '[Auto-Heal] Đợi ${_transientBackoff.inSeconds}s trước khi chạy lại…',
          );
          await Future<void>.delayed(_transientBackoff);
        }
      } finally {
        isHealing.value = false;
        healingStatus.value = '';
      }
    }

    // Reached loop exit without success.
    final record = await _persistIncident(
      id: recordId,
      context: context,
      diagnosis: initialDiagnosis,
      logExcerpt: initialLogExcerpt,
      exitCode: initialExitCode,
      attempts: attemptRecords,
      outcome: ReleaseErrorFinalOutcome.unresolved,
      pendingProposal: savedPendingProposal,
    );
    return HealedExecutionResult<T>(
      succeeded: false,
      attemptsRun: executionCount,
      lastOutput: initialLogExcerpt,
      lastExitCode: initialExitCode,
      lastErrorMessage: latestDiagnosis.summary,
      diagnosis: latestDiagnosis,
      errorRecord: record,
      healAttempts: attemptRecords,
    );
  }

  /// Classifies and stores a failure that occurred outside `runWithHealing`.
  Future<ReleaseErrorRecord> recordFailure(ReleaseFailureInput input) async {
    await ledger.ensureLoaded();
    final diagnosis = classifier.classify(
      output: input.output,
      platform: input.context.platform,
      stepLabel: input.context.stepLabel,
      command: input.context.commandLabel,
      exitCode: input.exitCode,
      errorMessage: input.errorMessage,
    );
    final excerpt = ReleaseLogSanitizer.extractErrorExcerpt(
      [
        if (input.errorMessage != null && input.errorMessage!.isNotEmpty)
          input.errorMessage!,
        input.output,
      ].join('\n'),
    );
    final outcome = diagnosis.isExcluded
        ? ReleaseErrorFinalOutcome.excludedNoFix
        : ReleaseErrorFinalOutcome.unresolved;
    return _persistIncident(
      id: 'err_${_now().microsecondsSinceEpoch}',
      context: input.context,
      diagnosis: diagnosis,
      logExcerpt: excerpt,
      exitCode: input.exitCode,
      attempts: diagnosis.isExcluded
          ? [
              ReleaseHealAttemptRecord(
                attemptNumber: 1,
                strategy: ReleaseHealStrategy.none,
                ruleId: diagnosis.ruleId,
                summary:
                    diagnosis.exclusionReason ??
                    'Loại trừ tự sửa (lỗi quyền/chứng chỉ).',
                outcome: ReleaseHealAttemptOutcome.skippedExcluded,
                timestamp: _now(),
              ),
            ]
          : const [],
      outcome: outcome,
    );
  }

  /// Runs on-demand AI diagnosis for an existing unresolved ledger record.
  Future<ReleaseFixProposal?> proposeAiFixForRecord(
    ReleaseErrorRecord record, {
    String? geminiApiKeyOverride,
  }) async {
    if (record.isExcluded) return null;
    final activeSettings = settings.value;
    if (activeSettings.aiProvider == ReleaseAiFixProviderKind.disabled) {
      return null;
    }
    final provider = _aiProviders[activeSettings.aiProvider];
    if (provider == null) return null;

    final diagnosis = ReleaseErrorDiagnosis(
      category: record.category,
      ruleId: record.ruleId,
      fingerprint: record.fingerprint,
      title: record.title,
      summary: record.summary,
      isExcluded: record.isExcluded,
      exclusionReason: record.exclusionReason,
    );
    final context = ReleaseHealContext(
      projectPath: record.projectPath,
      projectName: record.projectName,
      platform: record.platform,
      flowSource: record.flowSource,
      stepLabel: record.stepLabel,
      commandLabel: record.command,
      geminiApiKeyOverride: geminiApiKeyOverride,
    );

    isHealing.value = true;
    healingStatus.value =
        'Đang chẩn đoán với ${activeSettings.aiProvider.displayLabel}…';
    try {
      var proposal = await provider.diagnoseAndPropose(
        context: context,
        diagnosis: diagnosis,
        rawOutput: record.logExcerpt,
        settings: activeSettings,
      );
      if (proposal != null && proposal.alreadyAppliedSnapshotId != null) {
        // Keep workspace clean until user confirms in the UI dialog.
        await workspaceGuard.rollbackSnapshot(
          proposal.alreadyAppliedSnapshotId!,
        );
        proposal = _detachedProposal(proposal);
      }
      if (proposal != null) {
        final updated = record.copyWith(pendingProposal: proposal);
        await ledger.upsert(updated);
        lastIncident.value = updated;
      }
      return proposal;
    } finally {
      isHealing.value = false;
      healingStatus.value = '';
    }
  }

  /// Applies an approved [proposal] directly to an existing [record]'s project.
  Future<ReleaseErrorRecord> applyApprovedProposalToRecord({
    required ReleaseErrorRecord record,
    required ReleaseFixProposal proposal,
  }) async {
    final context = ReleaseHealContext(
      projectPath: record.projectPath,
      projectName: record.projectName,
      platform: record.platform,
      flowSource: record.flowSource,
      stepLabel: record.stepLabel,
      commandLabel: record.command,
    );
    final diagnosis = ReleaseErrorDiagnosis(
      category: record.category,
      ruleId: record.ruleId,
      fingerprint: record.fingerprint,
      title: record.title,
      summary: record.summary,
      isExcluded: record.isExcluded,
    );
    final runtimeState = ReleaseHealRuntimeState();
    final applied = await _applyProposal(
      context: context,
      diagnosis: diagnosis,
      proposal: proposal,
      runtimeState: runtimeState,
      onMutationApplied: null,
      attemptNumber: record.healAttempts.length + 1,
      attemptStart: _now(),
    );

    final updatedRecord = record.copyWith(
      healAttempts: [...record.healAttempts, applied.record],
      finalOutcome: applied.appliedOk
          ? ReleaseErrorFinalOutcome.fixedWithApproval
          : record.finalOutcome,
      clearPendingProposal: applied.appliedOk,
    );
    await ledger.upsert(updatedRecord);
    lastIncident.value = updatedRecord;
    return updatedRecord;
  }

  /// Rolls back the latest snapshot associated with [record].
  Future<List<String>> rollbackRecordSnapshot(ReleaseErrorRecord record) async {
    final snapshotId = record.latestSnapshotId;
    if (snapshotId == null) {
      throw const ReleaseWorkspaceGuardException(
        'Bản ghi lỗi này không có snapshot để hoàn tác.',
      );
    }
    final restored = await workspaceGuard.rollbackSnapshot(snapshotId);
    final updatedAttempts = [
      for (final attempt in record.healAttempts)
        if (attempt.snapshotId == snapshotId)
          attempt.copyWith(outcome: ReleaseHealAttemptOutcome.rolledBack)
        else
          attempt,
    ];
    final updated = record.copyWith(
      healAttempts: updatedAttempts,
      finalOutcome: ReleaseErrorFinalOutcome.unresolved,
    );
    await ledger.upsert(updated);
    lastIncident.value = updated;
    runner.appendSystemLog(
      '[Auto-Heal] Đã hoàn tác ${restored.length} file từ snapshot $snapshotId.',
    );
    return restored;
  }

  Future<({bool appliedOk, String? snapshotId, ReleaseHealAttemptRecord record})>
  _applyProposal({
    required ReleaseHealContext context,
    required ReleaseErrorDiagnosis diagnosis,
    required ReleaseFixProposal proposal,
    required ReleaseHealRuntimeState runtimeState,
    required Future<void> Function(ReleaseHealMutation mutation)?
    onMutationApplied,
    required int attemptNumber,
    required DateTime attemptStart,
  }) async {
    final commandsRun = <String>[];
    var modifiedFiles = <String>[];
    String? snapshotId = proposal.alreadyAppliedSnapshotId;
    var diffPreview = proposal.diffPreview;

    runner.appendSystemLog(
      '[Auto-Heal · Lượt $attemptNumber] ${proposal.providerLabel.isEmpty ? proposal.ruleId : proposal.providerLabel}: '
      '${proposal.diagnosisSummary}',
    );

    try {
      if (proposal.directoriesToDelete.isNotEmpty) {
        final deleted = await workspaceGuard.deleteAllowedCacheDirectories(
          projectPath: context.projectPath,
          relativePaths: proposal.directoriesToDelete,
        );
        for (final dir in deleted) {
          commandsRun.add('rm -rf $dir');
          runner.appendSystemLog('[Auto-Heal] Đã dọn thư mục cache: $dir');
        }
      }

      if (proposal.filePatches.isNotEmpty &&
          proposal.alreadyAppliedSnapshotId == null) {
        final patchResult = await workspaceGuard.applyPatches(
          projectPath: context.projectPath,
          patches: proposal.filePatches,
        );
        snapshotId = patchResult.snapshotId;
        modifiedFiles = patchResult.modifiedFiles;
        diffPreview = patchResult.diffPreview;
        runtimeState.mutatedFiles.addAll(modifiedFiles);
        runner.appendSystemLog(
          '[Auto-Heal] Đã vá ${modifiedFiles.length} file '
          '(${modifiedFiles.join(', ')}) · snapshot: $snapshotId',
        );
      }

      for (final cmd in proposal.preRetryCommands) {
        if (!ReleaseWorkspaceGuard.isAllowedMaintenanceCommand(cmd)) {
          throw ReleaseWorkspaceGuardException(
            'Từ chối chạy lệnh ngoài whitelist: ${cmd.displayCommand}',
          );
        }
        commandsRun.add(cmd.displayCommand);
        runner.appendSystemLog('[Auto-Heal] Chạy: ${cmd.displayCommand}');
        final cmdResult = await _executeMaintenanceCommand(
          context.projectPath,
          cmd,
        );
        if (cmdResult.exitCode != 0) {
          throw StateError(
            'Lệnh phụ trợ "${cmd.displayCommand}" lỗi (exit ${cmdResult.exitCode}).',
          );
        }
      }

      if (proposal.newVersionCode != null) {
        runtimeState.versionCode = proposal.newVersionCode;
      }
      if (proposal.newBuildNumber != null) {
        runtimeState.buildNumber = proposal.newBuildNumber;
      }
      if (proposal.requiresRebuild) {
        runtimeState.needsRebuildBeforeUpload = true;
      }
      if (proposal.directVersionSynced) {
        runtimeState.directVersionSynced = true;
      }

      if (onMutationApplied != null) {
        await onMutationApplied(
          ReleaseHealMutation(
            diagnosis: diagnosis,
            proposal: proposal,
            modifiedFiles: modifiedFiles,
            commandsExecuted: commandsRun,
            snapshotId: snapshotId,
          ),
        );
      }

      return (
        appliedOk: true,
        snapshotId: snapshotId,
        record: ReleaseHealAttemptRecord(
          attemptNumber: attemptNumber,
          strategy: proposal.strategy,
          ruleId: proposal.ruleId,
          summary: proposal.diagnosisSummary,
          outcome: ReleaseHealAttemptOutcome.appliedNeedsRetry,
          timestamp: _now(),
          commandsRun: commandsRun,
          filesModified: modifiedFiles,
          diffPreview: diffPreview,
          snapshotId: snapshotId,
          durationMs: _now().difference(attemptStart).inMilliseconds,
        ),
      );
    } catch (error) {
      if (snapshotId != null) {
        try {
          await workspaceGuard.rollbackSnapshot(snapshotId);
          runner.appendSystemLog(
            '[Auto-Heal] Đã tự hoàn tác snapshot $snapshotId do lỗi khi áp dụng bản vá.',
          );
        } catch (_) {
          // Best-effort rollback.
        }
      }
      runner.appendSystemLog('[Auto-Heal] Áp dụng bản vá thất bại: $error');
      return (
        appliedOk: false,
        snapshotId: snapshotId,
        record: ReleaseHealAttemptRecord(
          attemptNumber: attemptNumber,
          strategy: proposal.strategy,
          ruleId: proposal.ruleId,
          summary: proposal.diagnosisSummary,
          outcome: snapshotId != null
              ? ReleaseHealAttemptOutcome.rolledBack
              : ReleaseHealAttemptOutcome.failed,
          timestamp: _now(),
          commandsRun: commandsRun,
          filesModified: modifiedFiles,
          diffPreview: diffPreview,
          snapshotId: snapshotId,
          durationMs: _now().difference(attemptStart).inMilliseconds,
          errorMessage: error.toString(),
        ),
      );
    }
  }

  Future<void> _rollbackActiveSnapshot(
    String snapshotId,
    List<ReleaseHealAttemptRecord> attemptRecords,
  ) async {
    try {
      final restored = await workspaceGuard.rollbackSnapshot(snapshotId);
      runner.appendSystemLog(
        '[Auto-Heal] Retry sau bản vá AI vẫn lỗi; đã tự hoàn tác '
        '${restored.length} file ($snapshotId).',
      );
      final idx = attemptRecords.lastIndexWhere(
        (attempt) => attempt.snapshotId == snapshotId,
      );
      if (idx >= 0) {
        attemptRecords[idx] = attemptRecords[idx].copyWith(
          outcome: ReleaseHealAttemptOutcome.rolledBack,
        );
      }
    } catch (error) {
      runner.appendSystemLog(
        '[Auto-Heal] Không hoàn tác được snapshot $snapshotId: $error',
      );
    }
  }

  Future<CommandRunResult> _executeMaintenanceCommand(
    String projectPath,
    ReleaseMaintenanceCommand cmd,
  ) {
    final override = _maintenanceExecutor;
    if (override != null) {
      return override(projectPath, cmd);
    }

    final workingDir = cmd.workingSubdirectory.isEmpty
        ? projectPath
        : p.join(projectPath, cmd.workingSubdirectory);

    final resolvedExecutable = switch (cmd.executable) {
      'flutter' => runner.resolveFlutterExecutable(),
      'bundle' => runner.resolveBundleExecutable() ?? 'bundle',
      './gradlew' => p.join(workingDir, 'gradlew'),
      'gradlew.bat' => p.join(workingDir, 'gradlew.bat'),
      _ => cmd.executable,
    };

    return runner.runCommandWithOutput(
      workingDirectory: workingDir,
      statusLabel: 'Auto-Heal: ${cmd.displayCommand}',
      activePath: 'auto-heal:${cmd.executable}',
      executable: resolvedExecutable,
      arguments: cmd.arguments,
      environment: cmd.environment,
      clearLog: false,
      allowDuringWorkflow: true,
      trackWorkflowStep: false,
    );
  }

  ReleaseFixProposal _detachedProposal(ReleaseFixProposal proposal) {
    if (proposal.alreadyAppliedSnapshotId == null) return proposal;
    return ReleaseFixProposal(
      strategy: proposal.strategy,
      ruleId: proposal.ruleId,
      diagnosisSummary: proposal.diagnosisSummary,
      category: proposal.category,
      confidence: proposal.confidence,
      filePatches: proposal.filePatches,
      preRetryCommands: proposal.preRetryCommands,
      directoriesToDelete: proposal.directoriesToDelete,
      cannotAutoFixReason: proposal.cannotAutoFixReason,
      requiresRebuild: proposal.requiresRebuild,
      requiresVersionSync: proposal.requiresVersionSync,
      newVersionCode: proposal.newVersionCode,
      newBuildNumber: proposal.newBuildNumber,
      providerLabel: proposal.providerLabel,
      rawDiffPreview: proposal.rawDiffPreview,
    );
  }

  Future<ReleaseErrorRecord> _persistIncident({
    required String id,
    required ReleaseHealContext context,
    required ReleaseErrorDiagnosis diagnosis,
    required String logExcerpt,
    required int? exitCode,
    required List<ReleaseHealAttemptRecord> attempts,
    required ReleaseErrorFinalOutcome outcome,
    ReleaseFixProposal? pendingProposal,
  }) async {
    final record = ReleaseErrorRecord(
      id: id,
      timestamp: _now(),
      projectPath: p.normalize(context.projectPath),
      projectName: context.projectName,
      platform: context.platform,
      flowSource: context.flowSource,
      stepLabel: context.stepLabel,
      command: ReleaseLogSanitizer.sanitizeCommand(context.commandLabel),
      exitCode: exitCode,
      category: diagnosis.category,
      ruleId: diagnosis.ruleId,
      fingerprint: diagnosis.fingerprint,
      title: diagnosis.title,
      summary: diagnosis.summary,
      logExcerpt: logExcerpt,
      isExcluded: diagnosis.isExcluded,
      exclusionReason: diagnosis.exclusionReason,
      healAttempts: List<ReleaseHealAttemptRecord>.unmodifiable(attempts),
      finalOutcome: outcome,
      pendingProposal: pendingProposal,
    );
    await ledger.upsert(record);
    lastIncident.value = record;
    return record;
  }
}
