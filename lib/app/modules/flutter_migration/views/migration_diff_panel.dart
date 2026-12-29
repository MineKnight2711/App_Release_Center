import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../controllers/flutter_migration_controller.dart';
import '../models/migration_models.dart';

/// Displays per-project scan summary, toggleable patch groups, file-level
/// unified diff viewer, manual review items (mixed widgets / 3rd-party legacy
/// Material / uncertain Gradle), SDK/JDK conflicts, and Apply + Selective Undo.
class MigrationDiffPanel extends StatefulWidget {
  const MigrationDiffPanel({super.key, required this.controller});

  final FlutterMigrationController controller;

  @override
  State<MigrationDiffPanel> createState() => _MigrationDiffPanelState();
}

class _MigrationDiffPanelState extends State<MigrationDiffPanel> {
  String? _selectedProjectPath;
  String? _selectedFilePath;
  bool _showReviewsTab = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final controller = widget.controller;
    final projects = controller.selectedProjects;

    if (projects.isEmpty) {
      return Center(
        child: Text(
          trBi(
            'Chưa chọn project nào. Quay lại bước 1 để chọn project.',
            'No projects selected. Go back to step 1 to choose projects.',
          ),
          style: AppCyberTheme.uiTextStyle(size: 12.5, color: palette.textMuted),
        ),
      );
    }

    final activeProject =
        projects.where((p) => p.path == _selectedProjectPath).firstOrNull ??
        projects.first;
    _selectedProjectPath = activeProject.path;

