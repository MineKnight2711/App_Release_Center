part of '../home_view.dart';

enum _ExtendedAction {
  cloneAndroidCicd,
  cloneAndroidCicdFallback,
  generateAndroidJks,
  pullRemoteBranch,
  updateFastlaneWithGem,
  flutterClean,
  flutterPubGet,
}

class _AndroidKeystoreGenerationInput {
  const _AndroidKeystoreGenerationInput({
    required this.keyAlias,
    required this.storePassword,
    required this.forceRecreate,
  });

  final String keyAlias;
  final String storePassword;
  final bool forceRecreate;
}

class _PullRemoteBranchInput {
  const _PullRemoteBranchInput({required this.remote, required this.branch});

  final String remote;
  final String branch;
}

class _FlowPanel extends StatefulWidget {
  const _FlowPanel();

  @override
  State<_FlowPanel> createState() => _FlowPanelState();
}

class _FlowPanelState extends State<_FlowPanel>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late final Worker _shellTabWorker;

  AppShellController get shell => Get.find<AppShellController>();

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: ShellFlowTab.values.length,
      vsync: this,
      initialIndex: shell.flowTab.value.index,
    );
    _tabs.addListener(_publishTabToShell);
    _shellTabWorker = ever<ShellFlowTab>(shell.flowTab, _adoptTabFromShell);
  }

  @override
  void dispose() {
    _shellTabWorker.dispose();
    _tabs.removeListener(_publishTabToShell);
    _tabs.dispose();
    super.dispose();
  }

  /// Keeps the shell in step when the user clicks the tab bar directly, so the
  /// palette's "Go to" entries and the tab bar never disagree.
  void _publishTabToShell() {
    if (_tabs.indexIsChanging) return;
    shell.showFlowTab(ShellFlowTab.values[_tabs.index]);
  }

  void _adoptTabFromShell(ShellFlowTab tab) {
    if (!mounted || _tabs.index == tab.index) return;
    _tabs.animateTo(tab.index);
  }

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<HomeController>();
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _FlowPanelHeader(),
          const SizedBox(height: 10),
          Obx(() {
            final selected = controller.project.value;
            final storeCount = selected == null
                ? 0
                : controller.chPlayProjects
                          .where(
                            (item) =>
                                _sameStoreProjectPath(item.path, selected.path),
                          )
                          .length +
                      controller.appStoreProjects
                          .where(
                            (item) =>
                                _sameStoreProjectPath(item.path, selected.path),
                          )
                          .length;
            final scriptCount = selected?.scripts.length ?? 0;
            final laneCount = selected?.fastlaneLanes.length ?? 0;

            return Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: AppCyberTheme.palette.base.withValues(
                  alpha: AppCyberTheme.palette.isDark ? 0.48 : 0.72,
                ),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppCyberTheme.palette.line.withValues(alpha: 0.7),
                ),
              ),
              child: TabBar(
                controller: _tabs,
                tabs: [
                  Tab(
                    height: 36,
                    child: _FlowTabHeader(
                      icon: Icons.shop_two_outlined,
                      label: 'Bản trên store',
                      count: storeCount,
                    ),
                  ),
                  Tab(
                    height: 36,
                    child: _FlowTabHeader(
                      icon: Icons.schema_outlined,
                      label: 'Luồng Fastlane',
                      count: scriptCount,
                    ),
                  ),
                  Tab(
                    height: 36,
                    child: _FlowTabHeader(
                      icon: Icons.alt_route_outlined,
                      label: 'Lệnh Fastlane',
                      count: laneCount,
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 10),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: const [
                _StoreVersionsPanel(),
                _CicdFlowGrid(),
                _FastlanePanel(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FlowTabHeader extends StatelessWidget {
  const _FlowTabHeader({
    required this.icon,
    required this.label,
    required this.count,
  });

  final IconData icon;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (count > 0) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
            decoration: BoxDecoration(
              color: palette.accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: palette.accent.withValues(alpha: 0.36),
              ),
            ),
            child: Text(
              '$count',
              style: AppCyberTheme.dataTextStyle(
                size: 10,
                color: palette.isDark ? palette.accent : palette.textPrimary,
                weight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

Future<void> _runExtendedAction(
  BuildContext context,
  _ExtendedAction action,
) async {
  switch (action) {
    case _ExtendedAction.cloneAndroidCicd:
      await _runAndroidCicdClone(context, AndroidCicdCloneMode.adaptive);
      break;
    case _ExtendedAction.cloneAndroidCicdFallback:
      await _runAndroidCicdClone(context, AndroidCicdCloneMode.fallback);
      break;
    case _ExtendedAction.generateAndroidJks:
      final input = await _showAndroidKeystoreGenerationDialog(context);
      if (input == null) return;
      await Get.find<HomeController>().generateAndroidKeystore(
        keyAlias: input.keyAlias,
        storePassword: input.storePassword,
        forceRecreate: input.forceRecreate,
      );
      break;
    case _ExtendedAction.pullRemoteBranch:
      final payload = await _showPullRemoteBranchDialog(context);
      if (payload == null) return;
      await Get.find<HomeController>().pullBranchFromRemote(
        remote: payload.remote,
        branch: payload.branch,
      );
      break;
    case _ExtendedAction.updateFastlaneWithGem:
      await Get.find<HomeController>().checkFastlaneVersionAndUpdate();
      break;
    case _ExtendedAction.flutterClean:
      await Get.find<HomeController>().runFlutterClean();
      break;
    case _ExtendedAction.flutterPubGet:
      await Get.find<HomeController>().runFlutterPubGet();
      break;
  }
}

Future<void> _runAndroidCicdClone(
  BuildContext context,
  AndroidCicdCloneMode mode,
) async {
  final preview = await Get.find<HomeController>().previewAndroidCicdClone(
    mode: mode,
  );
  if (preview == null || !context.mounted) return;
  final confirmed = await _showAndroidCicdCloneDialog(context, preview);
  if (confirmed != true) return;
  await Get.find<HomeController>().applyAndroidCicdClone(preview);
}

Future<_AndroidKeystoreGenerationInput?> _showAndroidKeystoreGenerationDialog(
  BuildContext context,
) {
  return showDialog<_AndroidKeystoreGenerationInput>(
    context: context,
    builder: (_) => const _AndroidKeystoreGenerationDialog(),
  );
}

/// Asks which branch to pull, having already read the answer from the repo.
///
/// The old prompt was two empty text fields, so every pull cost typing a remote
/// and a branch name exactly right. Now the repository's own remotes and
/// branches are the choices, preselected at the current branch's upstream; the
/// common case is Enter. Free text stays as the fallback for a repo git cannot
/// describe.
Future<_PullRemoteBranchInput?> _showPullRemoteBranchDialog(
  BuildContext context,
) async {
  final projectPath = Get.find<HomeController>().project.value?.path;
  final options = projectPath == null
      ? const GitBranchOptions()
      : await Get.find<GitInspectorService>().readBranchOptions(projectPath);
  if (!context.mounted) return null;

  return showDialog<_PullRemoteBranchInput>(
    context: context,
    builder: (_) => _PullRemoteBranchDialog(options: options),
  );
}

class _PullRemoteBranchDialog extends StatefulWidget {
  const _PullRemoteBranchDialog({required this.options});

  final GitBranchOptions options;

  @override
  State<_PullRemoteBranchDialog> createState() =>
      _PullRemoteBranchDialogState();
}

class _PullRemoteBranchDialogState extends State<_PullRemoteBranchDialog> {
  late final TextEditingController _remoteController;
  late final TextEditingController _branchController;

  String? _remote;
  String? _branch;
  String? _validationError;

  bool get _hasChoices => !widget.options.isEmpty;

  @override
  void initState() {
    super.initState();
    _remote = widget.options.suggestedRemote;
    _branch = widget.options.suggestedBranch;
    _remoteController = TextEditingController(text: _remote ?? 'origin');
    _branchController = TextEditingController(
      text: _branch ?? widget.options.currentBranch ?? '',
    );
  }

  @override
  void dispose() {
    _remoteController.dispose();
    _branchController.dispose();
    super.dispose();
  }

  void _selectRemote(String? remote) {
    if (remote == null) return;
    setState(() {
      _remote = remote;
      final branches = widget.options.branchesFor(remote);
      // The previous branch may not exist on the newly picked remote.
      if (_branch == null || !branches.contains(_branch)) {
        final current = widget.options.currentBranch;
        _branch = branches.contains(current)
            ? current
            : (branches.isEmpty ? null : branches.first);
      }
      _validationError = null;
    });
  }

  void _submit() {
    final remote = _hasChoices
        ? (_remote ?? '')
        : _remoteController.text.trim();
    final branch = _hasChoices
        ? (_branch ?? '')
        : _branchController.text.trim();
    if (remote.isEmpty || branch.isEmpty) {
      setState(() {
        _validationError = 'Phải chọn remote và branch.';
      });
      return;
    }
    Navigator.of(
      context,
    ).pop(_PullRemoteBranchInput(remote: remote, branch: branch));
  }

  @override
  Widget build(BuildContext context) {
    final branches = _remote == null
        ? const <String>[]
        : widget.options.branchesFor(_remote!);

    return AlertDialog(
      backgroundColor: AppCyberTheme.panelBackgroundStrong,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppCyberTheme.palette.cardBorder),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      title: const _PanelTitle(
        icon: Icons.call_received_outlined,
        title: 'Pull branch',
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_hasChoices) ...[
              DropdownButtonFormField<String>(
                key: const Key('pull-branch-remote'),
                initialValue: _remote,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Remote',
                  prefixIcon: Icon(Icons.hub_outlined),
                ),
                items: [
                  for (final remote in widget.options.remotes)
                    DropdownMenuItem(value: remote, child: Text(remote)),
                ],
                onChanged: _selectRemote,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const Key('pull-branch-branch'),
                initialValue: _branch,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Branch',
                  prefixIcon: const Icon(Icons.alt_route_outlined),
                  helperText: branches.isEmpty
                      ? 'Remote này chưa có branch nào'
                      : null,
                ),
                items: [
                  for (final branch in branches)
                    DropdownMenuItem(value: branch, child: Text(branch)),
                ],
                onChanged: (value) => setState(() {
                  _branch = value;
                  _validationError = null;
                }),
              ),
            ] else ...[
              TextField(
                key: const Key('pull-branch-remote-text'),
                controller: _remoteController,
                decoration: const InputDecoration(
                  labelText: 'Tên remote',
                  hintText: 'origin',
                  prefixIcon: Icon(Icons.hub_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('pull-branch-branch-text'),
                controller: _branchController,
                decoration: const InputDecoration(
                  labelText: 'Tên branch',
                  hintText: 'develop',
                  prefixIcon: Icon(Icons.alt_route_outlined),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Không đọc được remote từ dự án này, hãy nhập tay.',
                style: AppCyberTheme.dataTextStyle(
                  size: 11,
                  color: AppCyberTheme.textMuted,
                ),
              ),
            ],
            if (widget.options.currentBranch != null) ...[
              const SizedBox(height: 10),
              Text(
                'Đang ở branch ${widget.options.currentBranch}',
                style: AppCyberTheme.dataTextStyle(
                  size: 11,
                  color: AppCyberTheme.textMuted,
                ),
              ),
            ],
            if (_validationError != null) ...[
              const SizedBox(height: 10),
              Text(
                _validationError!,
                style: AppCyberTheme.dataTextStyle(
                  size: 11,
                  color: Theme.of(context).colorScheme.error,
                  weight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Huỷ'),
        ),
        FilledButton.icon(
          key: const Key('pull-branch-confirm'),
          onPressed: _submit,
          icon: const Icon(Icons.sync_alt_outlined),
          label: const Text('Pull'),
        ),
      ],
    );
  }
}

Future<bool?> _showAndroidCicdCloneDialog(
  BuildContext context,
  AndroidCicdClonePreview preview,
) {
  final flavorLabel = preview.hasFlavors
      ? 'Flavor ${preview.selectedFlavor ?? '-'}'
      : 'Không flavor';
  final modeLabel = preview.isFallback ? 'Chế độ fallback' : 'Chế độ adaptive';

  return showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: AppCyberTheme.panelBackgroundStrong,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: AppCyberTheme.palette.cardBorder),
        ),
        titlePadding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
        contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        title: const _PanelTitle(
          icon: Icons.android_outlined,
          title: 'Clone Android CI/CD',
        ),
        content: SizedBox(
          width: 620,
          height: 500,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _MetaChip(
                    icon: Icons.badge_outlined,
                    label: preview.applicationId ?? 'Chưa có app ID',
                    highlighted: preview.applicationId != null,
                  ),
                  _MetaChip(
                    icon: preview.isFallback
                        ? Icons.low_priority_outlined
                        : Icons.auto_awesome_motion_outlined,
                    label: modeLabel,
                    highlighted: preview.isFallback,
                  ),
                  _MetaChip(icon: Icons.layers_outlined, label: flavorLabel),
                  _MetaChip(
                    icon: Icons.description_outlined,
                    label: preview.gradleFilePath,
                  ),
                  _MetaChip(
                    icon: Icons.add_circle_outline,
                    label: 'thêm ${preview.count(AndroidCicdFileAction.add)}',
                  ),
                  _MetaChip(
                    icon: Icons.edit_outlined,
                    label:
                        'ghi đè ${preview.count(AndroidCicdFileAction.overwrite)}',
                  ),
                  _MetaChip(
                    icon: Icons.remove_circle_outline,
                    label:
                        'bỏ qua ${preview.count(AndroidCicdFileAction.skip)}',
                  ),
                ],
              ),
              if (preview.warnings.isNotEmpty) ...[
                const SizedBox(height: 12),
                _AndroidCicdWarningList(warnings: preview.warnings),
              ],
              const SizedBox(height: 12),
              Text(
                'Danh sách file',
                style: AppCyberTheme.dataTextStyle(
                  size: 11.8,
                  color: AppCyberTheme.textPrimary,
                  weight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppCyberTheme.palette.isDark
                        ? AppCyberTheme.palette.panelStrong.withValues(
                            alpha: AppCyberTheme.palette.hasGlow ? 0.7 : 0.9,
                          )
                        : const Color(0xFFFAFBFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppCyberTheme.palette.cardBorder),
                  ),
                  child: ListView.separated(
                    padding: const EdgeInsets.all(8),
                    itemCount: preview.changes.length,
                    separatorBuilder: (context, index) =>
                        const Divider(height: 10),
                    itemBuilder: (context, index) {
                      return _AndroidCicdChangeRow(
                        change: preview.changes[index],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Huỷ'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            icon: const Icon(Icons.content_copy_outlined),
            label: const Text('Clone'),
          ),
        ],
      );
    },
  );
}

class _AndroidKeystoreGenerationDialog extends StatefulWidget {
  const _AndroidKeystoreGenerationDialog();

  @override
  State<_AndroidKeystoreGenerationDialog> createState() =>
      _AndroidKeystoreGenerationDialogState();
}

class _AndroidKeystoreGenerationDialogState
    extends State<_AndroidKeystoreGenerationDialog> {
  final _aliasController = TextEditingController(text: defaultAndroidKeyAlias);
  final _storePasswordController = TextEditingController();

  var _forceRecreate = false;
  String? _validationError;

  @override
  void dispose() {
    _aliasController.dispose();
    _storePasswordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppCyberTheme.panelBackgroundStrong,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppCyberTheme.palette.cardBorder),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      title: const _PanelTitle(
        icon: Icons.vpn_key_outlined,
        title: 'Tạo Android JKS',
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _aliasController,
                decoration: const InputDecoration(
                  labelText: 'Key alias',
                  prefixIcon: Icon(Icons.alternate_email_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('android-jks-password'),
                controller: _storePasswordController,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Mật khẩu JKS',
                  // The service already generates a strong password when this
                  // is blank; saying so is what stops people typing one.
                  helperText: 'Để trống thì app tự tạo mật khẩu mạnh',
                  prefixIcon: Icon(Icons.password_outlined),
                ),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                value: _forceRecreate,
                onChanged: (value) {
                  setState(() => _forceRecreate = value ?? false);
                },
                contentPadding: EdgeInsets.zero,
                title: const Text('Tạo lại JKS dù đã có'),
                controlAffinity: ListTileControlAffinity.leading,
              ),
              if (_validationError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _validationError!,
                  style: AppCyberTheme.dataTextStyle(
                    size: 11,
                    color: Theme.of(context).colorScheme.error,
                    weight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Huỷ'),
        ),
        FilledButton.icon(
          onPressed: _submit,
          icon: const Icon(Icons.vpn_key_outlined),
          label: const Text('Tạo'),
        ),
      ],
    );
  }

  void _submit() {
    final alias = _aliasController.text.trim();
    final storePassword = _storePasswordController.text.trim();
    if (alias.isEmpty) {
      setState(() {
        _validationError = 'Phải nhập key alias.';
      });
      return;
    }
    if (storePassword.isNotEmpty && storePassword.length < 6) {
      setState(() {
        _validationError = 'Mật khẩu JKS phải từ 6 ký tự.';
      });
      return;
    }

    Navigator.of(context).pop(
      _AndroidKeystoreGenerationInput(
        keyAlias: alias,
        storePassword: storePassword,
        forceRecreate: _forceRecreate,
      ),
    );
  }
}

class _FlowPanelHeader extends GetView<HomeController> {
  const _FlowPanelHeader();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
        final width = constraints.maxWidth / textScale;
        // Two thresholds, dropping the least load-bearing things first: the
        // panel title and the search bar's label (both icons still say what
        // they are), then the status pill, which the bottom progress dock
        // repeats anyway, and the release button's label.
        final compact = width < 700;
        final tight = width < 470;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (compact)
              const Icon(Icons.account_tree_outlined, size: 17)
            else
              const _PanelTitle(
                icon: Icons.account_tree_outlined,
                title: 'Tự động hoá',
              ),
            const SizedBox(width: 10),
            Expanded(child: _CommandPaletteBar(compact: compact)),
            const SizedBox(width: 8),
            _ReleaseWorkflowButton(compact: tight),
            const SizedBox(width: 8),
            if (!tight)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Obx(
                  () => _StatusPill(
                    label: controller.runner.status.value,
                    running: controller.runner.isBusy,
                  ),
                ),
              ),
            const SizedBox(width: 4),
            const AppSettingsButton(),
            const SizedBox(width: 4),
            _AutomationMenuButton(
              onSelected: (action) => _runAutomationMenuAction(context, action),
            ),
          ],
        );
      },
    );
  }
}

