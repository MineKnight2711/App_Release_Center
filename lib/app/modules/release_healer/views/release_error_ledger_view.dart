import 'dart:async';

import 'package:app_management_center/app/controllers/home_controller.dart';
import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_auto_healer_service.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_error_ledger_store.dart';
import 'package:app_management_center/app/modules/release_healer/views/release_fix_approval_dialog.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

/// Opens the Release Error Ledger & Insights view inside a desktop dialog.
Future<void> showReleaseErrorLedger(
  BuildContext context, {
  String? projectPath,
  String? initialRecordId,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final size = MediaQuery.sizeOf(dialogContext);
      final width = (size.width * 0.92).clamp(680.0, 1220.0);
      final height = (size.height * 0.88).clamp(520.0, 840.0);
      return Dialog(
        backgroundColor: AppCyberTheme.panelBackgroundStrong,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: AppCyberTheme.palette.dialogBorder),
        ),
        child: SizedBox(
          width: width,
          height: height,
          child: ReleaseErrorLedgerView(
            initialProjectPath: projectPath,
            initialRecordId: initialRecordId,
            onClose: () => Navigator.of(dialogContext).pop(),
          ),
        ),
      );
    },
  );
}

/// Interactive dashboard for browsing classified release errors, statistics,
/// excluded store permission blocks, AI diagnosis proposals, and per-file
/// snapshot rollbacks.
class ReleaseErrorLedgerView extends StatefulWidget {
  const ReleaseErrorLedgerView({
    super.key,
    this.embedded = false,
    this.initialProjectPath,
    this.initialRecordId,
    this.onClose,
    this.ledgerOverride,
    this.healerOverride,
  });

  final bool embedded;
  final String? initialProjectPath;
  final String? initialRecordId;
  final VoidCallback? onClose;
  final ReleaseErrorLedgerStore? ledgerOverride;
  final ReleaseAutoHealerService? healerOverride;

  @override
  State<ReleaseErrorLedgerView> createState() => _ReleaseErrorLedgerViewState();
}

class _ReleaseErrorLedgerViewState extends State<ReleaseErrorLedgerView> {
  final _searchController = TextEditingController();
  bool _onlyCurrentProject = false;
  ReleaseHealPlatform? _platformFilter;
  ReleaseErrorCategory? _categoryFilter;
  String _outcomeFilter = 'all'; // all | resolved | excluded | unresolved
  String? _selectedId;
  String? _actionMessage;
  bool _working = false;

  ReleaseErrorLedgerStore get _ledger =>
      widget.ledgerOverride ?? Get.find<ReleaseErrorLedgerStore>();

  ReleaseAutoHealerService? get _healer {
    if (widget.healerOverride != null) return widget.healerOverride;
    return Get.isRegistered<ReleaseAutoHealerService>()
        ? Get.find<ReleaseAutoHealerService>()
        : null;
  }

