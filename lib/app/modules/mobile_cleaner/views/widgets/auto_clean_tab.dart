import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../../../disk_cleaner/models/cleaner_item.dart';
import '../../../disk_cleaner/views/disk_cleaner_view.dart';
import '../../../shared/module_widgets.dart';
import '../../controllers/mobile_cleaner_controller.dart';
import '../../models/auto_clean_rule.dart';

/// Sub-tab A: 1-click safe Auto Clean rules + expandable junk file inspection.
class AutoCleanTab extends StatefulWidget {
  const AutoCleanTab({
    super.key,
    required this.controller,
    required this.onRunAutoClean,
  });

  final MobileCleanerController controller;
  final VoidCallback onRunAutoClean;

  @override
  State<AutoCleanTab> createState() => _AutoCleanTabState();
}

class _AutoCleanTabState extends State<AutoCleanTab> {
  final Set<AutoCleanRuleKind> _expanded = {};

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final theme = Theme.of(context);
    final groups = c.autoCleanGroups;
    final enabledCount = groups.where((g) => g.enabled).length;

    if (!c.hasScanned) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        sliver: SliverToBoxAdapter(
          child: ModuleCard(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: [
                Icon(
                  Icons.auto_fix_high_rounded,
                  size: 40,
                  color: AppCyberTheme.success,
                ),
                const SizedBox(height: 10),
                Text(
                  trBi(
                    'Dọn tự động an toàn cho Android',
                    'Safe Auto Clean for Android',
                  ),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  trBi(
                    'Quét cache, file tạm, thùng rác, APK dư và thư mục rỗng.',
                    'Scans cache, temp files, trash, redundant APKs and empty folders.',
                  ),
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: c.busy || !c.hasReadyDevice ? null : c.scanDevice,
                  icon: const Icon(Icons.search_rounded, size: 18),
                  label: Text(trBi('Quét thiết bị ngay', 'Scan device now')),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
      sliver: SliverList.list(
        children: [
          ModuleCard(
            child: Wrap(
              spacing: 16,
              runSpacing: 12,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppCyberTheme.success.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppCyberTheme.success.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Icon(
                        Icons.auto_fix_high_rounded,
                        color: AppCyberTheme.success,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          trBi(
                            'Có thể dọn tự động ~${formatBytes(c.autoCleanEstimatedBytes)}',
                            'Reclaimable ~${formatBytes(c.autoCleanEstimatedBytes)}',
                          ),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          trBi(
                            '$enabledCount/${groups.length} quy tắc an toàn · Không xoá dữ liệu cá nhân.',
                            '$enabledCount/${groups.length} safe rules · Personal files untouched.',
                          ),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ],
                ),
                FilledButton.icon(
                  onPressed: c.busy || enabledCount == 0 || !c.hasReadyDevice
                      ? null
                      : widget.onRunAutoClean,
                  icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                  label: const Text('Dọn tự động 1-click'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          for (final group in groups)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _AutoRuleCard(
                group: group,
                controller: c,
                expanded: _expanded.contains(group.kind),
                onToggleExpand: () => setState(() {
                  if (!_expanded.remove(group.kind)) {
                    _expanded.add(group.kind);
                  }
                }),
              ),
            ),
        ],
      ),
    );
  }
}

class _AutoRuleCard extends StatelessWidget {
  const _AutoRuleCard({
    required this.group,
    required this.controller,
    required this.expanded,
    required this.onToggleExpand,
  });

  final AutoCleanGroup group;
  final MobileCleanerController controller;
  final bool expanded;
  final VoidCallback onToggleExpand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final canExpand =
        group.kind != AutoCleanRuleKind.trimAppCaches && group.hasItems;

    final countLabel = switch (group.kind) {
      AutoCleanRuleKind.trimAppCaches => 'Toàn bộ app',
      AutoCleanRuleKind.emptyDirs => '${group.emptyDirs.length} thư mục',
      _ => '${group.files.length} tệp',
    };

    return ModuleCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: canExpand ? onToggleExpand : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    child: canExpand
                        ? Icon(
                            expanded
                                ? Icons.expand_more_rounded
                                : Icons.chevron_right_rounded,
                            size: 20,
                            color: muted,
                          )
                        : Icon(
                            Icons.cleaning_services_outlined,
                            size: 16,
                            color: muted,
                          ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                group.kind.title,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            SafetyBadge(safety: group.safety),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          group.kind.description,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        group.kind == AutoCleanRuleKind.emptyDirs
                            ? countLabel
                            : formatBytes(group.estimatedBytes),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (group.kind != AutoCleanRuleKind.emptyDirs)
                        Text(
                          countLabel,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 10),
                  Switch(
                    value: group.enabled,
                    onChanged: controller.busy
                        ? null
                        : (v) => controller.toggleAutoRule(group.kind, v),
                  ),
                ],
              ),
            ),
          ),
          if (expanded && canExpand) _buildExpandedDetails(context),
        ],
      ),
    );
  }

  Widget _buildExpandedDetails(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    if (group.kind == AutoCleanRuleKind.emptyDirs) {
      final shown = group.emptyDirs.take(60).toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final dir in shown)
            Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: AppCyberTheme.palette.line),
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 42, vertical: 6),
              child: Text(
                dir,
                style: AppCyberTheme.dataTextStyle(size: 11.5, color: muted),
              ),
            ),
          if (group.emptyDirs.length > shown.length)
            Padding(
              padding: const EdgeInsets.fromLTRB(42, 6, 16, 10),
              child: Text(
                '… và ${group.emptyDirs.length - shown.length} thư mục rỗng khác',
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      );
    }

    final shown = group.files.take(60).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final file in shown)
          Container(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: AppCyberTheme.palette.line),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Row(
              children: [
                Checkbox(
                  value: !controller.excludedAutoFilePaths.contains(file.path),
                  onChanged: controller.busy || !group.enabled
                      ? null
                      : (v) => controller.toggleAutoFileIncluded(
                          file.path,
                          v ?? false,
                        ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        file.name,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        file.relativeParent,
                        style: AppCyberTheme.dataTextStyle(
                          size: 11,
                          color: muted,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  formatBytes(file.sizeBytes),
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        if (group.files.length > shown.length)
          Padding(
            padding: const EdgeInsets.fromLTRB(42, 6, 16, 10),
            child: Text(
              '… và ${group.files.length - shown.length} tệp khác',
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}
