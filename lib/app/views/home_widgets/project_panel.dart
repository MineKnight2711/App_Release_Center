part of '../home_view.dart';

const _recentProjectsMinHeight = 180.0;

class _ProjectPanel extends GetView<HomeController> {
  const _ProjectPanel();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final hasBoundedHeight =
            constraints.hasBoundedHeight && constraints.maxHeight.isFinite;

        final header = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: _PanelTitle(
                    icon: Icons.folder_open_outlined,
                    title: tr('shell.projects'),
                  ),
                ),
                Tooltip(
                  message: tr('shell.toggle_projects_hide'),
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Get.find<AppShellController>()
                        .setProjectPanelVisible(false),
                    icon: const Icon(Icons.chevron_left_rounded, size: 18),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => _chooseProjectAndSetup(context),
                icon: const Icon(Icons.drive_folder_upload_outlined),
                label: Text(tr('project.choose_folder')),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: Tooltip(
                message:
                    'Liên kết repo Git trên máy (VD: numbala) vào Release rồi thiết lập Keystore CH Play & P8 App Store',
                child: OutlinedButton.icon(
                  key: const Key('project-link-git-repo'),
                  onPressed: () => showLinkGitRepoToReleaseDialog(context),
                  icon: const Icon(Icons.account_tree_outlined, size: 17),
                  label: const Text('Link repo Git'),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Obx(() {
              AppLocaleService.currentLanguage;
              final project = controller.project.value;
              final error = controller.projectError.value;

              if (controller.isLoadingProject.value) {
                return const LinearProgressIndicator();
              }

              if (project == null) {
                return Text(
                  error.isEmpty ? tr('project.none_selected') : error,
                  style: TextStyle(
                    color: error.isEmpty
                        ? Theme.of(context).colorScheme.onSurfaceVariant
                        : Theme.of(context).colorScheme.error,
                  ),
                );
              }

              return _ProjectSummary(project: project);
            }),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _PanelTitle(
                    icon: Icons.history_outlined,
                    title: tr('project.recent'),
                  ),
                ),
                Obx(() {
                  final count = controller.recentPaths.length;
                  if (count == 0) return const SizedBox.shrink();
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppCyberTheme.palette.surfaceHighest.withValues(
                        alpha: 0.7,
                      ),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppCyberTheme.palette.line),
                    ),
                    child: Text(
                      '$count',
                      style: AppCyberTheme.dataTextStyle(
                        size: 10.2,
                        color: AppCyberTheme.textMuted,
                        weight: FontWeight.w700,
                      ),
                    ),
                  );
                }),
              ],
            ),
            const SizedBox(height: 8),
          ],
        );

        if (!hasBoundedHeight) {
          return _Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                header,
                const SizedBox(height: 420, child: _RecentProjectsList()),
              ],
            ),
          );
        }

        // The recent list takes whatever height the header leaves. A large
        // display scale or a busy project summary can leave almost nothing,
        // so the list keeps a minimum height and the whole panel scrolls.
        return _Panel(
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: header),
              SliverLayoutBuilder(
                builder: (context, constraints) {
                  final remaining =
                      constraints.viewportMainAxisExtent -
                      constraints.precedingScrollExtent;
                  return SliverToBoxAdapter(
                    child: SizedBox(
                      height: math.max(remaining, _recentProjectsMinHeight),
                      child: const _RecentProjectsList(),
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _chooseProjectAndSetup(BuildContext context) async {
    final loaded = await controller.pickProjectDirectory();
    if (!loaded || !context.mounted) return;
    await _runProjectSetupWizard(context);
  }
}

class _RecentProjectsList extends StatefulWidget {
  const _RecentProjectsList();

  @override
  State<_RecentProjectsList> createState() => _RecentProjectsListState();
}

class _RecentProjectsListState extends State<_RecentProjectsList> {
  final _scrollController = ScrollController();
  final _filterController = TextEditingController();
  String _query = '';

  HomeController get controller => Get.find<HomeController>();

  @override
  void dispose() {
    _scrollController.dispose();
    _filterController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final allPaths = controller.recentPaths;
      if (allPaths.isEmpty) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.folder_off_outlined,
                size: 24,
                color: AppCyberTheme.textMuted.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 6),
              Text(
                'Chưa lưu dự án nào',
                style: AppCyberTheme.uiTextStyle(
                  size: 12,
                  color: AppCyberTheme.textMuted,
                ),
              ),
            ],
          ),
        );
      }

      final q = _query.trim().toLowerCase();
      final filteredPaths = q.isEmpty
          ? allPaths
          : allPaths
                .where((path) => path.toLowerCase().contains(q))
                .toList(growable: false);

      return Column(
        children: [
          if (allPaths.length > 3) ...[
            TextField(
              controller: _filterController,
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                hintText: 'Lọc dự án gần đây\u2026',
                prefixIcon: const Icon(Icons.search_outlined, size: 16),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Xoá bộ lọc',
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          _filterController.clear();
                          setState(() => _query = '');
                        },
                        icon: const Icon(Icons.close, size: 15),
                      ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          Expanded(
            child: filteredPaths.isEmpty
                ? Center(
                    child: Text(
                      'Không khớp dự án nào',
                      style: AppCyberTheme.uiTextStyle(
                        size: 12,
                        color: AppCyberTheme.textMuted,
                      ),
                    ),
                  )
                : Scrollbar(
                    controller: _scrollController,
                    thumbVisibility: true,
                    child: ListView.separated(
                      controller: _scrollController,
                      padding: const EdgeInsets.only(right: 10, bottom: 4),
                      itemCount: filteredPaths.length,
                      separatorBuilder: (context, index) =>
                          const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final path = filteredPaths[index];
                        return _RecentProjectTile(path: path);
                      },
                    ),
                  ),
          ),
        ],
      );
    });
  }
}

