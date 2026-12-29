import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../controllers/flutter_migration_controller.dart';
import '../models/migration_models.dart';
import '../services/managed_toolchain_service.dart';
import 'android_license_dialog.dart';

/// Displays AMC's side-by-side managed toolchain status vs system defaults,
/// supports checksummed download/install with cancel/resume/retry, Android
/// license review, and active toolchain verification (`flutter --version`,
/// `flutter doctor -v`, Gradle JVM).
class MigrationToolchainPanel extends StatelessWidget {
  const MigrationToolchainPanel({super.key, required this.controller});

  final FlutterMigrationController controller;

  Future<void> _handleInstall(
    BuildContext context, {
    bool resetPartial = false,
  }) async {
    try {
      await controller.installMissingToolchain(
        acceptedLicenseIds: const {},
        resetPartialDownloads: resetPartial,
      );
    } on AndroidLicenseRequiredException catch (licenseErr) {
      if (!context.mounted) return;
      final accepted = await showAndroidLicenseReviewDialog(
        context,
        licenses: licenseErr.pendingLicenses,
      );
      if (accepted == null || !context.mounted) return;
      await controller.installMissingToolchain(
        acceptedLicenseIds: accepted,
        resetPartialDownloads: resetPartial,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final snapshot = controller.toolchainSnapshot;
    final progress = controller.installProgress;
    final profile = controller.selectedProfile;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: AppCyberTheme.gridShellDecoration(active: false),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    trBi(
                      'Bộ công cụ cô lập cho ${profile.displayName}',
                      'Managed Isolated Toolchain for ${profile.displayName}',
                    ),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    snapshot == null
                        ? profile.toolchainSummary
                        : '${trBi("Thư mục AMC:", "AMC root:")} ${snapshot.managedRootPath} · '
                              'compileSdk: ${controller.requiredCompileSdks.toList()..sort()}',
                    style: AppCyberTheme.dataTextStyle(
                      size: 11,
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('migration-toolchain-refresh'),
                    onPressed:
                        controller.isMacStoreMode || controller.isCheckingToolchain
                        ? null
                        : () => controller.inspectToolchain(
                            fetchRemoteCatalog: true,
                          ),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(trBi('Kiểm tra lại', 'Re-check')),
                  ),
                  if (controller.isInstallingToolchain)
                    FilledButton.tonalIcon(
                      key: const Key('migration-toolchain-cancel'),
                      onPressed: controller.cancelActiveOperation,
                      icon: const Icon(Icons.stop_circle_outlined, size: 16),
                      label: Text(trBi('Huỷ tải/cài', 'Cancel')),
                    )
                  else ...[
                    FilledButton.icon(
                      key: const Key('migration-toolchain-install'),
                      onPressed:
                          controller.isMacStoreMode ||
                              controller.isBusy ||
                              (snapshot != null && snapshot.isAllReady)
                          ? null
                          : () => _handleInstall(context),
                      icon: Icon(
                        controller.lastInstallWasCancelled
                            ? Icons.play_arrow_rounded
                            : Icons.download_for_offline_outlined,
                        size: 17,
                      ),
                      label: Text(
                        controller.lastInstallWasCancelled
                            ? trBi('Tiếp tục cài', 'Resume install')
                            : trBi('Cài công cụ còn thiếu', 'Install missing tools'),
                      ),
                    ),
                    if (controller.lastInstallWasCancelled)
                      OutlinedButton.icon(
                        key: const Key('migration-toolchain-restart'),
                        onPressed: controller.isMacStoreMode || controller.isBusy
                            ? null
                            : () => _handleInstall(context, resetPartial: true),
                        icon: const Icon(Icons.restart_alt_rounded, size: 16),
                        label: Text(trBi('Tải lại từ đầu', 'Restart fresh')),
                      ),
                  ],
                  FilledButton.tonalIcon(
                    key: const Key('migration-toolchain-verify'),
                    onPressed: controller.isMacStoreMode || controller.isBusy
                        ? null
                        : controller.verifyToolchain,
                    icon: const Icon(Icons.verified_outlined, size: 16),
                    label: Text(
                      trBi('Xác minh toolchain', 'Verify toolchain'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (progress != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: AppCyberTheme.gridShellDecoration(active: true),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${progress.label} — ${progress.detail}',
                        style: AppCyberTheme.uiTextStyle(
                          size: 12,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (progress.totalBytes > 0)
                      Text(
                        '${_formatBytes(progress.receivedBytes)} / ${_formatBytes(progress.totalBytes)}',
                        style: AppCyberTheme.dataTextStyle(
                          size: 11,
                          color: palette.accent,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: progress.fraction),
              ],
            ),
          ),
        ],
        if (controller.toolchainVerifySummary.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: (controller.toolchainVerifiedOk
                      ? palette.success
                      : palette.warning)
                  .withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: (controller.toolchainVerifiedOk
                        ? palette.success
                        : palette.warning)
                    .withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  controller.toolchainVerifiedOk
                      ? Icons.check_circle_outline
                      : Icons.warning_amber_rounded,
                  size: 18,
                  color: controller.toolchainVerifiedOk
                      ? palette.success
                      : palette.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SelectableText(
                    controller.toolchainVerifySummary,
                    style: AppCyberTheme.dataTextStyle(size: 11.4),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        Expanded(
          child: snapshot == null
              ? Center(
                  child: controller.isCheckingToolchain
                      ? const CircularProgressIndicator()
                      : Text(
                          controller.isMacStoreMode
                              ? trBi(
                                  'Bản Mac App Store không cài công cụ cục bộ. Bạn vẫn có thể quét và xem diff ở bước Diff & Áp dụng.',
                                  'Mac App Store build cannot install local toolchains. You can still scan and review diffs.',
                                )
                              : trBi(
                                  'Bấm "Kiểm tra lại" để đọc phiên bản thực tế trên máy.',
                                  'Click "Re-check" to inspect local tool versions.',
                                ),
                          style: AppCyberTheme.uiTextStyle(
                            size: 12.5,
                            color: palette.textMuted,
                          ),
                        ),
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 3,
                      child: ListView.separated(
                        itemCount: snapshot.components.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final item = snapshot.components[index];
                          return _ToolchainComponentCard(item: item);
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: AppCyberTheme.gridShellDecoration(
                          active: false,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              trBi(
                                'Cấu hình cô lập & Log cài đặt',
                                'Isolated Config & Install Log',
                              ),
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 6),
                            if (snapshot.isolatedConfigPath != null)
                              SelectableText(
                                'Flutter config: ${snapshot.isolatedConfigPath}',
                                style: AppCyberTheme.dataTextStyle(
                                  size: 10.6,
                                  color: palette.textMuted,
                                ),
                              ),
                            const SizedBox(height: 8),
                            Divider(height: 1, color: palette.line),
                            const SizedBox(height: 8),
                            Expanded(
                              child: controller.toolchainLogs.isEmpty
                                  ? Center(
                                      child: Text(
                                        trBi(
                                          'Chưa có log cài đặt hoặc xác minh.',
                                          'No install or verification logs yet.',
                                        ),
                                        style: AppCyberTheme.uiTextStyle(
                                          size: 11.5,
                                          color: palette.textMuted,
                                        ),
                                      ),
                                    )
                                  : ListView.builder(
                                      itemCount:
                                          controller.toolchainLogs.length,
                                      itemBuilder: (context, idx) =>
                                          SelectableText(
                                            controller.toolchainLogs[idx],
                                            style: AppCyberTheme.dataTextStyle(
                                              size: 10.8,
                                            ),
                                          ),
                                    ),
                            ),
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

  static String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }
}

class _ToolchainComponentCard extends StatelessWidget {
  const _ToolchainComponentCard({required this.item});

  final ToolchainComponentStatus item;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final (color, badgeLabel, icon) = switch (item.state) {
      ToolchainComponentState.readyManaged => (
        palette.success,
        trBi('AMC sẵn sàng', 'AMC Ready'),
        Icons.check_circle_outline,
      ),
      ToolchainComponentState.readySystemMatch => (
        palette.info,
        trBi('Tái sử dụng bản máy', 'System Match'),
        Icons.check_circle_outline,
      ),
      ToolchainComponentState.versionMismatch => (
        palette.warning,
        trBi('Khác phiên bản', 'Version Mismatch'),
        Icons.swap_horiz_rounded,
      ),
      ToolchainComponentState.licenseRequired => (
        palette.warning,
        trBi('Cần duyệt License', 'License Needed'),
        Icons.gavel_outlined,
      ),
      ToolchainComponentState.missing => (
        palette.danger,
        trBi('Còn thiếu', 'Missing'),
        Icons.download_outlined,
      ),
      ToolchainComponentState.error => (
        palette.danger,
        trBi('Lỗi', 'Error'),
        Icons.error_outline,
      ),
    };

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: AppCyberTheme.gridShellDecoration(active: false),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.label,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: color.withValues(alpha: 0.45)),
                      ),
                      child: Text(
                        badgeLabel,
                        style: AppCyberTheme.dataTextStyle(
                          size: 10.2,
                          color: color,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  item.detail,
                  style: AppCyberTheme.uiTextStyle(
                    size: 11.6,
                    color: palette.textMuted,
                  ),
                ),
                if (item.systemVersion != null &&
                    item.systemVersion!.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    '${trBi("Mặc định trên máy:", "System default:")} ${item.systemVersion}',
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.6,
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
