import 'dart:io';

import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../mobile_cleaner/controllers/mobile_cleaner_controller.dart';
import '../../mobile_cleaner/views/mobile_cleaner_pane.dart';
import '../../shared/module_widgets.dart';
import '../controllers/disk_cleaner_controller.dart';
import '../models/cleaner_item.dart';

/// Which top-level tab [DiskCleanerView] opens on.
enum DiskCleanerTab { computer, mobile }

/// Opens the unified disk & mobile storage cleaner as a full page over the shell.
Future<void> showDiskCleaner(
  BuildContext context, {
  DiskCleanerTab? initialTab,
}) {
  if (Get.isRegistered<AppShellController>()) {
    Get.find<AppShellController>().openTool(
      'diskCleaner',
      diskCleanerTab: initialTab?.index,
    );
    return Future.value();
  }
  return Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => DiskCleanerView(initialTab: initialTab)),
  );
}

/// Scans a developer's Mac for rebuildable build output and caches, and cleans
/// connected Android (v1) / iOS (v2) devices in a second unified tab.
class DiskCleanerView extends StatefulWidget {
  const DiskCleanerView({
    super.key,
    this.controller,
    this.mobileController,
    this.initialTab,
    this.embedded = false,
  });

  /// Injected by the tests; left null the page builds its own.
  final DiskCleanerController? controller;

  /// Optional mobile cleaner controller injected by tests.
  final MobileCleanerController? mobileController;

  /// Which tab to focus initially. Defaults to [DiskCleanerTab.computer] on
  /// macOS (or when a computer [controller] is injected), and
  /// [DiskCleanerTab.mobile] on Windows/Linux.
  final DiskCleanerTab? initialTab;

  /// True when hosted directly inside the desktop workspace frame.
  final bool embedded;

  @override
  State<DiskCleanerView> createState() => _DiskCleanerViewState();
}