enum _RecentProjectAction { copyPath, remove }

class _RecentProjectTile extends GetView<HomeController> {
  const _RecentProjectTile({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final selected =
          controller.project.value?.path.toLowerCase() == path.toLowerCase();
      final palette = AppCyberTheme.palette;

      return GestureDetector(
        onSecondaryTapDown: (details) => _showContextMenu(context, details),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: () => controller.loadProject(path),
            child: _HudCardShell(
              active: selected,
              pulse: false,
              padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color:
                          (selected
                                  ? AppCyberTheme.neonGreen
                                  : AppCyberTheme.electricBlue)
                              .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color:
                            (selected
                                    ? AppCyberTheme.neonGreen
                                    : AppCyberTheme.electricBlue)
                                .withValues(alpha: 0.36),
                      ),
                    ),
                    child: Icon(
                      selected
                          ? Icons.check_circle_rounded
                          : Icons.folder_outlined,
                      size: 17,
                      color: selected
                          ? AppCyberTheme.neonGreen
                          : AppCyberTheme.electricBlue,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.basename(path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        const SizedBox(height: 1),
                        Text(
                          path,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppCyberTheme.dataTextStyle(
                            size: 10.6,
                            color: AppCyberTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<_RecentProjectAction>(
                    tooltip: 'Tác vụ dự án',
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    color: AppCyberTheme.panelBackgroundStrong.withValues(
                      alpha: 0.98,
                    ),
                    surfaceTintColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(color: palette.cardBorder),
                    ),
                    onSelected: _handleAction,
                    itemBuilder: (_) => _menuItems,
                    icon: Icon(
                      Icons.more_vert,
                      size: 16,
                      color: AppCyberTheme.textMuted.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }

  static const _menuItems = <PopupMenuEntry<_RecentProjectAction>>[
    PopupMenuItem(
      value: _RecentProjectAction.copyPath,
      child: Row(
        children: [
          Icon(Icons.content_copy_outlined, size: 17),
          SizedBox(width: 10),
          Text('Sao chép đường dẫn'),
        ],
      ),
    ),
    PopupMenuItem(
      value: _RecentProjectAction.remove,
      child: Row(
        children: [
          Icon(Icons.remove_circle_outline, size: 17),
          SizedBox(width: 10),
          Text('Bỏ khỏi danh sách gần đây'),
        ],
      ),
    ),
  ];

  Future<void> _handleAction(_RecentProjectAction action) async {
    switch (action) {
      case _RecentProjectAction.copyPath:
        await Clipboard.setData(ClipboardData(text: path));
      case _RecentProjectAction.remove:
        await controller.removeRecentProject(path);
    }
  }

  Future<void> _showContextMenu(
    BuildContext context,
    TapDownDetails details,
  ) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final action = await showMenu<_RecentProjectAction>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromPoints(details.globalPosition, details.globalPosition),
        Offset.zero & overlay.size,
      ),
      color: AppCyberTheme.panelBackgroundStrong.withValues(alpha: 0.98),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: AppCyberTheme.palette.cardBorder),
      ),
      items: _menuItems,
    );

    if (action != null) {
      await _handleAction(action);
    }
  }
}

class _ProjectSummary extends GetView<HomeController> {
  const _ProjectSummary({required this.project});

