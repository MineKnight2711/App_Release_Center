import 'dart:async';
import 'dart:io';

import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../../disk_cleaner/models/cleaner_item.dart';
import '../../disk_cleaner/views/disk_cleaner_view.dart';
import '../../shared/module_widgets.dart';
import '../controllers/mobile_cleaner_controller.dart';
import '../models/auto_clean_rule.dart';
import '../models/mobile_app_info.dart';
import '../models/mobile_file_entry.dart';
import '../services/android_local_cleaner_backend.dart';
import 'widgets/confirm_mobile_action_dialog.dart';
import 'widgets/storage_summary_card.dart';

/// Standalone full-screen page wrapper for opening the on-device Android
/// cleaner from ARF Mobile or secondary navigation triggers.
class OnDeviceCleanerPage extends StatelessWidget {
  const OnDeviceCleanerPage({super.key, this.backend, this.controller});

  final AndroidLocalCleanerBackend? backend;
  final MobileCleanerController? controller;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: palette.isProBasic ? 48 : null,
        backgroundColor: palette.isProBasic ? palette.base : null,
        shape: palette.isProBasic
            ? Border(bottom: BorderSide(color: palette.line, width: 1))
            : null,
        title: Text(palette.isProBasic ? 'Dọn dẹp' : 'Dọn dẹp bộ nhớ'),
      ),
      body: SafeArea(
        child: OnDeviceCleanerView(backend: backend, controller: controller),
      ),
    );
  }
}

/// Touch-first on-device cleaner designed for the AMC Android APK.
///
/// Reuses [MobileCleanerController], [AndroidLocalCleanerBackend],
/// [PhotoDuplicateDetector], and [AndroidBloatwareCatalog] directly on the
/// phone without requiring ADB or a PC connection.
class OnDeviceCleanerView extends StatefulWidget {
  const OnDeviceCleanerView({super.key, this.backend, this.controller});

  final AndroidLocalCleanerBackend? backend;
  final MobileCleanerController? controller;

  @override
  State<OnDeviceCleanerView> createState() => _OnDeviceCleanerViewState();
}