class _DiskCleanerViewState extends State<DiskCleanerView>
    with SingleTickerProviderStateMixin {
  late final DiskCleanerController _controller =
      widget.controller ?? DiskCleanerController();
  late final bool _ownsController = widget.controller == null;
  late final MobileCleanerController _mobileController =
      widget.mobileController ?? MobileCleanerController();
  late final bool _ownsMobileController = widget.mobileController == null;
  late final TabController _tabController;
  final _rootsField = TextEditingController();
  final Set<CleanerGroup> _collapsed = {
    for (final g in CleanerGroup.values)
      if (g.collapsedByDefault) g,
  };
  bool _showLog = false;
  Worker? _shellTabWorker;

  bool get _computerSupported => widget.controller != null || Platform.isMacOS;

  @override
  void initState() {
    super.initState();
    final startTab =
        widget.initialTab ??
        (_computerSupported ? DiskCleanerTab.computer : DiskCleanerTab.mobile);
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: startTab.index,
    );
    if (widget.embedded && Get.isRegistered<AppShellController>()) {
      final shell = Get.find<AppShellController>();
      _shellTabWorker = ever<int>(shell.diskCleanerOpenNonce, (_) {
        final idx = shell.diskCleanerInitialTab.value.clamp(0, 1);
        if (mounted && _tabController.index != idx) {
          _tabController.animateTo(idx);
        }
      });
    }
    if (_computerSupported) {
      _controller.load().then((_) {
        if (mounted) _rootsField.text = _controller.rootsText;
      });
    }
  }

  @override
  void dispose() {
    _shellTabWorker?.dispose();
    _tabController.dispose();
    _rootsField.dispose();
    if (_ownsController) _controller.dispose();
    if (_ownsMobileController) _mobileController.dispose();
    super.dispose();
  }

  Future<bool> _confirmLeaveWhileBusy() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.hourglass_top_outlined),
        title: const Text('Đang có thao tác chạy'),
        content: const Text(
          'Đóng màn hình này sẽ dừng quét, hoặc dừng dọn sau mục đang xoá dở.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Ở lại'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Đóng và dừng'),
          ),
        ],
      ),
    );
    return leave ?? false;
  }

  Future<void> _confirmClean() async {
    final items = _controller.selectedItems;
    if (items.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => _ConfirmCleanDialog(items: items),
    );
    if (ok != true || !mounted) return;
    setState(() => _showLog = true);
    await _controller.cleanSelected();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_controller, _mobileController]),
      builder: (context, _) {
        final c = _controller;
        final anyBusy = c.running || _mobileController.busy;
        return PopScope(
          canPop: !anyBusy,
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop || !mounted) return;
            final navigator = Navigator.of(context);
            if (await _confirmLeaveWhileBusy() && mounted) navigator.pop();
          },
          child: Scaffold(
            appBar: AppBar(
              automaticallyImplyLeading: !widget.embedded,
              title: Text(tr('tools.disk_cleaner_title')),
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(44),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      height: 36,
                      child: TabBar(
                        controller: _tabController,
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        tabs: [
                          Tab(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.computer_outlined, size: 16),
                                const SizedBox(width: 6),
                                Text(trBi('Máy tính', 'Computer')),
                              ],
                            ),
                          ),
                          Tab(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.smartphone_outlined, size: 16),
                                const SizedBox(width: 6),
                                Text(trBi('Thiết bị di động', 'Mobile Device')),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton.icon(
                  onPressed: () => setState(() => _showLog = !_showLog),
                  icon: Icon(
                    _showLog
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.terminal_rounded,
                    size: 18,
                  ),
                  label: Text(trBi('Nhật ký', 'Log')),
                ),
                const SizedBox(width: 12),
              ],
            ),
            body: TabBarView(
              controller: _tabController,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _computerSupported
                    ? Column(
                        children: [
                          Expanded(child: _buildList(context)),
                          if (_showLog) _LogPanel(lines: c.logLines),
                          _ActionBar(controller: c, onClean: _confirmClean),
                        ],
                      )
                    : _ComputerUnsupportedPane(
                        onSwitchToMobile: () => _tabController.animateTo(
                          DiskCleanerTab.mobile.index,
                        ),
                      ),
                MobileCleanerPane(
                  controller: _mobileController,
                  showLog: _showLog,
                  onRequestShowLog: () {
                    if (!_showLog && mounted) setState(() => _showLog = true);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildList(BuildContext context) {
    final c = _controller;
    final groups = [
      for (final g in CleanerGroup.values)
        if (c.items.any((it) => it.group == g)) g,
    ];
    final header = <Widget>[
      _DiskCard(disk: c.disk, startFree: c.startFree),
      const SizedBox(height: 12),
      _ScanCard(
        rootsField: _rootsField,
        controller: c,
        onRootsChanged: (v) => c.rootsText = v,
      ),
      _PhaseRow(controller: c),
      if (groups.isEmpty)
        ModuleCard(
          padding: const EdgeInsets.all(36),
          child: Center(
            child: Text(
              c.running
                  ? trBi('Đang quét…', 'Scanning…')
                  : trBi(
                      'Chưa có kết quả. Bấm "Quét" để bắt đầu.',
                      'No results yet. Click "Scan" to start.',
                    ),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
    ];

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      itemCount: header.length + groups.length,
      itemBuilder: (context, index) {
        if (index < header.length) return header[index];
        final group = groups[index - header.length];
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _GroupCard(
            group: group,
            controller: c,
            collapsed: _collapsed.contains(group),
            onToggle: () => setState(() {
              if (!_collapsed.remove(group)) _collapsed.add(group);
            }),
          ),
        );
      },
    );
  }
}

class _DiskCard extends StatelessWidget {
  const _DiskCard({required this.disk, required this.startFree});

  final DiskUsage disk;
  final int? startFree;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ratio = disk.total > 0 ? disk.used / disk.total : 0.0;
    final gain = startFree == null ? 0 : disk.free - startFree!;

    return ModuleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: ratio.clamp(0.0, 1.0),
              minHeight: 10,
              backgroundColor: AppCyberTheme.palette.line,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: formatBytes(disk.free),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const TextSpan(text: '  trống'),
                  ],
                ),
              ),
              Text(
                'đã dùng ${formatBytes(disk.used)} / ${formatBytes(disk.total)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (gain > 100 * 1000 * 1000)
                Text(
                  '+${formatBytes(gain)} từ lúc mở',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: AppCyberTheme.success,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ScanCard extends StatelessWidget {
  const _ScanCard({
    required this.rootsField,
    required this.controller,
    required this.onRootsChanged,
  });

  final TextEditingController rootsField;
  final DiskCleanerController controller;
  final ValueChanged<String> onRootsChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final field = TextField(
      controller: rootsField,
      onChanged: onRootsChanged,
      enabled: !controller.running,
      minLines: 2,
      maxLines: 5,
      style: AppCyberTheme.dataTextStyle(size: 12.5),
      decoration: const InputDecoration(
        labelText: 'Thư mục chứa code (mỗi dòng một thư mục)',
        helperText:
            'Tìm project Flutter / iOS / Node và git worktree trong đây. '
            'Dùng được ~/…',
        isDense: true,
      ),
    );
    final options = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message:
              'Tìm file > 1 GB và đo các thư mục lớn nhất trong Home. Lâu hơn, '
              'và macOS có thể hỏi quyền truy cập vài thư mục.',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(
                value: controller.deep,
                onChanged: controller.running
                    ? null
                    : (v) => controller.setDeep(v ?? false),
              ),
              Text('Quét sâu', style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
        const SizedBox(height: 6),
        FilledButton.icon(
          onPressed: controller.running ? null : controller.scan,
          icon: const Icon(Icons.search_rounded, size: 18),
          label: const Text('Quét'),
        ),
      ],
    );

    return ModuleCard(
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [field, const SizedBox(height: 10), options],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: field),
              const SizedBox(width: 16),
              options,
            ],
          );
        },
      ),
    );
  }
}