  final ReleaseProject project;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return _HudCardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: palette.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: palette.accent.withValues(alpha: 0.36),
                  ),
                ),
                child: Icon(
                  Icons.widgets_outlined,
                  size: 16,
                  color: palette.accent,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  project.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Sao chép đường dẫn dự án',
                visualDensity: VisualDensity.compact,
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: project.path)),
                icon: const Icon(Icons.content_copy_outlined, size: 15),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            project.path,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppCyberTheme.dataTextStyle(
              size: 11,
              color: AppCyberTheme.textMuted,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (project.pubspecVersion != null)
                _MetaChip(
                  icon: Icons.sell_outlined,
                  label: project.pubspecVersion!,
                  highlighted: true,
                ),
              _MetaChip(
                icon: Icons.terminal_outlined,
                label: '${project.scripts.length} auto tools',
              ),
              if (project.fastlaneLanes.isNotEmpty)
                _MetaChip(
                  icon: Icons.alt_route_outlined,
                  label: '${project.fastlaneLanes.length} lane Fastlane',
                ),
              if (project.hasPlayReleaseTools)
                const _MetaChip(icon: Icons.android_outlined, label: 'CH Play'),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('project-setup-stores'),
              onPressed: () => _runProjectSetupWizard(context),
              icon: const Icon(Icons.add_task_outlined),
              label: const Text('Thiết lập store'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProjectStoreSetupSelection {
  const _ProjectStoreSetupSelection({
    required this.cloneAndroidCicd,
    required this.chPlay,
    required this.appStore,
  });

  final bool cloneAndroidCicd;
  final bool chPlay;
  final bool appStore;

  bool get hasAny => cloneAndroidCicd || chPlay || appStore;
}

Future<void> linkGitRepoToReleaseProject(
  BuildContext context, {
  required String projectPath,
  GitRepoEntry? catalogEntry,
  GitCatalogStore? catalogStore,
  bool runSetupWizard = true,
}) async {
  if (!Get.isRegistered<HomeController>()) return;
  final controller = Get.find<HomeController>();
  final normalizedPath = p.normalize(projectPath.trim());
  if (normalizedPath.isEmpty || !Directory(normalizedPath).existsSync()) {
    controller.runner.appendSystemLog(
      'Không tìm thấy thư mục repo Git: $projectPath',
    );
    return;
  }

  final rootContext = Navigator.of(context, rootNavigator: true).context;

  // Keep Git Manager's catalog synced if the repo wasn't linked locally yet.
  if (catalogEntry != null &&
      (!catalogEntry.hasLocalPath ||
          p.normalize(catalogEntry.localPath!) != normalizedPath)) {
    try {
      final store = catalogStore ?? GitCatalogStore();
      await store.upsert(catalogEntry.copyWith(localPath: normalizedPath));
    } catch (_) {
      // Non-blocking: release onboarding proceeds even if catalog write fails.
    }
  }

  await controller.loadProject(normalizedPath);
  if (controller.project.value == null) return;

  controller.runner.appendSystemLog(
    'Đã liên kết repo Git "${catalogEntry?.name ?? p.basename(normalizedPath)}" vào dự án Release.',
  );

  if (Get.isRegistered<AppShellController>()) {
    final shell = Get.find<AppShellController>();
    shell.showFlowTab(ShellFlowTab.storeVersions);
    shell.setProjectPanelVisible(true);
  }

  if (runSetupWizard && rootContext.mounted) {
    await _runProjectSetupWizard(rootContext);
  }
}

Future<void> showLinkGitRepoToReleaseDialog(
  BuildContext context, {
  GitCatalogStore? catalogStore,
  LocalGitRepoDiscoveryService discoveryService =
      const LocalGitRepoDiscoveryService(),
}) async {
  if (!Get.isRegistered<HomeController>()) return;
  final controller = Get.find<HomeController>();
  final store = catalogStore ?? GitCatalogStore();

  final extraScanRoots = <String>{
    if (controller.project.value != null)
      p.dirname(controller.project.value!.path),
    for (final recent in controller.recentPaths) p.dirname(recent),
    for (final play in controller.chPlayProjects) p.dirname(play.path),
    for (final ios in controller.appStoreProjects) p.dirname(ios.path),
  };

  final candidates = await discoveryService.discover(
    catalogStore: store,
    extraScanRoots: extraScanRoots,
    chPlayProjects: controller.chPlayProjects,
    appStoreProjects: controller.appStoreProjects,
  );
  if (!context.mounted) return;

  final selectedTarget =
      await showDialog<({String path, GitRepoEntry? catalogEntry})>(
        context: context,
        builder: (dialogContext) => _LinkGitRepoPickerDialog(
          candidates: candidates,
          defaultSourceRoot: store.defaultSourceRoot,
        ),
      );

  if (selectedTarget == null || !context.mounted) return;
  await linkGitRepoToReleaseProject(
    context,
    projectPath: selectedTarget.path,
    catalogEntry: selectedTarget.catalogEntry,
    catalogStore: store,
    runSetupWizard: true,
  );
}

class _LinkGitRepoPickerDialog extends StatefulWidget {
  const _LinkGitRepoPickerDialog({
    required this.candidates,
    required this.defaultSourceRoot,
  });

  final List<LinkableGitRepoCandidate> candidates;
  final String defaultSourceRoot;

  @override
  State<_LinkGitRepoPickerDialog> createState() =>
      _LinkGitRepoPickerDialogState();
}

class _LinkGitRepoPickerDialogState extends State<_LinkGitRepoPickerDialog> {
  final _searchController = TextEditingController();
  String _query = '';
  late String _filterMode = widget.candidates.any((c) => c.hasLocalPath)
      ? 'local'
      : 'all';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final candidates = widget.candidates;
    final normalizedQuery = _query.trim().toLowerCase();
    final filtered = candidates
        .where((candidate) {
          if (_filterMode == 'local' && !candidate.hasLocalPath) return false;
          if (_filterMode == 'unconfigured' &&
              (!candidate.hasLocalPath || candidate.isFullyConfigured)) {
            return false;
          }
          if (normalizedQuery.isEmpty) return true;
          return candidate.name.toLowerCase().contains(normalizedQuery) ||
              (candidate.localPath?.toLowerCase().contains(normalizedQuery) ??
                  false) ||
              candidate.remoteUrl.toLowerCase().contains(normalizedQuery) ||
              (candidate.group?.label.toLowerCase().contains(normalizedQuery) ??
                  false);
        })
        .toList(growable: false);

    final localCount = candidates.where((c) => c.hasLocalPath).length;
    final unconfiguredCount = candidates
        .where((c) => c.hasLocalPath && !c.isFullyConfigured)
        .length;

    return AlertDialog(
      key: const Key('link-git-repo-dialog'),
      backgroundColor: AppCyberTheme.panelBackgroundStrong,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: palette.cardBorder),
      ),
      title: const _PanelTitle(
        icon: Icons.account_tree_outlined,
        title: 'Link repo Git vào Release',
      ),
      content: SizedBox(
        width: 580,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Chọn repo Git trên máy (VD: numbala) để nạp vào dự án Release rồi chạy trình thiết lập store (Keystore CH Play & P8 App Store).',
              style: AppCyberTheme.dataTextStyle(
                size: 11,
                color: AppCyberTheme.textMuted,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('link-git-repo-search'),
              controller: _searchController,
              autofocus: true,
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                hintText: 'Tìm repo Git (VD: numbala, autobis, fizahub)…',
                prefixIcon: const Icon(Icons.search_outlined, size: 18),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                        icon: const Icon(Icons.close, size: 16),
                      ),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: Text('Có trên máy ($localCount)'),
                  selected: _filterMode == 'local',
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _filterMode = 'local'),
                ),
                ChoiceChip(
                  label: Text('Chưa setup store ($unconfiguredCount)'),
                  selected: _filterMode == 'unconfigured',
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      setState(() => _filterMode = 'unconfigured'),
                ),
                ChoiceChip(
                  label: Text('Tất cả (${candidates.length})'),
                  selected: _filterMode == 'all',
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _filterMode = 'all'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.folder_off_outlined,
                            size: 28,
                            color: AppCyberTheme.textMuted.withValues(
                              alpha: 0.6,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Không tìm thấy repo Git phù hợp trong danh sách.',
                            style: AppCyberTheme.uiTextStyle(
                              size: 12,
                              color: AppCyberTheme.textMuted,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Bạn có thể bấm "Chọn thư mục Git khác…" bên dưới.',
                            style: AppCyberTheme.dataTextStyle(
                              size: 10.6,
                              color: AppCyberTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final candidate = filtered[index];
                        return _LinkableGitRepoTile(
                          candidate: candidate,
                          onLinkLocal: candidate.hasLocalPath
                              ? () => Navigator.of(context).pop((
                                  path: candidate.localPath!,
                                  catalogEntry: candidate.catalogEntry,
                                ))
                              : null,
                          onPickFolder: () async {
                            final picked = await file_selector.getDirectoryPath(
                              confirmButtonText: 'Chọn thư mục repo',
                              initialDirectory:
                                  widget.defaultSourceRoot.isEmpty
                                  ? null
                                  : widget.defaultSourceRoot,
                            );
                            if (picked == null || !context.mounted) return;
                            Navigator.of(context).pop((
                              path: picked,
                              catalogEntry: candidate.catalogEntry,
                            ));
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          key: const Key('link-git-repo-browse-other'),
          onPressed: () async {
            final picked = await file_selector.getDirectoryPath(
              confirmButtonText: 'Chọn thư mục Git',
              initialDirectory: widget.defaultSourceRoot.isEmpty
                  ? null
                  : widget.defaultSourceRoot,
            );
            if (picked == null || !context.mounted) return;
            Navigator.of(context).pop((path: picked, catalogEntry: null));
          },
          icon: const Icon(Icons.folder_open_outlined, size: 16),
          label: const Text('Chọn thư mục Git khác…'),
        ),
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Đóng'),
        ),
      ],
    );
  }
}

class _LinkableGitRepoTile extends StatelessWidget {
  const _LinkableGitRepoTile({
    required this.candidate,
    required this.onLinkLocal,
    required this.onPickFolder,
  });

  final LinkableGitRepoCandidate candidate;
  final VoidCallback? onLinkLocal;
  final VoidCallback onPickFolder;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Container(
      key: Key('link-git-repo-row-${candidate.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: palette.panel.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: candidate.hasLocalPath && !candidate.isFullyConfigured
              ? palette.accent.withValues(alpha: 0.35)
              : palette.line,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            candidate.hasLocalPath
                ? Icons.account_tree_outlined
                : Icons.cloud_outlined,
            size: 18,
            color: candidate.hasLocalPath
                ? palette.accent
                : AppCyberTheme.textMuted,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      candidate.name,
                      style: AppCyberTheme.uiTextStyle(
                        size: 12.2,
                        color: AppCyberTheme.textPrimary,
                        weight: FontWeight.w700,
                      ),
                    ),
                    if (candidate.hasAndroid)
                      _MetaChip(
                        icon: Icons.android_outlined,
                        label: candidate.hasChPlayConfigured
                            ? 'CH Play ✓'
                            : 'Android',
                        highlighted: candidate.hasChPlayConfigured,
                      ),
                    if (candidate.hasIos)
                      _MetaChip(
                        icon: Icons.phone_iphone_outlined,
                        label: candidate.hasAppStoreConfigured
                            ? 'App Store ✓'
                            : 'iOS',
                        highlighted: candidate.hasAppStoreConfigured,
                      ),
                    if (candidate.hasLocalPath &&
                        !candidate.hasAnyStoreConfigured)
                      const _MetaChip(
                        icon: Icons.add_task_outlined,
                        label: 'Chưa setup store',
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  candidate.hasLocalPath
                      ? candidate.localPath!
                      : candidate.displayRemote.isNotEmpty
                      ? '${candidate.displayRemote} · Chưa có thư mục local'
                      : 'Chưa có thư mục local',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppCyberTheme.dataTextStyle(
                    size: 10.4,
                    color: AppCyberTheme.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (onLinkLocal != null)
            FilledButton.tonalIcon(
              key: Key('link-git-repo-action-${candidate.id}'),
              onPressed: onLinkLocal,
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
              icon: const Icon(Icons.rocket_launch_outlined, size: 15),
              label: Text(
                candidate.isFullyConfigured ? 'Mở & Setup' : 'Link & Setup',
              ),
            )
          else
            OutlinedButton.icon(
              key: Key('link-git-repo-pick-${candidate.id}'),
              onPressed: onPickFolder,
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
              icon: const Icon(Icons.folder_outlined, size: 15),
              label: const Text('Chọn thư mục'),
            ),
        ],
      ),
    );
  }
}