/// Everything the header used to spell out as its own button.
///
/// They all stayed one click away, but they no longer each cost a slot in a
/// header that had run out of room; the palette reaches every one of them by
/// name.
enum _AutomationMenuAction {
  apiTool,
  apiMonitor,
  flowFin,
  goldPrice,
  safe,
  appGuard,
  mailCleaner,
  diskCleaner,
  bundleCheck,
  qaDesk,
  cloneAndroidCicd,
  cloneAndroidCicdFallback,
  generateAndroidJks,
  pullRemoteBranch,
  updateFastlaneWithGem,
  flutterClean,
  flutterPubGet,
}

Future<void> _runAutomationMenuAction(
  BuildContext context,
  _AutomationMenuAction action,
) async {
  switch (action) {
    case _AutomationMenuAction.apiTool:
      await showApiToolDialog(context);
    case _AutomationMenuAction.apiMonitor:
      await showApiMonitorDialog(context);
    case _AutomationMenuAction.flowFin:
      await showFlowFinDialog(context);
    case _AutomationMenuAction.goldPrice:
      await showGoldPrices(context);
    case _AutomationMenuAction.safe:
      await showSafe(context);
    case _AutomationMenuAction.appGuard:
      await showAppGuard(context);
    case _AutomationMenuAction.mailCleaner:
      await showMailCleaner(context);
    case _AutomationMenuAction.diskCleaner:
      await showDiskCleaner(context);
    case _AutomationMenuAction.bundleCheck:
      await showBundleCheck(context);
    case _AutomationMenuAction.qaDesk:
      await showQaDesk(
        context,
        projectPath: Get.find<HomeController>().project.value?.path,
      );
    case _AutomationMenuAction.cloneAndroidCicd:
      await _runExtendedAction(context, _ExtendedAction.cloneAndroidCicd);
    case _AutomationMenuAction.cloneAndroidCicdFallback:
      await _runExtendedAction(
        context,
        _ExtendedAction.cloneAndroidCicdFallback,
      );
    case _AutomationMenuAction.generateAndroidJks:
      await _runExtendedAction(context, _ExtendedAction.generateAndroidJks);
    case _AutomationMenuAction.pullRemoteBranch:
      await _runExtendedAction(context, _ExtendedAction.pullRemoteBranch);
    case _AutomationMenuAction.updateFastlaneWithGem:
      await _runExtendedAction(context, _ExtendedAction.updateFastlaneWithGem);
    case _AutomationMenuAction.flutterClean:
      await _runExtendedAction(context, _ExtendedAction.flutterClean);
    case _AutomationMenuAction.flutterPubGet:
      await _runExtendedAction(context, _ExtendedAction.flutterPubGet);
  }
}

