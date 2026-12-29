import 'dart:async';

import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../controllers/flutter_migration_controller.dart';
import '../models/migration_models.dart';
import '../models/migration_profile.dart';
import 'migration_diff_panel.dart';
import 'migration_toolchain_panel.dart';
import 'migration_verify_panel.dart';

/// Opens Migration Flutter Android inside AMC's embedded desktop workspace
/// (or pushes a route in standalone / widget test contexts).
Future<void> showFlutterMigration(BuildContext context) {
  if (Get.isRegistered<AppShellController>()) {
    Get.find<AppShellController>().openTool('flutterMigration');
    return Future.value();
  }
  return Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => const FlutterMigrationView()),
  );
}

class FlutterMigrationView extends StatefulWidget {
  const FlutterMigrationView({
    super.key,
    this.controller,
    this.embedded = false,
    this.onClose,
  });

  final FlutterMigrationController? controller;
  final bool embedded;
  final VoidCallback? onClose;

  @override
  State<FlutterMigrationView> createState() => _FlutterMigrationViewState();
}

class _FlutterMigrationViewState extends State<FlutterMigrationView> {
  late final FlutterMigrationController _controller =
      widget.controller ?? FlutterMigrationController();
  late final bool _ownsController = widget.controller == null;

  @override
  void initState() {
    super.initState();
    unawaited(_controller.initialize());
  }