Future<void> _runProjectSetupWizard(BuildContext context) async {
  final controller = Get.find<HomeController>();
  final currentProject = controller.project.value;
  if (currentProject == null) return;

  final selection = await _showProjectSetupSelectionDialog(
    context,
    project: currentProject,
  );
  if (selection == null || !selection.hasAny || !context.mounted) return;

  try {
    if (selection.cloneAndroidCicd && context.mounted) {
      await _cloneAndroidCicdForCurrentProject(context);
    }
    if (selection.chPlay && context.mounted) {
      await _setupChPlayForCurrentProject(context);
    }
    if (selection.appStore && context.mounted) {
      await _setupAppStoreForCurrentProject(context);
    }
  } catch (error) {
    controller.runner.appendSystemLog('Thiết lập dự án lỗi: $error');
    if (context.mounted) {
      await _showStoreProjectError(
        context,
        title: 'Thiết lập dự án lỗi',
        error: error,
      );
    }
  }
}

Future<_ProjectStoreSetupSelection?> _showProjectSetupSelectionDialog(
  BuildContext context, {
  required ReleaseProject project,
}) async {
  final hasAndroid = Directory(p.join(project.path, 'android')).existsSync();
  final hasIos = Directory(p.join(project.path, 'ios')).existsSync();
  final hasAndroidReleaseTools =
      project.hasPlayReleaseTools ||
      project.scripts.isNotEmpty ||
      project.fastlaneLanes.isNotEmpty;
  var cloneAndroidCicd = hasAndroid && !hasAndroidReleaseTools;
  var includeChPlay = hasAndroid || project.hasPlayReleaseTools;
  var includeAppStore = hasIos;
  if (!includeChPlay && !includeAppStore) {
    includeChPlay = true;
  }

  return showDialog<_ProjectStoreSetupSelection>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          final canContinue = includeChPlay || includeAppStore;
          return AlertDialog(
            backgroundColor: AppCyberTheme.panelBackgroundStrong,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: AppCyberTheme.palette.cardBorder),
            ),
            title: const _PanelTitle(
              icon: Icons.add_task_outlined,
              title: 'Thiết lập dự án',
            ),
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    project.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    project.path,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.8,
                      color: AppCyberTheme.textMuted,
                      weight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    key: const Key('project-setup-clone-android-cicd'),
                    value: cloneAndroidCicd,
                    onChanged: hasAndroid
                        ? (value) {
                            setState(() => cloneAndroidCicd = value ?? true);
                          }
                        : null,
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.account_tree_outlined),
                    title: const Text('Clone Android CI/CD'),
                    subtitle: Text(
                      hasAndroid
                          ? hasAndroidReleaseTools
                                ? 'Đã có sẵn file release'
                                : 'Nên dùng cho dự án Android mới'
                          : 'Cần có thư mục android',
                    ),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                  CheckboxListTile(
                    key: const Key('project-setup-chplay'),
                    value: includeChPlay,
                    onChanged: (value) {
                      setState(() => includeChPlay = value ?? true);
                    },
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.android_outlined),
                    title: const Text('CH Play'),
                    subtitle: Text(
                      hasAndroid
                          ? 'Đã thấy thư mục android'
                          : 'Thiết lập thủ công',
                    ),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                  CheckboxListTile(
                    key: const Key('project-setup-appstore'),
                    value: includeAppStore,
                    onChanged: (value) {
                      setState(() => includeAppStore = value ?? true);
                    },
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.phone_iphone_outlined),
                    title: const Text('App Store'),
                    subtitle: Text(
                      hasIos ? 'Đã thấy thư mục ios' : 'Thiết lập thủ công',
                    ),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                ],
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Bỏ qua'),
              ),
              FilledButton.icon(
                key: const Key('project-setup-start'),
                onPressed: canContinue
                    ? () {
                        Navigator.of(dialogContext).pop(
                          _ProjectStoreSetupSelection(
                            cloneAndroidCicd: cloneAndroidCicd,
                            chPlay: includeChPlay,
                            appStore: includeAppStore,
                          ),
                        );
                      }
                    : null,
                icon: const Icon(Icons.play_arrow_outlined),
                label: const Text('Tiếp tục'),
              ),
            ],
          );
        },
      );
    },
  );
}

