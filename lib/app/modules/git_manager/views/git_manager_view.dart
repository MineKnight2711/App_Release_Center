import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

import '../../../controllers/app_shell_controller.dart';
import '../../../controllers/home_controller.dart';
import '../../../l10n/app_l10n.dart';
import '../../../services/mac_store_repository_access.dart';
import '../../../services/release_runner_service.dart';
import '../../../theme/cyber_theme.dart';
import '../../../views/home_view.dart';
import '../../disk_cleaner/models/cleaner_item.dart';
import '../controllers/git_manager_controller.dart';
import '../models/git_repo_entry.dart';
import '../models/git_repo_state.dart';
import '../services/git_workspace_coordinator.dart';
import 'git_diff_viewer.dart';
import 'git_manager_dialogs.dart';

/// Opens AMC Git Manager inside the embedded desktop workspace host (or pushes
/// a route in standalone / widget test environments).
Future<void> showGitManager(BuildContext context) {
  if (Get.isRegistered<AppShellController>()) {
    Get.find<AppShellController>().openTool('gitManager');
    return Future.value();
  }
  return Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => const GitManagerView()),
  );
}

class GitManagerView extends StatefulWidget {
  const GitManagerView({
    super.key,
    this.controller,
    this.embedded = false,
  });

  final GitManagerController? controller;
  final bool embedded;

  @override
  State<GitManagerView> createState() => _GitManagerViewState();
}

