part of '../home_view.dart';

/// Full-canvas categorized dashboard replacing the overflowing 17-item menu.
///
/// Groups all standalone modules cleanly with diacritic-free instant filtering,
/// "Đang mở" badges for active embedded sessions, and 1-click pinning onto the
/// left Activity Rail.
class _ToolsHubView extends StatefulWidget {
  const _ToolsHubView();

  @override
  State<_ToolsHubView> createState() => _ToolsHubViewState();
}

class _ToolsHubViewState extends State<_ToolsHubView> {
  final _searchController = TextEditingController();
  String _query = '';

  AppShellController get shell => Get.find<AppShellController>();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    if (palette.isProBasic) {
      return const _ProBasicToolsHubView();
    }
    final foldedQuery = _foldForPaletteSearch(_query);
    final allTools = _availableAppTools();

    final matching = foldedQuery.isEmpty
        ? allTools
        : allTools.where((tool) {
            final haystack = _foldForPaletteSearch(
              '${tool.title} ${tool.subtitle} ${tool.group.title} '
              '${tool.keywords.join(' ')}',
            );
            return foldedQuery
                .split(RegExp(r'\s+'))
                .where((token) => token.isNotEmpty)
                .every(haystack.contains);
          }).toList();

    return Container(
      key: const Key('tools-hub-view'),
      padding: const EdgeInsets.all(14),
      child: _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 10,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _PanelTitle(
                      icon: Icons.grid_view_rounded,
                      title: tr('shell.tools_hub'),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: palette.surfaceHighest.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: palette.line),
                      ),
                      child: Text(
                        '${allTools.length}',
                        style: AppCyberTheme.dataTextStyle(
                          size: 10.6,
                          color: AppCyberTheme.textMuted,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 240,
                      child: TextField(
                        key: const Key('tools-hub-search'),
                        controller: _searchController,
                        onChanged: (v) => setState(() => _query = v),
                        decoration: InputDecoration(
                          hintText: tr('tools.search_hint'),
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: 17,
                          ),
                          suffixIcon: _query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: tr('common.clear_filter'),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _query = '');
                                  },
                                  icon: const Icon(Icons.close, size: 15),
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      key: const Key('tools-hub-back'),
                      onPressed: () =>
                          shell.showWorkspace(ShellWorkspace.projects),
                      icon: const Icon(Icons.arrow_back_rounded, size: 17),
                      label: Text(tr('shell.back_to_projects')),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            Divider(height: 1, color: palette.line),
            const SizedBox(height: 14),
            Expanded(
              child: matching.isEmpty
                  ? Center(
                      child: Text(
                        tr('tools.empty_match', {'query': _query}),
                        style: AppCyberTheme.uiTextStyle(
                          size: 13,
                          color: AppCyberTheme.textMuted,
                        ),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final cols = constraints.maxWidth >= 1060
                            ? 4
                            : constraints.maxWidth >= 760
                            ? 3
                            : constraints.maxWidth >= 460
                            ? 2
                            : 1;
                        return Obx(() {
                          final pinnedIds = shell.pinnedToolIds.toSet();
                          final openIds = shell.mountedToolIds.toSet();
                          final activeTool = shell.activeToolId.value;
                          if (activeTool != null) openIds.add(activeTool);

                          return SingleChildScrollView(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final group in _AppToolGroup.values)
                                  _buildGroupSection(
                                    context,
                                    group: group,
                                    tools: matching
                                        .where((t) => t.group == group)
                                        .toList(),
                                    pinnedIds: pinnedIds,
                                    openIds: openIds,
                                    columns: cols,
                                  ),
                              ],
                            ),
                          );
                        });
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupSection(
    BuildContext context, {
    required _AppToolGroup group,
    required List<_AppToolEntry> tools,
    required Set<String> pinnedIds,
    required Set<String> openIds,
    required int columns,
  }) {
    if (tools.isEmpty) return const SizedBox.shrink();
    final palette = AppCyberTheme.palette;

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(group.icon, size: 16, color: palette.accent),
              const SizedBox(width: 8),
              Text(
                group.title,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(
                  color: palette.surfaceHighest.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: palette.line),
                ),
                child: Text(
                  '${tools.length}',
                  style: AppCyberTheme.dataTextStyle(
                    size: 10.2,
                    color: AppCyberTheme.textMuted,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              mainAxisExtent: 110,
            ),
            itemCount: tools.length,
            itemBuilder: (context, index) {
              final tool = tools[index];
              final isPinned = pinnedIds.contains(tool.id);
              final isOpen = openIds.contains(tool.id);
              return _ToolHubCard(
                tool: tool,
                pinned: isPinned,
                isOpen: isOpen,
                onOpen: () => unawaited(tool.open(context)),
                onTogglePin: () => unawaited(shell.togglePinTool(tool.id)),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ToolHubCard extends StatelessWidget {
  const _ToolHubCard({
    required this.tool,
    required this.pinned,
    required this.isOpen,
    required this.onOpen,
    required this.onTogglePin,
  });

  final _AppToolEntry tool;
  final bool pinned;
  final bool isOpen;
  final VoidCallback onOpen;
  final VoidCallback onTogglePin;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final tint = tool.accentColor(palette);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('tools-hub-card-${tool.id}'),
        borderRadius: BorderRadius.circular(10),
        onTap: onOpen,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: AppCyberTheme.gridShellDecoration(
            active: pinned || isOpen,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: tint.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: tint.withValues(alpha: 0.4)),
                    ),
                    child: Icon(tool.icon, size: 18, color: tint),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      tool.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (isOpen)
                    Container(
                      margin: const EdgeInsets.only(right: 4),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: palette.success.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: palette.success.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Text(
                        'Đang mở',
                        style: AppCyberTheme.uiTextStyle(
                          size: 9.8,
                          color: palette.success,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ),
                  Tooltip(
                    message: pinned
                        ? 'Bỏ ghim khỏi thanh dọc bên trái'
                        : 'Ghim lên thanh dọc bên trái',
                    child: IconButton(
                      key: Key('tools-hub-pin-${tool.id}'),
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 30,
                        height: 30,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: onTogglePin,
                      icon: Icon(
                        pinned
                            ? Icons.push_pin_rounded
                            : Icons.push_pin_outlined,
                        size: 16,
                        color: pinned ? palette.accent : AppCyberTheme.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Text(
                  tool.subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppCyberTheme.uiTextStyle(
                    size: 11.8,
                    color: AppCyberTheme.textMuted,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
