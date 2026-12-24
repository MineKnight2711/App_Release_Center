import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../../disk_cleaner/models/cleaner_item.dart';
import '../controllers/mobile_cleaner_controller.dart';
import '../models/mobile_app_info.dart';
import '../models/mobile_file_entry.dart';
import 'widgets/apps_manager_tab.dart';
import 'widgets/auto_clean_tab.dart';
import 'widgets/confirm_mobile_action_dialog.dart';
import 'widgets/device_connection_bar.dart';
import 'widgets/media_files_tab.dart';
import 'widgets/media_preview_dialog.dart';
import 'widgets/quick_photo_triage_dialog.dart';
import 'widgets/storage_summary_card.dart';
import 'widgets/wireless_adb_dialog.dart';

/// Embedded pane mounted on the "Thiết bị di động" tab inside `DiskCleanerView`.
class MobileCleanerPane extends StatefulWidget {
  const MobileCleanerPane({
    super.key,
    required this.controller,
    required this.showLog,
    required this.onRequestShowLog,
  });

  final MobileCleanerController controller;
  final bool showLog;
  final VoidCallback onRequestShowLog;

  @override
  State<MobileCleanerPane> createState() => _MobileCleanerPaneState();
}

class _MobileCleanerPaneState extends State<MobileCleanerPane> {
  MobileCleanerController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.load();
  }

  // ------------------------------------------------------------- handlers

  Future<void> _handleAutoClean() async {
    final enabledGroups = _c.autoCleanGroups.where((g) => g.enabled).toList();
    if (enabledGroups.isEmpty) return;
    final ok = await showConfirmAutoCleanDialog(
      context,
      enabledGroups: enabledGroups,
      estimatedBytes: _c.autoCleanEstimatedBytes,
    );
    if (!ok || !mounted) return;
    widget.onRequestShowLog();
    await _c.runAutoClean();
  }

  Future<void> _handleUninstallApps(List<MobileAppInfo> targets) async {
    if (targets.isEmpty) return;
    final decision = await ConfirmUninstallAppsDialog.show(
      context,
      apps: targets,
      initialBackupDir: _c.settings.lastBackupDir,
    );
    if (decision == null || !mounted) return;
    widget.onRequestShowLog();
    await _c.uninstallApps(
      targets,
      backupApkFirst: decision.backupApkFirst,
      backupDir: decision.backupDir,
    );
  }

  Future<void> _handleDisableApps(List<MobileAppInfo> targets) async {
    if (targets.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.pause_circle_outline_rounded),
        title: Text('Tắt ${targets.length} ứng dụng?'),
        content: const Text(
          'Ứng dụng bị tắt sẽ không chạy nền và ẩn khỏi màn hình chính '
          '(có thể bật lại trong bộ lọc "Đã tắt").',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Tắt ứng dụng'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    widget.onRequestShowLog();
    await _c.disableApps(targets);
  }

  Future<void> _handleRestoreApp(MobileAppInfo app) async {
    widget.onRequestShowLog();
    await _c.restoreApp(app);
  }

  Future<void> _handleClearAppData(MobileAppInfo app) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(
          Icons.warning_amber_rounded,
          color: Theme.of(dialogContext).colorScheme.error,
        ),
        title: Text('Xoá dữ liệu ${app.displayName}?'),
        content: Text(
          'Lệnh `pm clear ${app.packageName}` sẽ xoá toàn bộ dữ liệu đăng nhập '
          'và cài đặt của ứng dụng này (đưa về trạng thái mới cài).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Xoá dữ liệu'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    widget.onRequestShowLog();
    await _c.clearAppData(app);
  }

  Future<void> _handleBackupAppApk(MobileAppInfo app) async {
    final dir = await pickMobileBackupDirectory(
      initialDirectory: _c.settings.lastBackupDir,
    );
    if (dir == null || !mounted) return;
    widget.onRequestShowLog();
    await _c.backupAppApk(app, dir);
  }

  Future<void> _handleBackupFiles(List<MobileFileEntry> targets) async {
    if (targets.isEmpty) return;
    final dir = await pickMobileBackupDirectory(
      initialDirectory: _c.settings.lastBackupDir,
    );
    if (dir == null || !mounted) return;
    widget.onRequestShowLog();
    await _c.backupFiles(targets, dir);
  }

  Future<bool> _handleDeleteFiles(List<MobileFileEntry> targets) async {
    if (targets.isEmpty) return false;
    final decision = await ConfirmDeleteFilesDialog.show(
      context,
      files: targets,
      initialBackupDir: _c.settings.lastBackupDir,
    );
    if (decision == null || !mounted) return false;
    widget.onRequestShowLog();
    final res = await _c.deleteFiles(
      targets,
      backupFirst: decision.backupFirst,
      backupDir: decision.backupDir,
    );
    return res.succeeded > 0;
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        return Column(
          children: [
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          DeviceConnectionBar(
                            controller: _c,
                            onOpenWirelessDialog: () =>
                                WirelessAdbDialog.show(context, _c),
                          ),
                          const SizedBox(height: 10),
                          StorageSummaryCard(
                            storage: _c.storage,
                            gainedBytes: _c.gainedFreeBytes,
                            device: _c.selectedDevice,
                          ),
                          _MobilePhaseRow(controller: _c),
                          _SubTabSwitcher(controller: _c),
                        ],
                      ),
                    ),
                  ),
                  switch (_c.activeSubTab) {
                    MobileCleanerSubTab.autoClean => AutoCleanTab(
                      controller: _c,
                      onRunAutoClean: _handleAutoClean,
                    ),
                    MobileCleanerSubTab.apps => AppsManagerTab(
                      controller: _c,
                      onUninstallApp: (app) => _handleUninstallApps([app]),
                      onDisableApp: (app) => _handleDisableApps([app]),
                      onRestoreApp: _handleRestoreApp,
                      onClearAppData: _handleClearAppData,
                      onBackupAppApk: _handleBackupAppApk,
                    ),
                    MobileCleanerSubTab.mediaFiles => MediaFilesTab(
                      controller: _c,
                      onPreviewFile: (list, index) => MediaPreviewDialog.show(
                        context,
                        controller: _c,
                        entries: list,
                        initialIndex: index,
                        onBackupOne: (entry) => _handleBackupFiles([entry]),
                        onDeleteOne: (entry) => _handleDeleteFiles([entry]),
                      ),
                      onBackupOne: (entry) => _handleBackupFiles([entry]),
                      onDeleteOne: (entry) => _handleDeleteFiles([entry]),
                      onOpenQuickTriage: (photos) =>
                          QuickPhotoTriageDialog.show(
                            context,
                            controller: _c,
                            photos: photos,
                            onDeleteBatch: _handleDeleteFiles,
                          ),
                      onDeleteMarkedPhotos: _handleDeleteFiles,
                      onDeleteDuplicateExtras: _handleDeleteFiles,
                    ),
                  },
                ],
              ),
            ),
            if (widget.showLog) _MobileLogPanel(lines: _c.logLines),
            _MobileActionBar(
              controller: _c,
              onRunAutoClean: _handleAutoClean,
              onUninstallSelected: () =>
                  _handleUninstallApps(_c.selectedApps),
              onDisableSelected: () => _handleDisableApps(_c.selectedApps),
              onBackupSelectedFiles: () =>
                  _handleBackupFiles(_c.selectedFiles),
              onDeleteSelectedFiles: () =>
                  _handleDeleteFiles(_c.selectedFiles),
              onDeleteMarkedPhotos: () =>
                  _handleDeleteFiles(_c.markedDeletePhotos),
            ),
          ],
        );
      },
    );
  }
}

