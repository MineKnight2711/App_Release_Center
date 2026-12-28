import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../services/mac_store_repository_access.dart';
import '../../../theme/app_palette.dart';
import '../../../theme/cyber_theme.dart';
import '../../disk_cleaner/models/cleaner_item.dart';
import '../controllers/git_manager_controller.dart';
import '../models/git_cleanup_models.dart';
import '../models/git_repo_entry.dart';
import '../models/git_repo_state.dart';

/// Confirmation preview dialog shown when a repository switches to
/// **Tạm dừng** (or when the user manually re-opens cleanup preview later).
Future<GitCleanupResult?> showPauseCleanupPreviewDialog(
  BuildContext context, {
  required GitManagerController controller,
  required GitRepoEntry repo,
  required GitCleanupPreview preview,
}) {
  return showDialog<GitCleanupResult?>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _PauseCleanupDialog(
      controller: controller,
      repo: repo,
      preview: preview,
    ),
  );
}

class _PauseCleanupDialog extends StatefulWidget {
  const _PauseCleanupDialog({
    required this.controller,
    required this.repo,
    required this.preview,
  });

  final GitManagerController controller;
  final GitRepoEntry repo;
  final GitCleanupPreview preview;

  @override
  State<_PauseCleanupDialog> createState() => _PauseCleanupDialogState();
}

class _PauseCleanupDialogState extends State<_PauseCleanupDialog> {
  bool _running = false;
  GitCleanupResult? _result;

  Future<void> _cleanNow() async {
    setState(() => _running = true);
    final res = await widget.controller.executePauseCleanup(
      widget.repo,
      widget.preview,
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _result = res;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final preview = widget.preview;
    final result = _result;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.cleaning_services_outlined, color: palette.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              result == null
                  ? 'Dọn dung lượng · ${preview.repoName}'
                  : 'Kết quả dọn · ${preview.repoName}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 620,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                preview.repoPath.isEmpty
                    ? 'Chưa có thư mục local.'
                    : preview.repoPath,
                style: AppCyberTheme.dataTextStyle(
                  size: 11.5,
                  color: palette.textMuted,
                ),
              ),
              const SizedBox(height: 12),
              if (result != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: (result.completedAll ? palette.success : palette.warning)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color:
                          (result.completedAll ? palette.success : palette.warning)
                              .withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Đã thu hồi ${formatBytes(result.freedBytes)} (${result.deletedCount} mục).',
                        style: AppCyberTheme.uiTextStyle(
                          size: 13,
                          color: palette.textPrimary,
                          weight: FontWeight.w700,
                        ),
                      ),
                      if (result.errors.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Mục còn lỗi (${result.errors.length}):',
                          style: AppCyberTheme.uiTextStyle(
                            size: 12,
                            color: palette.danger,
                            weight: FontWeight.w700,
                          ),
                        ),
                        for (final entry in result.errors.entries)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '• ${entry.key}: ${entry.value}',
                              style: AppCyberTheme.dataTextStyle(
                                size: 11.2,
                                color: palette.danger,
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
                if (result.restoreCommands.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _RestoreCommandsBox(commands: result.restoreCommands),
                ],
              ] else ...[
                for (final warning in preview.warnings)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: palette.warning.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: palette.warning.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 16,
                            color: palette.warning,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              warning,
                              style: AppCyberTheme.uiTextStyle(
                                size: 12,
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (preview.candidates.isEmpty)
                  Text(
                    'Không phát hiện thư mục build/cache có thể dọn trong repo này. Trạng thái Tạm dừng vẫn được giữ nguyên.',
                    style: AppCyberTheme.uiTextStyle(
                      size: 12.5,
                      color: palette.textMuted,
                    ),
                  )
                else ...[
                  Row(
                    children: [
                      Text(
                        'Các mục có thể dọn (${preview.candidates.length})',
                        style: AppCyberTheme.uiTextStyle(
                          size: 12.5,
                          color: palette.textPrimary,
                          weight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        'Dự kiến thu hồi: ${formatBytes(preview.selectedBytes)}',
                        style: AppCyberTheme.dataTextStyle(
                          size: 12,
                          color: palette.success,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final item in preview.candidates)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: item.selected,
                      onChanged: _running
                          ? null
                          : (v) => setState(() => item.selected = v ?? false),
                      title: Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.title,
                              style: AppCyberTheme.dataTextStyle(
                                size: 12,
                                color: palette.textPrimary,
                                weight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            formatBytes(item.sizeBytes),
                            style: AppCyberTheme.dataTextStyle(
                              size: 11.5,
                              color: palette.accent,
                              weight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      subtitle: Text(
                        '${item.safety.label} · ${item.note}',
                        style: AppCyberTheme.uiTextStyle(
                          size: 11.2,
                          color: palette.textMuted,
                        ),
                      ),
                    ),
                ],
                if (preview.skippedNotes.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Mục được bảo vệ & giữ lại:',
                    style: AppCyberTheme.uiTextStyle(
                      size: 11.5,
                      color: palette.textMuted,
                      weight: FontWeight.w700,
                    ),
                  ),
                  for (final note in preview.skippedNotes)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '• $note',
                        style: AppCyberTheme.uiTextStyle(
                          size: 11,
                          color: palette.textMuted,
                        ),
                      ),
                    ),
                ],
                if (preview.restoreCommands.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _RestoreCommandsBox(commands: preview.restoreCommands),
                ],
                if (_running) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (result != null)
          FilledButton(
            onPressed: () => Navigator.of(context).pop(result),
            child: const Text('Đóng'),
          )
        else ...[
          TextButton(
            key: const Key('git-cleanup-later'),
            onPressed: _running ? null : () => Navigator.of(context).pop(null),
            child: const Text('Để sau'),
          ),
          if (preview.candidates.isNotEmpty)
            FilledButton.icon(
              key: const Key('git-cleanup-confirm'),
              onPressed: _running || preview.selectedCandidates.isEmpty
                  ? null
                  : _cleanNow,
              icon: const Icon(Icons.cleaning_services_outlined, size: 16),
              label: Text('Dọn ngay (${formatBytes(preview.selectedBytes)})'),
            ),
        ],
      ],
    );
  }
}

class _RestoreCommandsBox extends StatelessWidget {
  const _RestoreCommandsBox({required this.commands});

  final List<String> commands;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final joined = commands.join(' && ');
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.panelStrong,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        children: [
          Icon(Icons.restore_outlined, size: 16, color: palette.info),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Lệnh khôi phục khi quay lại làm việc:',
                  style: AppCyberTheme.uiTextStyle(
                    size: 11.2,
                    color: palette.textMuted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  joined,
                  style: AppCyberTheme.dataTextStyle(
                    size: 11.5,
                    color: palette.textPrimary,
                    weight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Sao chép lệnh',
            icon: const Icon(Icons.copy_outlined, size: 16),
            onPressed: () => Clipboard.setData(ClipboardData(text: joined)),
          ),
        ],
      ),
    );
  }
}

