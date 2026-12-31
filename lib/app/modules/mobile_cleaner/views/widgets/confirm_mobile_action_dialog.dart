import 'dart:io';

import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:file_selector/file_selector.dart' as file_selector;
import 'package:flutter/material.dart';

import '../../../disk_cleaner/models/cleaner_item.dart';
import '../../../shared/module_widgets.dart';
import '../../models/auto_clean_rule.dart';
import '../../models/mobile_app_info.dart';
import '../../models/mobile_file_entry.dart';

/// Prompts the user to pick a local desktop folder for backing up mobile files
/// or APKs before deleting/uninstalling.
Future<String?> pickMobileBackupDirectory({String? initialDirectory}) {
  final validInitial =
      initialDirectory != null && Directory(initialDirectory).existsSync()
      ? initialDirectory
      : null;
  return file_selector.getDirectoryPath(
    initialDirectory: validInitial,
    confirmButtonText: 'Chọn thư mục sao lưu',
  );
}

/// Colour-coded safety badge matching `disk_cleaner`'s `SafetyBadge` style,
/// extended for Android system app safety levels including `coreLocked`.
class AppSafetyBadge extends StatelessWidget {
  const AppSafetyBadge({super.key, required this.safety});

  final SystemAppSafety safety;

  @override
  Widget build(BuildContext context) {
    final (color, icon) = switch (safety) {
      SystemAppSafety.safe => (AppCyberTheme.success, null),
      SystemAppSafety.caution => (AppCyberTheme.warning, null),
      SystemAppSafety.expert => (AppCyberTheme.danger, Icons.warning_amber_rounded),
      SystemAppSafety.coreLocked => (AppCyberTheme.danger, Icons.lock_outline_rounded),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.38)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            safety.label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// User decision returned by [ConfirmDeleteFilesDialog].
class DeleteFilesConfirmation {
  const DeleteFilesConfirmation({
    required this.backupFirst,
    this.backupDir,
  });

  final bool backupFirst;
  final String? backupDir;
}

/// Confirms deleting one or more files from the mobile device, with an optional
/// "Sao lưu về máy tính trước khi xoá" safety toggle.
class ConfirmDeleteFilesDialog extends StatefulWidget {
  const ConfirmDeleteFilesDialog({
    super.key,
    required this.files,
    this.initialBackupDir,
  });

  final List<MobileFileEntry> files;
  final String? initialBackupDir;

  static Future<DeleteFilesConfirmation?> show(
    BuildContext context, {
    required List<MobileFileEntry> files,
    String? initialBackupDir,
  }) {
    return showDialog<DeleteFilesConfirmation>(
      context: context,
      builder: (_) => ConfirmDeleteFilesDialog(
        files: files,
        initialBackupDir: initialBackupDir,
      ),
    );
  }

  @override
  State<ConfirmDeleteFilesDialog> createState() =>
      _ConfirmDeleteFilesDialogState();
}

class _ConfirmDeleteFilesDialogState extends State<ConfirmDeleteFilesDialog> {
  bool _backupFirst = false;
  late String? _backupDir = widget.initialBackupDir;

  Future<void> _chooseFolder() async {
    final picked = await pickMobileBackupDirectory(
      initialDirectory: _backupDir,
    );
    if (picked != null && mounted) {
      setState(() => _backupDir = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = widget.files.fold<int>(0, (s, f) => s + f.sizeBytes);
    final hasPersonalMedia = widget.files.any(
      (f) =>
          f.category == MobileFileCategory.image ||
          f.category == MobileFileCategory.video ||
          f.category == MobileFileCategory.document,
    );
    final canConfirm =
        !_backupFirst || (_backupDir != null && _backupDir!.isNotEmpty);

    return AlertDialog(
      icon: Icon(Icons.delete_forever_outlined, color: theme.colorScheme.error),
      title: Text('Xác nhận xoá ${widget.files.length} tệp'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasPersonalMedia) ...[
              const NoticeBox(
                tone: NoticeTone.warning,
                text:
                    'Danh sách có chứa ảnh, video hoặc tài liệu cá nhân. Tệp '
                    'xoá qua ADB sẽ mất vĩnh viễn trên điện thoại — nên bật '
                    '"Sao lưu về máy tính trước khi xoá" nếu cần giữ lại.',
              ),
              const SizedBox(height: 10),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 210),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: widget.files.length > 50 ? 51 : widget.files.length,
                itemBuilder: (context, i) {
                  if (i == 50) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        '… và ${widget.files.length - 50} tệp khác',
                        style: theme.textTheme.bodySmall,
                      ),
                    );
                  }
                  final f = widget.files[i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            f.relativePath,
                            style: theme.textTheme.bodySmall,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          formatBytes(f.sizeBytes),
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppCyberTheme.palette.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _backupFirst,
                    onChanged: (v) async {
                      final next = v ?? false;
                      setState(() => _backupFirst = next);
                      if (next && (_backupDir == null || _backupDir!.isEmpty)) {
                        await _chooseFolder();
                      }
                    },
                    title: const Text('Sao lưu về máy tính trước khi xoá'),
                    subtitle: const Text(
                      'Chỉ xoá tệp trên điện thoại sau khi xác minh đã kéo về '
                      'máy tính thành công.',
                    ),
                  ),
                  if (_backupFirst) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _backupDir ?? 'Chưa chọn thư mục sao lưu',
                            style: AppCyberTheme.dataTextStyle(
                              size: 11.5,
                              color: _backupDir == null
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _chooseFolder,
                          child: const Text('Chọn thư mục'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Tổng dung lượng giải phóng: ~${formatBytes(total)}.',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: canConfirm
              ? () => Navigator.pop(
                  context,
                  DeleteFilesConfirmation(
                    backupFirst: _backupFirst,
                    backupDir: _backupDir,
                  ),
                )
              : null,
          child: Text(_backupFirst ? 'Sao lưu & Xoá' : 'Xoá vĩnh viễn'),
        ),
      ],
    );
  }
}

/// User decision returned by [ConfirmUninstallAppsDialog].
class UninstallAppsConfirmation {
  const UninstallAppsConfirmation({
    required this.backupApkFirst,
    this.backupDir,
  });

  final bool backupApkFirst;
  final String? backupDir;
}

/// Confirms uninstalling one or more user/system apps, surfacing system app
/// warnings and optional APK backup before removal.
class ConfirmUninstallAppsDialog extends StatefulWidget {
  const ConfirmUninstallAppsDialog({
    super.key,
    required this.apps,
    this.initialBackupDir,
  });

  final List<MobileAppInfo> apps;
  final String? initialBackupDir;

  static Future<UninstallAppsConfirmation?> show(
    BuildContext context, {
    required List<MobileAppInfo> apps,
    String? initialBackupDir,
  }) {
    return showDialog<UninstallAppsConfirmation>(
      context: context,
      builder: (_) => ConfirmUninstallAppsDialog(
        apps: apps,
        initialBackupDir: initialBackupDir,
      ),
    );
  }

  @override
  State<ConfirmUninstallAppsDialog> createState() =>
      _ConfirmUninstallAppsDialogState();
}

class _ConfirmUninstallAppsDialogState
    extends State<ConfirmUninstallAppsDialog> {
  bool _backupApk = false;
  late String? _backupDir = widget.initialBackupDir;

  Future<void> _chooseFolder() async {
    final picked = await pickMobileBackupDirectory(
      initialDirectory: _backupDir,
    );
    if (picked != null && mounted) {
      setState(() => _backupDir = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final systemCount = widget.apps.where((a) => a.isSystem).length;
    final expertCount = widget.apps
        .where((a) => a.safety == SystemAppSafety.expert)
        .length;
    final total = widget.apps.fold<int>(0, (s, a) => s + a.totalBytes);
    final canConfirm =
        !_backupApk || (_backupDir != null && _backupDir!.isNotEmpty);

    return AlertDialog(
      icon: Icon(Icons.delete_outline_rounded, color: theme.colorScheme.error),
      title: Text('Xác nhận gỡ ${widget.apps.length} ứng dụng'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (expertCount > 0) ...[
              NoticeBox(
                tone: NoticeTone.danger,
                text:
                    'Có $expertCount ứng dụng hệ thống mức "Chuyên sâu". '
                    'Hãy chắc chắn bạn hiểu rõ chức năng trước khi gỡ!',
              ),
              const SizedBox(height: 8),
            ],
            if (systemCount > 0) ...[
              NoticeBox(
                tone: NoticeTone.info,
                text:
                    '$systemCount ứng dụng hệ thống sẽ được gỡ cho người dùng '
                    'hiện tại (pm uninstall --user 0) và có thể khôi phục lại '
                    'bất cứ lúc nào trong bộ lọc "Đã gỡ (Khôi phục)".',
              ),
              const SizedBox(height: 10),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 210),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final app in widget.apps)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  app.displayName,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  app.packageName,
                                  style: AppCyberTheme.dataTextStyle(
                                    size: 11,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            formatBytes(app.totalBytes),
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(width: 8),
                          AppSafetyBadge(safety: app.safety),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppCyberTheme.palette.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _backupApk,
                    onChanged: (v) async {
                      final next = v ?? false;
                      setState(() => _backupApk = next);
                      if (next && (_backupDir == null || _backupDir!.isEmpty)) {
                        await _chooseFolder();
                      }
                    },
                    title: const Text('Sao lưu file APK về máy tính trước khi gỡ'),
                  ),
                  if (_backupApk) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _backupDir ?? 'Chưa chọn thư mục sao lưu',
                            style: AppCyberTheme.dataTextStyle(size: 11.5),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _chooseFolder,
                          child: const Text('Chọn thư mục'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Tổng dung lượng ước tính: ~${formatBytes(total)}.',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: canConfirm
              ? () => Navigator.pop(
                  context,
                  UninstallAppsConfirmation(
                    backupApkFirst: _backupApk,
                    backupDir: _backupDir,
                  ),
                )
              : null,
          child: Text(_backupApk ? 'Sao lưu APK & Gỡ' : 'Gỡ cài đặt'),
        ),
      ],
    );
  }
}

/// Concise confirmation dialog before running the 1-click Auto Clean pass.
Future<bool> showConfirmAutoCleanDialog(
  BuildContext context, {
  required List<AutoCleanGroup> enabledGroups,
  required int estimatedBytes,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      return AlertDialog(
        icon: Icon(
          Icons.auto_fix_high_rounded,
          color: AppCyberTheme.success,
        ),
        title: const Text('Xác nhận dọn tự động (An toàn)'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Sẽ thực hiện ${enabledGroups.length} quy tắc an toàn sau trên '
                  'điện thoại (không ảnh hưởng ảnh, video hay tài liệu cá nhân):',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                for (final group in enabledGroups)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Icon(
                          Icons.check_circle_outline_rounded,
                          size: 15,
                          color: AppCyberTheme.success,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            group.kind.title,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          group.kind == AutoCleanRuleKind.emptyDirs
                              ? '${group.emptyDirs.length} thư mục'
                              : formatBytes(group.estimatedBytes),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 10),
                Text(
                  'Dự kiến giải phóng: ~${formatBytes(estimatedBytes)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Huỷ'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.cleaning_services_outlined, size: 17),
            label: const Text('Bắt đầu dọn tự động'),
          ),
        ],
      );
    },
  );
  return ok ?? false;
}