Future<void> _cloneAndroidCicdForCurrentProject(BuildContext context) async {
  final controller = Get.find<HomeController>();
  final preview = await controller.previewAndroidCicdClone(
    overwriteExisting: false,
  );
  if (preview == null) return;

  await controller.applyAndroidCicdClone(preview);
}

Future<void> _setupChPlayForCurrentProject(BuildContext context) async {
  final controller = Get.find<HomeController>();
  final draft = await controller.createChPlayProjectDraftForCurrentProject();
  if (draft == null || !context.mounted) return;

  final isNew = controller.findChPlayProjectById(draft.id) == null;
  var project = draft;
  if (project.applicationId.trim().isEmpty) {
    final edited = await _showChPlayProjectDialog(
      context,
      project: project,
      isNew: isNew,
    );
    if (edited == null || !context.mounted) return;
    project = edited;
  }

  await controller.saveChPlayProject(project);
  project = controller.findChPlayProjectById(project.id) ?? project;
  final credentials = await _resolveChPlayWizardCredentials(project);

  if ((!credentials.hasGooglePlayJson || !credentials.hasJksPath) &&
      context.mounted) {
    await _showChPlayCredentialsDialog(context, project);
    project = controller.findChPlayProjectById(project.id) ?? project;
  }

  await controller.refreshChPlayProject(project);
}