  String? get _activeProjectPath {
    if (widget.initialProjectPath != null &&
        widget.initialProjectPath!.trim().isNotEmpty) {
      return widget.initialProjectPath;
    }
    if (Get.isRegistered<HomeController>()) {
      return Get.find<HomeController>().project.value?.path;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _selectedId = widget.initialRecordId;
    unawaited(_ledger.ensureLoaded());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<ReleaseErrorRecord> _filteredRecords(List<ReleaseErrorRecord> all) {
    final query = _searchController.text.trim().toLowerCase();
    final activeProject = _activeProjectPath == null
        ? null
        : p.normalize(_activeProjectPath!).toLowerCase();

    return all.where((record) {
      if (_onlyCurrentProject && activeProject != null) {
        if (p.normalize(record.projectPath).toLowerCase() != activeProject) {
          return false;
        }
      }
      if (_platformFilter != null && record.platform != _platformFilter) {
        return false;
      }
      if (_categoryFilter != null && record.category != _categoryFilter) {
        return false;
      }
      switch (_outcomeFilter) {
        case 'resolved':
          if (!record.finalOutcome.isResolved) return false;
        case 'excluded':
          if (!record.isExcluded) return false;
        case 'unresolved':
          if (record.isExcluded || record.finalOutcome.isResolved) return false;
      }
      if (query.isNotEmpty) {
        final haystack =
            '${record.title} ${record.summary} ${record.projectName} '
                    '${record.ruleId} ${record.category.shortCode} '
                    '${record.stepLabel} ${record.command}'
                .toLowerCase();
        if (!haystack.contains(query)) return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Obx(() {
      final allRecords = _ledger.records.toList();
      final filtered = _filteredRecords(allRecords);
      final stats = _ledger.computeStats(
        projectPath: _onlyCurrentProject ? _activeProjectPath : null,
        platform: _platformFilter,
      );
      final selected = filtered.where((r) => r.id == _selectedId).firstOrNull ??
          filtered.firstOrNull;

      return Column(
        key: const Key('release-error-ledger-view'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
            decoration: BoxDecoration(
              color: palette.base.withValues(alpha: 0.24),
              border: Border(bottom: BorderSide(color: palette.line)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.troubleshoot_outlined,
                  color: palette.accent,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        trBi(
                          'Sổ lỗi Release & Tự sửa (Error Ledger)',
                          'Release Error Ledger & Self-Healing',
                        ),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        trBi(
                          'Ghi nhận phân loại lỗi build/upload/Fastlane, lịch sử tự sửa và các lỗi quyền store bị loại trừ.',
                          'Classified build/upload/Fastlane incidents, auto-heal history, and excluded store permission blocks.',
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (allRecords.isNotEmpty)
                  TextButton.icon(
                    onPressed: _working ? null : _confirmClearAll,
                    icon: const Icon(Icons.delete_sweep_outlined, size: 17),
                    label: Text(trBi('Xoá sổ lỗi', 'Clear all')),
                  ),
                if (widget.onClose != null)
                  IconButton(
                    tooltip: trBi('Đóng', 'Close'),
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
          ),

          // KPI + Category chips + Filters
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildKpiRow(stats),
                const SizedBox(height: 10),
                _buildCategoryBreakdown(stats),
                const SizedBox(height: 10),
                _buildFiltersBar(),
                if (_actionMessage != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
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
                          size: 16,
                          color: palette.info,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _actionMessage!,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () =>
                              setState(() => _actionMessage = null),
                          icon: const Icon(Icons.close, size: 15),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          const Divider(height: 1),

          // Split Master-Detail Body
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.verified_outlined,
                          size: 40,
                          color: AppCyberTheme.textMuted,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          allRecords.isEmpty
                              ? trBi(
                                  'Chưa có sự cố release nào được ghi nhận.',
                                  'No release errors recorded yet.',
                                )
                              : trBi(
                                  'Không có lỗi nào khớp bộ lọc hiện tại.',
                                  'No errors match the current filter.',
                                ),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxWidth < 760;
                      if (compact) {
                        return Column(
                          children: [
                            SizedBox(
                              height: 220,
                              child: _buildList(filtered, selected),
                            ),
                            const Divider(height: 1),
                            Expanded(
                              child: selected == null
                                  ? const SizedBox.shrink()
                                  : _buildDetail(selected),
                            ),
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: 350,
                            child: _buildList(filtered, selected),
                          ),
                          const VerticalDivider(width: 1),
                          Expanded(
                            child: selected == null
                                ? const SizedBox.shrink()
                                : _buildDetail(selected),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      );
    });
  }

  Widget _buildKpiRow(ReleaseErrorStats stats) {
    final palette = AppCyberTheme.palette;
    final ratePct = (stats.healSuccessRate * 100).round();
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        _KpiTile(
          label: trBi('Tổng lỗi đã ghi', 'Total Errors'),
          value: '${stats.totalErrors}',
          color: palette.accent,
          icon: Icons.bug_report_outlined,
        ),
        _KpiTile(
          label: trBi('Đã tự sửa ($ratePct%)', 'Auto-Fixed ($ratePct%)'),
          value: '${stats.resolvedCount}',
          color: palette.success,
          icon: Icons.auto_fix_high_outlined,
        ),
        _KpiTile(
          label: trBi('Loại trừ (Quyền/Signing)', 'Excluded (Perm/Sign)'),
          value: '${stats.excludedCount}',
          color: palette.warning,
          icon: Icons.gpp_maybe_outlined,
        ),
        _KpiTile(
          label: trBi('Chưa xử lý', 'Unresolved'),
          value: '${stats.unresolvedCount}',
          color: palette.danger,
          icon: Icons.error_outline,
        ),
      ],
    );
  }

  Widget _buildCategoryBreakdown(ReleaseErrorStats stats) {
    if (stats.countsByCategory.isEmpty) return const SizedBox.shrink();
    final entries = stats.countsByCategory.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final entry in entries)
          FilterChip(
            selected: _categoryFilter == entry.key,
            visualDensity: VisualDensity.compact,
            label: Text(
              '${entry.key.shortCode} (${entry.value})',
              style: AppCyberTheme.dataTextStyle(
                size: 10.2,
                color: _categoryColor(entry.key),
                weight: FontWeight.w700,
              ),
            ),
            onSelected: (selected) {
              setState(() => _categoryFilter = selected ? entry.key : null);
            },
          ),
      ],
    );
  }

  Widget _buildFiltersBar() {
    final hasProject = _activeProjectPath != null;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 240,
          child: TextField(
            controller: _searchController,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              isDense: true,
              hintText: trBi('Tìm lỗi, dự án, rule…', 'Search errors, rules…'),
              prefixIcon: const Icon(Icons.search, size: 16),
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        _searchController.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.close, size: 15),
                    ),
            ),
          ),
        ),
        if (hasProject)
          FilterChip(
            label: Text(trBi('Chỉ dự án đang mở', 'Current project')),
            selected: _onlyCurrentProject,
            visualDensity: VisualDensity.compact,
            onSelected: (v) => setState(() => _onlyCurrentProject = v),
          ),
        ChoiceChip(
          label: const Text('Android'),
          selected: _platformFilter == ReleaseHealPlatform.android,
          visualDensity: VisualDensity.compact,
          onSelected: (v) => setState(
            () => _platformFilter = v ? ReleaseHealPlatform.android : null,
          ),
        ),
        ChoiceChip(
          label: const Text('iOS'),
          selected: _platformFilter == ReleaseHealPlatform.ios,
          visualDensity: VisualDensity.compact,
          onSelected: (v) => setState(
            () => _platformFilter = v ? ReleaseHealPlatform.ios : null,
          ),
        ),
        SegmentedButton<String>(
          showSelectedIcon: false,
          style: const ButtonStyle(
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          segments: [
            ButtonSegment(value: 'all', label: Text(trBi('Tất cả', 'All'))),
            ButtonSegment(
              value: 'resolved',
              label: Text(trBi('Đã sửa', 'Fixed')),
            ),
            ButtonSegment(
              value: 'excluded',
              label: Text(trBi('Loại trừ', 'Excluded')),
            ),
            ButtonSegment(
              value: 'unresolved',
              label: Text(trBi('Chưa sửa', 'Open')),
            ),
          ],
          selected: {_outcomeFilter},
          onSelectionChanged: (s) => setState(() => _outcomeFilter = s.first),
        ),
      ],
    );
  }

  Widget _buildList(
    List<ReleaseErrorRecord> items,
    ReleaseErrorRecord? selected,
  ) {
    final palette = AppCyberTheme.palette;
    return ListView.separated(
      padding: const EdgeInsets.all(10),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final record = items[index];
        final isSelected = selected?.id == record.id;
        final catColor = _categoryColor(record.category);
        final outColor = _outcomeColor(record.finalOutcome);

        return Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: () => setState(() {
              _selectedId = record.id;
              _actionMessage = null;
            }),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isSelected
                    ? palette.accent.withValues(alpha: 0.1)
                    : palette.base.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: isSelected
                      ? palette.accent.withValues(alpha: 0.65)
                      : palette.cardBorder,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            _SmallPill(
                              label: record.category.shortCode,
                              color: catColor,
                            ),
                            _SmallPill(
                              label: record.finalOutcome.displayLabel,
                              color: outColor,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _formatTime(record.timestamp),
                        style: AppCyberTheme.dataTextStyle(
                          size: 9.8,
                          color: AppCyberTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    record.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${record.projectName} · ${record.platform.name.toUpperCase()} · ${record.stepLabel}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.2,
                      color: AppCyberTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDetail(ReleaseErrorRecord record) {
    final palette = AppCyberTheme.palette;
    final catColor = _categoryColor(record.category);
    final healer = _healer;
    final canAiFix =
        !record.isExcluded &&
        healer != null &&
        healer.settings.value.aiProvider != ReleaseAiFixProviderKind.disabled;
    final canRollback = record.latestSnapshotId != null && healer != null;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _SmallPill(
                          label: record.category.displayLabel,
                          color: catColor,
                        ),
                        _SmallPill(
                          label: record.finalOutcome.displayLabel,
                          color: _outcomeColor(record.finalOutcome),
                        ),
                        _SmallPill(
                          label: 'Rule: ${record.ruleId}',
                          color: palette.info,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      record.title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${record.projectName} · ${record.flowSource.displayLabel} · ${record.stepLabel} · ${_formatDateTime(record.timestamp)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: trBi('Copy báo cáo Markdown', 'Copy Markdown report'),
                onPressed: () {
                  Clipboard.setData(
                    ClipboardData(text: _ledger.exportMarkdownReport(record)),
                  );
                  setState(
                    () => _actionMessage = trBi(
                      'Đã sao chép báo cáo lỗi dạng Markdown.',
                      'Copied Markdown incident report.',
                    ),
                  );
                },
                icon: const Icon(Icons.copy_all_outlined, size: 18),
              ),
            ],
          ),

          const SizedBox(height: 12),

          if (record.isExcluded) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: palette.warning.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.gpp_maybe_outlined,
                    color: palette.warning,
                    size: 19,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          trBi(
                            'ĐÃ LOẠI TRỪ TỰ SỬA (Không chạy AI / Không tự retry)',
                            'EXCLUDED FROM AUTO-FIX',
                          ),
                          style: AppCyberTheme.dataTextStyle(
                            size: 10.6,
                            color: palette.warning,
                            weight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          record.exclusionReason ?? record.summary,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Command & Summary
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.base.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '\$ ${record.command}${record.exitCode != null ? '  (exit ${record.exitCode})' : ''}',
                  style: AppCyberTheme.dataTextStyle(
                    size: 11.2,
                    color: palette.accent,
                    weight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  record.summary,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Action buttons
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (canAiFix)
                FilledButton.tonalIcon(
                  key: const Key('ledger-ai-diagnose-button'),
                  onPressed: _working ? null : () => _runAiFix(record),
                  icon: _working
                      ? const SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.auto_fix_high_outlined, size: 17),
                  label: Text(
                    record.pendingProposal != null
                        ? trBi('Xem lại bản vá AI đã đề xuất', 'Review AI patch')
                        : trBi('Chẩn đoán & vá bằng AI', 'Diagnose & Fix with AI'),
                  ),
                ),
              if (canRollback)
                OutlinedButton.icon(
                  key: const Key('ledger-rollback-button'),
                  onPressed: _working ? null : () => _rollback(record),
                  icon: const Icon(Icons.undo_outlined, size: 17),
                  label: Text(
                    trBi('Hoàn tác bản sửa (Rollback)', 'Rollback snapshot'),
                  ),
                ),
              TextButton.icon(
                onPressed: _working
                    ? null
                    : () async {
                        await _ledger.deleteById(record.id);
                        if (mounted) {
                          setState(() => _selectedId = null);
                        }
                      },
                icon: const Icon(Icons.delete_outline, size: 16),
                label: Text(trBi('Xoá mục này', 'Delete')),
              ),
            ],
          ),

          // Healing attempts history
          if (record.healAttempts.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              trBi(
                'Lịch sử tự sửa (${record.healAttempts.length} lượt)',
                'Auto-Heal History (${record.healAttempts.length})',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            for (final attempt in record.healAttempts)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: palette.base.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: palette.cardBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _SmallPill(
                          label: 'Lượt ${attempt.attemptNumber}',
                          color: palette.accent,
                        ),
                        const SizedBox(width: 6),
                        _SmallPill(
                          label: attempt.strategy.displayLabel,
                          color: palette.info,
                        ),
                        const SizedBox(width: 6),
                        _SmallPill(
                          label: attempt.outcome.displayLabel,
                          color: _attemptColor(attempt.outcome),
                        ),
                        const Spacer(),
                        if (attempt.durationMs > 0)
                          Text(
                            '${(attempt.durationMs / 1000).toStringAsFixed(1)}s',
                            style: AppCyberTheme.dataTextStyle(
                              size: 10,
                              color: AppCyberTheme.textMuted,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      attempt.summary,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (attempt.commandsRun.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Lệnh: ${attempt.commandsRun.join(' ; ')}',
                        style: AppCyberTheme.dataTextStyle(
                          size: 10.5,
                          color: AppCyberTheme.textMuted,
                        ),
                      ),
                    ],
                    if (attempt.filesModified.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        'File đã sửa: ${attempt.filesModified.join(', ')}',
                        style: AppCyberTheme.dataTextStyle(
                          size: 10.5,
                          color: AppCyberTheme.electricBlue,
                        ),
                      ),
                    ],
                    if (attempt.diffPreview.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: palette.base.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: SelectableText(
                          attempt.diffPreview,
                          style: AppCyberTheme.dataTextStyle(
                            size: 10.4,
                            color: AppCyberTheme.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],

          // Log excerpt
          if (record.logExcerpt.trim().isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              trBi(
                'Trích đoạn log (đã che bí mật)',
                'Sanitized Log Excerpt',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.base.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: palette.line),
              ),
              child: SelectableText(
                record.logExcerpt,
                style: AppCyberTheme.dataTextStyle(
                  size: 11,
                  color: AppCyberTheme.textPrimary,
                ).copyWith(height: 1.38),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _runAiFix(ReleaseErrorRecord record) async {
    final healer = _healer;
    if (healer == null) return;
    setState(() {
      _working = true;
      _actionMessage = null;
    });
    try {
      final apiKey = Get.isRegistered<HomeController>()
          ? Get.find<HomeController>().geminiApiKeyController.text
          : null;
      final proposal =
          record.pendingProposal ??
          await healer.proposeAiFixForRecord(
            record,
            geminiApiKeyOverride: apiKey,
          );
      if (!mounted) return;
      if (proposal == null || !proposal.isActionable) {
        setState(
          () => _actionMessage =
              proposal?.cannotAutoFixReason ??
              trBi(
                'AI không tạo được bản vá phù hợp cho lỗi này.',
                'AI could not generate an actionable patch for this error.',
              ),
        );
        return;
      }

      final diagnosis = ReleaseErrorDiagnosis(
        category: record.category,
        ruleId: record.ruleId,
        fingerprint: record.fingerprint,
        title: record.title,
        summary: record.summary,
        isExcluded: record.isExcluded,
      );
      final decision = await showReleaseFixApprovalDialog(
        context,
        diagnosis: diagnosis,
        proposal: proposal,
      );
      if (!mounted || decision == ReleaseFixApprovalDecision.reject) return;

      await healer.applyApprovedProposalToRecord(
        record: record,
        proposal: proposal,
      );
      if (!mounted) return;
      setState(
        () => _actionMessage = trBi(
          'Đã áp dụng bản vá an toàn (có snapshot rollback). Bạn có thể chạy lại lệnh release.',
          'Patch applied with rollback snapshot. You can retry the release command now.',
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() => _actionMessage = 'Lỗi AI: $error');
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _rollback(ReleaseErrorRecord record) async {
    final healer = _healer;
    if (healer == null) return;
    setState(() {
      _working = true;
      _actionMessage = null;
    });
    try {
      final restored = await healer.rollbackRecordSnapshot(record);
      if (!mounted) return;
      setState(
        () => _actionMessage = trBi(
          'Đã hoàn tác nguyên trạng ${restored.length} file: ${restored.join(', ')}.',
          'Restored ${restored.length} files: ${restored.join(', ')}.',
        ),
      );
    } catch (error) {
      if (mounted) setState(() => _actionMessage = 'Hoàn tác lỗi: $error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _confirmClearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(trBi('Xoá toàn bộ Sổ lỗi?', 'Clear Error Ledger?')),
        content: Text(
          trBi(
            'Toàn bộ lịch sử phân loại lỗi release trên máy này sẽ bị xoá.',
            'All recorded release error history on this machine will be removed.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(trBi('Huỷ', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(trBi('Xoá', 'Clear')),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _ledger.clearAll();
      if (mounted) setState(() => _selectedId = null);
    }
  }

  Color _categoryColor(ReleaseErrorCategory category) {
    final palette = AppCyberTheme.palette;
    return switch (category) {
      ReleaseErrorCategory.storePermissionExcluded ||
      ReleaseErrorCategory.signingOrCredentialExcluded ||
      ReleaseErrorCategory.storePolicyOrReviewExcluded => palette.warning,
      ReleaseErrorCategory.storeDuplicateBuild => palette.info,
      ReleaseErrorCategory.gradleBuild => palette.success,
      ReleaseErrorCategory.cocoapodsPodfile => AppCyberTheme.electricBlue,
      ReleaseErrorCategory.flutterPubOrCodegen => palette.accent,
      ReleaseErrorCategory.fastlaneEnvironment => palette.info,
      ReleaseErrorCategory.unknownSourceOrBuild => palette.danger,
    };
  }

  Color _outcomeColor(ReleaseErrorFinalOutcome outcome) {
    final palette = AppCyberTheme.palette;
    return switch (outcome) {
      ReleaseErrorFinalOutcome.autoFixed ||
      ReleaseErrorFinalOutcome.fixedWithApproval => palette.success,
      ReleaseErrorFinalOutcome.excludedNoFix => palette.warning,
      ReleaseErrorFinalOutcome.unresolved => palette.danger,
      ReleaseErrorFinalOutcome.canceled => AppCyberTheme.textMuted,
    };
  }

  Color _attemptColor(ReleaseHealAttemptOutcome outcome) {
    final palette = AppCyberTheme.palette;
    return switch (outcome) {
      ReleaseHealAttemptOutcome.fixed ||
      ReleaseHealAttemptOutcome.appliedNeedsRetry => palette.success,
      ReleaseHealAttemptOutcome.skippedExcluded ||
      ReleaseHealAttemptOutcome.rolledBack => palette.warning,
      ReleaseHealAttemptOutcome.failed => palette.danger,
      ReleaseHealAttemptOutcome.rejectedByUser ||
      ReleaseHealAttemptOutcome.noAction => AppCyberTheme.textMuted,
    };
  }

  String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '${dt.day}/${dt.month} $h:$m';
  }

  String _formatDateTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} $h:$m';
  }
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final String value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Container(
      constraints: const BoxConstraints(minWidth: 155),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.32)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 9),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                style: AppCyberTheme.dataTextStyle(
                  size: 16,
                  color: palette.textPrimary,
                  weight: FontWeight.w800,
                ),
              ),
              Text(
                label,
                style: AppCyberTheme.dataTextStyle(
                  size: 10.2,
                  color: AppCyberTheme.textMuted,
                  weight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SmallPill extends StatelessWidget {
  const _SmallPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.38)),
      ),
      child: Text(
        label,
        style: AppCyberTheme.dataTextStyle(
          size: 9.6,
          color: color,
          weight: FontWeight.w700,
        ),
      ),
    );
  }
}
