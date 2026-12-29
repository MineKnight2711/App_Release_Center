import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/modules/release_healer/views/release_fix_approval_dialog.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../controllers/flutter_migration_controller.dart';
import '../models/migration_models.dart';
import '../models/migration_profile.dart';

/// Displays selectable verification steps, per-project isolated verification
/// outcomes, structured diagnostics, incidental Flutter build-migrator diffs
/// (with 1-click revert), and optional Auto-Healer code-error fixing.
class MigrationVerifyPanel extends StatefulWidget {
  const MigrationVerifyPanel({super.key, required this.controller});

  final FlutterMigrationController controller;

  @override
  State<MigrationVerifyPanel> createState() => _MigrationVerifyPanelState();
}

class _MigrationVerifyPanelState extends State<MigrationVerifyPanel> {
  String? _selectedProjectPath;
  MigrationVerificationStep? _selectedLogStep;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final controller = widget.controller;
    final projects = controller.selectedProjects;

    if (projects.isEmpty) {
      return Center(
        child: Text(
          trBi(
            'Chưa chọn project nào để xác minh.',
            'No projects selected for verification.',
          ),
          style: AppCyberTheme.uiTextStyle(size: 12.5, color: palette.textMuted),
        ),
      );
    }

    final activeProject =
        projects.where((p) => p.path == _selectedProjectPath).firstOrNull ??
        projects.first;
    _selectedProjectPath = activeProject.path;

