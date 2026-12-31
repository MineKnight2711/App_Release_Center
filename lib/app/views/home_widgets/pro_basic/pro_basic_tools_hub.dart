part of '../../home_view.dart';

/// Ultra-minimal Flat Directory replacing the 4-column card grid in Tools Hub
/// when Pro Basic is active.
class _ProBasicToolsHubView extends StatefulWidget {
  const _ProBasicToolsHubView();

  @override
  State<_ProBasicToolsHubView> createState() => _ProBasicToolsHubViewState();
}

class _ProBasicToolsHubViewState extends State<_ProBasicToolsHubView> {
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

    return ColoredBox(
      key: const Key('tools-hub-view'),
      color: palette.base,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Minimal 1-line header
                Row(
                  children: [
                    Text(
                      tr('shell.tools'),
                      style: AppCyberTheme.uiTextStyle(
                        size: 16,
                        weight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    SizedBox(
                      width: 220,
                      height: 32,
                      child: TextField(
                        key: const Key('tools-hub-search'),
                        controller: _searchController,
                        onChanged: (v) => setState(() => _query = v),
                        style: AppCyberTheme.uiTextStyle(size: 12.5),
                        decoration: InputDecoration(
                          hintText: tr('tools.search_hint'),
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            size: 15,
                            color: palette.textMuted,
                          ),
                          suffixIcon: _query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: tr('common.clear_filter'),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 26,
                                    height: 26,
                                  ),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _query = '');
                                  },
                                  icon: const Icon(Icons.close, size: 14),
                                ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      key: const Key('tools-hub-back'),
                      onPressed: () =>
                          shell.showWorkspace(ShellWorkspace.projects),
                      child: Text(tr('shell.projects')),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Divider(height: 1, color: palette.line),
                Expanded(
                  child: matching.isEmpty
                      ? Center(
                          child: Text(
                            tr('tools.empty_match', {'query': _query}),
                            style: AppCyberTheme.uiTextStyle(
                              size: 12.5,
                              color: palette.textMuted,
                            ),
                          ),
                        )
                      : Obx(() {
                          final pinnedIds = shell.pinnedToolIds.toSet();
                          final openIds = shell.mountedToolIds.toSet();
                          final activeTool = shell.activeToolId.value;
                          if (activeTool != null) openIds.add(activeTool);

                          return ListView(
                            padding: const EdgeInsets.only(top: 14, bottom: 20),
                            children: [
                              for (final group in _AppToolGroup.values)
                                _buildGroup(
                                  context,
                                  group: group,
                                  tools: matching
                                      .where((t) => t.group == group)
                                      .toList(growable: false),
                                  pinnedIds: pinnedIds,
                                  openIds: openIds,
                                ),
                            ],
                          );
                        }),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGroup(
    BuildContext context, {
    required _AppToolGroup group,
    required List<_AppToolEntry> tools,
    required Set<String> pinnedIds,
    required Set<String> openIds,
  }) {
    if (tools.isEmpty) return const SizedBox.shrink();
    final palette = AppCyberTheme.palette;

    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              group.title,
              style: AppCyberTheme.uiTextStyle(
                size: 11.5,
                weight: FontWeight.w600,
                color: palette.textMuted,
              ),
            ),
          ),
          Divider(height: 1, color: palette.line),
          for (final tool in tools)
            Tooltip(
              message: tool.subtitle,
              waitDuration: const Duration(milliseconds: 450),
              child: _ProBasicFlatRow(
                key: Key('tools-hub-card-${tool.id}'),
                height: 42,
                onTap: () => unawaited(tool.open(context)),
                child: Row(
                  children: [
                    Icon(tool.icon, size: 16, color: palette.textMuted),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        tool.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppCyberTheme.uiTextStyle(
                          size: 13,
                          weight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    if (openIds.contains(tool.id)) ...[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: palette.success,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        tr('shell.badge_open'),
                        style: AppCyberTheme.uiTextStyle(
                          size: 11,
                          color: palette.textMuted,
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Tooltip(
                      message: pinnedIds.contains(tool.id)
                          ? tr('shell.unpin_tool')
                          : tr('shell.pin_tool'),
                      child: IconButton(
                        key: Key('tools-hub-pin-${tool.id}'),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 28,
                          height: 28,
                        ),
                        onPressed: () =>
                            unawaited(shell.togglePinTool(tool.id)),
                        icon: Icon(
                          pinnedIds.contains(tool.id)
                              ? Icons.push_pin_rounded
                              : Icons.push_pin_outlined,
                          size: 15,
                          color: pinnedIds.contains(tool.id)
                              ? palette.textPrimary
                              : palette.textFaint,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 15,
                      color: palette.textFaint,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