/// The header's single overflow menu: tools and the project actions
/// that need a project open.
class _AutomationMenuButton extends GetView<HomeController> {
  const _AutomationMenuButton({required this.onSelected});

  final ValueChanged<_AutomationMenuAction> onSelected;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // Project actions run commands in the checked-out repo; the tools above
      // them do not, so only the lower half is gated.
      final projectActionsEnabled =
          controller.project.value != null &&
          !controller.runner.isBusy &&
          !controller.isGeneratingAndroidKeystore.value;

      return PopupMenuButton<_AutomationMenuAction>(
        key: const Key('automation-menu'),
        tooltip: 'Thêm thao tác',
        onSelected: onSelected,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 8),
        color: AppCyberTheme.panelBackgroundStrong.withValues(alpha: 0.98),
        surfaceTintColor: Colors.transparent,
        constraints: const BoxConstraints(minWidth: 296, maxWidth: 368),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: AppCyberTheme.palette.dialogBorder),
        ),
        itemBuilder: (context) => [
          const PopupMenuItem(
            enabled: false,
            height: 28,
            child: _MenuSectionHeader(title: 'CÔNG CỤ & MODULE'),
          ),
          const PopupMenuItem(
            value: _AutomationMenuAction.apiTool,
            child: _ExtendedMenuItem(
              icon: Icons.api_outlined,
              title: 'API Tool',
              subtitle: 'Gửi và lưu request HTTP.',
            ),
          ),
          const PopupMenuItem(
            value: _AutomationMenuAction.apiMonitor,
            child: _ExtendedMenuItem(
              icon: Icons.query_stats_outlined,
              title: 'API Monitor',
              subtitle: 'Mở dashboard giám sát.',
            ),
          ),
          const PopupMenuItem(
            value: _AutomationMenuAction.flowFin,
            child: _ExtendedMenuItem(
              icon: Icons.account_balance_wallet_outlined,
              title: 'FlowFin',
              subtitle: 'Ví, ngân sách và giao dịch.',
            ),
          ),
          if (Get.isRegistered<GoldRepository>())
            const PopupMenuItem(
              value: _AutomationMenuAction.goldPrice,
              child: _ExtendedMenuItem(
                icon: Icons.monetization_on_outlined,
                title: 'Giá vàng & xăng',
                subtitle: 'Vàng SJC và giá xăng dầu Petrolimex.',
              ),
            ),
          const PopupMenuItem(
            value: _AutomationMenuAction.safe,
            child: _ExtendedMenuItem(
              icon: Icons.lock_outline_rounded,
              title: 'Két sắt',
              subtitle: 'Mật khẩu, API key, env, JSON key đã mã hoá.',
            ),
          ),
          const PopupMenuItem(
            value: _AutomationMenuAction.appGuard,
            child: _ExtendedMenuItem(
              icon: Icons.app_blocking_outlined,
              title: 'Khoá ứng dụng',
              subtitle: 'Bắt nhập mật khẩu trước khi mở app đã chọn.',
            ),
          ),
          const PopupMenuItem(
            value: _AutomationMenuAction.mailCleaner,
            child: _ExtendedMenuItem(
              icon: Icons.mark_email_unread_outlined,
              title: 'Dọn hộp thư',
              subtitle: 'Quét IMAP và xoá thư rác theo nhóm tiêu đề.',
            ),
          ),
          // Its collectors know macOS paths and tools (Xcode, simctl, brew);
          // on Windows the scan would come back all but empty.
          if (Platform.isMacOS)
            const PopupMenuItem(
              value: _AutomationMenuAction.diskCleaner,
              child: _ExtendedMenuItem(
                icon: Icons.cleaning_services_outlined,
                title: 'Dọn ổ cứng',
                subtitle: 'Build, cache Xcode/Gradle/pub, worktree cũ.',
              ),
            ),
          const PopupMenuItem(
            value: _AutomationMenuAction.bundleCheck,
            child: _ExtendedMenuItem(
              icon: Icons.fact_check_outlined,
              title: 'Kiểm tra AAB',
              subtitle: 'Build đúng không, đủ env không.',
            ),
          ),
          const PopupMenuItem(
            value: _AutomationMenuAction.qaDesk,
            child: _ExtendedMenuItem(
              icon: Icons.science_outlined,
              title: 'QA Desk · Kiểm thử',
              subtitle: 'Chạy suite test của nhiều dự án.',
            ),
          ),
          const PopupMenuDivider(),
          const PopupMenuItem(
            enabled: false,
            height: 28,
            child: _MenuSectionHeader(title: 'TÁC VỤ KỸ THUẬT & GIT'),
          ),
          PopupMenuItem(
            value: _AutomationMenuAction.cloneAndroidCicd,
            enabled: projectActionsEnabled,
            child: const _ExtendedMenuItem(
              icon: Icons.android_outlined,
              title: 'Clone Android CI/CD',
              subtitle: 'Xem trước rồi dựng Fastlane và bộ auto tool.',
            ),
          ),
          PopupMenuItem(
            value: _AutomationMenuAction.cloneAndroidCicdFallback,
            enabled: projectActionsEnabled,
            child: const _ExtendedMenuItem(
              icon: Icons.low_priority_outlined,
              title: 'Clone Android CI/CD fallback',
              subtitle: 'Dùng CI/CD không flavor, không vá Gradle.',
            ),
          ),
          PopupMenuItem(
            value: _AutomationMenuAction.generateAndroidJks,
            enabled: projectActionsEnabled,
            child: const _ExtendedMenuItem(
              icon: Icons.vpn_key_outlined,
              title: 'Tạo Android JKS',
              subtitle: 'Tạo upload keystore và cấu hình ký ngay tại máy.',
            ),
          ),
          PopupMenuItem(
            value: _AutomationMenuAction.pullRemoteBranch,
            enabled: projectActionsEnabled,
            child: const _ExtendedMenuItem(
              icon: Icons.call_received_outlined,
              title: 'Pull branch từ remote',
              subtitle: 'Chọn remote và branch rồi chạy git pull.',
            ),
          ),
          PopupMenuItem(
            value: _AutomationMenuAction.updateFastlaneWithGem,
            enabled: projectActionsEnabled,
            child: const _ExtendedMenuItem(
              icon: Icons.system_update_alt_outlined,
              title: 'Kiểm tra và cập nhật Fastlane',
              subtitle: 'Chạy fastlane --version rồi gem update cho user.',
            ),
          ),
          PopupMenuItem(
            value: _AutomationMenuAction.flutterClean,
            enabled: projectActionsEnabled,
            child: const _ExtendedMenuItem(
              icon: Icons.cleaning_services_outlined,
              title: 'Flutter clean',
              subtitle: 'Xoá artifact build của Flutter trong dự án này.',
            ),
          ),
          PopupMenuItem(
            value: _AutomationMenuAction.flutterPubGet,
            enabled: projectActionsEnabled,
            child: const _ExtendedMenuItem(
              icon: Icons.download_for_offline_outlined,
              title: 'Flutter pub get',
              subtitle: 'Tải dependency của Dart và Flutter.',
            ),
          ),
        ],
        child: Container(
          height: 36,
          width: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppCyberTheme.palette.surfaceHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: AppCyberTheme.palette.lineStrong.withValues(alpha: 0.75),
            ),
          ),
          child: const Icon(Icons.apps_rounded, size: 18),
        ),
      );
    });
  }
}

