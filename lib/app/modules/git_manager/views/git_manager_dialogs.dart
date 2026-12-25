import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