class _PhaseRow extends StatelessWidget {
  const _PhaseRow({required this.controller});

  final DiskCleanerController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final scannedAt = controller.scannedAt;
    Widget content;
    if (controller.running) {
      content = Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              controller.phaseText.isEmpty
                  ? 'Đang chạy…'
                  : controller.phaseText,
              style: style,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    } else if (scannedAt != null) {
      String two(int v) => v.toString().padLeft(2, '0');
      content = Text(
        'Quét lúc ${two(scannedAt.hour)}:${two(scannedAt.minute)}:'
        '${two(scannedAt.second)} · có thể dọn tối đa ~'
        '${formatBytes(controller.cleanableSize)}',
        style: style,
      );
    } else {
      content = const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 12),
      child: SizedBox(height: 20, child: content),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.group,
    required this.controller,
    required this.collapsed,
    required this.onToggle,
  });

  final CleanerGroup group;
  final DiskCleanerController controller;
  final bool collapsed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = controller.itemsIn(group);
    final hasSafe = items.any(
      (it) => it.isCleanable && it.safety == CleanerSafety.safe,
    );

    return ModuleCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
              child: Row(
                children: [
                  Icon(
                    collapsed
                        ? Icons.chevron_right_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      group.title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${items.length} mục',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (hasSafe) ...[
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: controller.running
                          ? null
                          : () => controller.selectSafe(group),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('Chọn mục an toàn'),
                    ),
                  ],
                  const Spacer(),
                  if (group != CleanerGroup.overview)
                    Text(
                      formatBytes(controller.groupSize(group)),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (!collapsed) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(38, 0, 16, 8),
              child: Text(
                group.description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            for (final item in items)
              _ItemRow(item: item, controller: controller),
          ],
        ],
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item, required this.controller});

  final CleanerItem item;
  final DiskCleanerController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final done = item.status == CleanerItemStatus.done;
    final strike = done
        ? const TextStyle(decoration: TextDecoration.lineThrough)
        : null;
    final showPath =
        item.paths.isNotEmpty &&
        item.group != CleanerGroup.overview &&
        item.group != CleanerGroup.projects &&
        item.group != CleanerGroup.worktrees;
    final command = item.commandLine;

    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: AppCyberTheme.palette.line)),
      ),
      padding: const EdgeInsets.fromLTRB(8, 6, 16, 6),
      child: Opacity(
        opacity: done ? 0.6 : 1,
        child: Row(
          children: [
            SizedBox(
              width: 40,
              child: item.isCleanable
                  ? Checkbox(
                      value: controller.selected.contains(item.id),
                      onChanged: controller.running
                          ? null
                          : (v) => controller.toggle(item, v ?? false),
                    )
                  : null,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: item.title,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        if (item.sub.isNotEmpty)
                          TextSpan(
                            text: '  ${item.sub}',
                            style: TextStyle(color: muted, fontSize: 12),
                          ),
                      ],
                      style: strike,
                    ),
                  ),
                  if (item.note.isNotEmpty)
                    Text(
                      item.note,
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  if (command != null)
                    Text(
                      '\$ $command',
                      style: AppCyberTheme.dataTextStyle(
                        size: 11.5,
                        color: muted,
                      ),
                    )
                  else if (showPath)
                    Text(
                      controller.scanner.tilde(item.paths.first),
                      style: AppCyberTheme.dataTextStyle(
                        size: 11.5,
                        color: muted,
                      ),
                    ),
                  if (item.error != null)
                    Text(
                      item.error!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            SafetyBadge(safety: item.safety),
            SizedBox(
              width: 92,
              child: Text(
                item.status == CleanerItemStatus.measuring
                    ? 'đang đo…'
                    : formatBytes(item.size),
                textAlign: TextAlign.right,
                style: item.status == CleanerItemStatus.measuring
                    ? theme.textTheme.bodySmall?.copyWith(color: muted)
                    : theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        decoration: done ? TextDecoration.lineThrough : null,
                      ),
              ),
            ),
            SizedBox(
              width: 128,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  _StatusMark(item: item),
                  if (item.paths.isNotEmpty && !done)
                    TextButton(
                      onPressed: () => controller.reveal(item),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: const Text('Finder'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusMark extends StatelessWidget {
  const _StatusMark({required this.item});

  final CleanerItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return switch (item.status) {
      CleanerItemStatus.cleaning => const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
      CleanerItemStatus.done => Flexible(
        child: Text(
          item.freed == null ? '✓ Đã dọn' : '✓ ${formatBytes(item.freed)}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: AppCyberTheme.success,
          ),
          overflow: TextOverflow.ellipsis,
        ),
      ),
      CleanerItemStatus.error => Text(
        '✗ Lỗi',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.error,
        ),
      ),
      _ => const SizedBox.shrink(),
    };
  }
}

/// The coloured capsule saying how careful to be with an item.
class SafetyBadge extends StatelessWidget {
  const SafetyBadge({super.key, required this.safety});

  final CleanerSafety safety;

  @override
  Widget build(BuildContext context) {
    final color = switch (safety) {
      CleanerSafety.safe => AppCyberTheme.success,
      CleanerSafety.caution => AppCyberTheme.warning,
      CleanerSafety.review => AppCyberTheme.danger,
      CleanerSafety.info => AppCyberTheme.textMuted,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        safety.label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _LogPanel extends StatelessWidget {
  const _LogPanel({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 180,
      width: double.infinity,
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: AppCyberTheme.palette.line)),
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.35,
        ),
      ),
      child: lines.isEmpty
          ? Center(
              child: Text(
                '(trống)',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          : ListView.builder(
              reverse: true,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              itemCount: lines.length,
              itemBuilder: (context, i) => SelectableText(
                lines[lines.length - 1 - i],
                style: AppCyberTheme.dataTextStyle(
                  size: 12,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
    );
  }
}

class _ActionBar extends StatelessWidget {
  const _ActionBar({required this.controller, required this.onClean});

  final DiskCleanerController controller;
  final VoidCallback onClean;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = controller.selectedItems;
    return Container(
      decoration: BoxDecoration(
        color: AppCyberTheme.panelBackgroundStrong,
        border: Border(top: BorderSide(color: AppCyberTheme.palette.line)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: selected.isEmpty
                ? Text(
                    'Chưa chọn mục nào',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  )
                : Text.rich(
                    TextSpan(
                      children: [
                        const TextSpan(text: 'Đã chọn '),
                        TextSpan(
                          text: '${selected.length}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const TextSpan(text: ' mục · khoảng '),
                        TextSpan(
                          text: formatBytes(controller.selectedSize),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    style: theme.textTheme.bodyLarge,
                  ),
          ),
          TextButton(
            onPressed: selected.isEmpty ? null : controller.clearSelection,
            child: const Text('Bỏ chọn'),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: selected.isEmpty || controller.running ? null : onClean,
            icon: const Icon(Icons.cleaning_services_outlined, size: 18),
            label: const Text('Dọn đã chọn'),
          ),
        ],
      ),
    );
  }
}

class _ConfirmCleanDialog extends StatelessWidget {
  const _ConfirmCleanDialog({required this.items});

  final List<CleanerItem> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final risky = items.where((i) => i.safety != CleanerSafety.safe).length;
    final total = items.fold<int>(0, (sum, i) => sum + (i.size ?? 0));

    return AlertDialog(
      icon: Icon(Icons.delete_forever_outlined, color: theme.colorScheme.error),
      title: const Text('Xác nhận dọn'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (risky > 0) ...[
              NoticeBox(
                tone: NoticeTone.warning,
                text:
                    '$risky mục không phải loại "An toàn" — đọc kỹ ghi chú '
                    'trước khi xoá.',
              ),
              const SizedBox(height: 10),
            ],
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final item in items)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: item.title,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (item.sub.isNotEmpty)
                                    TextSpan(text: ' — ${item.sub}'),
                                ],
                              ),
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            formatBytes(item.size),
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(width: 8),
                          SafetyBadge(safety: item.safety),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Tổng: ~${formatBytes(total)}. Xoá vĩnh viễn, không qua Thùng rác.',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Xoá vĩnh viễn'),
        ),
      ],
    );
  }
}

class _ComputerUnsupportedPane extends StatelessWidget {
  const _ComputerUnsupportedPane({required this.onSwitchToMobile});

  final VoidCallback onSwitchToMobile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ModuleCard(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.computer_outlined,
                  size: 40,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 10),
                Text(
                  'Dọn ổ cứng cục bộ hiện hỗ trợ macOS',
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  'Trên Windows, bạn có thể dùng ngay tab "Thiết bị di động" '
                  'để dọn bộ nhớ điện thoại Android qua USB hoặc ADB Wi-Fi.',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: onSwitchToMobile,
                  icon: const Icon(Icons.smartphone_outlined, size: 18),
                  label: const Text('Chuyển sang Thiết bị di động'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