class _MenuSectionHeader extends StatelessWidget {
  const _MenuSectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: AppCyberTheme.uiTextStyle(
        size: 10.2,
        color: AppCyberTheme.palette.accent,
        weight: FontWeight.w800,
      ).copyWith(letterSpacing: 0.7),
    );
  }
}

class _AndroidCicdWarningList extends StatelessWidget {
  const _AndroidCicdWarningList({required this.warnings});

  final List<String> warnings;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: warnings.map((warning) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.warning_amber_outlined,
                size: 15,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  warning,
                  style: AppCyberTheme.dataTextStyle(
                    size: 10.8,
                    color: AppCyberTheme.textMuted,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

class _AndroidCicdChangeRow extends StatelessWidget {
  const _AndroidCicdChangeRow({required this.change});

  final AndroidCicdFileChange change;

  @override
  Widget build(BuildContext context) {
    final color = _actionColor(context, change.action);

    return Row(
      children: [
        Icon(_actionIcon(change.action), size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            change.relativePath,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppCyberTheme.dataTextStyle(
              size: 11,
              color: AppCyberTheme.textPrimary,
              weight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          _actionLabel(change.action),
          style: AppCyberTheme.dataTextStyle(
            size: 10.5,
            color: color,
            weight: FontWeight.w800,
          ),
        ),
      ],
    );
  }

  IconData _actionIcon(AndroidCicdFileAction action) {
    return switch (action) {
      AndroidCicdFileAction.add => Icons.add_circle_outline,
      AndroidCicdFileAction.overwrite => Icons.edit_outlined,
      AndroidCicdFileAction.skip => Icons.remove_circle_outline,
    };
  }

  String _actionLabel(AndroidCicdFileAction action) {
    return switch (action) {
      AndroidCicdFileAction.add => 'ADD',
      AndroidCicdFileAction.overwrite => 'OVERWRITE',
      AndroidCicdFileAction.skip => 'SKIP',
    };
  }

  Color _actionColor(BuildContext context, AndroidCicdFileAction action) {
    return switch (action) {
      AndroidCicdFileAction.add => AppCyberTheme.palette.success,
      AndroidCicdFileAction.overwrite => AppCyberTheme.palette.info,
      AndroidCicdFileAction.skip => Theme.of(context).colorScheme.error,
    };
  }
}

class _ExtendedMenuItem extends StatelessWidget {
  const _ExtendedMenuItem({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: palette.accent.withValues(alpha: 0.28),
              ),
            ),
            child: Icon(icon, size: 16, color: palette.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: AppCyberTheme.uiTextStyle(
                    size: 12.2,
                    color: AppCyberTheme.textPrimary,
                    weight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: AppCyberTheme.uiTextStyle(
                    size: 11,
                    color: AppCyberTheme.textMuted,
                    weight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CicdFlowGrid extends GetView<HomeController> {
  const _CicdFlowGrid();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final project = controller.project.value;
      if (project == null) {
        return const _StoreVersionsEmptyState(
          icon: Icons.folder_open_outlined,
          message: 'Chọn một dự án',
        );
      }

      if (project.scripts.isEmpty) {
        return const _StoreVersionsEmptyState(
          icon: Icons.terminal_outlined,
          message: 'Không tìm thấy auto tool nào',
        );
      }

      return GridView.builder(
        padding: EdgeInsets.zero,
        itemCount: project.scripts.length,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 235,
          mainAxisExtent: 152,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemBuilder: (context, index) {
          return _ScriptCard(script: project.scripts[index]);
        },
      );
    });
  }
}

class _ScriptCard extends GetView<HomeController> {
  const _ScriptCard({required this.script});

  final ReleaseScript script;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final isRunning = controller.runner.isBusy;
      final isActive = controller.runner.activeScriptPath.value == script.path;
      final accent = _colorFor(script.kind);

      return _HudCardShell(
        active: isActive,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: accent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Icon(_iconFor(script.kind), size: 17, color: accent),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    script.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              script.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppCyberTheme.uiTextStyle(
                size: 11.8,
                color: AppCyberTheme.textMuted,
              ),
            ),
            const Spacer(),
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppCyberTheme.palette.base.withValues(
                        alpha: AppCyberTheme.palette.isDark ? 0.42 : 0.65,
                      ),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      script.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.dataTextStyle(
                        size: 10.6,
                        color: AppCyberTheme.textMuted,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Chạy ${script.label}',
                  visualDensity: VisualDensity.compact,
                  onPressed: isRunning
                      ? null
                      : () {
                          if (script.kind == ReleaseScriptKind.release) {
                            showReleaseWorkflowDialog(context);
                          } else {
                            controller.runScript(script);
                          }
                        },
                  icon: isActive
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow_rounded),
                ),
              ],
            ),
          ],
        ),
      );
    });
  }

  Color _colorFor(ReleaseScriptKind kind) {
    final palette = AppCyberTheme.palette;
    return switch (kind) {
      ReleaseScriptKind.release => palette.accent,
      ReleaseScriptKind.deploy => palette.success,
      ReleaseScriptKind.versionCode ||
      ReleaseScriptKind.versionName => palette.warning,
      ReleaseScriptKind.commit || ReleaseScriptKind.merge => palette.info,
      ReleaseScriptKind.imageValidation => palette.accentAlt,
      ReleaseScriptKind.shell || ReleaseScriptKind.dartTool => palette.accent,
    };
  }

  IconData _iconFor(ReleaseScriptKind kind) {
    return switch (kind) {
      ReleaseScriptKind.release => Icons.rocket_launch_outlined,
      ReleaseScriptKind.versionCode => Icons.pin_outlined,
      ReleaseScriptKind.versionName => Icons.sell_outlined,
      ReleaseScriptKind.commit => Icons.commit_outlined,
      ReleaseScriptKind.merge => Icons.call_merge_outlined,
      ReleaseScriptKind.deploy => Icons.cloud_upload_outlined,
      ReleaseScriptKind.imageValidation => Icons.image_search_outlined,
      ReleaseScriptKind.shell => Icons.terminal_outlined,
      ReleaseScriptKind.dartTool => Icons.data_object_outlined,
    };
  }
}