  @override
  void dispose() {
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;

    final body = ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        return Container(
          key: const Key('flutter-migration-view'),
          padding: const EdgeInsets.all(14),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: AppCyberTheme.gridShellDecoration(active: false),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(context, palette),
                if (_controller.isMacStoreMode) ...[
                  const SizedBox(height: 10),
                  _MacStoreBanner(),
                ],
                if (_controller.errorBanner.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _StatusStrip(
                    message: _controller.errorBanner,
                    color: palette.danger,
                    icon: Icons.error_outline,
                  ),
                ] else if (_controller.statusBanner.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _StatusStrip(
                    message: _controller.statusBanner,
                    color: palette.info,
                    icon: Icons.info_outline,
                  ),
                ],
                const SizedBox(height: 12),
                _buildStepBar(palette),
                const SizedBox(height: 12),
                Expanded(
                  child: switch (_controller.activeStep) {
                    MigrationWorkspaceStep.projects => _buildProjectsStep(
                      context,
                      palette,
                    ),
                    MigrationWorkspaceStep.toolchain => MigrationToolchainPanel(
                      controller: _controller,
                    ),
                    MigrationWorkspaceStep.diffApply => MigrationDiffPanel(
                      controller: _controller,
                    ),
                    MigrationWorkspaceStep.verify => MigrationVerifyPanel(
                      controller: _controller,
                    ),
                  },
                ),
              ],
            ),
          ),
        );
      },
    );

    if (widget.embedded) return body;
    return Scaffold(body: SafeArea(child: body));
  }

  Widget _buildHeader(BuildContext context, dynamic palette) {
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.upgrade_rounded, size: 22, color: palette.accent),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  trBi(
                    'Migration Flutter Android',
                    'Flutter Android Migration',
                  ),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  _controller.selectedProfile.toolchainSummary,
                  style: AppCyberTheme.dataTextStyle(
                    size: 11,
                    color: palette.textMuted,
                  ),
                ),
              ],
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 240,
              child: DropdownButtonFormField<String>(
                key: const Key('migration-profile-dropdown'),
                initialValue: _controller.selectedProfile.id,
                isExpanded: true,
                isDense: true,
                decoration: InputDecoration(
                  labelText: trBi('Loại migration', 'Migration profile'),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                items: [
                  for (final profile in _controller.availableProfiles)
                    DropdownMenuItem<String>(
                      value: profile.id,
                      child: Text(
                        profile.displayName,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _controller.isBusy
                    ? null
                    : (id) {
                        if (id == null) return;
                        _controller.selectProfile(
                          MigrationProfileRegistry.byId(id),
                        );
                      },
              ),
            ),
            if (widget.onClose != null)
              IconButton(
                tooltip: trBi('Đóng tab', 'Close tab'),
                onPressed: widget.onClose,
                icon: const Icon(Icons.close, size: 18),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildStepBar(dynamic palette) {
    final steps = [
      (
        MigrationWorkspaceStep.projects,
        trBi(
          '1. Project (${_controller.selectedProjectPaths.length})',
          '1. Projects (${_controller.selectedProjectPaths.length})',
        ),
        Icons.folder_copy_outlined,
      ),
      (
        MigrationWorkspaceStep.toolchain,
        trBi('2. Công cụ AMC', '2. Toolchain'),
        Icons.construction_outlined,
      ),
      (
        MigrationWorkspaceStep.diffApply,
        trBi('3. Diff & Áp dụng', '3. Diff & Apply'),
        Icons.difference_outlined,
      ),
      (
        MigrationWorkspaceStep.verify,
        trBi('4. Xác minh & Sửa lỗi', '4. Verify & Fix'),
        Icons.fact_check_outlined,
      ),
    ];

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        for (final (step, label, icon) in steps)
          ChoiceChip(
            key: Key('migration-step-${step.name}'),
            avatar: Icon(icon, size: 16),
            selected: _controller.activeStep == step,
            label: Text(label),
            onSelected: (_) => _controller.setActiveStep(step),
          ),
      ],
    );
  }

  Widget _buildProjectsStep(BuildContext context, dynamic palette) {
    final candidates = _controller.candidates;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('migration-add-folder'),
                  onPressed: _controller.isBusy
                      ? null
                      : _controller.pickAndAddFolder,
                  icon: const Icon(Icons.create_new_folder_outlined, size: 16),
                  label: Text(trBi('Chọn thư mục project…', 'Pick folder…')),
                ),
                OutlinedButton.icon(
                  onPressed: _controller.isLoadingProjects
                      ? null
                      : _controller.refreshProjects,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(trBi('Làm mới', 'Refresh')),
                ),
                if (candidates.isNotEmpty)
                  TextButton(
                    onPressed: () {
                      final allSelected =
                          _controller.selectedProjectPaths.length ==
                          candidates.length;
                      _controller.selectAllProjects(!allSelected);
                    },
                    child: Text(
                      _controller.selectedProjectPaths.length ==
                              candidates.length
                          ? trBi('Bỏ chọn tất cả', 'Clear selection')
                          : trBi('Chọn tất cả', 'Select all'),
                    ),
                  ),
              ],
            ),
            FilledButton.icon(
              key: const Key('migration-scan-selected'),
              onPressed:
                  _controller.isBusy ||
                      _controller.selectedProjectPaths.isEmpty
                  ? null
                  : () => _controller.scanSelectedProjects(
                      navigateToDiff: true,
                    ),
              icon: _controller.isScanning
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.manage_search_rounded, size: 18),
              label: Text(
                trBi(
                  'Quét & xem diff (${_controller.selectedProjectPaths.length})',
                  'Scan & preview diff (${_controller.selectedProjectPaths.length})',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _controller.isLoadingProjects
              ? const Center(child: CircularProgressIndicator())
              : candidates.isEmpty
              ? Center(
                  child: Text(
                    trBi(
                      'Chưa tìm thấy project Flutter Android nào. Bấm "Chọn thư mục project…" để thêm.',
                      'No Flutter Android projects found. Click "Pick folder…" to add one.',
                    ),
                    style: AppCyberTheme.uiTextStyle(
                      size: 12.4,
                      color: palette.textMuted,
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: candidates.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, idx) {
                    final item = candidates[idx];
                    final selected = _controller.selectedProjectPaths.contains(
                      item.path,
                    );
                    final inspection = _controller.inspections[item.path];

                    return InkWell(
                      key: Key('migration-project-row-${item.name}'),
                      borderRadius: BorderRadius.circular(8),
                      onTap: () =>
                          _controller.toggleProjectSelection(item.path, !selected),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: AppCyberTheme.gridShellDecoration(
                          active: selected,
                        ),
                        child: Row(
                          children: [
                            Checkbox(
                              value: selected,
                              onChanged: (v) =>
                                  _controller.toggleProjectSelection(
                                    item.path,
                                    v == true,
                                  ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        item.name,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      const SizedBox(width: 8),
                                      _OriginBadge(origin: item.origin),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item.path,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppCyberTheme.dataTextStyle(
                                      size: 10.6,
                                      color: palette.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (inspection != null)
                              Text(
                                'Gradle ${inspection.currentGradleVersion ?? "?"} · '
                                'AGP ${inspection.currentAgpVersion ?? "?"} · '
                                'KGP ${inspection.currentKgpVersion ?? "?"}',
                                style: AppCyberTheme.dataTextStyle(
                                  size: 10.6,
                                  color: palette.accent,
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _OriginBadge extends StatelessWidget {
  const _OriginBadge({required this.origin});

  final MigrationProjectOrigin origin;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final label = switch (origin) {
      MigrationProjectOrigin.active => trBi('Đang mở', 'Open'),
      MigrationProjectOrigin.recent => trBi('Gần đây', 'Recent'),
      MigrationProjectOrigin.store => 'AMC Store',
      MigrationProjectOrigin.gitCatalog => 'Git Manager',
      MigrationProjectOrigin.folderPicker => trBi('Thư mục', 'Folder'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: palette.surfaceHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: palette.line),
      ),
      child: Text(
        label,
        style: AppCyberTheme.dataTextStyle(
          size: 9.8,
          color: palette.textMuted,
          weight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _MacStoreBanner extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Container(
      key: const Key('migration-mac-store-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: palette.warning.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.warning.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.shield_outlined, size: 17, color: palette.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              trBi(
                'Bản Mac App Store đang chạy trong sandbox: vẫn hỗ trợ quét, xem diff và áp dụng bản vá khi đã cấp quyền thư mục. Các thao tác cài toolchain & chạy build cục bộ dành cho bản AMC Desktop cài trực tiếp (hoặc chuyển build sang Mac build host).',
                'Mac App Store sandbox build: scanning, diff preview, and patching remain available for granted folders. Local toolchain installation and build verification require direct AMC Desktop (or Mac build host).',
              ),
              style: AppCyberTheme.uiTextStyle(
                size: 11.4,
                color: palette.warning,
                weight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusStrip extends StatelessWidget {
  const _StatusStrip({
    required this.message,
    required this.color,
    required this.icon,
  });

  final String message;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: AppCyberTheme.uiTextStyle(
                size: 11.6,
                color: color,
                weight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