/// Dialog for creating a GitHub Pull Request with explicit branch/remote
/// target confirmation and clickable PR URL output.
Future<void> showCreatePrDialog(
  BuildContext context, {
  required GitManagerController controller,
  required GitRepoEntry repo,
  required GitRepoStatus status,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => _CreatePrDialog(
      controller: controller,
      repo: repo,
      status: status,
    ),
  );
}

class _CreatePrDialog extends StatefulWidget {
  const _CreatePrDialog({
    required this.controller,
    required this.repo,
    required this.status,
  });

  final GitManagerController controller;
  final GitRepoEntry repo;
  final GitRepoStatus status;

  @override
  State<_CreatePrDialog> createState() => _CreatePrDialogState();
}

class _CreatePrDialogState extends State<_CreatePrDialog> {
  late final TextEditingController _titleController = TextEditingController(
    text: widget.status.recentCommits.isNotEmpty
        ? widget.status.recentCommits.first.subject
        : widget.status.branch,
  );
  final _bodyController = TextEditingController();
  late String _baseBranch = widget.status.defaultBranch;
  bool _draft = false;
  bool _pushFirst = true;
  bool _submitting = false;
  GitOperationOutcome? _outcome;

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _submitting = true);
    final outcome = await widget.controller.createPullRequest(
      title: _titleController.text,
      baseBranch: _baseBranch,
      body: _bodyController.text,
      draft: _draft,
      pushBeforePr: _pushFirst,
    );
    if (!mounted) return;
    setState(() {
      _submitting = false;
      _outcome = outcome;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final candidates = {
      widget.status.defaultBranch,
      ...widget.status.localBranches.map((b) => b.name),
    }.where((b) => b.isNotEmpty).toList();

    return AlertDialog(
      title: Text('Tạo Pull Request · ${widget.repo.name}'),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.panelStrong,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: palette.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Repo: ${widget.repo.identity?.fullName ?? widget.repo.remoteUrl}',
                      style: AppCyberTheme.dataTextStyle(
                        size: 11.5,
                        color: palette.textPrimary,
                        weight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Remote: ${widget.status.remoteName} · Head: ${widget.status.branch} → Base: $_baseBranch',
                      style: AppCyberTheme.dataTextStyle(
                        size: 11.2,
                        color: palette.accent,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: candidates.contains(_baseBranch)
                    ? _baseBranch
                    : candidates.first,
                decoration: const InputDecoration(
                  labelText: 'Nhánh đích (Base branch)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final b in candidates)
                    DropdownMenuItem(value: b, child: Text(b)),
                ],
                onChanged: _submitting
                    ? null
                    : (v) {
                        if (v != null) setState(() => _baseBranch = v);
                      },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _titleController,
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: 'Tiêu đề Pull Request',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _bodyController,
                enabled: !_submitting,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Mô tả (tuỳ chọn)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _pushFirst,
                onChanged: _submitting
                    ? null
                    : (v) => setState(() => _pushFirst = v ?? true),
                title: Text(
                  'Push nhánh "${widget.status.branch}" lên ${widget.status.remoteName} trước khi tạo PR',
                ),
              ),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _draft,
                onChanged: _submitting
                    ? null
                    : (v) => setState(() => _draft = v ?? false),
                title: const Text('Tạo dưới dạng Draft PR'),
              ),
              if (_outcome != null) ...[
                const SizedBox(height: 10),
                if (_outcome!.prUrl != null && _outcome!.prUrl!.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: palette.success.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: palette.success.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _outcome!.prAlreadyExists
                              ? 'PR đã tồn tại trên GitHub:'
                              : 'Tạo Pull Request thành công:',
                          style: AppCyberTheme.uiTextStyle(
                            size: 12,
                            color: palette.success,
                            weight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          _outcome!.prUrl!,
                          style: AppCyberTheme.dataTextStyle(
                            size: 11.5,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        FilledButton.tonalIcon(
                          onPressed: () =>
                              widget.controller.openUrl(_outcome!.prUrl!),
                          icon: const Icon(Icons.open_in_new, size: 15),
                          label: const Text('Mở PR trên GitHub'),
                        ),
                      ],
                    ),
                  )
                else if (_outcome!.error != null)
                  Text(
                    _outcome!.error!,
                    style: AppCyberTheme.uiTextStyle(
                      size: 12,
                      color: palette.danger,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Đóng'),
        ),
        if (_outcome?.prUrl == null)
          FilledButton.icon(
            onPressed: _submitting ? null : _submit,
            icon: const Icon(Icons.call_merge_outlined, size: 16),
            label: Text(_submitting ? 'Đang tạo…' : 'Tạo Pull Request'),
          ),
      ],
    );
  }
}

/// Dialog for configuring and verifying the GitHub Personal Access Token
/// stored in the OS keychain (used for private repo access & PR creation).
Future<void> showGitHubAuthDialog(
  BuildContext context, {
  required GitManagerController controller,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => _GitHubAuthDialog(controller: controller),
  );
}

class _GitHubAuthDialog extends StatefulWidget {
  const _GitHubAuthDialog({required this.controller});

  final GitManagerController controller;

  @override
  State<_GitHubAuthDialog> createState() => _GitHubAuthDialogState();
}

class _GitHubAuthDialogState extends State<_GitHubAuthDialog> {
  final _tokenController = TextEditingController();
  bool _checking = false;
  String _feedback = '';

  @override
  void dispose() {
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _saveAndVerify() async {
    setState(() {
      _checking = true;
      _feedback = '';
    });
    final status = await widget.controller.saveGitHubToken(_tokenController.text);
    if (!mounted) return;
    setState(() {
      _checking = false;
      _feedback = status.authenticated
          ? 'Đã xác thực @${status.login} (scopes: ${status.scopes.isEmpty ? 'fine-grained' : status.scopes.join(', ')})'
          : (status.error ?? 'Token không hợp lệ.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final account = widget.controller.githubAccount;
    return AlertDialog(
      title: const Text('Xác thực GitHub (PAT)'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              account.authenticated
                  ? 'Đang đăng nhập: @${account.login}'
                  : 'Chưa kết nối tài khoản GitHub. Nhập Personal Access Token (quyền repo / Pull Requests) để tạo PR và truy cập repo private trên cả bản Direct & Mac App Store.',
              style: AppCyberTheme.uiTextStyle(
                size: 12,
                color: account.authenticated
                    ? palette.success
                    : palette.textMuted,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _tokenController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'GitHub Personal Access Token (ghp_… / github_pat_…)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (_feedback.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                _feedback,
                style: AppCyberTheme.uiTextStyle(
                  size: 12,
                  color: widget.controller.githubAccount.authenticated
                      ? palette.success
                      : palette.danger,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (account.authenticated)
          TextButton(
            onPressed: _checking
                ? null
                : () async {
                    await widget.controller.clearGitHubToken();
                    if (mounted) setState(() => _feedback = 'Đã xoá token.');
                  },
            child: const Text('Xoá token'),
          ),
        TextButton(
          onPressed: _checking ? null : () => Navigator.of(context).pop(),
          child: const Text('Đóng'),
        ),
        FilledButton(
          onPressed: _checking ? null : _saveAndVerify,
          child: Text(_checking ? 'Đang kiểm tra…' : 'Lưu & Kiểm tra'),
        ),
      ],
    );
  }
}

/// Dialog for adding one or more repositories to Git Manager (by Git remote
/// URL, by picking an existing local Git directory, by adding & cloning right
/// away, or by scanning a local source root for unadded Git repositories).
Future<GitRepoEntry?> showAddRepoDialog(
  BuildContext context, {
  required GitManagerController controller,
}) {
  return showDialog<GitRepoEntry?>(
    context: context,
    builder: (context) => _RepoCatalogFormDialog(controller: controller),
  );
}

/// Dialog for editing metadata (name, group, remote URL, local path, status,
/// notes) of an existing catalog repository.
Future<GitRepoEntry?> showEditRepoDialog(
  BuildContext context, {
  required GitManagerController controller,
  required GitRepoEntry repo,
}) {
  return showDialog<GitRepoEntry?>(
    context: context,
    builder: (context) => _RepoCatalogFormDialog(
      controller: controller,
      editingRepo: repo,
    ),
  );
}

class _RepoCatalogFormDialog extends StatefulWidget {
  const _RepoCatalogFormDialog({
    required this.controller,
    this.editingRepo,
  });

  final GitManagerController controller;
  final GitRepoEntry? editingRepo;

  @override
  State<_RepoCatalogFormDialog> createState() => _RepoCatalogFormDialogState();
}

class _RepoCatalogFormDialogState extends State<_RepoCatalogFormDialog> {
  bool get _isEditing => widget.editingRepo != null;

  int _tabIndex = 0; // 0 = single repo form, 1 = scan directory
  late final TextEditingController _remoteController = TextEditingController(
    text: widget.editingRepo?.remoteUrl ?? '',
  );
  late final TextEditingController _nameController = TextEditingController(
    text: widget.editingRepo?.name ?? '',
  );
  late final TextEditingController _localPathController = TextEditingController(
    text: widget.editingRepo?.localPath ?? '',
  );
  late final TextEditingController _notesController = TextEditingController(
    text: widget.editingRepo?.notes ?? '',
  );

  late GitRepoGroup _group =
      widget.editingRepo?.group ?? GitRepoGroup.mobileApp;
  late GitMaintenanceStatus _maintenance =
      widget.editingRepo?.maintenanceStatus ?? GitMaintenanceStatus.unknown;
  late GitDeploymentStatus _deployment =
      widget.editingRepo?.deploymentStatus ?? GitDeploymentStatus.unknown;

  late bool _nameManuallyEdited = _isEditing;
  late bool _groupManuallySelected = _isEditing;
  bool _inspectingFolder = false;
  bool _submitting = false;
  String? _detectedBranch;
  String _infoMessage = '';
  String _errorMessage = '';

  // Scan tab state
  late String _scanRoot = isMacStoreBuild
      ? ''
      : widget.controller.store.defaultSourceRoot;
  bool _hasScanned = false;
  bool _scanning = false;
  List<DiscoveredLocalGitRepo> _discovered = const [];
  String _scanError = '';

  @override
  void dispose() {
    _remoteController.dispose();
    _nameController.dispose();
    _localPathController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  GitRepoIdentity? get _parsedIdentity =>
      GitRepoIdentity.tryParse(_remoteController.text);

  GitRepoEntry? get _duplicateEntry => widget.controller.findExistingRepo(
    remoteUrl: _remoteController.text,
    localPath: _localPathController.text,
    excludeKey: widget.editingRepo?.key,
  );

  void _onRemoteChanged(String value) {
    final identity = GitRepoIdentity.tryParse(value);
    if (identity != null &&
        (!_nameManuallyEdited || _nameController.text.trim().isEmpty)) {
      _nameController.text = identity.repo;
    }
    setState(() {
      _errorMessage = '';
    });
  }

  Future<void> _pickLocalFolder() async {
    final current = _localPathController.text.trim();
    final picked = await widget.controller.pickDirectory(
      title: 'Chọn thư mục Git repository trên máy',
      initialDirectory: current.isNotEmpty
          ? current
          : widget.controller.store.defaultSourceRoot,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _inspectingFolder = true;
      _errorMessage = '';
      _infoMessage = '';
    });

    final inspection = await widget.controller.inspectLocalFolderForAdd(
      picked,
      excludeKey: widget.editingRepo?.key,
    );
    if (!mounted) return;

    if (!inspection.isGitRepo) {
      setState(() {
        _inspectingFolder = false;
        _errorMessage =
            inspection.error ?? 'Thư mục không phải Git repository hợp lệ.';
      });
      return;
    }

    _localPathController.text = inspection.path;
    if (inspection.remoteUrl != null && inspection.remoteUrl!.isNotEmpty) {
      _remoteController.text = inspection.remoteUrl!;
    }
    if ((!_nameManuallyEdited || _nameController.text.trim().isEmpty) &&
        inspection.suggestedName.isNotEmpty) {
      _nameController.text = inspection.suggestedName;
    }
    if (!_groupManuallySelected) {
      _group = inspection.suggestedGroup;
    }

    setState(() {
      _inspectingFolder = false;
      _detectedBranch = inspection.branch;
      _infoMessage = inspection.remoteUrl == null
          ? 'Đã nhận diện Git repo local (chưa cấu hình remote origin). Bạn có thể để trống URL hoặc tự nhập thêm.'
          : 'Đã tự động đọc remote và thông tin từ thư mục Git.';
    });
  }

  Future<void> _linkToExisting(GitRepoEntry existing) async {
    final localPath = _localPathController.text.trim();
    if (localPath.isEmpty) return;
    setState(() {
      _submitting = true;
      _errorMessage = '';
    });
    final res = await widget.controller.linkLocalFolder(existing, localPath);
    if (!mounted) return;
    if (res.linked) {
      await widget.controller.selectRepo(existing.key);
      if (mounted) Navigator.of(context).pop(existing);
      return;
    }
    setState(() {
      _submitting = false;
      _errorMessage = res.error ?? 'Không liên kết được thư mục.';
    });
  }

  Future<void> _openExisting(GitRepoEntry existing) async {
    await widget.controller.selectRepo(existing.key);
    if (mounted) Navigator.of(context).pop(existing);
  }

  Future<void> _submitSingle() async {
    setState(() {
      _submitting = true;
      _errorMessage = '';
    });

    if (_isEditing) {
      final res = await widget.controller.updateRepo(
        widget.editingRepo!,
        name: _nameController.text,
        group: _group,
        remoteUrl: _remoteController.text,
        localPath: _localPathController.text,
        maintenanceStatus: _maintenance,
        deploymentStatus: _deployment,
        notes: _notesController.text,
      );
      if (!mounted) return;
      if (res.updated) {
        Navigator.of(context).pop(res.entry);
        return;
      }
      setState(() {
        _submitting = false;
        _errorMessage = res.error ?? 'Không cập nhật được repository.';
      });
      return;
    }

    final res = await widget.controller.addRepo(
      name: _nameController.text,
      group: _group,
      remoteUrl: _remoteController.text,
      localPath: _localPathController.text,
      maintenanceStatus: _maintenance,
      deploymentStatus: _deployment,
      notes: _notesController.text,
    );
    if (!mounted) return;
    if (res.added) {
      Navigator.of(context).pop(res.entry);
      return;
    }
    setState(() {
      _submitting = false;
      _errorMessage = res.error ?? 'Không thêm được repository.';
    });
  }

  Future<void> _submitAndClone() async {
    final identity = _parsedIdentity;
    if (identity == null) {
      setState(() {
        _errorMessage =
            'Nhập URL Git hợp lệ trước khi thực hiện Thêm & Clone.';
      });
      return;
    }
    final displayName = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : identity.repo;

    final parent = await widget.controller.pickDirectory(
      title: 'Chọn thư mục cha để clone $displayName',
      initialDirectory: widget.controller.store.defaultSourceRoot,
    );
    if (parent == null || !mounted) return;

    final dest = p.join(parent, identity.repo);
    if (Directory(dest).existsSync() && Directory(dest).listSync().isNotEmpty) {
      setState(() {
        _errorMessage = 'Thư mục đích đã tồn tại và không trống: $dest';
      });
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = '';
    });
    final res = await widget.controller.addRepo(
      name: displayName,
      group: _group,
      remoteUrl: _remoteController.text,
      maintenanceStatus: _maintenance,
      deploymentStatus: _deployment,
      notes: _notesController.text,
    );
    if (!mounted) return;
    if (!res.added || res.entry == null) {
      setState(() {
        _submitting = false;
        _errorMessage = res.error ?? 'Không thêm được repository.';
      });
      return;
    }

    final addedEntry = res.entry!;
    Navigator.of(context).pop(addedEntry);
    unawaited(
      widget.controller.cloneRepo(addedEntry, destinationDir: dest),
    );
  }

  Future<void> _switchTab(int index) async {
    if (_tabIndex == index) return;
    setState(() => _tabIndex = index);
    if (index == 1 && !_hasScanned && !isMacStoreBuild && _scanRoot.isNotEmpty) {
      await _runScan(_scanRoot);
    }
  }

  Future<void> _pickAndScanRoot() async {
    final picked = await widget.controller.pickDirectory(
      title: 'Chọn thư mục cha để quét các Git repository',
      initialDirectory: _scanRoot.isNotEmpty
          ? _scanRoot
          : widget.controller.store.defaultSourceRoot,
    );
    if (picked == null || !mounted) return;
    await _runScan(picked);
  }

  Future<void> _runScan(String rootDir) async {
    setState(() {
      _scanRoot = rootDir;
      _scanning = true;
      _scanError = '';
      _hasScanned = true;
    });
    try {
      final found = await widget.controller.discoverUnaddedLocalRepos(rootDir);
      if (!mounted) return;
      setState(() {
        _discovered = found;
        _scanning = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _scanning = false;
        _scanError = 'Không quét được thư mục: $e';
      });
    }
  }

  Future<void> _submitScanned() async {
    final chosen = _discovered.where((d) => d.selected).toList(growable: false);
    if (chosen.isEmpty) return;
    setState(() => _submitting = true);
    final res = await widget.controller.addDiscoveredRepos(chosen);
    if (!mounted) return;
    Navigator.of(context).pop(res.firstEntry);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final duplicate = _duplicateEntry;
    final canAddAndClone =
        !_isEditing &&
        _tabIndex == 0 &&
        _parsedIdentity != null &&
        _localPathController.text.trim().isEmpty &&
        duplicate == null;
    final selectedScanCount = _discovered.where((d) => d.selected).length;

    return AlertDialog(
      key: const Key('git-add-repo-dialog'),
      title: Row(
        children: [
          Icon(
            _isEditing ? Icons.edit_outlined : Icons.add_circle_outline,
            size: 20,
            color: palette.accent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _isEditing
                  ? 'Sửa thông tin · ${widget.editingRepo!.name}'
                  : 'Thêm repository vào Git Manager',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!_isEditing) ...[
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment<int>(
                      value: 0,
                      icon: Icon(Icons.add_link_outlined, size: 16),
                      label: Text(
                        'Thêm 1 repo',
                        key: Key('git-add-tab-single'),
                      ),
                    ),
                    ButtonSegment<int>(
                      value: 1,
                      icon: Icon(Icons.folder_copy_outlined, size: 16),
                      label: Text(
                        'Quét thư mục',
                        key: Key('git-add-tab-scan'),
                      ),
                    ),
                  ],
                  selected: {_tabIndex},
                  onSelectionChanged: _submitting
                      ? null
                      : (sel) {
                          if (sel.isNotEmpty) {
                            unawaited(_switchTab(sel.first));
                          }
                        },
                ),
                const SizedBox(height: 14),
              ],
              if (_tabIndex == 0)
                _buildSingleForm(context, palette, duplicate)
              else
                _buildScanTab(context, palette),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(null),
          child: Text(_tabIndex == 1 ? 'Đóng' : 'Huỷ'),
        ),
        if (_tabIndex == 0) ...[
          if (canAddAndClone)
            OutlinedButton.icon(
              key: const Key('git-add-and-clone-btn'),
              onPressed: _submitting || _inspectingFolder
                  ? null
                  : _submitAndClone,
              icon: const Icon(Icons.download_outlined, size: 16),
              label: const Text('Thêm & Clone…'),
            ),
          FilledButton.icon(
            key: Key(_isEditing ? 'git-edit-submit-btn' : 'git-add-submit-btn'),
            onPressed: _submitting || _inspectingFolder || duplicate != null
                ? null
                : _submitSingle,
            icon: Icon(_isEditing ? Icons.check : Icons.add, size: 16),
            label: Text(
              _submitting
                  ? 'Đang lưu…'
                  : (_isEditing ? 'Lưu thay đổi' : 'Thêm repo'),
            ),
          ),
        ] else
          FilledButton.icon(
            key: const Key('git-scan-add-selected-btn'),
            onPressed: _submitting || _scanning || selectedScanCount == 0
                ? null
                : _submitScanned,
            icon: const Icon(Icons.playlist_add, size: 16),
            label: Text(
              _submitting
                  ? 'Đang thêm…'
                  : 'Thêm $selectedScanCount repo đã chọn',
            ),
          ),
      ],
    );
  }

  Widget _buildSingleForm(
    BuildContext context,
    AppPalette palette,
    GitRepoEntry? duplicate,
  ) {
    final identity = _parsedIdentity;
    final hasLocalPath = _localPathController.text.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!_isEditing) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: palette.panelStrong,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.line),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.folder_special_outlined,
                  size: 18,
                  color: palette.accent,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Chọn thư mục Git trên máy để tự điền thông tin',
                        style: AppCyberTheme.uiTextStyle(
                          size: 12,
                          color: palette.textPrimary,
                          weight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Hoặc dán URL GitHub / GitLab (HTTPS / SSH) vào ô bên dưới.',
                        style: AppCyberTheme.uiTextStyle(
                          size: 11,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  key: const Key('git-add-pick-folder-btn'),
                  onPressed: _submitting || _inspectingFolder
                      ? null
                      : _pickLocalFolder,
                  icon: const Icon(Icons.folder_open_outlined, size: 15),
                  label: Text(hasLocalPath ? 'Đổi thư mục' : 'Chọn thư mục…'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_inspectingFolder) ...[
          const LinearProgressIndicator(minHeight: 2),
          const SizedBox(height: 10),
        ],
        if (duplicate != null) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color:
                  ((!_isEditing && !duplicate.hasLocalPath && hasLocalPath)
                          ? palette.info
                          : palette.warning)
                      .withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color:
                    ((!_isEditing && !duplicate.hasLocalPath && hasLocalPath)
                            ? palette.info
                            : palette.warning)
                        .withValues(alpha: 0.4),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  (!_isEditing && !duplicate.hasLocalPath && hasLocalPath)
                      ? Icons.link_outlined
                      : Icons.info_outline,
                  size: 17,
                  color:
                      (!_isEditing && !duplicate.hasLocalPath && hasLocalPath)
                      ? palette.info
                      : palette.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    (!_isEditing && !duplicate.hasLocalPath && hasLocalPath)
                        ? 'Repo "${duplicate.name}" đã có trong danh mục nhưng chưa liên kết thư mục local.'
                        : 'Repo "${duplicate.name}" đã có trong danh mục (${duplicate.key}).',
                    style: AppCyberTheme.uiTextStyle(
                      size: 11.8,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (!_isEditing && !duplicate.hasLocalPath && hasLocalPath)
                  FilledButton.tonal(
                    key: const Key('git-add-link-existing-btn'),
                    onPressed: _submitting
                        ? null
                        : () => unawaited(_linkToExisting(duplicate)),
                    child: Text('Liên kết vào ${duplicate.name}'),
                  )
                else if (!_isEditing)
                  TextButton(
                    key: const Key('git-add-open-existing-btn'),
                    onPressed: _submitting
                        ? null
                        : () => unawaited(_openExisting(duplicate)),
                    child: const Text('Mở repo này'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          key: const Key('git-add-remote-url'),
          controller: _remoteController,
          enabled: !_submitting,
          onChanged: _onRemoteChanged,
          decoration: InputDecoration(
            labelText: hasLocalPath
                ? 'URL Git remote (tuỳ chọn nếu là repo local)'
                : 'URL Git remote (HTTPS hoặc SSH)',
            hintText:
                'https://github.com/owner/repo hoặc git@github.com:owner/repo.git',
            helperText: identity != null
                ? 'Nhận diện: ${identity.fullName} (${identity.host})'
                : null,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                key: const Key('git-add-name'),
                controller: _nameController,
                enabled: !_submitting,
                onChanged: (value) {
                  _nameManuallyEdited = value.trim().isNotEmpty;
                  if (_errorMessage.isNotEmpty) {
                    setState(() => _errorMessage = '');
                  }
                },
                decoration: const InputDecoration(
                  labelText: 'Tên hiển thị *',
                  hintText: 'VD: eMed Plus, AMC Desktop…',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: _DialogDropdownField<GitRepoGroup>(
                dropdownKey: const Key('git-add-group'),
                label: 'Nhóm',
                value: _group,
                items: [
                  for (final g in GitRepoGroup.values) (g, g.label),
                ],
                onChanged: _submitting
                    ? null
                    : (v) {
                        if (v != null) {
                          setState(() {
                            _group = v;
                            _groupManuallySelected = true;
                          });
                        }
                      },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _DialogDropdownField<GitMaintenanceStatus>(
                dropdownKey: const Key('git-add-maintenance'),
                label: 'Bảo trì',
                value: _maintenance,
                items: [
                  for (final m in GitMaintenanceStatus.values) (m, m.label),
                ],
                onChanged: _submitting
                    ? null
                    : (v) {
                        if (v != null) setState(() => _maintenance = v);
                      },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _DialogDropdownField<GitDeploymentStatus>(
                dropdownKey: const Key('git-add-deployment'),
                label: 'Triển khai',
                value: _deployment,
                items: [
                  for (final d in GitDeploymentStatus.values) (d, d.label),
                ],
                onChanged: _submitting
                    ? null
                    : (v) {
                        if (v != null) setState(() => _deployment = v);
                      },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('git-add-local-path'),
          controller: _localPathController,
          enabled: !_submitting,
          onChanged: (_) => setState(() => _errorMessage = ''),
          decoration: InputDecoration(
            labelText: 'Thư mục local (tuỳ chọn)',
            hintText: 'Để trống nếu muốn liên kết hoặc clone sau',
            helperText: _detectedBranch != null
                ? 'Nhánh hiện tại: $_detectedBranch'
                : null,
            border: const OutlineInputBorder(),
            isDense: true,
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasLocalPath)
                  IconButton(
                    tooltip: 'Xoá đường dẫn',
                    icon: const Icon(Icons.close, size: 16),
                    onPressed: _submitting
                        ? null
                        : () {
                            _localPathController.clear();
                            setState(() {
                              _detectedBranch = null;
                              _infoMessage = '';
                            });
                          },
                  ),
                IconButton(
                  tooltip: 'Chọn thư mục…',
                  icon: const Icon(Icons.folder_outlined, size: 18),
                  onPressed: _submitting || _inspectingFolder
                      ? null
                      : _pickLocalFolder,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('git-add-notes'),
          controller: _notesController,
          enabled: !_submitting,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Ghi chú (tuỳ chọn)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        if (_infoMessage.isNotEmpty && _errorMessage.isEmpty) ...[
          const SizedBox(height: 8),
          Text(
            _infoMessage,
            style: AppCyberTheme.uiTextStyle(
              size: 11.5,
              color: palette.info,
            ),
          ),
        ],
        if (_errorMessage.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: palette.danger.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: palette.danger.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.error_outline, size: 16, color: palette.danger),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _errorMessage,
                    style: AppCyberTheme.uiTextStyle(
                      size: 11.8,
                      color: palette.danger,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildScanTab(BuildContext context, AppPalette palette) {
    final allSelected =
        _discovered.isNotEmpty && _discovered.every((d) => d.selected);
    final selectedCount = _discovered.where((d) => d.selected).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: palette.panelStrong,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: palette.line),
          ),
          child: Row(
            children: [
              Icon(Icons.search_outlined, size: 18, color: palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _scanRoot.isEmpty
                          ? 'Chọn thư mục cha để quét các Git repo chưa thêm'
                          : 'Thư mục quét:',
                      style: AppCyberTheme.uiTextStyle(
                        size: 11.5,
                        color: palette.textMuted,
                      ),
                    ),
                    if (_scanRoot.isNotEmpty)
                      Text(
                        _scanRoot,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppCyberTheme.dataTextStyle(
                          size: 11.5,
                          color: palette.textPrimary,
                          weight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const Key('git-scan-pick-root-btn'),
                onPressed: _scanning || _submitting ? null : _pickAndScanRoot,
                icon: const Icon(Icons.folder_open_outlined, size: 15),
                label: const Text('Chọn thư mục…'),
              ),
              if (_scanRoot.isNotEmpty)
                IconButton(
                  tooltip: 'Quét lại',
                  onPressed: _scanning || _submitting
                      ? null
                      : () => unawaited(_runScan(_scanRoot)),
                  icon: const Icon(Icons.refresh, size: 18),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (_scanning) ...[
          const LinearProgressIndicator(minHeight: 2),
          const SizedBox(height: 10),
        ],
        if (_scanError.isNotEmpty)
          Text(
            _scanError,
            style: AppCyberTheme.uiTextStyle(size: 12, color: palette.danger),
          )
        else if (!_hasScanned)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: Text(
                'Bấm "Chọn thư mục…" (VD: ~/Work/source) để quét nhanh các Git repo trên máy.',
                textAlign: TextAlign.center,
                style: AppCyberTheme.uiTextStyle(
                  size: 12,
                  color: palette.textMuted,
                ),
              ),
            ),
          )
        else if (_discovered.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: Text(
                'Không tìm thấy Git repository mới nào trong thư mục này.\n(Các repo đã có và đã liên kết trong danh mục sẽ được bỏ qua.)',
                textAlign: TextAlign.center,
                style: AppCyberTheme.uiTextStyle(
                  size: 12,
                  color: palette.textMuted,
                ),
              ),
            ),
          )
        else ...[
          Row(
            children: [
              Text(
                'Tìm thấy ${_discovered.length} repo · Đã chọn $selectedCount',
                style: AppCyberTheme.uiTextStyle(
                  size: 12,
                  color: palette.textPrimary,
                  weight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: _submitting
                    ? null
                    : () => setState(() {
                        final target = !allSelected;
                        for (final item in _discovered) {
                          item.selected = target;
                        }
                      }),
                child: Text(allSelected ? 'Bỏ chọn tất cả' : 'Chọn tất cả'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Container(
            constraints: const BoxConstraints(maxHeight: 290),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.line),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _discovered.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: palette.line),
              itemBuilder: (context, index) {
                final item = _discovered[index];
                final isLinkExisting = item.existingUnlinkedEntry != null;
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Checkbox(
                        value: item.selected,
                        onChanged: _submitting
                            ? null
                            : (v) => setState(() => item.selected = v ?? false),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  item.name,
                                  style: AppCyberTheme.uiTextStyle(
                                    size: 12.2,
                                    color: palette.textPrimary,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color:
                                        (isLinkExisting
                                                ? palette.info
                                                : palette.success)
                                            .withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    isLinkExisting
                                        ? 'Liên kết sẵn có'
                                        : 'Repo mới',
                                    style: AppCyberTheme.dataTextStyle(
                                      size: 10,
                                      color: isLinkExisting
                                          ? palette.info
                                          : palette.success,
                                      weight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${item.displayRemote} · ${item.path}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppCyberTheme.dataTextStyle(
                                size: 10.8,
                                color: palette.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (!isLinkExisting)
                        SizedBox(
                          width: 118,
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<GitRepoGroup>(
                              value: item.group,
                              isExpanded: true,
                              isDense: true,
                              style: AppCyberTheme.uiTextStyle(
                                size: 11.5,
                                color: palette.textPrimary,
                              ),
                              items: [
                                for (final g in GitRepoGroup.values)
                                  DropdownMenuItem(
                                    value: g,
                                    child: Text(
                                      g.label,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: _submitting
                                  ? null
                                  : (v) {
                                      if (v != null) {
                                        setState(() => item.group = v);
                                      }
                                    },
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _DialogDropdownField<T> extends StatelessWidget {
  const _DialogDropdownField({
    required this.dropdownKey,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final Key dropdownKey;
  final String label;
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final textStyle = AppCyberTheme.uiTextStyle(
      size: 12.5,
      color: palette.textPrimary,
      weight: FontWeight.w500,
    );
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 8,
        ),
        border: const OutlineInputBorder(),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: dropdownKey,
          value: value,
          isExpanded: true,
          isDense: true,
          style: textStyle,
          dropdownColor: palette.panelStrong,
          items: [
            for (final (itemValue, text) in items)
              DropdownMenuItem<T>(
                value: itemValue,
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textStyle,
                ),
              ),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}