class _GitManagerViewState extends State<GitManagerView>
    with SingleTickerProviderStateMixin {
  late final GitManagerController _controller =
      widget.controller ?? _buildDefaultController();
  late final bool _ownsController = widget.controller == null;
  late final TabController _tabController = TabController(
    length: 3,
    vsync: this,
  );
  final _searchController = TextEditingController();
  final _commitController = TextEditingController();
  bool _proBasicFiltersOpen = false;

  GitManagerController _buildDefaultController() {
    final runner = Get.isRegistered<ReleaseRunnerService>()
        ? Get.find<ReleaseRunnerService>()
        : null;
    final coordinator = GitWorkspaceCoordinator(
      runner: runner,
      activeProjectPath: () => Get.isRegistered<HomeController>()
          ? Get.find<HomeController>().project.value?.path
          : null,
    );
    return GitManagerController(coordinator: coordinator);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_controller.initialize());
  }

  @override
  void dispose() {
    _searchController.dispose();
    _commitController.dispose();
    _tabController.dispose();
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  Future<void> _handleMaintenanceChange(
    GitRepoEntry repo,
    GitMaintenanceStatus next,
  ) async {
    final preview = await _controller.updateMaintenanceStatus(repo, next);
    if (!mounted || preview == null) return;
    await showPauseCleanupPreviewDialog(
      context,
      controller: _controller,
      repo: repo.copyWith(maintenanceStatus: next),
      preview: preview,
    );
  }

  Future<void> _openCleanupPreview(GitRepoEntry repo) async {
    final preview = await _controller.previewPauseCleanup(repo);
    if (!mounted) return;
    await showPauseCleanupPreviewDialog(
      context,
      controller: _controller,
      repo: repo,
      preview: preview,
    );
  }

  Future<void> _pickAndLinkRepo(GitRepoEntry repo) async {
    final suggested = _controller.store.suggestedAbsolutePath(repo);
    final picked = await _controller.pickDirectory(
      title: 'Chọn thư mục source cho ${repo.name}',
      initialDirectory: repo.localPath ?? suggested ?? _controller.store.defaultSourceRoot,
    );
    if (picked == null || !mounted) return;
    final res = await _controller.linkLocalFolder(repo, picked);
    if (!mounted || res.linked) return;
    if (res.mismatchRemote != null) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Remote không khớp'),
          content: Text(
            'Thư mục đã chọn có remote:\n${res.mismatchRemote}\n\n'
            'Khác với danh mục của ${repo.name}:\n${repo.remoteUrl}\n\n'
            'Bạn có chắc chắn muốn liên kết thư mục này không?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Huỷ'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Vẫn liên kết'),
            ),
          ],
        ),
      );
      if (confirm == true && mounted) {
        await _controller.linkLocalFolder(repo, picked, forceMismatch: true);
      }
    } else if (res.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.error!)),
      );
    }
  }

  Future<void> _linkRepoToReleaseAndSetupStores(GitRepoEntry repo) async {
    var targetRepo = repo;
    if (!targetRepo.hasLocalPath) {
      await _pickAndLinkRepo(targetRepo);
      if (!mounted) return;
      targetRepo =
          _controller.entries.where((e) => e.key == repo.key).firstOrNull ??
          targetRepo;
      if (!targetRepo.hasLocalPath) return;
    }

    final rootContext = Navigator.of(context, rootNavigator: true).context;
    if (!widget.embedded && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    if (!rootContext.mounted) return;
    await linkGitRepoToReleaseProject(
      rootContext,
      projectPath: targetRepo.localPath!,
      catalogEntry: targetRepo,
      catalogStore: _controller.store,
      runSetupWizard: true,
    );
  }

  ({bool hasChPlay, bool hasAppStore}) _releaseStoreStatusFor(
    GitRepoEntry repo,
  ) {
    if (!repo.hasLocalPath || !Get.isRegistered<HomeController>()) {
      return (hasChPlay: false, hasAppStore: false);
    }
    final home = Get.find<HomeController>();
    final target = p.normalize(repo.localPath!).toLowerCase();
    final hasChPlay = home.chPlayProjects.any(
      (item) => p.normalize(item.path).toLowerCase() == target,
    );
    final hasAppStore = home.appStoreProjects.any(
      (item) => p.normalize(item.path).toLowerCase() == target,
    );
    return (hasChPlay: hasChPlay, hasAppStore: hasAppStore);
  }

  Future<void> _pickAndCloneRepo(GitRepoEntry repo) async {
    final parent = await _controller.pickDirectory(
      title: 'Chọn thư mục cha để clone ${repo.name}',
      initialDirectory: _controller.store.defaultSourceRoot,
    );
    if (parent == null || !mounted) return;
    final dest = p.join(parent, repo.repoName);
    await _controller.cloneRepo(repo, destinationDir: dest);
  }

  Future<void> _confirmRemoveRepo(GitRepoEntry repo) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Xoá "${repo.name}" khỏi danh mục?'),
        content: const Text(
          'Thao tác này chỉ xoá repository khỏi danh sách Git Manager trong AMC.\n'
          'Toàn bộ mã nguồn và thư mục trên máy tính của bạn được giữ nguyên.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            key: const Key('git-remove-confirm-btn'),
            style: FilledButton.styleFrom(
              backgroundColor: AppCyberTheme.palette.danger,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Xoá khỏi danh mục'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _controller.removeRepo(repo);
    }
  }

  Future<void> _confirmPush(GitRepoEntry repo, GitRepoStatus status) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Xác nhận Push · ${repo.name}'),
        content: Text(
          'Nhánh nguồn: ${status.branch}\n'
          'Remote đích: ${status.remoteName}/${status.branch}\n'
          'URL: ${status.remoteUrl}\n'
          'Ahead: ${status.ahead} · Behind: ${status.behind}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Huỷ'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).pop(true),
            icon: const Icon(Icons.cloud_upload_outlined, size: 16),
            label: const Text('Push ngay'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _controller.push(remote: status.remoteName, branch: status.branch);
    }
  }

  Future<void> _showCreateBranchDialog(GitRepoStatus status) async {
    final nameCtrl = TextEditingController();
    var checkout = true;
    final created = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Tạo nhánh mới'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tạo từ nhánh hiện tại: ${status.branch}',
                  style: AppCyberTheme.dataTextStyle(
                    size: 11.5,
                    color: AppCyberTheme.textMuted,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Tên nhánh (VD: feat/new-ui)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: checkout,
                  onChanged: (v) => setState(() => checkout = v ?? true),
                  title: const Text('Chuyển sang nhánh mới ngay'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Huỷ'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Tạo nhánh'),
            ),
          ],
        ),
      ),
    );
    final branchName = nameCtrl.text.trim();
    nameCtrl.dispose();
    if (created == true && branchName.isNotEmpty && mounted) {
      await _controller.createBranch(branchName, checkout: checkout);
    }
  }

  Future<void> _confirmDeleteBranch(
    GitRepoStatus status,
    GitBranchInfo branch,
  ) async {
    final palette = AppCyberTheme.palette;
    final isDefault = branch.name == status.defaultBranch;
    var force = false;
    final choice = await showDialog<({bool force})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('Xoá nhánh local "${branch.name}"?'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Thao tác này chỉ xoá nhánh local trên máy, không xoá nhánh trên remote (${status.remoteName}).',
                  style: AppCyberTheme.uiTextStyle(
                    size: 12.2,
                    color: palette.textMuted,
                  ),
                ),
                if (branch.upstream != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Upstream: ${branch.upstream}'
                    '${branch.ahead > 0 ? ' (còn ${branch.ahead} commit chưa push)' : ''}',
                    style: AppCyberTheme.dataTextStyle(
                      size: 11.4,
                      color: branch.ahead > 0
                          ? palette.warning
                          : palette.textMuted,
                    ),
                  ),
                ],
                if (isDefault) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: palette.warning.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: palette.warning.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 16,
                          color: palette.warning,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Đây là nhánh mặc định (${status.defaultBranch}) của repository.',
                            style: AppCyberTheme.uiTextStyle(
                              size: 11.8,
                              color: palette.warning,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                CheckboxListTile(
                  key: const Key('git-delete-branch-force'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: force,
                  onChanged: (v) => setState(() => force = v ?? false),
                  title: const Text(
                    'Xoá cưỡng bức (-D, kể cả khi chưa merge)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(null),
              child: const Text('Huỷ'),
            ),
            FilledButton(
              key: const Key('git-delete-branch-confirm'),
              style: FilledButton.styleFrom(backgroundColor: palette.danger),
              onPressed: () => Navigator.of(context).pop((force: force)),
              child: Text(force ? 'Xoá cưỡng bức (-D)' : 'Xoá nhánh'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;

    final outcome = await _controller.deleteBranch(
      branch.name,
      force: choice.force,
    );
    if (!mounted || outcome.succeeded || choice.force || !outcome.branchNotMerged) {
      return;
    }

    final confirmForce = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Nhánh "${branch.name}" chưa được merge'),
        content: Text(
          'Nhánh local "${branch.name}" có commit chưa được merge vào nhánh hiện tại (${status.branch}).\n\n'
          'Bạn có chắc chắn muốn xoá cưỡng bức (git branch -D) không?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            key: const Key('git-delete-branch-force-confirm'),
            style: FilledButton.styleFrom(backgroundColor: palette.danger),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Xoá cưỡng bức (-D)'),
          ),
        ],
      ),
    );
    if (confirmForce == true && mounted) {
      await _controller.deleteBranch(branch.name, force: true);
    }
  }

  Future<void> _showMergeDialog(GitRepoStatus status) async {
    final others = status.branches
        .where((b) => b.name != status.branch)
        .map((b) => b.name)
        .toList();
    if (others.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Không có nhánh khác để merge.')),
      );
      return;
    }
    var source = others.first;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Xác nhận Merge'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Nhánh đích (hiện tại): ${status.branch}',
                  style: AppCyberTheme.dataTextStyle(
                    size: 12,
                    color: AppCyberTheme.palette.accent,
                    weight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: source,
                  decoration: const InputDecoration(
                    labelText: 'Nhánh nguồn cần merge vào',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final b in others)
                      DropdownMenuItem(value: b, child: Text(b)),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => source = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Huỷ'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Merge'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted) {
      await _controller.mergeBranch(source);
    }
  }

  Future<void> _showStashPushDialog() async {
    final msgCtrl = TextEditingController();
    var includeUntracked = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Tạo Stash mới'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: msgCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Ghi chú stash (tuỳ chọn)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: includeUntracked,
                  onChanged: (v) =>
                      setState(() => includeUntracked = v ?? false),
                  title: const Text('Gồm cả file chưa theo dõi (untracked)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Huỷ'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Stash'),
            ),
          ],
        ),
      ),
    );
    final msg = msgCtrl.text.trim();
    msgCtrl.dispose();
    if (ok == true && mounted) {
      await _controller.stashPush(
        message: msg.isEmpty ? null : msg,
        includeUntracked: includeUntracked,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final palette = AppCyberTheme.palette;
    final isBasic = palette.isProBasic;
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final filtered = _controller.filteredEntries;
        final selected = _controller.selectedRepo;
        final status = _controller.selectedStatus;

        return Scaffold(
          key: const Key('git-manager-view'),
          backgroundColor: isBasic ? palette.base : Colors.transparent,
          appBar: AppBar(
            toolbarHeight: isBasic ? 44 : null,
            backgroundColor: isBasic ? palette.base : null,
            shape: isBasic
                ? Border(bottom: BorderSide(color: palette.line, width: 1))
                : null,
            automaticallyImplyLeading: !widget.embedded,
            title: Row(
              children: [
                if (!isBasic) ...[
                  Icon(
                    Icons.account_tree_outlined,
                    size: 19,
                    color: palette.accent,
                  ),
                  const SizedBox(width: 8),
                ],
                Text(
                  tr('tools.git_manager_title'),
                  style: isBasic
                      ? AppCyberTheme.uiTextStyle(
                          size: 14,
                          weight: FontWeight.w700,
                          color: palette.textPrimary,
                        )
                      : null,
                ),
                const SizedBox(width: 10),
                if (isBasic)
                  Text(
                    '${_controller.entries.length} · ${_controller.linkedCount} local',
                    style: AppCyberTheme.dataTextStyle(
                      size: 11.2,
                      color: palette.textMuted,
                    ),
                  )
                else
                  _MetaBadge(
                    label:
                        '${_controller.entries.length} repo · ${_controller.linkedCount} local',
                    color: palette.accent,
                  ),
                if (isMacStoreBuild && !isBasic) ...[
                  const SizedBox(width: 6),
                  _MetaBadge(label: 'Store libgit2', color: palette.info),
                ],
              ],
            ),
            actions: [
              FilledButton.tonalIcon(
                key: const Key('git-add-repo-btn'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: _controller.isBusy
                    ? null
                    : () => unawaited(
                        showAddRepoDialog(context, controller: _controller),
                      ),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Thêm repo'),
              ),
              const SizedBox(width: 4),
              TextButton.icon(
                key: const Key('git-github-auth-btn'),
                onPressed: () => showGitHubAuthDialog(
                  context,
                  controller: _controller,
                ),
                icon: Icon(
                  _controller.githubAccount.authenticated
                      ? Icons.verified_user_outlined
                      : Icons.vpn_key_outlined,
                  size: 15,
                  color: _controller.githubAccount.authenticated
                      ? palette.success
                      : palette.textMuted,
                ),
                label: Text(
                  _controller.githubAccount.authenticated
                      ? '@${_controller.githubAccount.login}'
                      : (isBasic ? 'Auth' : 'GitHub Auth'),
                ),
              ),
              IconButton(
                key: const Key('git-reimport-21-btn'),
                tooltip: 'Đồng bộ / nhập lại 21 repo mẫu',
                onPressed: _controller.isBusy
                    ? null
                    : _controller.reimportDefaultCatalog,
                icon: Icon(Icons.sync_outlined, size: isBasic ? 17 : 19),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: Column(
            children: [
              if (_controller.isBusy || _controller.isInspecting)
                const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final listWidth = isBasic
                        ? (constraints.maxWidth * 0.25).clamp(220.0, 276.0)
                        : (constraints.maxWidth * 0.31).clamp(280.0, 380.0);
                    return Row(
                      children: [
                        SizedBox(
                          width: listWidth,
                          child: _buildCatalogSidebar(context, filtered),
                        ),
                        VerticalDivider(width: 1, color: palette.line),
                        Expanded(
                          child: selected == null
                              ? Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        _controller.entries.isEmpty
                                            ? 'Chưa có repository nào trong danh mục.'
                                            : isBasic
                                            ? 'Chọn repo'
                                            : 'Chọn một repository bên trái để bắt đầu.',
                                        style: AppCyberTheme.uiTextStyle(
                                          size: 13,
                                          color: palette.textMuted,
                                        ),
                                      ),
                                      if (_controller.entries.isEmpty) ...[
                                        const SizedBox(height: 12),
                                        Wrap(
                                          spacing: 8,
                                          children: [
                                            FilledButton.icon(
                                              onPressed: () => unawaited(
                                                showAddRepoDialog(
                                                  context,
                                                  controller: _controller,
                                                ),
                                              ),
                                              icon: const Icon(
                                                Icons.add,
                                                size: 16,
                                              ),
                                              label: const Text('Thêm repo'),
                                            ),
                                            OutlinedButton.icon(
                                              onPressed: _controller
                                                  .reimportDefaultCatalog,
                                              icon: const Icon(
                                                Icons.sync_outlined,
                                                size: 16,
                                              ),
                                              label: const Text(
                                                'Nhập lại 21 repo mẫu',
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                )
                              : _buildRepoWorkspace(context, selected, status),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCatalogSidebar(
    BuildContext context,
    List<GitRepoEntry> filtered,
  ) {
    final palette = AppCyberTheme.palette;
    final isBasic = palette.isProBasic;
    final hasActiveFilters =
        _controller.onlyDeployed ||
        _controller.maintenanceFilter != null ||
        _controller.groupFilter != null ||
        _controller.localFilter != GitLocalFilter.all;

    return Container(
      color: isBasic ? palette.panel : palette.panel.withValues(alpha: 0.45),
      child: Column(
        children: [
          Padding(
            padding: isBasic
                ? const EdgeInsets.fromLTRB(10, 8, 10, 8)
                : const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('git-catalog-search'),
                        controller: _searchController,
                        onChanged: _controller.setSearchQuery,
                        style: isBasic
                            ? AppCyberTheme.uiTextStyle(size: 12.2)
                            : null,
                        decoration: InputDecoration(
                          hintText: isBasic
                              ? 'Tìm repo…'
                              : 'Tìm repo, owner, đường dẫn…',
                          prefixIcon: const Icon(Icons.search, size: 17),
                          suffixIcon: _controller.searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close, size: 15),
                                  onPressed: () {
                                    _searchController.clear();
                                    _controller.setSearchQuery('');
                                  },
                                )
                              : null,
                          isDense: true,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    if (isBasic) ...[
                      const SizedBox(width: 6),
                      Tooltip(
                        message: 'Bộ lọc',
                        child: InkWell(
                          key: const Key('git-pro-basic-filter-toggle'),
                          borderRadius: BorderRadius.circular(6),
                          onTap: () => setState(
                            () =>
                                _proBasicFiltersOpen = !_proBasicFiltersOpen,
                          ),
                          child: Container(
                            width: 32,
                            height: 32,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _proBasicFiltersOpen || hasActiveFilters
                                  ? palette.surfaceHighest
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: hasActiveFilters
                                    ? palette.accent
                                    : palette.line,
                              ),
                            ),
                            child: Icon(
                              Icons.filter_list_rounded,
                              size: 16,
                              color: hasActiveFilters
                                  ? palette.textPrimary
                                  : palette.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (!isBasic || _proBasicFiltersOpen) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      FilterChip(
                        key: const Key('git-filter-deployed'),
                        label: Text(
                          'Đã triển khai (${_controller.deployedCount})',
                        ),
                        selected: _controller.onlyDeployed,
                        visualDensity: VisualDensity.compact,
                        onSelected: _controller.setOnlyDeployed,
                      ),
                      for (final m in GitMaintenanceStatus.values)
                        if (m != GitMaintenanceStatus.unknown)
                          ChoiceChip(
                            key: Key('git-filter-maint-${m.id}'),
                            label: Text(m.label),
                            selected: _controller.maintenanceFilter == m,
                            visualDensity: VisualDensity.compact,
                            onSelected: (sel) =>
                                _controller.setMaintenanceFilter(
                                  sel ? m : null,
                                ),
                          ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _CompactDropdownField<GitRepoGroup?>(
                          key: const Key('git-filter-group'),
                          value: _controller.groupFilter,
                          items: [
                            (null, 'Mọi nhóm'),
                            for (final g in GitRepoGroup.values) (g, g.label),
                          ],
                          onChanged: _controller.setGroupFilter,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _CompactDropdownField<GitLocalFilter>(
                          key: const Key('git-filter-local'),
                          value: _controller.localFilter,
                          items: const [
                            (GitLocalFilter.all, 'Tất cả nguồn'),
                            (GitLocalFilter.linked, 'Có local'),
                            (GitLocalFilter.missing, 'Chưa có local'),
                          ],
                          onChanged: (v) {
                            if (v != null) _controller.setLocalFilter(v);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Divider(height: 1, color: palette.line),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          isBasic
                              ? 'Không khớp'
                              : 'Không có repo nào khớp bộ lọc.',
                          style: AppCyberTheme.uiTextStyle(
                            size: 12.5,
                            color: palette.textMuted,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () {
                            _searchController.clear();
                            _controller.clearFilters();
                          },
                          child: const Text('Xoá bộ lọc'),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    key: const Key('git-catalog-list'),
                    padding: isBasic ? EdgeInsets.zero : const EdgeInsets.all(8),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => isBasic
                        ? Divider(height: 1, color: palette.line)
                        : const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final entry = filtered[index];
                      final active = entry.key == _controller.selectedKey;
                      final st = _controller.statusByKey[entry.key];
                      return _RepoCatalogCard(
                        entry: entry,
                        selected: active,
                        branchName: st?.branch,
                        dirtyCount: st?.files.length ?? 0,
                        onTap: () => unawaited(_controller.selectRepo(entry.key)),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildRepoWorkspace(
    BuildContext context,
    GitRepoEntry repo,
    GitRepoStatus? status,
  ) {
    final palette = AppCyberTheme.palette;
    if (palette.isProBasic) {
      return _buildProBasicRepoWorkspace(context, repo, status);
    }
    final storeStatus = _releaseStoreStatusFor(repo);
    final hasReleaseController = Get.isRegistered<HomeController>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Repo header + status dropdowns + quick launchers
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: palette.panelStrong.withValues(alpha: 0.72),
            border: Border(bottom: BorderSide(color: palette.line)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              repo.name,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            _MetaBadge(
                              label: repo.group.label,
                              color: palette.accent,
                            ),
                            if (repo.isDeployed)
                              _MetaBadge(
                                label: 'Đã triển khai',
                                color: palette.success,
                              ),
                            if (storeStatus.hasChPlay)
                              _MetaBadge(
                                label: 'CH Play',
                                color: palette.success,
                              ),
                            if (storeStatus.hasAppStore)
                              _MetaBadge(
                                label: 'App Store',
                                color: palette.info,
                              ),
                            if (status != null && status.branch.isNotEmpty)
                              _MetaBadge(
                                label:
                                    '${status.branch}${status.ahead > 0 ? ' ↑${status.ahead}' : ''}${status.behind > 0 ? ' ↓${status.behind}' : ''}',
                                color: palette.info,
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${repo.identity?.fullName ?? (repo.hasRemoteUrl ? repo.remoteUrl : 'Local repo (chưa có remote)')}'
                          '${repo.hasLocalPath ? '  ·  ${repo.localPath}' : '  ·  Chưa liên kết thư mục local'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppCyberTheme.dataTextStyle(
                            size: 11.4,
                            color: palette.textMuted,
                          ),
                        ),
                        if (repo.notes.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            repo.notes,
                            style: AppCyberTheme.uiTextStyle(
                              size: 11.5,
                              color: palette.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Maintenance & Deployment selectors
                  SizedBox(
                    width: 174,
                    child: _CompactDropdownField<GitMaintenanceStatus>(
                      key: const Key('git-repo-maintenance-dropdown'),
                      label: 'Bảo trì',
                      value: repo.maintenanceStatus,
                      items: [
                        for (final m in GitMaintenanceStatus.values)
                          (m, m.label),
                      ],
                      onChanged: _controller.isBusy
                          ? null
                          : (next) {
                              if (next != null &&
                                  next != repo.maintenanceStatus) {
                                unawaited(_handleMaintenanceChange(repo, next));
                              }
                            },
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 174,
                    child: _CompactDropdownField<GitDeploymentStatus>(
                      key: const Key('git-repo-deployment-dropdown'),
                      label: 'Triển khai',
                      value: repo.deploymentStatus,
                      items: [
                        for (final d in GitDeploymentStatus.values)
                          (d, d.label),
                      ],
                      onChanged: _controller.isBusy
                          ? null
                          : (next) {
                              if (next != null &&
                                  next != repo.deploymentStatus) {
                                unawaited(
                                  _controller.updateDeploymentStatus(repo, next),
                                );
                              }
                            },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (repo.hasWebUrl)
                    OutlinedButton.icon(
                      onPressed: () =>
                          unawaited(_controller.openOnGitHub(repo)),
                      icon: const Icon(Icons.open_in_new, size: 15),
                      label: const Text('GitHub'),
                    ),
                  if (repo.hasLocalPath) ...[
                    if (hasReleaseController)
                      Tooltip(
                        message:
                            'Nạp repo vào dự án Release và mở trình thiết lập store (Keystore CH Play & P8 App Store)',
                        child: FilledButton.tonalIcon(
                          key: const Key('git-link-to-release-btn'),
                          onPressed: _controller.isBusy
                              ? null
                              : () => unawaited(
                                  _linkRepoToReleaseAndSetupStores(repo),
                                ),
                          icon: const Icon(
                            Icons.rocket_launch_outlined,
                            size: 16,
                          ),
                          label: Text(
                            storeStatus.hasChPlay || storeStatus.hasAppStore
                                ? 'Mở & Setup Store'
                                : 'Link vào Release',
                          ),
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: () =>
                          unawaited(_controller.openInFinder(repo.localPath!)),
                      icon: const Icon(Icons.folder_open_outlined, size: 15),
                      label: const Text('Finder'),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Mở trong IDE',
                      onSelected: (ide) => unawaited(
                        _controller.openInIde(repo.localPath!, ide: ide),
                      ),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'code', child: Text('VS Code')),
                        PopupMenuItem(value: 'cursor', child: Text('Cursor')),
                        PopupMenuItem(
                          value: 'android_studio',
                          child: Text('Android Studio'),
                        ),
                      ],
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: palette.line),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.code_outlined, size: 15),
                            SizedBox(width: 6),
                            Text('Mở IDE'),
                          ],
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('git-pause-cleanup-btn'),
                      onPressed: _controller.isBusy
                          ? null
                          : () => unawaited(_openCleanupPreview(repo)),
                      icon: const Icon(
                        Icons.cleaning_services_outlined,
                        size: 15,
                      ),
                      label: const Text('Dọn dung lượng'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => unawaited(_pickAndLinkRepo(repo)),
                      icon: const Icon(Icons.link_outlined, size: 15),
                      label: const Text('Đổi thư mục'),
                    ),
                  ] else ...[
                    FilledButton.icon(
                      key: const Key('git-link-folder-btn'),
                      onPressed: () => unawaited(_pickAndLinkRepo(repo)),
                      icon: const Icon(Icons.folder_outlined, size: 16),
                      label: const Text('Liên kết thư mục'),
                    ),
                    if (repo.hasRemoteUrl)
                      FilledButton.tonalIcon(
                        key: const Key('git-clone-btn'),
                        onPressed: _controller.isBusy
                            ? null
                            : () => unawaited(_pickAndCloneRepo(repo)),
                        icon: const Icon(Icons.download_outlined, size: 16),
                        label: const Text('Clone repo'),
                      ),
                    if (hasReleaseController)
                      Tooltip(
                        message:
                            'Chọn thư mục repo trên máy rồi tự động nạp vào Release & mở trình thiết lập store',
                        child: OutlinedButton.icon(
                          key: const Key('git-link-to-release-btn'),
                          onPressed: _controller.isBusy
                              ? null
                              : () => unawaited(
                                  _linkRepoToReleaseAndSetupStores(repo),
                                ),
                          icon: const Icon(
                            Icons.rocket_launch_outlined,
                            size: 15,
                          ),
                          label: const Text('Link vào Release'),
                        ),
                      ),
                  ],
                  if (_controller.githubAccount.authenticated &&
                      repo.identity != null)
                    OutlinedButton.icon(
                      onPressed: () =>
                          unawaited(_controller.checkSelectedRepoGitHubAccess()),
                      icon: const Icon(Icons.shield_outlined, size: 15),
                      label: Text(_accessLabel(repo.key)),
                    ),
                  PopupMenuButton<String>(
                    key: const Key('git-repo-more-menu'),
                    tooltip: 'Tuỳ chọn repo',
                    enabled: !_controller.isBusy,
                    onSelected: (action) {
                      if (action == 'edit') {
                        unawaited(
                          showEditRepoDialog(
                            context,
                            controller: _controller,
                            repo: repo,
                          ),
                        );
                      } else if (action == 'unlink') {
                        unawaited(_controller.unlinkLocalFolder(repo));
                      } else if (action == 'remove') {
                        unawaited(_confirmRemoveRepo(repo));
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'edit',
                        child: Row(
                          children: [
                            Icon(Icons.edit_outlined, size: 16),
                            SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'Sửa thông tin repo',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (repo.hasLocalPath)
                        const PopupMenuItem(
                          value: 'unlink',
                          child: Row(
                            children: [
                              Icon(Icons.link_off_outlined, size: 16),
                              SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'Gỡ liên kết thư mục local',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      PopupMenuItem(
                        value: 'remove',
                        child: Row(
                          children: [
                            Icon(
                              Icons.delete_outline,
                              size: 16,
                              color: palette.danger,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'Xoá khỏi danh mục',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: palette.danger),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: palette.line),
                      ),
                      child: Icon(
                        Icons.more_horiz,
                        size: 17,
                        color: palette.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
              if (_controller.statusBanner.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _controller.statusBanner,
                  style: AppCyberTheme.uiTextStyle(
                    size: 12,
                    color: palette.success,
                  ),
                ),
              ],
              if (_controller.errorBanner.isNotEmpty) ...[
                const SizedBox(height: 8),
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
                      Icon(
                        Icons.error_outline,
                        size: 16,
                        color: palette.danger,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _controller.errorBanner,
                          style: AppCyberTheme.uiTextStyle(
                            size: 12,
                            color: palette.danger,
                          ),
                        ),
                      ),
                      if (_controller.needsBookmarkReselect)
                        TextButton(
                          onPressed: () => unawaited(
                            _controller.worktreeMetadataPath != null
                                ? _controller.pickDirectory(
                                    title: 'Cấp quyền metadata worktree',
                                    initialDirectory:
                                        _controller.worktreeMetadataPath,
                                  )
                                : _pickAndLinkRepo(repo),
                          ),
                          child: const Text('Chọn lại thư mục'),
                        ),
                    ],
                  ),
                ),
              ],
              if (_controller.resumeRestoreCommands.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: palette.info.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: palette.info.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.terminal, size: 15, color: palette.info),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Khôi phục dependencies: ${_controller.resumeRestoreCommands.join(' && ')}',
                          style: AppCyberTheme.dataTextStyle(
                            size: 11.5,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Sao chép',
                        icon: const Icon(Icons.copy_outlined, size: 15),
                        onPressed: () => Clipboard.setData(
                          ClipboardData(
                            text: _controller.resumeRestoreCommands.join(' && '),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!repo.hasLocalPath)
          Expanded(child: _buildUnlinkedState(context, repo))
        else if (status == null)
          Expanded(
            child: Center(
              child: _controller.isInspecting
                  ? const CircularProgressIndicator()
                  : FilledButton.tonalIcon(
                      onPressed: _controller.refreshSelectedRepo,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Đọc trạng thái Git'),
                    ),
            ),
          )
        else ...[
          // Git operations toolbar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.line)),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _controller.isBusy ? null : _controller.fetch,
                  icon: const Icon(Icons.sync_outlined, size: 15),
                  label: const Text('Fetch'),
                ),
                OutlinedButton.icon(
                  onPressed: _controller.isBusy ? null : _controller.pull,
                  icon: const Icon(Icons.call_received_outlined, size: 15),
                  label: const Text('Pull'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _controller.isBusy
                      ? null
                      : () => unawaited(_confirmPush(repo, status)),
                  icon: const Icon(Icons.cloud_upload_outlined, size: 15),
                  label: Text(
                    status.ahead > 0 ? 'Push (${status.ahead})' : 'Push',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _controller.isBusy
                      ? null
                      : () => unawaited(_showCreateBranchDialog(status)),
                  icon: const Icon(Icons.add_road_outlined, size: 15),
                  label: const Text('Tạo nhánh'),
                ),
                OutlinedButton.icon(
                  onPressed: _controller.isBusy
                      ? null
                      : () => unawaited(_showMergeDialog(status)),
                  icon: const Icon(Icons.merge_outlined, size: 15),
                  label: const Text('Merge'),
                ),
                if (status.isMergeInProgress)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.danger,
                    ),
                    onPressed: _controller.isBusy
                        ? null
                        : _controller.abortMerge,
                    icon: const Icon(Icons.cancel_outlined, size: 15),
                    label: const Text('Huỷ merge'),
                  ),
                Tooltip(
                  message: repo.identity == null
                      ? 'Cần cấu hình URL remote GitHub để tạo Pull Request'
                      : '',
                  child: FilledButton.icon(
                    key: const Key('git-create-pr-btn'),
                    onPressed: _controller.isBusy || repo.identity == null
                        ? null
                        : () => showCreatePrDialog(
                            context,
                            controller: _controller,
                            repo: repo,
                            status: status,
                          ),
                    icon: const Icon(Icons.call_merge_outlined, size: 15),
                    label: const Text('Tạo PR'),
                  ),
                ),
                IconButton(
                  tooltip: 'Làm mới trạng thái Git',
                  onPressed: _controller.isBusy
                      ? null
                      : _controller.refreshSelectedRepo,
                  icon: const Icon(Icons.refresh, size: 18),
                ),
              ],
            ),
          ),
          TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Thay đổi & Diff (${status.files.length})'),
              Tab(
                text:
                    'Nhánh (${status.localBranches.length}) & Stash (${status.stashes.length})',
              ),
              Tab(text: 'Commit gần nhất (${status.recentCommits.length})'),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildChangesAndDiffTab(context, status),
                _buildBranchesAndStashTab(context, status),
                _buildCommitsTab(context, status),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildProBasicRepoWorkspace(
    BuildContext context,
    GitRepoEntry repo,
    GitRepoStatus? status,
  ) {
    final palette = AppCyberTheme.palette;
    return Column(
      key: const Key('git-pro-basic-workspace'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Single consolidated ultra-minimal action header
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: palette.base,
            border: Border(bottom: BorderSide(color: palette.line)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            repo.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppCyberTheme.uiTextStyle(
                              size: 14.5,
                              weight: FontWeight.w700,
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                        if (status != null && status.branch.isNotEmpty) ...[
                          const SizedBox(width: 10),
                          Text(
                            '${status.branch}'
                            '${status.ahead > 0 ? ' ↑${status.ahead}' : ''}'
                            '${status.behind > 0 ? ' ↓${status.behind}' : ''}',
                            style: AppCyberTheme.dataTextStyle(
                              size: 11.8,
                              color: palette.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (repo.hasLocalPath && status != null) ...[
                    OutlinedButton(
                      onPressed: _controller.isBusy ? null : _controller.pull,
                      child: const Text('Pull'),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(
                      onPressed: _controller.isBusy
                          ? null
                          : () => unawaited(_confirmPush(repo, status)),
                      child: Text(
                        status.ahead > 0 ? 'Push (${status.ahead})' : 'Push',
                      ),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton(
                      key: const Key('git-create-pr-btn'),
                      onPressed: _controller.isBusy
                          ? null
                          : () => showCreatePrDialog(
                              context,
                              controller: _controller,
                              repo: repo,
                              status: status,
                            ),
                      child: const Text('PR'),
                    ),
                    if (status.isMergeInProgress) ...[
                      const SizedBox(width: 6),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: palette.danger,
                          side: BorderSide(color: palette.danger),
                        ),
                        onPressed: _controller.isBusy
                            ? null
                            : _controller.abortMerge,
                        child: const Text('Huỷ merge'),
                      ),
                    ],
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Làm mới',
                      onPressed: _controller.isBusy
                          ? null
                          : _controller.refreshSelectedRepo,
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                    ),
                  ] else if (!repo.hasLocalPath) ...[
                    FilledButton(
                      key: const Key('git-link-folder-btn'),
                      onPressed: () => unawaited(_pickAndLinkRepo(repo)),
                      child: const Text('Liên kết'),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton(
                      key: const Key('git-clone-btn'),
                      onPressed: _controller.isBusy
                          ? null
                          : () => unawaited(_pickAndCloneRepo(repo)),
                      child: const Text('Clone'),
                    ),
                  ],
                  // Secondary actions tucked cleanly into overflow menu
                  PopupMenuButton<String>(
                    key: const Key('git-pro-basic-more-menu'),
                    tooltip: 'Thêm',
                    enabled: !_controller.isBusy,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 18,
                      color: palette.textMuted,
                    ),
                    onSelected: (value) {
                      switch (value) {
                        case 'fetch':
                          unawaited(_controller.fetch());
                        case 'branch':
                          if (status != null) {
                            unawaited(_showCreateBranchDialog(status));
                          }
                        case 'merge':
                          if (status != null) {
                            unawaited(_showMergeDialog(status));
                          }
                        case 'github':
                          unawaited(_controller.openOnGitHub(repo));
                        case 'finder':
                          if (repo.hasLocalPath) {
                            unawaited(
                              _controller.openInFinder(repo.localPath!),
                            );
                          }
                        case 'code':
                        case 'cursor':
                        case 'android_studio':
                          if (repo.hasLocalPath) {
                            unawaited(
                              _controller.openInIde(
                                repo.localPath!,
                                ide: value,
                              ),
                            );
                          }
                        case 'cleanup':
                          unawaited(_openCleanupPreview(repo));
                        case 'relink':
                          unawaited(_pickAndLinkRepo(repo));
                        case 'release':
                          unawaited(_linkRepoToReleaseAndSetupStores(repo));
                        case 'edit':
                          unawaited(
                            showEditRepoDialog(
                              context,
                              controller: _controller,
                              repo: repo,
                            ),
                          );
                        case 'unlink':
                          unawaited(_controller.unlinkLocalFolder(repo));
                        case 'remove':
                          unawaited(_confirmRemoveRepo(repo));
                        case 'access':
                          unawaited(
                            _controller.checkSelectedRepoGitHubAccess(),
                          );
                        default:
                          if (value.startsWith('maint:')) {
                            final id = value.substring(6);
                            final next = GitMaintenanceStatus.values.firstWhere(
                              (m) => m.id == id,
                              orElse: () => repo.maintenanceStatus,
                            );
                            if (next != repo.maintenanceStatus) {
                              unawaited(_handleMaintenanceChange(repo, next));
                            }
                          } else if (value.startsWith('deploy:')) {
                            final id = value.substring(7);
                            final next = GitDeploymentStatus.values.firstWhere(
                              (d) => d.id == id,
                              orElse: () => repo.deploymentStatus,
                            );
                            if (next != repo.deploymentStatus) {
                              unawaited(
                                _controller.updateDeploymentStatus(repo, next),
                              );
                            }
                          }
                      }
                    },
                    itemBuilder: (_) => <PopupMenuEntry<String>>[
                      if (repo.hasLocalPath && status != null) ...[
                        const PopupMenuItem(
                          value: 'fetch',
                          child: Text('Fetch'),
                        ),
                        const PopupMenuItem(
                          value: 'branch',
                          child: Text('Tạo nhánh'),
                        ),
                        const PopupMenuItem(
                          value: 'merge',
                          child: Text('Merge'),
                        ),
                        const PopupMenuDivider(height: 8),
                      ],
                      const PopupMenuItem(
                        value: 'github',
                        child: Text('GitHub'),
                      ),
                      if (repo.hasLocalPath) ...[
                        const PopupMenuItem(
                          value: 'finder',
                          child: Text('Finder'),
                        ),
                        const PopupMenuItem(
                          value: 'code',
                          child: Text('VS Code'),
                        ),
                        const PopupMenuItem(
                          value: 'cursor',
                          child: Text('Cursor'),
                        ),
                        const PopupMenuItem(
                          value: 'android_studio',
                          child: Text('Android Studio'),
                        ),
                        const PopupMenuDivider(height: 8),
                        const PopupMenuItem(
                          value: 'cleanup',
                          child: Text('Dọn dung lượng'),
                        ),
                        const PopupMenuItem(
                          value: 'relink',
                          child: Text('Đổi thư mục'),
                        ),
                      ],
                      if (_controller.githubAccount.authenticated)
                        PopupMenuItem(
                          value: 'access',
                          child: Text(_accessLabel(repo.key)),
                        ),
                      const PopupMenuDivider(height: 8),
                      if (Get.isRegistered<HomeController>())
                        const PopupMenuItem(
                          value: 'release',
                          child: Text('Link vào Release'),
                        ),
                      const PopupMenuItem(
                        value: 'edit',
                        child: Text('Sửa thông tin repo'),
                      ),
                      if (repo.hasLocalPath)
                        const PopupMenuItem(
                          value: 'unlink',
                          child: Text('Gỡ liên kết thư mục local'),
                        ),
                      const PopupMenuItem(
                        value: 'remove',
                        child: Text('Xoá khỏi danh mục'),
                      ),
                      const PopupMenuDivider(height: 8),
                      for (final m in GitMaintenanceStatus.values)
                        PopupMenuItem(
                          value: 'maint:${m.id}',
                          child: Text(
                            '${repo.maintenanceStatus == m ? '✓ ' : ''}Bảo trì: ${m.label}',
                          ),
                        ),
                      const PopupMenuDivider(height: 8),
                      for (final d in GitDeploymentStatus.values)
                        PopupMenuItem(
                          value: 'deploy:${d.id}',
                          child: Text(
                            '${repo.deploymentStatus == d ? '✓ ' : ''}Triển khai: ${d.label}',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              if (_controller.statusBanner.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  _controller.statusBanner,
                  style: AppCyberTheme.uiTextStyle(
                    size: 11.5,
                    color: palette.success,
                  ),
                ),
              ],
              if (_controller.errorBanner.isNotEmpty) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _controller.errorBanner,
                        style: AppCyberTheme.uiTextStyle(
                          size: 11.5,
                          color: palette.danger,
                        ),
                      ),
                    ),
                    if (_controller.needsBookmarkReselect)
                      TextButton(
                        onPressed: () => unawaited(
                          _controller.worktreeMetadataPath != null
                              ? _controller.pickDirectory(
                                  title: 'Cấp quyền metadata worktree',
                                  initialDirectory:
                                      _controller.worktreeMetadataPath,
                                )
                              : _pickAndLinkRepo(repo),
                        ),
                        child: const Text('Chọn lại'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (!repo.hasLocalPath)
          Expanded(child: _buildUnlinkedState(context, repo))
        else if (status == null)
          Expanded(
            child: Center(
              child: _controller.isInspecting
                  ? const CircularProgressIndicator()
                  : OutlinedButton(
                      onPressed: _controller.refreshSelectedRepo,
                      child: const Text('Đọc Git'),
                    ),
            ),
          )
        else ...[
          TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Diff (${status.files.length})'),
              Tab(
                text:
                    'Branch (${status.localBranches.length}) · Stash (${status.stashes.length})',
              ),
              Tab(text: 'Log (${status.recentCommits.length})'),
            ],
          ),
          Divider(height: 1, color: palette.line),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildChangesAndDiffTab(context, status),
                _buildBranchesAndStashTab(context, status),
                _buildCommitsTab(context, status),
              ],
            ),
          ),
        ],
      ],
    );
  }

  String _accessLabel(String repoKey) {
    final access = _controller.repoAccessByKey[repoKey];
    if (access == null) return 'Kiểm tra quyền GitHub';
    if (!access.accessible) return 'Không có quyền';
    return access.canPush ? 'Quyền Push OK' : 'Chỉ đọc GitHub';
  }

  Widget _buildUnlinkedState(BuildContext context, GitRepoEntry repo) {
    final palette = AppCyberTheme.palette;
    final suggested = _controller.store.suggestedAbsolutePath(repo);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.folder_off_outlined,
                  size: 40,
                  color: palette.textMuted,
                ),
                const SizedBox(height: 12),
                Text(
                  'Chưa có thư mục local cho ${repo.name}',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  !repo.hasRemoteUrl
                      ? 'Chọn thư mục Git sẵn có trên máy để liên kết.'
                      : (suggested != null
                            ? 'Gợi ý: $suggested\nChọn thư mục sẵn có hoặc clone mới từ GitHub.'
                            : 'Repo chưa được tìm thấy trong ~/Work/source. Bạn có thể liên kết thư mục sẵn có hoặc clone mới.'),
                  textAlign: TextAlign.center,
                  style: AppCyberTheme.uiTextStyle(
                    size: 12.2,
                    color: palette.textMuted,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: () => unawaited(_pickAndLinkRepo(repo)),
                      icon: const Icon(Icons.folder_outlined, size: 16),
                      label: const Text('Liên kết thư mục sẵn có'),
                    ),
                    if (repo.hasRemoteUrl)
                      FilledButton.tonalIcon(
                        onPressed: _controller.isBusy
                            ? null
                            : () => unawaited(_pickAndCloneRepo(repo)),
                        icon: const Icon(Icons.download_outlined, size: 16),
                        label: const Text('Clone từ GitHub'),
                      ),
                    if (repo.hasWebUrl)
                      OutlinedButton.icon(
                        onPressed: () =>
                            unawaited(_controller.openOnGitHub(repo)),
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: const Text('Mở GitHub'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChangesAndDiffTab(BuildContext context, GitRepoStatus status) {
    final palette = AppCyberTheme.palette;
    return Row(
      children: [
        SizedBox(
          width: 310,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                child: SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    runSpacing: 2,
                    children: [
                      Text(
                        'Staged: ${status.stagedCount} · Unstaged: ${status.unstagedCount}',
                        style: AppCyberTheme.dataTextStyle(
                          size: 11,
                          color: palette.textMuted,
                          weight: FontWeight.w700,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              minimumSize: Size.zero,
                            ),
                            onPressed:
                                _controller.isBusy || status.files.isEmpty
                                ? null
                                : _controller.stageAll,
                            child: const Text('Stage all'),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              minimumSize: Size.zero,
                            ),
                            onPressed:
                                _controller.isBusy || status.stagedCount == 0
                                ? null
                                : _controller.unstageAll,
                            child: const Text('Unstage'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: palette.line),
              Expanded(
                child: status.files.isEmpty
                    ? Center(
                        child: Text(
                          'Working tree sạch (không có file thay đổi).',
                          style: AppCyberTheme.uiTextStyle(
                            size: 12,
                            color: palette.textMuted,
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(6),
                        itemCount: status.files.length,
                        itemBuilder: (context, index) {
                          final file = status.files[index];
                          final selected =
                              file.path == _controller.selectedFilePath;
                          return Material(
                            color: selected
                                ? palette.accent.withValues(alpha: 0.14)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(7),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(7),
                              onTap: () => unawaited(_controller.selectFile(file)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: (file.isConflicted
                                                ? palette.danger
                                                : file.isStaged
                                                ? palette.success
                                                : palette.warning)
                                            .withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        file.shortBadge,
                                        style: AppCyberTheme.dataTextStyle(
                                          size: 10,
                                          color: file.isConflicted
                                              ? palette.danger
                                              : file.isStaged
                                              ? palette.success
                                              : palette.warning,
                                          weight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        file.path,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppCyberTheme.dataTextStyle(
                                          size: 11.5,
                                          color: palette.textPrimary,
                                        ),
                                      ),
                                    ),
                                    if (file.isUnstaged)
                                      IconButton(
                                        tooltip: 'Stage file',
                                        visualDensity: VisualDensity.compact,
                                        iconSize: 16,
                                        icon: const Icon(Icons.add),
                                        onPressed: _controller.isBusy
                                            ? null
                                            : () => unawaited(
                                                _controller.stageFiles([
                                                  file.path,
                                                ]),
                                              ),
                                      ),
                                    if (file.isStaged)
                                      IconButton(
                                        tooltip: 'Unstage file',
                                        visualDensity: VisualDensity.compact,
                                        iconSize: 16,
                                        icon: const Icon(Icons.remove),
                                        onPressed: _controller.isBusy
                                            ? null
                                            : () => unawaited(
                                                _controller.unstageFiles([
                                                  file.path,
                                                ]),
                                              ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
              Divider(height: 1, color: palette.line),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: const Key('git-commit-message'),
                      controller: _commitController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        hintText: 'Nội dung commit (chỉ commit phần đã stage)…',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            key: const Key('git-commit-btn'),
                            onPressed:
                                _controller.isBusy || status.stagedCount == 0
                                ? null
                                : () async {
                                    final out = await _controller.commitStaged(
                                      _commitController.text,
                                    );
                                    if (out.succeeded) {
                                      _commitController.clear();
                                    }
                                  },
                            icon: const Icon(Icons.check, size: 16),
                            label: Text('Commit (${status.stagedCount})'),
                          ),
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton(
                          onPressed: _controller.isBusy || status.isClean
                              ? null
                              : _showStashPushDialog,
                          child: const Text('Stash'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        VerticalDivider(width: 1, color: palette.line),
        Expanded(
          child: GitDiffViewer(
            file: _controller.selectedFileChange,
            diffText: _controller.diffText,
            staged: _controller.diffStaged,
            loading: _controller.isLoadingDiff,
            onToggleStaged: (staged) =>
                unawaited(_controller.setDiffMode(staged: staged)),
          ),
        ),
      ],
    );
  }

  Widget _buildBranchesAndStashTab(
    BuildContext context,
    GitRepoStatus status,
  ) {
    final palette = AppCyberTheme.palette;
    return Row(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Nhánh local (mặc định: ${status.defaultBranch})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 12.5,
                        color: palette.textPrimary,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: _controller.isBusy
                        ? null
                        : () => unawaited(_showCreateBranchDialog(status)),
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Tạo nhánh'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              for (final b in status.localBranches)
                ListTile(
                  dense: true,
                  leading: Icon(
                    b.isCurrent ? Icons.check_circle : Icons.call_split,
                    size: 17,
                    color: b.isCurrent ? palette.success : palette.textMuted,
                  ),
                  title: Text(
                    b.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 12.2,
                      color: palette.textPrimary,
                      weight: b.isCurrent ? FontWeight.w800 : FontWeight.w500,
                    ),
                  ),
                  subtitle: b.upstream != null
                      ? Text(
                          '${b.upstream}${b.ahead > 0 ? ' ↑${b.ahead}' : ''}${b.behind > 0 ? ' ↓${b.behind}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppCyberTheme.dataTextStyle(
                            size: 11,
                            color: palette.textMuted,
                          ),
                        )
                      : null,
                  trailing: b.isCurrent
                      ? _MetaBadge(label: 'Hiện tại', color: palette.success)
                      : Wrap(
                          spacing: 4,
                          children: [
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                              ),
                              onPressed: _controller.isBusy
                                  ? null
                                  : () => unawaited(
                                      _controller.checkoutBranch(b.name),
                                    ),
                              child: const Text('Chuyển'),
                            ),
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                              onPressed: _controller.isBusy
                                  ? null
                                  : () => unawaited(
                                      _controller.mergeBranch(b.name),
                                    ),
                              child: const Text('Merge'),
                            ),
                            TextButton(
                              key: Key('git-delete-branch-${b.name}'),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                              onPressed: _controller.isBusy
                                  ? null
                                  : () => unawaited(
                                      _confirmDeleteBranch(status, b),
                                    ),
                              child: Text(
                                'Xoá',
                                style: TextStyle(color: palette.danger),
                              ),
                            ),
                          ],
                        ),
                ),
            ],
          ),
        ),
        VerticalDivider(width: 1, color: palette.line),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Stash (${status.stashes.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 12.5,
                        color: palette.textPrimary,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: _controller.isBusy || status.isClean
                        ? null
                        : _showStashPushDialog,
                    icon: const Icon(Icons.archive_outlined, size: 15),
                    label: const Text('Tạo stash'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (status.stashes.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Chưa có stash nào.',
                    style: AppCyberTheme.uiTextStyle(
                      size: 12,
                      color: palette.textMuted,
                    ),
                  ),
                )
              else
                for (final s in status.stashes)
                  ListTile(
                    dense: true,
                    title: Text(
                      '${s.ref} · ${s.message}',
                      style: AppCyberTheme.dataTextStyle(
                        size: 12,
                        color: palette.textPrimary,
                      ),
                    ),
                    subtitle: s.date.isNotEmpty ? Text(s.date) : null,
                    trailing: Wrap(
                      spacing: 4,
                      children: [
                        TextButton(
                          onPressed: _controller.isBusy
                              ? null
                              : () => unawaited(_controller.stashPop(s.index)),
                          child: const Text('Pop'),
                        ),
                        TextButton(
                          onPressed: _controller.isBusy
                              ? null
                              : () =>
                                    unawaited(_controller.stashApply(s.index)),
                          child: const Text('Apply'),
                        ),
                        TextButton(
                          onPressed: _controller.isBusy
                              ? null
                              : () => unawaited(_controller.stashDrop(s.index)),
                          child: Text(
                            'Xoá',
                            style: TextStyle(color: palette.danger),
                          ),
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCommitsTab(BuildContext context, GitRepoStatus status) {
    final palette = AppCyberTheme.palette;
    if (status.recentCommits.isEmpty) {
      return Center(
        child: Text(
          'Chưa có commit nào.',
          style: AppCyberTheme.uiTextStyle(size: 12.5, color: palette.textMuted),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: status.recentCommits.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: palette.line),
      itemBuilder: (context, index) {
        final c = status.recentCommits[index];
        return ListTile(
          dense: true,
          leading: _MetaBadge(label: c.shortHash, color: palette.accent),
          title: Text(
            c.subject,
            style: AppCyberTheme.uiTextStyle(
              size: 12.5,
              color: palette.textPrimary,
              weight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            '${c.author} · ${c.relativeDate}',
            style: AppCyberTheme.uiTextStyle(
              size: 11.2,
              color: palette.textMuted,
            ),
          ),
        );
      },
    );
  }
}

class _RepoCatalogCard extends StatelessWidget {
  const _RepoCatalogCard({
    required this.entry,
    required this.selected,
    required this.onTap,
    this.branchName,
    this.dirtyCount = 0,
  });

  final GitRepoEntry entry;
  final bool selected;
  final VoidCallback onTap;
  final String? branchName;
  final int dirtyCount;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final palette = AppCyberTheme.palette;
    final maintColor = switch (entry.maintenanceStatus) {
      GitMaintenanceStatus.maintaining => palette.success,
      GitMaintenanceStatus.paused => palette.warning,
      GitMaintenanceStatus.shutdown => palette.danger,
      GitMaintenanceStatus.unknown => palette.textFaint,
    };
    if (palette.isProBasic) {
      return Material(
        color: selected ? palette.surfaceHighest : Colors.transparent,
        child: InkWell(
          key: Key('git-repo-card-${entry.repoName}'),
          onTap: onTap,
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: maintColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.uiTextStyle(
                      size: 12.6,
                      color: selected ? palette.textPrimary : palette.textMuted,
                      weight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (branchName != null && branchName!.isNotEmpty)
                  Text(
                    dirtyCount > 0 ? '$branchName · $dirtyCount*' : branchName!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.6,
                      color: dirtyCount > 0
                          ? palette.warning
                          : palette.textFaint,
                    ),
                  )
                else if (!entry.hasLocalPath)
                  Icon(
                    Icons.cloud_outlined,
                    size: 13,
                    color: palette.textFaint,
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return Material(
      color: selected
          ? palette.accent.withValues(alpha: 0.14)
          : palette.panelStrong.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        key: Key('git-repo-card-${entry.repoName}'),
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? palette.accent : palette.line,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    entry.hasLocalPath
                        ? Icons.folder_outlined
                        : Icons.cloud_outlined,
                    size: 15,
                    color: entry.hasLocalPath
                        ? palette.success
                        : palette.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 12.8,
                        color: palette.textPrimary,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    entry.group.label,
                    style: AppCyberTheme.dataTextStyle(
                      size: 10,
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                entry.identity?.fullName ??
                    (entry.hasRemoteUrl
                        ? entry.remoteUrl
                        : (entry.localPath ?? 'Local repo')),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppCyberTheme.dataTextStyle(
                  size: 10.8,
                  color: palette.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 5,
                runSpacing: 4,
                children: [
                  _MetaBadge(
                    label: entry.maintenanceStatus.label,
                    color: maintColor,
                  ),
                  if (entry.isDeployed)
                    _MetaBadge(label: 'Đã triển khai', color: palette.info),
                  if (branchName != null && branchName!.isNotEmpty)
                    _MetaBadge(
                      label: dirtyCount > 0
                          ? '$branchName · $dirtyCount*'
                          : branchName!,
                      color: palette.accent,
                    ),
                  if (entry.lastFreedBytes > 0)
                    _MetaBadge(
                      label: 'Đã dọn ${formatBytes(entry.lastFreedBytes)}',
                      color: palette.warning,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactDropdownField<T> extends StatelessWidget {
  const _CompactDropdownField({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.label,
  });

  final T value;
  final List<(T, String)> items;
  final ValueChanged<T?>? onChanged;
  final String? label;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final palette = AppCyberTheme.palette;
    final textStyle = AppCyberTheme.uiTextStyle(
      size: 12.6,
      color: palette.textPrimary,
      weight: FontWeight.w600,
    );
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        labelStyle: AppCyberTheme.uiTextStyle(
          size: 11.5,
          color: palette.textMuted,
          weight: FontWeight.w600,
        ),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 6,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: palette.line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: palette.line),
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          isDense: true,
          style: textStyle,
          dropdownColor: palette.panelStrong,
          icon: Icon(
            Icons.arrow_drop_down_rounded,
            size: 20,
            color: palette.textMuted,
          ),
          selectedItemBuilder: (context) => [
            for (final (_, text) in items)
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  text,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: textStyle,
                ),
              ),
          ],
          items: [
            for (final (itemValue, text) in items)
              DropdownMenuItem<T>(
                value: itemValue,
                child: Text(
                  text,
                  maxLines: 1,
                  softWrap: false,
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

class _MetaBadge extends StatelessWidget {
  const _MetaBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.32)),
      ),
      child: Text(
        label,
        style: AppCyberTheme.dataTextStyle(
          size: 10.2,
          color: color,
          weight: FontWeight.w700,
        ),
      ),
    );
  }
}