Future<ChPlayCredentials> _resolveChPlayWizardCredentials(
  ChPlayProject project,
) async {
  final controller = Get.find<HomeController>();
  final stored = await controller.readChPlayCredentials(project.id);
  final discovered = _discoverChPlayCredentials(project.path);
  final merged = ChPlayCredentials(
    googlePlayJson: stored.googlePlayJson ?? discovered.googlePlayJson,
    jksPath: stored.jksPath ?? discovered.jksPath,
    keyAlias: stored.keyAlias ?? discovered.keyAlias,
    storePassword: stored.storePassword ?? discovered.storePassword,
    keyPassword: stored.keyPassword ?? discovered.keyPassword,
  );
  if (merged.hasGooglePlayJson ||
      merged.hasJksPath ||
      merged.hasKeyAlias ||
      merged.hasStorePassword ||
      merged.hasKeyPassword) {
    controller.cacheChPlayCredentialsForSession(
      projectId: project.id,
      credentials: merged,
    );
  }
  return merged;
}

ChPlayCredentials _discoverChPlayCredentials(String projectPath) {
  final androidPath = p.join(projectPath, 'android');
  final keyProperties = _readPropertiesFile(
    File(p.join(androidPath, 'key.properties')),
  );
  final envProperties = _readPropertiesFile(
    File(p.join(androidPath, 'env.properties')),
  );

  final googlePlayJsonFile = _firstExistingFile([
    _fileFromProperty(androidPath, envProperties['FASTLANE_KEY_PATH']),
    File(p.join(androidPath, 'fastlane', 'keys', 'google-play-key.json')),
    File(
      p.join(
        androidPath,
        'fastlane',
        'keys',
        'google-play-service-account.json',
      ),
    ),
    File(p.join(androidPath, 'fastlane', 'google-play-service-account.json')),
    File(p.join(androidPath, 'fastlane-service-account.json')),
    File(p.join(androidPath, 'google-play-service-account.json')),
  ]);
  final jksFile =
      _fileFromProperty(
        p.join(androidPath, 'app'),
        keyProperties['storeFile'],
      ) ??
      _firstExistingFile([
        File(p.join(androidPath, 'fastlane', 'keys', 'release.jks')),
        File(p.join(androidPath, 'app', 'upload-keystore.jks')),
        File(p.join(androidPath, 'upload-keystore.jks')),
      ]) ??
      _firstJksInDirectory(Directory(p.join(androidPath, 'fastlane', 'keys')));

  return ChPlayCredentials(
    googlePlayJson: _readFileContent(googlePlayJsonFile),
    jksPath: jksFile?.path,
    keyAlias: keyProperties['keyAlias'],
    storePassword: keyProperties['storePassword'],
    keyPassword: keyProperties['keyPassword'],
  );
}