    final report = controller.verificationReports[activeProject.path];
    final stepResults = report?.stepResults ?? const <MigrationStepResult>[];
    final activeStepResult =
        stepResults.where((s) => s.step == _selectedLogStep).firstOrNull ??
        stepResults.firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Step checklist + staging copy toggle + Run/Stop button
        Container(
          padding: const EdgeInsets.all(12),
          decoration: AppCyberTheme.gridShellDecoration(active: false),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    trBi('Bước xác minh:', 'Verification steps:'),
                    style: AppCyberTheme.uiTextStyle(
                      size: 12,
                      weight: FontWeight.w700,
                    ),
                  ),
                  for (final step in MigrationVerificationStep.values)
                    FilterChip(
                      key: Key('migration-verify-step-${step.name}'),
                      selected: controller.selectedVerificationSteps.contains(
                        step,
                      ),
                      label: Text(_stepLabel(step)),
                      onSelected: controller.isVerifying
                          ? null
                          : (v) => controller.toggleVerificationStep(step, v),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(
                        key: const Key('migration-verify-staging-copy'),
                        value: controller.verifyBuildOnStagingCopy,
                        onChanged: controller.isVerifying
                            ? null
                            : (v) => controller.setVerifyBuildOnStagingCopy(
                                v == true,
                              ),
                      ),
                      Text(
                        trBi(
                          'Build APK trên bản sao tạm (tránh migrator của Flutter ghi vào workspace)',
                          'Build APK on temporary staging copy (isolates Flutter auto-migrations)',
                        ),
                        style: AppCyberTheme.uiTextStyle(
                          size: 11.6,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                  if (controller.isVerifying)
                    FilledButton.tonalIcon(
                      key: const Key('migration-verify-stop'),
                      onPressed: controller.cancelActiveOperation,
                      icon: const Icon(Icons.stop_circle_outlined, size: 17),
                      label: Text(trBi('Dừng xác minh', 'Stop')),
                    )
                  else
                    FilledButton.icon(
                      key: const Key('migration-verify-run'),
                      onPressed: controller.isMacStoreMode || controller.isBusy
                          ? null
                          : controller.verifySelectedProjects,
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(
                        trBi(
                          'Chạy xác minh (${projects.length} project)',
                          'Run verification (${projects.length} projects)',
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Left: Per-project isolated status cards
              SizedBox(
                width: 300,
                child: Container(
                  decoration: AppCyberTheme.gridShellDecoration(active: false),
                  child: ListView.separated(
                    padding: const EdgeInsets.all(8),
                    itemCount: projects.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, idx) {
                      final proj = projects[idx];
                      final projReport = controller.verificationReports[proj.path];
                      final selected = proj.path == activeProject.path;

                      final (Color badgeColor, String badgeText) = projReport == null
                          ? (palette.textMuted, trBi('Chưa chạy', 'Pending'))
                          : projReport.haltedByConflict
                          ? (palette.warning, trBi('Xung đột SDK/JDK', 'Conflict'))
                          : projReport.allPassed
                          ? (palette.success, trBi('Đạt', 'Passed'))
                          : (palette.danger, trBi('Có lỗi', 'Failed'));

                      return InkWell(
                        key: Key('migration-verify-proj-${proj.name}'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => setState(() {
                          _selectedProjectPath = proj.path;
                          _selectedLogStep = null;
                        }),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: selected
                                ? palette.accent.withValues(alpha: 0.14)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: selected
                                  ? palette.accent.withValues(alpha: 0.5)
                                  : palette.line,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      proj.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: badgeColor.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: badgeColor.withValues(alpha: 0.4),
                                      ),
                                    ),
                                    child: Text(
                                      badgeText,
                                      style: AppCyberTheme.dataTextStyle(
                                        size: 10,
                                        color: badgeColor,
                                        weight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (projReport != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  projReport.haltedByConflict
                                      ? trBi(
                                          'Đã dừng bước build do xung đột cấu hình project.',
                                          'Halted due to project SDK/JDK conflict.',
                                        )
                                      : '${projReport.stepResults.where((r) => r.passed).length}/${projReport.stepResults.length} '
                                            '${trBi("bước đạt", "steps passed")}'
                                            '${projReport.allDiagnostics.isNotEmpty ? " · ${projReport.allDiagnostics.length} chẩn đoán" : ""}',
                                  style: AppCyberTheme.uiTextStyle(
                                    size: 11,
                                    color: palette.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // Right: Selected project's command results, diagnostics, incidental diffs & log
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: AppCyberTheme.gridShellDecoration(active: false),
                  child: report == null
                      ? Center(
                          child: Text(
                            trBi(
                              'Bấm "Chạy xác minh" để kiểm tra từng project độc lập bằng đúng toolchain của profile.',
                              'Click "Run verification" to verify each project independently with the profile toolchain.',
                            ),
                            style: AppCyberTheme.uiTextStyle(
                              size: 12.2,
                              color: palette.textMuted,
                            ),
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (report.haltedByConflict)
                              Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: palette.warning.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: palette.warning.withValues(
                                      alpha: 0.45,
                                    ),
                                  ),
                                ),
                                child: SelectableText(
                                  '${trBi("Đã dừng xác minh project này do xung đột cấu hình:", "Project verification halted by config conflict:")}\n${report.conflictSummary}',
                                  style: AppCyberTheme.dataTextStyle(
                                    size: 11.3,
                                    color: palette.warning,
                                  ),
                                ),
                              ),
                            if (report.verifiedFlutterVersion.isNotEmpty) ...[
                              Text(
                                'Toolchain thực chạy: Flutter ${report.verifiedFlutterVersion} · '
                                'Dart ${report.verifiedDartVersion} · JDK ${report.verifiedJavaVersion}'
                                '${report.verifiedInStagingCopy ? " · Bản sao tạm" : ""}',
                                style: AppCyberTheme.dataTextStyle(
                                  size: 10.8,
                                  color: palette.textMuted,
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                            // Step command tabs
                            if (stepResults.isNotEmpty)
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final stepRes in stepResults)
                                    ChoiceChip(
                                      selected:
                                          stepRes.step == activeStepResult?.step,
                                      avatar: Icon(
                                        stepRes.skipped
                                            ? Icons.skip_next_rounded
                                            : stepRes.passed
                                            ? Icons.check_circle_outline
                                            : Icons.error_outline,
                                        size: 15,
                                        color: stepRes.skipped
                                            ? palette.textMuted
                                            : stepRes.passed
                                            ? palette.success
                                            : palette.danger,
                                      ),
                                      label: Text(
                                        '${stepRes.label} (${stepRes.duration.inSeconds}s)',
                                      ),
                                      onSelected: (_) => setState(
                                        () => _selectedLogStep = stepRes.step,
                                      ),
                                    ),
                                ],
                              ),
                            // Incidental changes created by Flutter's own build migrators
                            if (report.incidentalBuildChanges.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: palette.info.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: palette.info.withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.info_outline,
                                      size: 17,
                                      color: palette.info,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        trBi(
                                          'Flutter tự phát sinh thay đổi khi build trên ${report.incidentalBuildChanges.length} file: '
                                          '${report.incidentalBuildChanges.map((e) => e.relativePath).join(', ')}',
                                          'Flutter auto-migration modified ${report.incidentalBuildChanges.length} file(s) during build: '
                                          '${report.incidentalBuildChanges.map((e) => e.relativePath).join(', ')}',
                                        ),
                                        style: AppCyberTheme.uiTextStyle(
                                          size: 11.4,
                                        ),
                                      ),
                                    ),
                                    if (report.incidentalBackupRunId != null)
                                      OutlinedButton.icon(
                                        onPressed: controller.isBusy
                                            ? null
                                            : () => controller.undoProjectRun(
                                                projectPath: activeProject.path,
                                                runId: report
                                                    .incidentalBackupRunId!,
                                              ),
                                        icon: const Icon(
                                          Icons.undo_rounded,
                                          size: 15,
                                        ),
                                        label: Text(
                                          trBi(
                                            'Hoàn tác thay đổi phát sinh',
                                            'Revert incidental edits',
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 10),
                            if (activeStepResult != null) ...[
                              Row(
                                children: [
                                  Expanded(
                                    child: SelectableText(
                                      '\$ ${activeStepResult.commandDisplay}  (exit ${activeStepResult.exitCode})',
                                      style: AppCyberTheme.dataTextStyle(
                                        size: 11.2,
                                        color: palette.accent,
                                        weight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  if (activeStepResult.failed &&
                                      controller.canUseAutoHealer)
                                    FilledButton.tonalIcon(
                                      key: const Key('migration-verify-autoheal'),
                                      onPressed: controller.isBusy
                                          ? null
                                          : () async {
                                              await controller
                                                  .runAutoHealForFailedStep(
                                                    projectPath:
                                                        activeProject.path,
                                                    projectName:
                                                        activeProject.name,
                                                    failedStep:
                                                        activeStepResult,
                                                    requestApproval: (
                                                      diagnosis,
                                                      proposal,
                                                    ) =>
                                                        showReleaseFixApprovalDialog(
                                                          context,
                                                          diagnosis: diagnosis,
                                                          proposal: proposal,
                                                        ),
                                                  );
                                            },
                                      icon: const Icon(
                                        Icons.auto_fix_high_outlined,
                                        size: 16,
                                      ),
                                      label: Text(
                                        trBi(
                                          'Đề xuất sửa lỗi (Auto-Healer)',
                                          'Suggest fix (Auto-Healer)',
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              if (activeStepResult.diagnostics.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxHeight: 150,
                                  ),
                                  child: ListView.separated(
                                    shrinkWrap: true,
                                    itemCount:
                                        activeStepResult.diagnostics.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(height: 4),
                                    itemBuilder: (context, idx) {
                                      final diag =
                                          activeStepResult.diagnostics[idx];
                                      final c =
                                          diag.severity ==
                                              MigrationIssueSeverity.blocking
                                          ? palette.danger
                                          : palette.warning;
                                      return Container(
                                        padding: const EdgeInsets.all(7),
                                        decoration: BoxDecoration(
                                          color: c.withValues(alpha: 0.1),
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          border: Border.all(
                                            color: c.withValues(alpha: 0.35),
                                          ),
                                        ),
                                        child: Text(
                                          '${diag.location.isEmpty ? "" : "${diag.location} · "}${diag.message}'
                                          '${diag.suggestion.isEmpty ? "" : "\n→ ${diag.suggestion}"}',
                                          style: AppCyberTheme.dataTextStyle(
                                            size: 10.8,
                                            color: c,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
                              const SizedBox(height: 8),
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: palette.base.withValues(alpha: 0.45),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: palette.line),
                                  ),
                                  child: SingleChildScrollView(
                                    child: SelectableText(
                                      activeStepResult.output.isEmpty
                                          ? trBi(
                                              '(Không có output)',
                                              '(No output)',
                                            )
                                          : activeStepResult.output,
                                      style: AppCyberTheme.dataTextStyle(
                                        size: 11,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _stepLabel(MigrationVerificationStep step) {
    return switch (step) {
      MigrationVerificationStep.pubGet => 'flutter pub get',
      MigrationVerificationStep.genL10n => 'gen-l10n',
      MigrationVerificationStep.dartFixDryRun => 'dart fix (xem trước)',
      MigrationVerificationStep.dartFixApply => 'dart fix --apply',
      MigrationVerificationStep.analyze => 'flutter analyze',
      MigrationVerificationStep.widgetTest => 'widget test',
      MigrationVerificationStep.buildApkDebug => 'APK debug',
    };
  }
}
