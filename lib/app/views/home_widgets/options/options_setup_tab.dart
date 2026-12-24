part of '../../home_view.dart';

class _CiCdSetupOptions extends StatefulWidget {
  const _CiCdSetupOptions();

  @override
  State<_CiCdSetupOptions> createState() => _CiCdSetupOptionsState();
}

class _CiCdSetupOptionsState extends State<_CiCdSetupOptions> {
  bool _showOnlyActionableChecks = false;
  bool _showOptionSelector = true;

  HomeController get controller => Get.find<HomeController>();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final snapshot = controller.cicdDependencySnapshot.value;
      final isChecking = controller.isCheckingCiCdDependencies.value;
      final isRunning = controller.isRunningCiCdInstallStep.value;
      final setupBusy = isChecking || isRunning;
      final steps = controller.cicdInstallSteps.toList(growable: false);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _HudCardShell(
            active: setupBusy,
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: _PanelTitle(
                        icon: Icons.health_and_safety_outlined,
                        title: 'Doctor',
                      ),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('cicd-doctor-check'),
                      onPressed: setupBusy
                          ? null
                          : controller.checkCiCdDependencies,
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: isChecking
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.manage_search_outlined, size: 17),
                      label: Text(isChecking ? 'Đang quét…' : 'Chạy Doctor'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _MetaChip(
                      icon: Icons.desktop_windows_outlined,
                      label: snapshot?.platform.label ?? 'Chưa kiểm tra',
                      highlighted: snapshot != null,
                    ),
                    if (snapshot != null)
                      _MetaChip(
                        icon: Icons.schedule_outlined,
                        label: _ciCdCheckedAtLabel(snapshot.checkedAt),
                      ),
                  ],
                ),
                if (snapshot != null) ...[
                  const SizedBox(height: 10),
                  _CiCdHealthSummaryBar(
                    snapshot: snapshot,
                    onlyActionable: _showOnlyActionableChecks,
                    onToggleFilter: (value) =>
                        setState(() => _showOnlyActionableChecks = value),
                  ),
                ],
                if (controller.cicdSetupStatus.value.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    controller.cicdSetupStatus.value,
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.6,
                      color: AppCyberTheme.textMuted,
                      weight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                if (snapshot == null)
                  const _CiCdEmptyState(
                    icon: Icons.search_outlined,
                    message: 'Chạy Doctor để quét dependency CI/CD trên máy.',
                  )
                else
                  _CiCdDoctorList(
                    snapshot: snapshot,
                    onlyActionable: _showOnlyActionableChecks,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _HudCardShell(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: _PanelTitle(
                        icon: Icons.playlist_add_check_outlined,
                        title: 'Hàng đợi cài đặt',
                      ),
                    ),
                    _MetaChip(
                      icon: Icons.terminal_outlined,
                      label: '${steps.length} bước',
                      highlighted: steps.isNotEmpty,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                InkWell(
                  key: const Key('toggle-cicd-selector'),
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => setState(
                    () => _showOptionSelector = !_showOptionSelector,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(
                          _showOptionSelector
                              ? Icons.expand_more_rounded
                              : Icons.chevron_right_rounded,
                          size: 17,
                          color: AppCyberTheme.textMuted,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            'Chọn công cụ cần cài (${controller.selectedCiCdSetupOptionIds.length})',
                            style: AppCyberTheme.uiTextStyle(
                              size: 11.6,
                              color: AppCyberTheme.textMuted,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showOptionSelector) ...[
                  const SizedBox(height: 6),
                  _CiCdSetupOptionSelector(snapshot: snapshot),
                ],
                const Divider(height: 18),
                if (snapshot == null)
                  const _CiCdEmptyState(
                    icon: Icons.fact_check_outlined,
                    message: 'Hàng đợi hiện ra sau khi Doctor quét xong.',
                  )
                else if (steps.isEmpty)
                  const _CiCdEmptyState(
                    icon: Icons.verified_outlined,
                    message: 'Không có bước cài nào cho các công cụ đã chọn.',
                  )
                else
                  ...steps.map((step) => _CiCdInstallStepTile(step: step)),
              ],
            ),
          ),
          const SizedBox(height: 10),
          const _CiCdSetupLogs(),
        ],
      );
    });
  }
}