Map<String, String> _readPropertiesFile(File file) {
  if (!file.existsSync()) return const {};
  final values = <String, String>{};
  try {
    for (final line in file.readAsLinesSync()) {
      final trimmed = line.trim();
      if (trimmed.isEmpty ||
          trimmed.startsWith('#') ||
          !trimmed.contains('=')) {
        continue;
      }
      final separator = trimmed.indexOf('=');
      final key = trimmed.substring(0, separator).trim();
      final value = trimmed.substring(separator + 1).trim();
      if (key.isNotEmpty && value.isNotEmpty) {
        values[key] = value.replaceAll('"', '').replaceAll("'", '');
      }
    }
  } on FileSystemException {
    return const {};
  }
  return values;
}

File? _fileFromProperty(String basePath, String? rawValue) {
  final value = rawValue?.trim();
  if (value == null || value.isEmpty) return null;
  final resolved = p.isAbsolute(value)
      ? File(value)
      : File(p.normalize(p.join(basePath, value)));
  return resolved.existsSync() ? resolved : null;
}

File? _firstExistingFile(List<File?> files) {
  for (final file in files) {
    if (file != null && file.existsSync()) return file;
  }
  return null;
}

File? _firstJksInDirectory(Directory directory) {
  if (!directory.existsSync()) return null;
  try {
    for (final entity in directory.listSync()) {
      if (entity is! File) continue;
      final extension = p.extension(entity.path).toLowerCase();
      if (extension == '.jks' || extension == '.keystore') return entity;
    }
  } on FileSystemException {
    return null;
  }
  return null;
}

String? _readFileContent(File? file) {
  if (file == null || !file.existsSync()) return null;
  try {
    return file.readAsStringSync();
  } on FileSystemException {
    return null;
  }
}

Future<void> _setupAppStoreForCurrentProject(BuildContext context) async {
  final controller = Get.find<HomeController>();
  final draft = await controller.createAppStoreProjectDraftForCurrentProject();
  if (draft == null || !context.mounted) return;

  final isNew = controller.findAppStoreProjectById(draft.id) == null;
  var project = draft;
  if (project.bundleId.trim().isEmpty) {
    final edited = await _showAppStoreProjectDialog(
      context,
      project: project,
      isNew: isNew,
    );
    if (edited == null || !context.mounted) return;
    project = edited;
  }

  await controller.saveAppStoreProject(project);
  project = controller.findAppStoreProjectById(project.id) ?? project;

  if (!project.hasSavedRequiredCredentials && context.mounted) {
    await _showAppStoreCredentialsDialog(context, project);
    project = controller.findAppStoreProjectById(project.id) ?? project;
  }

  await controller.refreshAppStoreProject(project);
}