class _OnDeviceCleanerViewState extends State<OnDeviceCleanerView>
    with WidgetsBindingObserver {
  late final AndroidLocalCleanerBackend _backend;
  late final MobileCleanerController _controller;
  late final bool _ownsController;

  LocalCleanerPermissionStatus _perms = const LocalCleanerPermissionStatus();
  final Set<AutoCleanRuleKind> _expandedRules = {};
  bool _showLogs = false;
  bool _pendingRecheckOnResume = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.controller != null) {
      _controller = widget.controller!;
      _ownsController = false;
      _backend = widget.backend ??
          (_controller.backend is AndroidLocalCleanerBackend
              ? _controller.backend as AndroidLocalCleanerBackend
              : AndroidLocalCleanerBackend());
    } else {
      _backend = widget.backend ?? AndroidLocalCleanerBackend();
      _controller = MobileCleanerController(backend: _backend);
      _ownsController = true;
    }
    unawaited(_initLoad());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _pendingRecheckOnResume) {
      _pendingRecheckOnResume = false;
      unawaited(_recheckPermissionsAndRefresh());
    }
  }

  Future<void> _initLoad() async {
    await _controller.load();
    await _syncPermissions();
    // Auto-scan on first open if permission is already granted!
    if (mounted &&
        _perms.hasAllFilesAccess &&
        _controller.hasReadyDevice &&
        !_controller.hasScanned &&
        !_controller.busy) {
      unawaited(_controller.scanDevice());
    }
  }

  Future<void> _syncPermissions() async {
    try {
      final next = await _backend.checkPermissions();
      if (mounted) setState(() => _perms = next);
    } catch (_) {
      // Non-Android / unit test fallback
    }
  }

  Future<void> _recheckPermissionsAndRefresh() async {
    final prevFiles = _perms.hasAllFilesAccess;
    await _syncPermissions();
    await _controller.refreshDevices();
    if (!mounted) return;
    if (!prevFiles && _perms.hasAllFilesAccess && _controller.hasReadyDevice) {
      await _controller.scanDevice();
    } else if (_controller.hasScanned && _controller.hasReadyDevice) {
      // Re-scan if user just uninstalled an app or granted Usage Access.
      await _controller.scanDevice();
    }
  }

  Future<void> _requestStorageAccess() async {
    _pendingRecheckOnResume = true;
    final granted = await _backend.requestAllFilesAccess();
    await _syncPermissions();
    if (granted && mounted) {
      _pendingRecheckOnResume = false;
      await _controller.refreshDevices();
      if (_controller.hasReadyDevice) {
        await _controller.scanDevice();
      }
    }
  }

  Future<void> _openUsageAccess() async {
    _pendingRecheckOnResume = true;
    await _backend.openUsageAccessSettings();
  }

  Future<void> _openSystemStorage() async {
    _pendingRecheckOnResume = true;
    await _backend.openSystemStorageSettings();
  }

  Future<void> _handleAutoClean() async {
    final enabledGroups = _controller.autoCleanGroups
        .where((g) => g.enabled)
        .toList();
    if (enabledGroups.isEmpty) return;
    final ok = await showConfirmAutoCleanDialog(
      context,
      enabledGroups: enabledGroups,
      estimatedBytes: _controller.autoCleanEstimatedBytes,
    );
    if (!ok || !mounted) return;
    final res = await _controller.runAutoClean();
    if (!mounted) return;
    final msg = res.freedBytes > 0
        ? 'Đã dọn ${res.succeeded} mục · giải phóng ${formatBytes(res.freedBytes)}'
        : 'Đã dọn ${res.succeeded} mục'
              '${res.failed > 0 ? ' (${res.failed} lỗi)' : ''}';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<bool> _confirmAndDeleteFiles(List<MobileFileEntry> targets) async {
    if (targets.isEmpty) return false;
    final total = targets.fold<int>(0, (sum, f) => sum + f.sizeBytes);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(
          Icons.delete_forever_outlined,
          color: Theme.of(dialogContext).colorScheme.error,
        ),
        title: Text('Xoá ${targets.length} tệp?'),
        content: Text(
          'Xoá trực tiếp ${targets.length} tệp khỏi bộ nhớ điện thoại '
          '(~${formatBytes(total)}). Hành động này không thể hoàn tác.',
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
            child: const Text('Xoá vĩnh viễn'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return false;
    final res = await _controller.deleteFiles(targets);
    if (!mounted) return res.succeeded > 0;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Đã xoá ${res.succeeded} tệp'
          '${res.freedBytes > 0 ? ' · giải phóng ${formatBytes(res.freedBytes)}' : ''}',
        ),
      ),
    );
    return res.succeeded > 0;
  }

  Future<void> _handleUninstallApp(MobileAppInfo app) async {
    if (app.isLocked) return;
    _pendingRecheckOnResume = true;
    try {
      await _backend.uninstallApp(_controller.selectedDeviceId ?? '', app);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _handleOpenAppDetails(MobileAppInfo app) async {
    _pendingRecheckOnResume = true;
    await _backend.openAppDetailsSettings(app.packageName);
  }

  Future<void> _handleBackupApkToDownloads(MobileAppInfo app) async {
    try {
      final saved = await _backend.backupAppApks(
        _controller.selectedDeviceId ?? '',
        app.packageName,
        '',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved.isEmpty
                ? 'Không tìm thấy file APK để sao lưu.'
                : 'Đã lưu APK vào Download/AMC_Backup (${saved.length} tệp).',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Lỗi sao lưu APK: $e')));
    }
  }

  Future<void> _openLocalFilePreview(
    List<MobileFileEntry> entries,
    int index,
  ) async {
    if (entries.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _OnDeviceFilePreviewDialog(
        backend: _backend,
        controller: _controller,
        entries: entries,
        initialIndex: index,
        onDelete: (entry) => _confirmAndDeleteFiles([entry]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final isBasic = palette.isProBasic;

    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final hasStoragePerm =
            _perms.hasAllFilesAccess || _controller.hasReadyDevice;

        return Column(
          key: const Key('on-device-cleaner-view'),
          children: [
            if (_controller.busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  await _syncPermissions();
                  await _controller.refreshDevices();
                  if (_controller.hasReadyDevice) {
                    await _controller.scanDevice();
                  }
                },
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        isBasic ? 14 : 12,
                        12,
                        isBasic ? 14 : 12,
                        0,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!_controller.toolchainAvailable)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: NoticeBox(
                                  tone: NoticeTone.info,
                                  text: _controller.toolchainHint,
                                ),
                              )
                            else if (!hasStoragePerm)
                              _PermissionPromptCard(
                                onGrant: _requestStorageAccess,
                              ),
                            StorageSummaryCard(
                              storage: _controller.storage,
                              gainedBytes: _controller.gainedFreeBytes,
                              device: _controller.selectedDevice,
                            ),
                            const SizedBox(height: 10),
                            _buildTopControls(context, hasStoragePerm),
                            if (_controller.busy &&
                                _controller.phaseText.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  _controller.phaseText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              )
                            else if (_controller.lastError != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  _controller.lastError!,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: palette.danger),
                                ),
                              ),
                            const SizedBox(height: 10),
                            _buildSubTabRow(context),
                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                    ),
                    switch (_controller.activeSubTab) {
                      MobileCleanerSubTab.autoClean => _buildAutoCleanSliver(
                        context,
                        hasStoragePerm,
                      ),
                      MobileCleanerSubTab.apps => _buildAppsSliver(context),
                      MobileCleanerSubTab.mediaFiles => _buildMediaSliver(
                        context,
                      ),
                    },
                    if (_showLogs && _controller.logLines.isNotEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
                        sliver: SliverToBoxAdapter(
                          child: _CompactLogBox(lines: _controller.logLines),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            _buildBottomBar(context, hasStoragePerm),
          ],
        );
      },
    );
  }

  Widget _buildTopControls(BuildContext context, bool hasStoragePerm) {
    final c = _controller;
    return Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            key: const Key('on-device-scan-btn'),
            onPressed: c.busy || !hasStoragePerm ? null : c.scanDevice,
            icon: const Icon(Icons.search_rounded, size: 17),
            label: Text(c.hasScanned ? 'Quét lại' : 'Quét bộ nhớ'),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.outlined(
          key: const Key('on-device-system-storage'),
          tooltip: 'Bộ nhớ hệ thống Android',
          onPressed: _openSystemStorage,
          icon: const Icon(Icons.storage_outlined, size: 18),
        ),
        const SizedBox(width: 4),
        IconButton.outlined(
          key: const Key('on-device-toggle-logs'),
          tooltip: _showLogs ? 'Ẩn nhật ký' : 'Nhật ký dọn dẹp',
          onPressed: () => setState(() => _showLogs = !_showLogs),
          icon: Icon(
            _showLogs ? Icons.receipt_long : Icons.receipt_long_outlined,
            size: 18,
          ),
        ),
      ],
    );
  }

  Widget _buildSubTabRow(BuildContext context) {
    final c = _controller;
    final palette = AppCyberTheme.palette;
    return Row(
      children: [
        for (final tab in MobileCleanerSubTab.values)
          Expanded(
            child: InkWell(
              key: Key('on-device-subtab-${tab.name}'),
              borderRadius: BorderRadius.circular(6),
              onTap: () => c.setSubTab(tab),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: c.activeSubTab == tab
                          ? palette.accent
                          : palette.line,
                      width: c.activeSubTab == tab ? 2 : 1,
                    ),
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  switch (tab) {
                    MobileCleanerSubTab.autoClean =>
                      c.hasScanned
                          ? 'Rác (${formatBytes(c.autoCleanEstimatedBytes)})'
                          : 'Dọn rác',
                    MobileCleanerSubTab.apps =>
                      c.hasScanned ? 'Ứng dụng (${c.apps.length})' : 'Ứng dụng',
                    MobileCleanerSubTab.mediaFiles =>
                      c.hasScanned
                          ? 'File (${c.files.length})'
                          : 'Ảnh & File',
                  },
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppCyberTheme.uiTextStyle(
                    size: 12.2,
                    weight: c.activeSubTab == tab
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: c.activeSubTab == tab
                        ? palette.textPrimary
                        : palette.textMuted,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  // ------------------------------------------------------- Tab 1: Auto Clean

  Widget _buildAutoCleanSliver(BuildContext context, bool hasStoragePerm) {
    final c = _controller;
    final theme = Theme.of(context);
    final palette = AppCyberTheme.palette;
    final groups = c.autoCleanGroups;

    if (!c.hasScanned) {
      return SliverPadding(
        padding: const EdgeInsets.all(16),
        sliver: SliverToBoxAdapter(
          child: ModuleCard(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Icon(
                  Icons.auto_fix_high_rounded,
                  size: 36,
                  color: palette.isProBasic
                      ? palette.textPrimary
                      : AppCyberTheme.success,
                ),
                const SizedBox(height: 8),
                Text(
                  'Dọn rác an toàn trên máy',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Cache, .thumbnails, thùng rác, file tạm, APK dư & thư mục rỗng.',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  key: const Key('on-device-empty-scan'),
                  onPressed: c.busy || !hasStoragePerm ? null : c.scanDevice,
                  icon: const Icon(Icons.search_rounded, size: 17),
                  label: const Text('Quét ngay'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
      sliver: SliverList.builder(
        itemCount: groups.length,
        itemBuilder: (context, index) {
          final group = groups[index];
          final expanded = _expandedRules.contains(group.kind);
          final canExpand =
              group.kind != AutoCleanRuleKind.trimAppCaches && group.hasItems;
          final countLabel = switch (group.kind) {
            AutoCleanRuleKind.trimAppCaches => 'Cache',
            AutoCleanRuleKind.emptyDirs => '${group.emptyDirs.length} thư mục',
            _ => '${group.files.length} tệp',
          };

          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ModuleCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InkWell(
                    onTap: canExpand
                        ? () => setState(() {
                            if (!_expandedRules.remove(group.kind)) {
                              _expandedRules.add(group.kind);
                            }
                          })
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                      child: Row(
                        children: [
                          Icon(
                            canExpand
                                ? (expanded
                                      ? Icons.expand_more_rounded
                                      : Icons.chevron_right_rounded)
                                : Icons.cleaning_services_outlined,
                            size: 18,
                            color: palette.textMuted,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  group.kind.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    Text(
                                      group.kind == AutoCleanRuleKind.emptyDirs
                                          ? countLabel
                                          : '${formatBytes(group.estimatedBytes)} · $countLabel',
                                      style: AppCyberTheme.dataTextStyle(
                                        size: 11,
                                        color: palette.textMuted,
                                      ),
                                    ),
                                    if (!palette.isProBasic) ...[
                                      const SizedBox(width: 6),
                                      SafetyBadge(safety: group.safety),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: group.enabled,
                            onChanged: c.busy
                                ? null
                                : (v) => c.toggleAutoRule(group.kind, v),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (expanded && canExpand) _buildRuleExpandedList(group),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildRuleExpandedList(AutoCleanGroup group) {
    final c = _controller;
    final palette = AppCyberTheme.palette;
    if (group.kind == AutoCleanRuleKind.emptyDirs) {
      final shown = group.emptyDirs.take(30).toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final dir in shown)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: palette.line)),
              ),
              child: Text(
                dir,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppCyberTheme.dataTextStyle(
                  size: 11,
                  color: palette.textMuted,
                ),
              ),
            ),
        ],
      );
    }

    final shown = group.files.take(30).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final file in shown)
          Container(
            padding: const EdgeInsets.fromLTRB(4, 2, 12, 2),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: palette.line)),
            ),
            child: Row(
              children: [
                Checkbox(
                  value: !c.excludedAutoFilePaths.contains(file.path),
                  onChanged: c.busy || !group.enabled
                      ? null
                      : (v) => c.toggleAutoFileIncluded(file.path, v ?? false),
                ),
                Expanded(
                  child: Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.uiTextStyle(size: 12),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  formatBytes(file.sizeBytes),
                  style: AppCyberTheme.dataTextStyle(
                    size: 11,
                    color: palette.textMuted,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ------------------------------------------------------------ Tab 2: Apps

  Widget _buildAppsSliver(BuildContext context) {
    final c = _controller;
    final palette = AppCyberTheme.palette;

    if (!c.hasScanned) {
      return SliverPadding(
        padding: const EdgeInsets.all(16),
        sliver: SliverToBoxAdapter(
          child: Center(
            child: Text(
              'Bấm "Quét bộ nhớ" để xem danh sách ứng dụng trên máy.',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    final filtered = c.filteredApps;
    const mobileFilters = [
      MobileAppFilter.all,
      MobileAppFilter.user,
      MobileAppFilter.system,
      MobileAppFilter.safeSystem,
      MobileAppFilter.disabled,
    ];

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_perms.hasUsageStats && _controller.toolchainAvailable)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ModuleCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.insights_outlined,
                            size: 17,
                            color: palette.textMuted,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Cấp quyền sử dụng để xem chính xác Data & Cache từng app.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            key: const Key('on-device-grant-usage'),
                            onPressed: _openUsageAccess,
                            child: const Text('Cấp'),
                          ),
                        ],
                      ),
                    ),
                  ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final filter in mobileFilters) ...[
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            '${filter.label} (${c.countForAppFilter(filter)})',
                          ),
                          selected: c.appFilter == filter,
                          onSelected: (_) => c.setAppFilter(filter),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  onChanged: c.setAppSearch,
                  decoration: const InputDecoration(
                    hintText: 'Tìm ứng dụng…',
                    prefixIcon: Icon(Icons.search_rounded, size: 17),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
          if (filtered.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    'Không khớp ứng dụng nào.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
            )
          else
            SliverList.separated(
              itemCount: filtered.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: palette.line),
              itemBuilder: (context, index) {
                final app = filtered[index];
                final sizeDetails = [
                  if (app.totalBytes > 0) formatBytes(app.totalBytes),
                  if (app.cacheBytes > 0)
                    'Cache ${formatBytes(app.cacheBytes)}',
                ].join(' · ');

                return ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          app.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppCyberTheme.uiTextStyle(
                            size: 13,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      AppSafetyBadge(safety: app.safety),
                    ],
                  ),
                  subtitle: Text(
                    sizeDetails.isEmpty
                        ? app.packageName
                        : '${app.packageName}\n$sizeDetails',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.8,
                      color: palette.textMuted,
                    ),
                  ),
                  trailing: PopupMenuButton<String>(
                    tooltip: 'Tác vụ',
                    icon: const Icon(Icons.more_vert_rounded, size: 18),
                    onSelected: (action) {
                      switch (action) {
                        case 'uninstall':
                          unawaited(_handleUninstallApp(app));
                        case 'info':
                          unawaited(_handleOpenAppDetails(app));
                        case 'backup':
                          unawaited(_handleBackupApkToDownloads(app));
                      }
                    },
                    itemBuilder: (_) => [
                      if (!app.isSystem && !app.isLocked)
                        const PopupMenuItem(
                          value: 'uninstall',
                          child: Text('Gỡ cài đặt'),
                        ),
                      const PopupMenuItem(
                        value: 'info',
                        child: Text('Chi tiết / Xoá cache'),
                      ),
                      const PopupMenuItem(
                        value: 'backup',
                        child: Text('Lưu APK vào Download'),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------- Tab 3: Media & Files

  Widget _buildMediaSliver(BuildContext context) {
    final c = _controller;
    final palette = AppCyberTheme.palette;

    if (!c.hasScanned) {
      return SliverPadding(
        padding: const EdgeInsets.all(16),
        sliver: SliverToBoxAdapter(
          child: Center(
            child: Text(
              'Bấm "Quét bộ nhớ" để xem ảnh, video, ảnh trùng và tệp lớn.',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    final files = c.filteredMediaFiles;
    final isImages = c.mediaTab == MobileMediaViewTab.images;
    final isDuplicates = c.mediaTab == MobileMediaViewTab.duplicates;
    final isBrowser = c.mediaTab == MobileMediaViewTab.browser;

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final tab in MobileMediaViewTab.values) ...[
                        ChoiceChip(
                          key: Key('on-device-media-${tab.name}'),
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            tab == MobileMediaViewTab.duplicates
                                ? (c.duplicatesScanned
                                      ? 'Ảnh trùng (${c.duplicateExtraCount})'
                                      : 'Ảnh trùng')
                                : '${tab.label} (${c.countForMediaTab(tab)})',
                          ),
                          selected: c.mediaTab == tab,
                          onSelected: (_) {
                            c.setMediaTab(tab);
                            if (tab == MobileMediaViewTab.duplicates &&
                                !c.duplicatesScanned &&
                                !c.busy) {
                              unawaited(c.scanDuplicatePhotos());
                            }
                          },
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (isBrowser)
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Lên thư mục cha',
                        onPressed: c.currentBrowseDir == androidStorageRoot
                            ? null
                            : c.navigateUpFolder,
                        icon: const Icon(Icons.arrow_upward_rounded, size: 17),
                      ),
                      Expanded(
                        child: Text(
                          c.currentBrowseDir == androidStorageRoot
                              ? '/'
                              : c.currentBrowseDir.substring(
                                  androidStorageRoot.length,
                                ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppCyberTheme.dataTextStyle(size: 11.5),
                        ),
                      ),
                    ],
                  )
                else if (!isDuplicates)
                  TextField(
                    onChanged: c.setFileSearch,
                    decoration: const InputDecoration(
                      hintText: 'Tìm tệp…',
                      prefixIcon: Icon(Icons.search_rounded, size: 17),
                      isDense: true,
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
          if (isDuplicates)
            _buildDuplicatesSliver(context)
          else if (isBrowser && c.currentSubfolders.isNotEmpty) ...[
            SliverList.separated(
              itemCount: c.currentSubfolders.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: palette.line),
              itemBuilder: (context, index) {
                final folder = c.currentSubfolders[index];
                return ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: Icon(
                    Icons.folder_outlined,
                    size: 20,
                    color: palette.textMuted,
                  ),
                  title: Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${folder.fileCount} tệp · ${formatBytes(folder.totalBytes)}',
                    style: AppCyberTheme.dataTextStyle(
                      size: 11,
                      color: palette.textMuted,
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: () => c.openFolder(folder.path),
                );
              },
            ),
            if (files.isNotEmpty) _buildFileListSliver(files),
          ] else if (files.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    'Không có tệp nào.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
            )
          else if (isImages)
            SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 6,
                mainAxisSpacing: 6,
              ),
              itemCount: files.length,
              itemBuilder: (context, index) {
                final entry = files[index];
                final selected = c.selectedFilePaths.contains(entry.path);
                final localPath = _backend.resolveLocalPath(entry.path);
                final file = File(localPath);
                return GestureDetector(
                  onTap: () => _openLocalFilePreview(files, index),
                  onLongPress: () => c.toggleFileSelected(entry, !selected),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: file.existsSync()
                            ? Image.file(
                                file,
                                fit: BoxFit.cover,
                                cacheWidth: 260,
                                errorBuilder: (_, _, _) => ColoredBox(
                                  color: palette.surfaceHighest,
                                  child: Icon(
                                    Icons.image_outlined,
                                    color: palette.textMuted,
                                  ),
                                ),
                              )
                            : ColoredBox(
                                color: palette.surfaceHighest,
                                child: Icon(
                                  Icons.image_outlined,
                                  color: palette.textMuted,
                                ),
                              ),
                      ),
                      Positioned(
                        left: 4,
                        bottom: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            formatBytes(entry.sizeBytes),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 2,
                        right: 2,
                        child: InkWell(
                          onTap: () => c.toggleFileSelected(entry, !selected),
                          child: Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: selected
                                  ? palette.accent
                                  : Colors.black.withValues(alpha: 0.45),
                              border: Border.all(
                                color: Colors.white,
                                width: 1.4,
                              ),
                            ),
                            child: selected
                                ? Icon(
                                    Icons.check,
                                    size: 14,
                                    color: palette.isDark && palette.isProBasic
                                        ? const Color(0xFF09090B)
                                        : Colors.white,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            )
          else
            _buildFileListSliver(files),
        ],
      ),
    );
  }

  Widget _buildFileListSliver(List<MobileFileEntry> files) {
    final c = _controller;
    final palette = AppCyberTheme.palette;
    return SliverList.separated(
      itemCount: files.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: palette.line),
      itemBuilder: (context, index) {
        final entry = files[index];
        final selected = c.selectedFilePaths.contains(entry.path);
        return ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Checkbox(
            value: selected,
            onChanged: c.busy
                ? null
                : (v) => c.toggleFileSelected(entry, v ?? false),
          ),
          title: Text(
            entry.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppCyberTheme.uiTextStyle(
              size: 12.8,
              weight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            '${entry.relativeParent} · ${formatBytes(entry.sizeBytes)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppCyberTheme.dataTextStyle(
              size: 11,
              color: palette.textMuted,
            ),
          ),
          trailing: IconButton(
            tooltip: 'Xoá',
            onPressed: c.busy ? null : () => _confirmAndDeleteFiles([entry]),
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 18,
              color: palette.danger,
            ),
          ),
          onTap: () => _openLocalFilePreview(files, index),
        );
      },
    );
  }

  Widget _buildDuplicatesSliver(BuildContext context) {
    final c = _controller;
    final palette = AppCyberTheme.palette;
    if (!c.duplicatesScanned) {
      return SliverToBoxAdapter(
        child: ModuleCard(
          padding: const EdgeInsets.all(18),
          child: Column(
            children: [
              Text(
                'Quét ảnh giống hệt, chụp liên tiếp & ảnh tương tự',
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                key: const Key('on-device-scan-duplicates'),
                onPressed: c.busy || c.allImages.length < 2
                    ? null
                    : c.scanDuplicatePhotos,
                icon: const Icon(Icons.compare_rounded, size: 17),
                label: const Text('Tìm ảnh trùng'),
              ),
            ],
          ),
        ),
      );
    }

    if (c.duplicateGroups.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: Center(
            child: Text(
              'Không tìm thấy ảnh trùng nào.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
      );
    }

    final allExtras = [for (final g in c.duplicateGroups) ...g.extraCopies];

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: ModuleCard(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${c.duplicateGroups.length} nhóm · ${allExtras.length} bản thừa',
                          style: AppCyberTheme.uiTextStyle(
                            size: 13,
                            weight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'Có thể giải phóng ~${formatBytes(c.duplicateReclaimableBytes)}',
                          style: AppCyberTheme.dataTextStyle(
                            size: 11.2,
                            color: palette.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.danger,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: c.busy || allExtras.isEmpty
                        ? null
                        : () => _confirmAndDeleteFiles(allExtras),
                    child: const Text('Xoá bản thừa'),
                  ),
                ],
              ),
            ),
          ),
        ),
        SliverList.builder(
          itemCount: c.duplicateGroups.length,
          itemBuilder: (context, index) {
            final group = c.duplicateGroups[index];
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ModuleCard(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.reason,
                      style: AppCyberTheme.uiTextStyle(
                        size: 12,
                        weight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final entry in group.entries)
                      Row(
                        children: [
                          Icon(
                            entry.path == group.recommendedKeepPath
                                ? Icons.verified_outlined
                                : Icons.copy_outlined,
                            size: 15,
                            color: entry.path == group.recommendedKeepPath
                                ? palette.success
                                : palette.warning,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              entry.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppCyberTheme.uiTextStyle(size: 12),
                            ),
                          ),
                          Text(
                            formatBytes(entry.sizeBytes),
                            style: AppCyberTheme.dataTextStyle(
                              size: 11,
                              color: palette.textMuted,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  // ------------------------------------------------------------- Bottom Bar

  Widget _buildBottomBar(BuildContext context, bool hasStoragePerm) {
    final c = _controller;
    final palette = AppCyberTheme.palette;

    if (c.activeSubTab == MobileCleanerSubTab.autoClean && c.hasScanned) {
      final enabled = c.autoCleanGroups.where((g) => g.enabled).length;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border(top: BorderSide(color: palette.line)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '~${formatBytes(c.autoCleanEstimatedBytes)} ($enabled mục)',
                style: AppCyberTheme.dataTextStyle(
                  size: 12.2,
                  weight: FontWeight.w700,
                  color: palette.textPrimary,
                ),
              ),
            ),
            FilledButton.icon(
              key: const Key('on-device-run-auto-clean'),
              onPressed: c.busy || enabled == 0 || !hasStoragePerm
                  ? null
                  : _handleAutoClean,
              icon: const Icon(Icons.cleaning_services_outlined, size: 17),
              label: const Text('Dọn ngay'),
            ),
          ],
        ),
      );
    }

    if (c.activeSubTab == MobileCleanerSubTab.mediaFiles &&
        c.selectedFiles.isNotEmpty) {
      final selected = c.selectedFiles;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border(top: BorderSide(color: palette.line)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Đã chọn ${selected.length} · ${formatBytes(c.selectedFilesSize)}',
                style: AppCyberTheme.dataTextStyle(
                  size: 12.2,
                  weight: FontWeight.w700,
                ),
              ),
            ),
            TextButton(
              onPressed: c.busy ? null : c.clearFileSelection,
              child: const Text('Bỏ'),
            ),
            const SizedBox(width: 6),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: palette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: c.busy
                  ? null
                  : () => _confirmAndDeleteFiles(selected),
              icon: const Icon(Icons.delete_outline_rounded, size: 17),
              label: const Text('Xoá'),
            ),
          ],
        ),
      );
    }

    return const SizedBox.shrink();
  }
}

class _PermissionPromptCard extends StatelessWidget {
  const _PermissionPromptCard({required this.onGrant});

  final VoidCallback onGrant;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ModuleCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.folder_open_outlined, color: palette.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Cần quyền truy cập tất cả tệp',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Bật "Cho phép quản lý tất cả tệp" để quét và dọn rác, ảnh trùng, '
              'APK dư và file lớn trực tiếp trên điện thoại.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const Key('on-device-grant-storage'),
              onPressed: onGrant,
              icon: const Icon(Icons.verified_user_outlined, size: 17),
              label: const Text('Cấp quyền ngay'),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactLogBox extends StatelessWidget {
  const _CompactLogBox({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final tail = lines.reversed.take(15).toList();
    return ModuleCard(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in tail)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1.5),
              child: Text(
                line,
                style: AppCyberTheme.dataTextStyle(
                  size: 11,
                  color: palette.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _OnDeviceFilePreviewDialog extends StatefulWidget {
  const _OnDeviceFilePreviewDialog({
    required this.backend,
    required this.controller,
    required this.entries,
    required this.initialIndex,
    required this.onDelete,
  });

  final AndroidLocalCleanerBackend backend;
  final MobileCleanerController controller;
  final List<MobileFileEntry> entries;
  final int initialIndex;
  final Future<bool> Function(MobileFileEntry entry) onDelete;

  @override
  State<_OnDeviceFilePreviewDialog> createState() =>
      _OnDeviceFilePreviewDialogState();
}

class _OnDeviceFilePreviewDialogState
    extends State<_OnDeviceFilePreviewDialog> {
  late int _index = widget.initialIndex.clamp(0, widget.entries.length - 1);

  MobileFileEntry get _current => widget.entries[_index];

  @override
  Widget build(BuildContext context) {
    final entry = _current;
    final palette = AppCyberTheme.palette;
    final localFile = File(widget.backend.resolveLocalPath(entry.path));

    return Dialog(
      insetPadding: const EdgeInsets.all(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppCyberTheme.uiTextStyle(
                          size: 13.5,
                          weight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${formatBytes(entry.sizeBytes)} · ${entry.relativeParent}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppCyberTheme.dataTextStyle(
                          size: 11,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: palette.line),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 380, minHeight: 180),
            child: Center(
              child: (entry.isPreviewableImage && localFile.existsSync())
                  ? InteractiveViewer(
                      child: Image.file(localFile, fit: BoxFit.contain),
                    )
                  : Icon(
                      entry.isVideo
                          ? Icons.videocam_outlined
                          : Icons.insert_drive_file_outlined,
                      size: 56,
                      color: palette.textMuted,
                    ),
            ),
          ),
          Divider(height: 1, color: palette.line),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                IconButton(
                  onPressed: _index > 0 ? () => setState(() => _index--) : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Text(
                  '${_index + 1}/${widget.entries.length}',
                  style: AppCyberTheme.dataTextStyle(size: 11.5),
                ),
                IconButton(
                  onPressed: _index < widget.entries.length - 1
                      ? () => setState(() => _index++)
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
                const Spacer(),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: palette.danger,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () async {
                    final deleted = await widget.onDelete(entry);
                    if (deleted && context.mounted) {
                      Navigator.pop(context);
                    }
                  },
                  icon: const Icon(Icons.delete_outline_rounded, size: 17),
                  label: const Text('Xoá'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