    final inspection = controller.inspections[activeProject.path];
    final effectiveChanges = controller.effectiveChangesFor(activeProject.path);
    final selectedChange =
        effectiveChanges
            .where((c) => c.relativePath == _selectedFilePath)
            .firstOrNull ??
        effectiveChanges.firstOrNull;
    final applyReport = controller.applyReports[activeProject.path];
    final undoReport = controller.undoReports[activeProject.path];
    final backups = controller.backupRuns[activeProject.path] ?? const [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top Action Bar
        Container(
          padding: const EdgeInsets.all(12),
          decoration: AppCyberTheme.gridShellDecoration(active: false),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Project selector chips
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final proj in projects)
                    ChoiceChip(
                      key: Key('migration-diff-proj-${proj.name}'),
                      selected: proj.path == activeProject.path,
                      label: Text(
                        '${proj.name} (${controller.effectiveChangesFor(proj.path).length})',
                      ),
                      onSelected: (_) => setState(() {
                        _selectedProjectPath = proj.path;
                        _selectedFilePath = null;
                      }),
                    ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('migration-rescan'),
                    onPressed: controller.isBusy
                        ? null
                        : () => controller.scanSelectedProjects(
                            navigateToDiff: false,
                          ),
                    icon: const Icon(Icons.manage_search_rounded, size: 17),
                    label: Text(trBi('Quét lại', 'Re-scan')),
                  ),
                  if (backups.isNotEmpty)
                    OutlinedButton.icon(
                      key: const Key('migration-undo-project'),
                      onPressed: controller.isBusy
                          ? null
                          : () => controller.undoProjectRun(
                              projectPath: activeProject.path,
                              runId: backups.first.runId,
                            ),
                      icon: const Icon(Icons.undo_rounded, size: 16),
                      label: Text(
                        trBi(
                          'Hoàn tác (${activeProject.name})',
                          'Undo (${activeProject.name})',
                        ),
                      ),
                    ),
                  FilledButton.icon(
                    key: const Key('migration-apply-all'),
                    onPressed: controller.isBusy || inspection == null
                        ? null
                        : controller.applySelectedProjects,
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                    label: Text(
                      trBi(
                        'Áp dụng cho ${projects.length} project',
                        'Apply to ${projects.length} projects',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (applyReport != null) ...[
          const SizedBox(height: 8),
          _ApplyReportBanner(report: applyReport),
        ],
        if (undoReport != null) ...[
          const SizedBox(height: 8),
          _UndoReportBanner(report: undoReport),
        ],
        const SizedBox(height: 10),
        Expanded(
          child: inspection == null
              ? Center(
                  child: FilledButton.icon(
                    onPressed: controller.isBusy
                        ? null
                        : () => controller.scanSelectedProjects(
                            navigateToDiff: false,
                          ),
                    icon: const Icon(Icons.manage_search_rounded, size: 18),
                    label: Text(
                      trBi(
                        'Quét các project đã chọn để xem diff',
                        'Scan selected projects to preview diffs',
                      ),
                    ),
                  ),
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Left Column: Detected info, conflicts, toggleable groups, file list
                    SizedBox(
                      width: 340,
                      child: Container(
                        decoration: AppCyberTheme.gridShellDecoration(
                          active: false,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Project detected metadata summary
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    activeProject.name,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      _SmallTag(
                                        label:
                                            'Gradle ${inspection.currentGradleVersion ?? "?"}',
                                      ),
                                      _SmallTag(
                                        label:
                                            'AGP ${inspection.currentAgpVersion ?? "?"}',
                                      ),
                                      _SmallTag(
                                        label:
                                            'KGP ${inspection.currentKgpVersion ?? "?"}',
                                      ),
                                      _SmallTag(
                                        label:
                                            'compileSdk ${inspection.appCompileSdk ?? "?"}',
                                      ),
                                      if (inspection.appJvmTarget != null)
                                        _SmallTag(
                                          label:
                                              'JVM ${inspection.appJvmTarget}',
                                        ),
                                      if (inspection.usesGenL10n)
                                        const _SmallTag(label: 'gen-l10n'),
                                      if (inspection.internalPlugins.isNotEmpty)
                                        _SmallTag(
                                          label:
                                              '${inspection.internalPlugins.length} plugin nội bộ',
                                        ),
                                    ],
                                  ),
                                  if (inspection.hasBlockingConflicts) ...[
                                    const SizedBox(height: 8),
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: palette.danger.withValues(
                                          alpha: 0.14,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: palette.danger.withValues(
                                            alpha: 0.45,
                                          ),
                                        ),
                                      ),
                                      child: Text(
                                        inspection.conflicts
                                            .map(
                                              (c) =>
                                                  'Xung đột ${c.location}: ${c.reason}',
                                            )
                                            .join('\n'),
                                        style: AppCyberTheme.uiTextStyle(
                                          size: 11,
                                          color: palette.danger,
                                          weight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Divider(height: 1, color: palette.line),
                            // Toggleable patch groups
                            if (inspection.patchGroups.isNotEmpty) ...[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  10,
                                  8,
                                  10,
                                  4,
                                ),
                                child: Text(
                                  trBi('Nhóm thay đổi', 'Patch groups'),
                                  style: AppCyberTheme.dataTextStyle(
                                    size: 10.6,
                                    color: palette.textMuted,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              for (final group in inspection.patchGroups)
                                CheckboxListTile(
                                  dense: true,
                                  visualDensity: VisualDensity.compact,
                                  controlAffinity:
                                      ListTileControlAffinity.leading,
                                  value: controller
                                      .enabledGroupsFor(activeProject.path)
                                      .contains(group.id),
                                  onChanged: (v) => controller.togglePatchGroup(
                                    activeProject.path,
                                    group.id,
                                    v == true,
                                  ),
                                  title: Text(
                                    '${group.title} (${group.fileCount})',
                                    style: AppCyberTheme.uiTextStyle(
                                      size: 11.6,
                                      weight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              Divider(height: 1, color: palette.line),
                            ],
                            // Switch between Diff files and Review items
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: SegmentedButton<bool>(
                                segments: [
                                  ButtonSegment(
                                    value: false,
                                    label: Text(
                                      'Diff (${effectiveChanges.length})',
                                    ),
                                  ),
                                  ButtonSegment(
                                    value: true,
                                    label: Text(
                                      '${trBi("Cần xem xét", "Review")} (${inspection.reviewItems.length})',
                                    ),
                                  ),
                                ],
                                selected: {_showReviewsTab},
                                showSelectedIcon: false,
                                onSelectionChanged: (v) => setState(
                                  () => _showReviewsTab = v.single,
                                ),
                              ),
                            ),
                            Expanded(
                              child: _showReviewsTab
                                  ? _ReviewItemsList(
                                      items: inspection.reviewItems,
                                    )
                                  : effectiveChanges.isEmpty
                                  ? Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(14),
                                        child: Text(
                                          trBi(
                                            'Các quy tắc tự động cho project này đã hoàn thành.',
                                            'All automated rules for this project are already satisfied.',
                                          ),
                                          textAlign: TextAlign.center,
                                          style: AppCyberTheme.uiTextStyle(
                                            size: 11.8,
                                            color: palette.success,
                                          ),
                                        ),
                                      ),
                                    )
                                  : ListView.builder(
                                      itemCount: effectiveChanges.length,
                                      itemBuilder: (context, idx) {
                                        final change = effectiveChanges[idx];
                                        final isSelected =
                                            change.relativePath ==
                                            selectedChange?.relativePath;
                                        return ListTile(
                                          dense: true,
                                          selected: isSelected,
                                          selectedTileColor: palette.accent
                                              .withValues(alpha: 0.14),
                                          title: Text(
                                            change.relativePath,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppCyberTheme.dataTextStyle(
                                              size: 11.2,
                                              weight: isSelected
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                            ),
                                          ),
                                          subtitle: Text(
                                            change.summaryReasons.join(' · '),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppCyberTheme.uiTextStyle(
                                              size: 10.6,
                                              color: palette.textMuted,
                                            ),
                                          ),
                                          onTap: () => setState(
                                            () => _selectedFilePath =
                                                change.relativePath,
                                          ),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    // Right Column: Unified Diff Viewer
                    Expanded(
                      child: Container(
                        decoration: AppCyberTheme.gridShellDecoration(
                          active: false,
                        ),
                        child: selectedChange == null
                            ? Center(
                                child: Text(
                                  trBi(
                                    'Không có file thay đổi nào để hiển thị diff.',
                                    'No file changes to display.',
                                  ),
                                  style: AppCyberTheme.uiTextStyle(
                                    size: 12.2,
                                    color: palette.textMuted,
                                  ),
                                ),
                              )
                            : _UnifiedDiffCodeView(change: selectedChange),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _UnifiedDiffCodeView extends StatelessWidget {
  const _UnifiedDiffCodeView({required this.change});

  final MigrationFileChange change;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final lines = change.unifiedDiff.isEmpty
        ? const <String>[]
        : change.unifiedDiff.split('\n');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.line)),
          ),
          child: Row(
            children: [
              Icon(Icons.difference_outlined, size: 16, color: palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  change.relativePath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppCyberTheme.dataTextStyle(
                    size: 12,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
              if (change.usesCrlf) const _SmallTag(label: 'CRLF'),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(10),
            itemCount: lines.length,
            itemBuilder: (context, idx) {
              final line = lines[idx];
              Color? bg;
              Color fg = palette.textPrimary;
              if (line.startsWith('+') && !line.startsWith('+++')) {
                bg = palette.success.withValues(alpha: 0.14);
                fg = palette.success;
              } else if (line.startsWith('-') && !line.startsWith('---')) {
                bg = palette.danger.withValues(alpha: 0.14);
                fg = palette.danger;
              } else if (line.startsWith('@@')) {
                fg = palette.info;
              }
              return Container(
                color: bg,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                child: SelectableText(
                  line,
                  style: AppCyberTheme.dataTextStyle(size: 11.3, color: fg),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ReviewItemsList extends StatelessWidget {
  const _ReviewItemsList({required this.items});

  final List<MigrationReviewItem> items;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    if (items.isEmpty) {
      return Center(
        child: Text(
          trBi(
            'Không có mục cảnh báo cần xem xét thủ công.',
            'No manual review warnings found.',
          ),
          style: AppCyberTheme.uiTextStyle(
            size: 11.6,
            color: palette.textMuted,
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(8),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, idx) {
        final item = items[idx];
        final color = switch (item.severity) {
          MigrationIssueSeverity.blocking => palette.danger,
          MigrationIssueSeverity.warning => palette.warning,
          MigrationIssueSeverity.info => palette.info,
        };
        return Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.location,
                style: AppCyberTheme.dataTextStyle(
                  size: 11,
                  color: color,
                  weight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(item.reason, style: AppCyberTheme.uiTextStyle(size: 11.4)),
              if (item.suggestion.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  item.suggestion,
                  style: AppCyberTheme.uiTextStyle(
                    size: 10.8,
                    color: palette.textMuted,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ApplyReportBanner extends StatelessWidget {
  const _ApplyReportBanner({required this.report});

  final MigrationApplyReport report;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final color = report.succeeded ? palette.success : palette.danger;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        report.succeeded
            ? trBi(
                'Đã ghi ${report.appliedFiles.length} file cho ${report.projectName} (đã tạo backup hoàn tác).',
                'Applied ${report.appliedFiles.length} files to ${report.projectName} (backup saved).',
              )
            : '${report.projectName}: ${report.errorMessage}',
        style: AppCyberTheme.uiTextStyle(
          size: 11.6,
          color: color,
          weight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _UndoReportBanner extends StatelessWidget {
  const _UndoReportBanner({required this.report});

  final MigrationUndoReport report;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final color = report.succeeded ? palette.info : palette.danger;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        report.succeeded
            ? trBi(
                'Hoàn tác: khôi phục ${report.restoredFiles.length} file'
                '${report.skippedModifiedFiles.isNotEmpty ? ", giữ nguyên ${report.skippedModifiedFiles.length} file đã sửa tay" : ""}.',
                'Undo: restored ${report.restoredFiles.length} files'
                '${report.skippedModifiedFiles.isNotEmpty ? ", kept ${report.skippedModifiedFiles.length} externally modified files" : ""}.',
              )
            : report.errorMessage,
        style: AppCyberTheme.uiTextStyle(
          size: 11.6,
          color: color,
          weight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _SmallTag extends StatelessWidget {
  const _SmallTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: palette.surfaceHighest.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: palette.line),
      ),
      child: Text(
        label,
        style: AppCyberTheme.dataTextStyle(
          size: 10.2,
          color: palette.textMuted,
          weight: FontWeight.w600,
        ),
      ),
    );
  }
}