class _MobilePhaseRow extends StatelessWidget {
  const _MobilePhaseRow({required this.controller});

  final MobileCleanerController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final scannedAt = controller.scannedAt;
    Widget content;

    if (controller.busy) {
      content = Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              controller.phaseText.isEmpty ? 'Đang chạy…' : controller.phaseText,
              style: style,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    } else if (scannedAt != null) {
      String two(int v) => v.toString().padLeft(2, '0');
      content = Text(
        'Quét lúc ${two(scannedAt.hour)}:${two(scannedAt.minute)}:'
        '${two(scannedAt.second)} · ${controller.apps.length} ứng dụng · '
        '${controller.files.length} tệp tin · dọn tự động ~'
        '${formatBytes(controller.autoCleanEstimatedBytes)}',
        style: style,
        overflow: TextOverflow.ellipsis,
      );
    } else if (controller.lastError != null) {
      content = Text(
        controller.lastError!,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.error,
        ),
        overflow: TextOverflow.ellipsis,
      );
    } else {
      content = const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      child: SizedBox(height: 18, child: content),
    );
  }
}

class _SubTabSwitcher extends StatelessWidget {
  const _SubTabSwitcher({required this.controller});

  final MobileCleanerController controller;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<MobileCleanerSubTab>(
      segments: [
        ButtonSegment(
          value: MobileCleanerSubTab.autoClean,
          icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
          label: Text(
            controller.hasScanned
                ? 'Dọn tự động (${formatBytes(controller.autoCleanEstimatedBytes)})'
                : 'Dọn tự động & Rác',
          ),
        ),
        ButtonSegment(
          value: MobileCleanerSubTab.apps,
          icon: const Icon(Icons.apps_rounded, size: 17),
          label: Text(
            controller.hasScanned
                ? 'Ứng dụng & Hệ thống (${controller.apps.length})'
                : 'Ứng dụng & Hệ thống',
          ),
        ),
        ButtonSegment(
          value: MobileCleanerSubTab.mediaFiles,
          icon: const Icon(Icons.perm_media_outlined, size: 17),
          label: Text(
            controller.hasScanned
                ? 'Ảnh, Video & File lớn (${controller.files.length})'
                : 'Ảnh, Video & File lớn',
          ),
        ),
      ],
      selected: {controller.activeSubTab},
      onSelectionChanged: (s) => controller.setSubTab(s.first),
    );
  }
}

