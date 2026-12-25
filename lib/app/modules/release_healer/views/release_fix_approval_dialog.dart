import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Displays a Tier 2 diff-preview modal so the user can review AI-proposed
/// source/config changes and pre-retry maintenance commands before applying.
Future<ReleaseFixApprovalDecision> showReleaseFixApprovalDialog(
  BuildContext context, {
  required ReleaseErrorDiagnosis diagnosis,
  required ReleaseFixProposal proposal,
}) async {
  final result = await showDialog<ReleaseFixApprovalDecision>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ReleaseFixApprovalDialog(
      diagnosis: diagnosis,
      proposal: proposal,
    ),
  );
  return result ?? ReleaseFixApprovalDecision.reject;
}

class _ReleaseFixApprovalDialog extends StatelessWidget {
  const _ReleaseFixApprovalDialog({
    required this.diagnosis,
    required this.proposal,
  });

  final ReleaseErrorDiagnosis diagnosis;
  final ReleaseFixProposal proposal;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final confidencePct = (proposal.confidence * 100).round();
    final diffText = proposal.diffPreview;

    return Dialog(
      key: const Key('release-fix-approval-dialog'),
      backgroundColor: AppCyberTheme.panelBackgroundStrong,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.dialogBorder),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 680),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
              decoration: BoxDecoration(
                color: palette.base.withValues(alpha: 0.25),
                border: Border(
                  bottom: BorderSide(color: palette.line),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: palette.accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: palette.accent.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Icon(
                      Icons.auto_fix_high_outlined,
                      color: palette.accent,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          trBi(
                            'Duyệt bản vá tự động (Tier 2)',
                            'Approve Auto-Fix Patch (Tier 2)',
                          ),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            _TagChip(
                              label: diagnosis.category.shortCode,
                              color: palette.warning,
                            ),
                            if (proposal.providerLabel.isNotEmpty)
                              _TagChip(
                                label: proposal.providerLabel,
                                color: palette.info,
                              ),
                            _TagChip(
                              label: trBi(
                                'Độ tin cậy $confidencePct%',
                                'Confidence $confidencePct%',
                              ),
                              color: confidencePct >= 75
                                  ? palette.success
                                  : palette.warning,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: trBi('Bỏ qua', 'Reject'),
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(ReleaseFixApprovalDecision.reject),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),

            // Body
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Diagnosis summary
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: palette.info.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: palette.info.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            diagnosis.title,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            proposal.diagnosisSummary,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),

                    // Pre-retry maintenance commands
                    if (proposal.preRetryCommands.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        trBi(
                          'Lệnh bảo trì sẽ chạy trước khi thử lại:',
                          'Maintenance commands to run before retry:',
                        ),
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 6),
                      for (final cmd in proposal.preRetryCommands)
                        Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: palette.base.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(color: palette.line),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.terminal_outlined,
                                size: 15,
                                color: palette.accent,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  cmd.displayCommand,
                                  style: AppCyberTheme.dataTextStyle(
                                    size: 11.2,
                                    color: AppCyberTheme.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],

                    // Diff preview
                    if (diffText.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              trBi(
                                'Thay đổi file (${proposal.filePatches.length} file · tự tạo snapshot rollback):',
                                'File diff (${proposal.filePatches.length} files · auto rollback snapshot):',
                              ),
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                          ),
                          IconButton(
                            tooltip: trBi('Sao chép diff', 'Copy diff'),
                            visualDensity: VisualDensity.compact,
                            onPressed: () => Clipboard.setData(
                              ClipboardData(text: diffText),
                            ),
                            icon: const Icon(Icons.copy_outlined, size: 16),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: palette.base.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: palette.line),
                        ),
                        child: _DiffCodeView(diffText: diffText),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Footer actions
            Container(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: palette.line)),
              ),
              child: Row(
                children: [
                  TextButton(
                    key: const Key('reject-fix-proposal'),
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(ReleaseFixApprovalDecision.reject),
                    child: Text(trBi('Bỏ qua', 'Skip')),
                  ),
                  const Spacer(),
                  OutlinedButton.icon(
                    key: const Key('apply-only-fix-proposal'),
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(ReleaseFixApprovalDecision.applyOnly),
                    icon: const Icon(Icons.check_outlined, size: 17),
                    label: Text(trBi('Chỉ áp dụng', 'Apply only')),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const Key('apply-retry-fix-proposal'),
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(ReleaseFixApprovalDecision.applyAndRetry),
                    icon: const Icon(Icons.replay_outlined, size: 17),
                    label: Text(
                      trBi('Áp dụng & chạy lại', 'Apply & Retry'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DiffCodeView extends StatelessWidget {
  const _DiffCodeView({required this.diffText});

  final String diffText;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final lines = diffText.split('\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in lines)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
            color: _lineBackground(line, palette),
            child: SelectableText(
              line,
              style: AppCyberTheme.dataTextStyle(
                size: 11.2,
                color: _lineColor(line, palette),
              ).copyWith(height: 1.35),
            ),
          ),
      ],
    );
  }

  Color? _lineBackground(String line, dynamic palette) {
    if (line.startsWith('+ ') ||
        (line.startsWith('+') && !line.startsWith('+++'))) {
      return AppCyberTheme.neonGreen.withValues(alpha: 0.12);
    }
    if (line.startsWith('- ') ||
        (line.startsWith('-') && !line.startsWith('---'))) {
      return AppCyberTheme.palette.danger.withValues(alpha: 0.14);
    }
    return null;
  }

  Color _lineColor(String line, dynamic palette) {
    if (line.startsWith('--- ') || line.startsWith('+++ ')) {
      return AppCyberTheme.electricBlue;
    }
    if (line.startsWith('@@')) {
      return AppCyberTheme.textMuted;
    }
    if (line.startsWith('+')) {
      return AppCyberTheme.neonGreen;
    }
    if (line.startsWith('-')) {
      return AppCyberTheme.palette.danger;
    }
    return AppCyberTheme.textPrimary;
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: AppCyberTheme.dataTextStyle(
          size: 10,
          color: color,
          weight: FontWeight.w700,
        ),
      ),
    );
  }
}