class _CiCdHealthSummaryBar extends StatelessWidget {
  const _CiCdHealthSummaryBar({
    required this.snapshot,
    required this.onlyActionable,
    required this.onToggleFilter,
  });

  final CiCdDependencySnapshot snapshot;
  final bool onlyActionable;
  final ValueChanged<bool> onToggleFilter;

  @override
  Widget build(BuildContext context) {
    final checks = snapshot.checks;
    final total = checks.length;
    final installed = checks
        .where((c) => c.status == CiCdDependencyStatus.installed)
        .length;
    final actionable = checks.where((c) => c.isActionable).length;
    final ratio = total == 0 ? 0.0 : installed / total;
    final palette = AppCyberTheme.palette;
    final barColor = actionable == 0 ? palette.success : palette.warning;

    return Container(
      key: const Key('cicd-health-summary'),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: AppCyberTheme.panelBackgroundStrong.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                actionable == 0
                    ? Icons.verified_rounded
                    : Icons.build_circle_outlined,
                size: 15,
                color: barColor,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  actionable == 0
                      ? 'Sẵn sàng · $installed/$total công cụ đạt chuẩn'
                      : 'Đạt $installed/$total · Cần xử lý $actionable mục',
                  style: AppCyberTheme.uiTextStyle(
                    size: 11.3,
                    color: AppCyberTheme.textPrimary,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
              if (actionable > 0)
                InkWell(
                  key: const Key('cicd-filter-actionable'),
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => onToggleFilter(!onlyActionable),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: onlyActionable
                          ? palette.accent.withValues(alpha: 0.2)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: onlyActionable ? palette.accent : palette.line,
                      ),
                    ),
                    child: Text(
                      onlyActionable ? 'Chỉ lỗi ($actionable)' : 'Lọc cần cài',
                      style: AppCyberTheme.dataTextStyle(
                        size: 9.8,
                        color: onlyActionable
                            ? palette.accent
                            : AppCyberTheme.textMuted,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              minHeight: 4,
              value: ratio,
              color: barColor,
              backgroundColor: palette.line.withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _CiCdDoctorList extends StatelessWidget {
  const _CiCdDoctorList({required this.snapshot, this.onlyActionable = false});

  final CiCdDependencySnapshot snapshot;
  final bool onlyActionable;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (final group in CiCdSetupGroup.values) {
      final checks = snapshot
          .checksForGroup(group)
          .where((c) => !onlyActionable || c.isActionable)
          .toList(growable: false);
      if (checks.isEmpty) continue;
      if (children.isNotEmpty) children.add(const SizedBox(height: 8));
      children.add(
        Text(
          group.label,
          style: AppCyberTheme.dataTextStyle(
            size: 11.2,
            color: AppCyberTheme.textPrimary,
            weight: FontWeight.w800,
          ),
        ),
      );
      children.add(const SizedBox(height: 4));
      for (final check in checks) {
        children.add(_CiCdDependencyRow(check: check));
      }
    }
    if (children.isEmpty) {
      return const _CiCdEmptyState(
        icon: Icons.verified_outlined,
        message: 'Tất cả công cụ đều đã sẵn sàng, không có mục cần cài.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}

class _CiCdDependencyRow extends StatelessWidget {
  const _CiCdDependencyRow({required this.check});

  final CiCdDependencyCheck check;

  @override
  Widget build(BuildContext context) {
    final color = _ciCdStatusColor(check.status);
    final detailParts = [
      if (check.version.trim().isNotEmpty) check.version.trim(),
      if (check.detail.trim().isNotEmpty) check.detail.trim(),
    ];

    return Container(
      key: Key('cicd-check-${check.id}'),
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: AppCyberTheme.lineBlue.withValues(alpha: 0.22),
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(_ciCdStatusIcon(check.status), size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        check.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppCyberTheme.dataTextStyle(
                          size: 11.4,
                          color: AppCyberTheme.textPrimary,
                          weight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _CiCdStatusChip(status: check.status),
                  ],
                ),
                if (detailParts.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    detailParts.join(' - '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.4,
                      color: AppCyberTheme.textMuted,
                      weight: FontWeight.w600,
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

class _CiCdSetupOptionSelector extends StatelessWidget {
  const _CiCdSetupOptionSelector({required this.snapshot});

  final CiCdDependencySnapshot? snapshot;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (final group in CiCdSetupGroup.values) {
      final options = CiCdSetupCatalog.optionsForGroup(group)
          .where((option) {
            if (snapshot == null) return true;
            return _ciCdChecksForOption(snapshot!, option).isNotEmpty;
          })
          .toList(growable: false);
      if (options.isEmpty) continue;
      if (children.isNotEmpty) children.add(const SizedBox(height: 8));
      children.add(_CiCdSetupGroupHeader(group: group, options: options));
      children.add(const SizedBox(height: 4));
      for (final option in options) {
        children.add(_CiCdSetupOptionTile(option: option, snapshot: snapshot));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}

class _CiCdSetupGroupHeader extends GetView<HomeController> {
  const _CiCdSetupGroupHeader({required this.group, required this.options});

  final CiCdSetupGroup group;
  final List<CiCdSetupOption> options;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final selectedIds = controller.selectedCiCdSetupOptionIds;
      final selectedCount = options
          .where((option) => selectedIds.contains(option.id))
          .length;
      final selected = selectedCount == options.length
          ? true
          : selectedCount == 0
          ? false
          : null;
      return InkWell(
        key: Key('cicd-group-${group.name}'),
        borderRadius: BorderRadius.circular(8),
        onTap: () {
          controller.setCiCdSetupGroupSelected(group, selected != true);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              Checkbox(
                tristate: true,
                value: selected,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                onChanged: (value) {
                  controller.setCiCdSetupGroupSelected(group, value ?? true);
                },
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  group.label,
                  style: AppCyberTheme.dataTextStyle(
                    size: 11.6,
                    color: AppCyberTheme.textPrimary,
                    weight: FontWeight.w900,
                  ),
                ),
              ),
              _MetaChip(
                icon: Icons.checklist_outlined,
                label: '$selectedCount/${options.length}',
                highlighted: selectedCount > 0,
              ),
            ],
          ),
        ),
      );
    });
  }
}

class _CiCdSetupOptionTile extends GetView<HomeController> {
  const _CiCdSetupOptionTile({required this.option, required this.snapshot});

  final CiCdSetupOption option;
  final CiCdDependencySnapshot? snapshot;

  @override
  Widget build(BuildContext context) {
    final checks = snapshot == null
        ? const <CiCdDependencyCheck>[]
        : _ciCdChecksForOption(snapshot!, option);
    final status = _ciCdOptionStatus(checks);
    final detail = _ciCdOptionDetail(option, checks);

    return Obx(() {
      final selected = controller.selectedCiCdSetupOptionIds.contains(
        option.id,
      );
      return InkWell(
        key: Key('cicd-option-${option.id}'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => controller.toggleCiCdSetupOption(option.id, !selected),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: AppCyberTheme.lineBlue.withValues(alpha: 0.18),
              ),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
                value: selected,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                onChanged: (value) {
                  controller.toggleCiCdSetupOption(option.id, value ?? true);
                },
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            option.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppCyberTheme.dataTextStyle(
                              size: 11.2,
                              color: AppCyberTheme.textPrimary,
                              weight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (status != null) ...[
                          const SizedBox(width: 8),
                          _CiCdStatusChip(status: status),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.dataTextStyle(
                        size: 10.2,
                        color: AppCyberTheme.textMuted,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

class _CiCdInstallStepTile extends GetView<HomeController> {
  const _CiCdInstallStepTile({required this.step});

  final CiCdInstallStep step;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final isBusy =
          controller.runner.isBusy ||
          controller.isRunningCiCdInstallStep.value ||
          controller.isCheckingCiCdDependencies.value;

      return Container(
        key: Key('cicd-step-${step.id}'),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: AppCyberTheme.lineBlue.withValues(alpha: 0.22),
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  step.isManual
                      ? Icons.open_in_new_outlined
                      : Icons.terminal_outlined,
                  size: 18,
                  color: AppCyberTheme.electricBlue,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        step.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppCyberTheme.dataTextStyle(
                          size: 11.4,
                          color: AppCyberTheme.textPrimary,
                          weight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      _CiCdCommandPreview(command: step.commandPreview),
                    ],
                  ),
                ),
              ],
            ),
            if (step.description.trim().isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                step.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppCyberTheme.dataTextStyle(
                  size: 10.2,
                  color: AppCyberTheme.textMuted,
                  weight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 7),
            Align(
              alignment: Alignment.centerRight,
              child: step.isManual
                  ? OutlinedButton.icon(
                      key: Key('cicd-open-${step.id}'),
                      onPressed: isBusy
                          ? null
                          : () => controller.openCiCdInstallFallback(step),
                      icon: const Icon(Icons.open_in_new_outlined),
                      label: const Text('Mở hướng dẫn'),
                    )
                  : FilledButton.tonalIcon(
                      key: Key('cicd-run-${step.id}'),
                      onPressed: isBusy
                          ? null
                          : () => _confirmCiCdInstallStep(context, step),
                      icon: const Icon(Icons.play_arrow_outlined),
                      label: const Text('Chạy'),
                    ),
            ),
          ],
        ),
      );
    });
  }
}

class _CiCdSetupLogs extends GetView<HomeController> {
  const _CiCdSetupLogs();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final logs = controller.runner.logLines.toList(growable: false);
      final visibleLogs = logs.length > 8
          ? logs.sublist(logs.length - 8)
          : logs;

      return _HudCardShell(
        active: controller.runner.isRunning.value,
        padding: const EdgeInsets.all(10),
        child: Column(
          key: const Key('cicd-setup-log-preview'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: _PanelTitle(
                    icon: Icons.subject_outlined,
                    title: 'Log gần nhất',
                  ),
                ),
                if (logs.isNotEmpty)
                  _MetaChip(
                    icon: Icons.notes_outlined,
                    label: '${logs.length} dòng',
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (visibleLogs.isEmpty)
              const _CiCdEmptyState(
                icon: Icons.notes_outlined,
                message: 'Log sẽ hiện ở đây khi các bước thiết lập chạy.',
              )
            else
              ...visibleLogs.map(
                (line) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    line,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.2,
                      color: AppCyberTheme.textMuted,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    });
  }
}

class _CiCdStatusChip extends StatelessWidget {
  const _CiCdStatusChip({required this.status});

  final CiCdDependencyStatus status;

  @override
  Widget build(BuildContext context) {
    final color = _ciCdStatusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(
          alpha: AppCyberTheme.palette.hasGlow
              ? 0.13
              : (AppCyberTheme.palette.isDark ? 0.14 : 0.08),
        ),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        status.label,
        style: AppCyberTheme.dataTextStyle(
          size: 9.8,
          color: color,
          weight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _CiCdCommandPreview extends StatelessWidget {
  const _CiCdCommandPreview({required this.command});

  final String command;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: AppCyberTheme.panelBackgroundStrong.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: AppCyberTheme.lineBlue.withValues(alpha: 0.25),
        ),
      ),
      child: Text(
        command,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: AppCyberTheme.dataTextStyle(
          size: 10.1,
          color: AppCyberTheme.textPrimary,
          weight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _CiCdEmptyState extends StatelessWidget {
  const _CiCdEmptyState({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: AppCyberTheme.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: AppCyberTheme.dataTextStyle(
              size: 10.8,
              color: AppCyberTheme.textMuted,
              weight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

Future<void> _confirmCiCdInstallStep(
  BuildContext context,
  CiCdInstallStep step,
) async {
  final controller = Get.find<HomeController>();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: Text(step.label),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Xem trước lệnh'),
            const SizedBox(height: 8),
            _CiCdCommandPreview(command: step.commandPreview),
            if (step.workingDirectory.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Thư mục làm việc: ${step.workingDirectory}'),
            ],
            if (step.requiresConfirmation) ...[
              const SizedBox(height: 10),
              const Text(
                'Việc này có thể cài công cụ, cập nhật package, hoặc mở prompt hỏi đáp.',
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Huỷ'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            icon: const Icon(Icons.play_arrow_outlined),
            label: const Text('Chạy'),
          ),
        ],
      );
    },
  );
  if (confirmed == true) {
    await controller.runCiCdInstallStep(step);
  }
}

List<CiCdDependencyCheck> _ciCdChecksForOption(
  CiCdDependencySnapshot snapshot,
  CiCdSetupOption option,
) {
  return snapshot.checks
      .where((check) => option.coversCheck(check.id))
      .toList(growable: false);
}

CiCdDependencyStatus? _ciCdOptionStatus(List<CiCdDependencyCheck> checks) {
  if (checks.isEmpty) return null;
  const priority = [
    CiCdDependencyStatus.error,
    CiCdDependencyStatus.outdated,
    CiCdDependencyStatus.missing,
    CiCdDependencyStatus.manual,
    CiCdDependencyStatus.unsupported,
    CiCdDependencyStatus.installed,
  ];
  for (final status in priority) {
    if (checks.any((check) => check.status == status)) return status;
  }
  return checks.first.status;
}

String _ciCdOptionDetail(
  CiCdSetupOption option,
  List<CiCdDependencyCheck> checks,
) {
  if (checks.isEmpty) return option.description;
  final primary = checks.firstWhere(
    (check) => check.isActionable,
    orElse: () => checks.first,
  );
  final detailParts = [
    option.description,
    if (primary.version.trim().isNotEmpty) primary.version.trim(),
    if (primary.detail.trim().isNotEmpty) primary.detail.trim(),
  ];
  return detailParts.join(' - ');
}

Color _ciCdStatusColor(CiCdDependencyStatus status) {
  return switch (status) {
    CiCdDependencyStatus.installed => AppCyberTheme.neonGreen,
    CiCdDependencyStatus.missing => Colors.orangeAccent,
    CiCdDependencyStatus.outdated => Colors.amberAccent,
    CiCdDependencyStatus.manual => AppCyberTheme.electricBlue,
    CiCdDependencyStatus.unsupported => AppCyberTheme.textMuted,
    CiCdDependencyStatus.error => Colors.redAccent,
  };
}

IconData _ciCdStatusIcon(CiCdDependencyStatus status) {
  return switch (status) {
    CiCdDependencyStatus.installed => Icons.check_circle_outline,
    CiCdDependencyStatus.missing => Icons.error_outline,
    CiCdDependencyStatus.outdated => Icons.update_outlined,
    CiCdDependencyStatus.manual => Icons.touch_app_outlined,
    CiCdDependencyStatus.unsupported => Icons.block_outlined,
    CiCdDependencyStatus.error => Icons.report_gmailerrorred_outlined,
  };
}

String _ciCdCheckedAtLabel(DateTime value) {
  String twoDigits(int number) => number.toString().padLeft(2, '0');
  return '${twoDigits(value.hour)}:${twoDigits(value.minute)}';
}