class _MobileLogPanel extends StatelessWidget {
  const _MobileLogPanel({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 170,
      width: double.infinity,
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: AppCyberTheme.palette.line)),
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.35,
        ),
      ),
      child: lines.isEmpty
          ? Center(
              child: Text(
                '(trống)',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          : ListView.builder(
              reverse: true,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              itemCount: lines.length,
              itemBuilder: (context, i) => SelectableText(
                lines[lines.length - 1 - i],
                style: AppCyberTheme.dataTextStyle(
                  size: 12,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
    );
  }
}

class _MobileActionBar extends StatelessWidget {
  const _MobileActionBar({
    required this.controller,
    required this.onRunAutoClean,
    required this.onUninstallSelected,
    required this.onDisableSelected,
    required this.onBackupSelectedFiles,
    required this.onDeleteSelectedFiles,
    required this.onDeleteMarkedPhotos,
  });

  final MobileCleanerController controller;
  final VoidCallback onRunAutoClean;
  final VoidCallback onUninstallSelected;
  final VoidCallback onDisableSelected;
  final VoidCallback onBackupSelectedFiles;
  final VoidCallback onDeleteSelectedFiles;
  final VoidCallback onDeleteMarkedPhotos;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: AppCyberTheme.panelBackgroundStrong,
        border: Border(top: BorderSide(color: AppCyberTheme.palette.line)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: switch (controller.activeSubTab) {
        MobileCleanerSubTab.autoClean => _buildAutoCleanBar(theme),
        MobileCleanerSubTab.apps => _buildAppsBar(theme),
        MobileCleanerSubTab.mediaFiles => _buildFilesBar(theme),
      },
    );
  }

  Widget _buildAutoCleanBar(ThemeData theme) {
    final enabled = controller.autoCleanGroups.where((g) => g.enabled).length;
    return Row(
      children: [
        Expanded(
          child: Text(
            controller.hasScanned
                ? 'Đang bật $enabled quy tắc an toàn · dự kiến thu hồi ~'
                      '${formatBytes(controller.autoCleanEstimatedBytes)}'
                : 'Kết nối điện thoại và bấm "Quét thiết bị" để bắt đầu.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        FilledButton.icon(
          onPressed:
              controller.busy ||
                  !controller.hasScanned ||
                  enabled == 0 ||
                  !controller.hasReadyDevice
              ? null
              : onRunAutoClean,
          icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
          label: const Text('Dọn tự động (An toàn)'),
        ),
      ],
    );
  }

  Widget _buildAppsBar(ThemeData theme) {
    final selected = controller.selectedApps;
    return Row(
      children: [
        Expanded(
          child: selected.isEmpty
              ? Text(
                  'Chưa chọn ứng dụng nào',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              : Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Đã chọn '),
                      TextSpan(
                        text: '${selected.length}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const TextSpan(text: ' ứng dụng · khoảng '),
                      TextSpan(
                        text: formatBytes(controller.selectedAppsSize),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  style: theme.textTheme.bodyLarge,
                ),
        ),
        TextButton(
          onPressed: selected.isEmpty || controller.busy
              ? null
              : controller.clearAppSelection,
          child: const Text('Bỏ chọn'),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: selected.isEmpty || controller.busy
              ? null
              : onDisableSelected,
          icon: const Icon(Icons.pause_circle_outline_rounded, size: 17),
          label: const Text('Tắt đã chọn'),
        ),
        const SizedBox(width: 8),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: selected.isEmpty || controller.busy
              ? null
              : onUninstallSelected,
          icon: const Icon(Icons.delete_outline_rounded, size: 18),
          label: const Text('Gỡ đã chọn'),
        ),
      ],
    );
  }

  Widget _buildFilesBar(ThemeData theme) {
    final selected = controller.selectedFiles;
    final marked = controller.markedDeletePhotos;
    return Row(
      children: [
        Expanded(
          child: selected.isEmpty
              ? Text(
                  marked.isNotEmpty
                      ? 'Đang có ${marked.length} ảnh đánh dấu xoá '
                            '(~${formatBytes(controller.markedDeletePhotosSize)})'
                      : 'Chưa chọn tệp nào (bấm ô vuông để chọn nhiều, bấm vào '
                            'tệp để xem trước)',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: marked.isNotEmpty
                        ? AppCyberTheme.danger
                        : theme.colorScheme.onSurfaceVariant,
                    fontWeight: marked.isNotEmpty ? FontWeight.w600 : null,
                  ),
                  overflow: TextOverflow.ellipsis,
                )
              : Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Đã chọn '),
                      TextSpan(
                        text: '${selected.length}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const TextSpan(text: ' tệp · '),
                      TextSpan(
                        text: formatBytes(controller.selectedFilesSize),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  style: theme.textTheme.bodyLarge,
                ),
        ),
        if (selected.isEmpty && marked.isNotEmpty) ...[
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
            ),
            onPressed: controller.busy ? null : onDeleteMarkedPhotos,
            icon: const Icon(Icons.delete_sweep_outlined, size: 18),
            label: Text('Xoá ${marked.length} ảnh đánh dấu'),
          ),
        ] else ...[
          TextButton(
            onPressed: selected.isEmpty || controller.busy
                ? null
                : controller.clearFileSelection,
            child: const Text('Bỏ chọn'),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: selected.isEmpty || controller.busy
                ? null
                : onBackupSelectedFiles,
            icon: const Icon(Icons.download_outlined, size: 17),
            label: const Text('Sao lưu về máy'),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
            ),
            onPressed: selected.isEmpty || controller.busy
                ? null
                : onDeleteSelectedFiles,
            icon: const Icon(Icons.delete_forever_outlined, size: 18),
            label: const Text('Xoá đã chọn'),
          ),
        ],
      ],
    );
  }
}
