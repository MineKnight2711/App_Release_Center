import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../../../disk_cleaner/models/cleaner_item.dart';
import '../../../shared/module_widgets.dart';
import '../../controllers/mobile_cleaner_controller.dart';
import '../../models/mobile_app_info.dart';
import 'confirm_mobile_action_dialog.dart';

/// Sub-tab B: All user apps, system apps (with bloatware safety tier + hard
/// core lock), disabled apps, and uninstalled system apps (with 1-click restore).
class AppsManagerTab extends StatelessWidget {
  const AppsManagerTab({
    super.key,
    required this.controller,
    required this.onUninstallApp,
    required this.onDisableApp,
    required this.onRestoreApp,
    required this.onClearAppData,
    required this.onBackupAppApk,
  });

  final MobileCleanerController controller;
  final Future<void> Function(MobileAppInfo app) onUninstallApp;
  final Future<void> Function(MobileAppInfo app) onDisableApp;
  final Future<void> Function(MobileAppInfo app) onRestoreApp;
  final Future<void> Function(MobileAppInfo app) onClearAppData;
  final Future<void> Function(MobileAppInfo app) onBackupAppApk;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final theme = Theme.of(context);

    if (!c.hasScanned) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        sliver: SliverToBoxAdapter(
          child: ModuleCard(
            padding: const EdgeInsets.all(28),
            child: Center(
              child: Text(
                'Bấm "Quét thiết bị" để liệt kê toàn bộ ứng dụng người dùng '
                'và ứng dụng hệ thống trên điện thoại.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      );
    }

    final filtered = c.filteredApps;
    final safeSystemCount = c.countForAppFilter(MobileAppFilter.safeSystem);

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: ModuleCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final filter in MobileAppFilter.values)
                        ChoiceChip(
                          label: Text(
                            '${filter.label} (${c.countForAppFilter(filter)})',
                          ),
                          selected: c.appFilter == filter,
                          onSelected: (_) => c.setAppFilter(filter),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: 220,
                          maxWidth: 360,
                        ),
                        child: TextField(
                          onChanged: c.setAppSearch,
                          decoration: const InputDecoration(
                            hintText: 'Tìm tên ứng dụng, package, hãng…',
                            prefixIcon: Icon(Icons.search_rounded, size: 17),
                            isDense: true,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 220,
                        child: DropdownButtonFormField<MobileAppSort>(
                          initialValue: c.appSort,
                          isExpanded: true,
                          isDense: true,
                          decoration: const InputDecoration(
                            labelText: 'Sắp xếp',
                            isDense: true,
                          ),
                          items: [
                            for (final sort in MobileAppSort.values)
                              DropdownMenuItem(
                                value: sort,
                                child: Text(
                                  sort.label,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) c.setAppSort(v);
                          },
                        ),
                      ),
                      if (safeSystemCount > 0)
                        OutlinedButton.icon(
                          onPressed: c.busy ? null : c.selectSafeSystemApps,
                          icon: const Icon(Icons.checklist_rounded, size: 16),
                          label: Text(
                            'Chọn bloatware an toàn ($safeSystemCount)',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 10)),
          if (filtered.isEmpty)
            SliverToBoxAdapter(
              child: ModuleCard(
                padding: const EdgeInsets.all(28),
                child: Center(
                  child: Text(
                    'Không có ứng dụng nào khớp bộ lọc hiện tại.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            )
          else
            SliverList.builder(
              itemCount: filtered.length,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: ModuleCard(
                  padding: EdgeInsets.zero,
                  child: _AppRow(
                    app: filtered[index],
                    controller: c,
                    first: true,
                    onUninstall: () => onUninstallApp(filtered[index]),
                    onDisable: () => onDisableApp(filtered[index]),
                    onRestore: () => onRestoreApp(filtered[index]),
                    onClearData: () => onClearAppData(filtered[index]),
                    onBackupApk: () => onBackupAppApk(filtered[index]),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _AppRow extends StatelessWidget {
  const _AppRow({
    required this.app,
    required this.controller,
    required this.first,
    required this.onUninstall,
    required this.onDisable,
    required this.onRestore,
    required this.onClearData,
    required this.onBackupApk,
  });

  final MobileAppInfo app;
  final MobileCleanerController controller;
  final bool first;
  final VoidCallback onUninstall;
  final VoidCallback onDisable;
  final VoidCallback onRestore;
  final VoidCallback onClearData;
  final VoidCallback onBackupApk;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final checked = controller.selectedAppPackages.contains(app.packageName);

    final sizeBreakdown = [
      if (app.codeBytes > 0) 'App ${formatBytes(app.codeBytes)}',
      if (app.dataBytes > 0) 'Data ${formatBytes(app.dataBytes)}',
      if (app.cacheBytes > 0) 'Cache ${formatBytes(app.cacheBytes)}',
    ].join(' · ');

    return Container(
      decoration: BoxDecoration(
        border: first
            ? null
            : Border(top: BorderSide(color: AppCyberTheme.palette.line)),
      ),
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 40,
            child: app.isLocked
                ? Tooltip(
                    message: app.safetyNote,
                    child: Icon(
                      Icons.lock_outline_rounded,
                      size: 18,
                      color: AppCyberTheme.danger,
                    ),
                  )
                : app.canSelectForRemoval
                ? Checkbox(
                    value: checked,
                    onChanged: controller.busy
                        ? null
                        : (v) => controller.toggleAppSelected(app, v ?? false),
                  )
                : Icon(Icons.restore_rounded, size: 18, color: muted),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      app.displayName,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    _MiniTag(
                      label: app.category.label,
                      color: app.isSystem
                          ? AppCyberTheme.info
                          : AppCyberTheme.success,
                    ),
                    if (app.vendorGroup.isNotEmpty)
                      Text(
                        app.vendorGroup,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                      ),
                    if (app.versionName.isNotEmpty)
                      Text(
                        'v${app.versionName}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                      ),
                  ],
                ),
                Text(
                  app.packageName,
                  style: AppCyberTheme.dataTextStyle(size: 11.5, color: muted),
                ),
                if (app.safetyNote.isNotEmpty)
                  Text(
                    app.safetyNote,
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          AppSafetyBadge(safety: app.safety),
          const SizedBox(width: 12),
          SizedBox(
            width: 145,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  app.totalBytes > 0 ? formatBytes(app.totalBytes) : '—',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (sizeBreakdown.isNotEmpty)
                  Text(
                    sizeBreakdown,
                    style: theme.textTheme.labelSmall?.copyWith(color: muted),
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 104,
            child: Align(
              alignment: Alignment.centerRight,
              child: app.canRestore
                  ? OutlinedButton.icon(
                      onPressed: controller.busy ? null : onRestore,
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                      ),
                      icon: const Icon(Icons.restore_rounded, size: 15),
                      label: const Text('Khôi phục'),
                    )
                  : app.isLocked
                  ? Tooltip(
                      message: 'Gói lõi hệ thống bị khoá bảo vệ.',
                      child: Text(
                        'Đã khoá',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: muted,
                        ),
                      ),
                    )
                  : PopupMenuButton<MobileAppAction>(
                      tooltip: 'Thao tác ứng dụng',
                      enabled: !controller.busy,
                      onSelected: (action) {
                        switch (action) {
                          case MobileAppAction.uninstall:
                            onUninstall();
                          case MobileAppAction.disable:
                            onDisable();
                          case MobileAppAction.clearData:
                            onClearData();
                          case MobileAppAction.backupApk:
                            onBackupApk();
                          case MobileAppAction.restore:
                            onRestore();
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: MobileAppAction.uninstall,
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.delete_outline_rounded),
                            title: Text('Gỡ cài đặt'),
                          ),
                        ),
                        const PopupMenuItem(
                          value: MobileAppAction.disable,
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.pause_circle_outline_rounded),
                            title: Text('Tắt ứng dụng (Disable)'),
                          ),
                        ),
                        const PopupMenuItem(
                          value: MobileAppAction.clearData,
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.cleaning_services_outlined),
                            title: Text('Xoá dữ liệu & cache'),
                          ),
                        ),
                        const PopupMenuItem(
                          value: MobileAppAction.backupApk,
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.download_outlined),
                            title: Text('Sao lưu APK về máy'),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
