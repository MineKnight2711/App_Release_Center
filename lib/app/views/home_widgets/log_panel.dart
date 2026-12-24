part of '../home_view.dart';

/// Integrated Log & Interactive Command Console in the center column.
///
/// Owns live command output, log filtering/copying/clearing, interactive stdin
/// input, Yes/No script prompts, and process Stop — keeping everything related
/// to a running command in one place instead of split across two columns.
class _LogPanel extends StatefulWidget {
  const _LogPanel({this.isExpanded = false, this.onToggleExpand});

  final bool isExpanded;
  final VoidCallback? onToggleExpand;

  @override
  State<_LogPanel> createState() => _LogPanelState();
}

class _LogPanelState extends State<_LogPanel> {
  final _filterController = TextEditingController();
  final _stdinFocusNode = FocusNode();
  bool _showFilter = false;
  String _filterQuery = '';

  HomeController get controller => Get.find<HomeController>();

  @override
  void dispose() {
    _filterController.dispose();
    _stdinFocusNode.dispose();
    super.dispose();
  }

  void _sendInput() {
    controller.sendInput();
    _stdinFocusNode.requestFocus();
  }

  static const _headerIconConstraints = BoxConstraints.tightFor(
    width: 30,
    height: 30,
  );

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return _Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 6),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const _PanelTitle(
                          icon: Icons.receipt_long_outlined,
                          title: 'Log',
                        ),
                        Obx(() {
                          final count = controller.runner.logLines.length;
                          if (count == 0) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: palette.surfaceHighest.withValues(
                                  alpha: 0.7,
                                ),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: palette.line),
                              ),
                              child: Text(
                                '$count dòng',
                                style: AppCyberTheme.dataTextStyle(
                                  size: 10,
                                  color: AppCyberTheme.textMuted,
                                  weight: FontWeight.w700,
                                ),
                              ),
                            ),
                          );
                        }),
                        Obx(() {
                          final isRunning = controller.runner.isRunning.value;
                          final prompt = controller.runner.yesNoPrompt.value;
                          if (prompt != null) {
                            return const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: _MetaChip(
                                icon: Icons.help_outline_rounded,
                                label: 'Chờ xác nhận',
                                highlighted: true,
                              ),
                            );
                          }
                          if (isRunning) {
                            return const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: _MetaChip(
                                icon: Icons.terminal_rounded,
                                label: 'Stdin mở',
                                highlighted: true,
                              ),
                            );
                          }
                          return const SizedBox.shrink();
                        }),
                        Obx(() {
                          final code = controller.runner.exitCode.value;
                          if (code == null) return const SizedBox.shrink();

                          return Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: _MetaChip(
                              icon: code == 0
                                  ? Icons.check_circle_outline
                                  : Icons.error_outline,
                              label: 'Thoát $code',
                              highlighted: code != 0,
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (Platform.isMacOS &&
                    Get.isRegistered<RemoteControlService>())
                  IconButton(
                    tooltip: 'Log AMC Remote',
                    padding: EdgeInsets.zero,
                    constraints: _headerIconConstraints,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.phone_iphone, size: 17),
                    onPressed: () => _showArfLogs(
                      context,
                      Get.find<RemoteControlService>().arf,
                    ),
                  ),
                IconButton(
                  tooltip: _showFilter ? 'Đóng lọc log' : 'Lọc log',
                  padding: EdgeInsets.zero,
                  constraints: _headerIconConstraints,
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    setState(() {
                      _showFilter = !_showFilter;
                      if (!_showFilter) {
                        _filterController.clear();
                        _filterQuery = '';
                      }
                    });
                  },
                  icon: Icon(
                    _showFilter
                        ? Icons.filter_alt_off_outlined
                        : Icons.filter_alt_outlined,
                    size: 17,
                    color: _showFilter ? palette.accent : null,
                  ),
                ),
                // Selection only reaches the rows on screen now that the log
                // is a lazy list, so copying all of it gets its own button.
                Obx(
                  () => IconButton(
                    key: const Key('copy-home-log'),
                    tooltip: 'Sao chép log',
                    padding: EdgeInsets.zero,
                    constraints: _headerIconConstraints,
                    visualDensity: VisualDensity.compact,
                    onPressed: controller.runner.logLines.isEmpty
                        ? null
                        : () => Clipboard.setData(
                            ClipboardData(
                              text: controller.runner.logLines.join('\n'),
                            ),
                          ),
                    icon: const Icon(Icons.copy_all_outlined, size: 17),
                  ),
                ),
                IconButton(
                  key: const Key('clear-home-log'),
                  tooltip: 'Xoá log',
                  padding: EdgeInsets.zero,
                  constraints: _headerIconConstraints,
                  visualDensity: VisualDensity.compact,
                  onPressed: controller.clearLog,
                  icon: const Icon(Icons.clear_all_outlined, size: 17),
                ),
                if (widget.onToggleExpand != null)
                  IconButton(
                    tooltip: widget.isExpanded
                        ? 'Thu gọn khung log'
                        : 'Mở rộng khung log',
                    padding: EdgeInsets.zero,
                    constraints: _headerIconConstraints,
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onToggleExpand,
                    icon: Icon(
                      widget.isExpanded
                          ? Icons.close_fullscreen_outlined
                          : Icons.open_in_full_outlined,
                      size: 16,
                    ),
                  ),
              ],
            ),
          ),
          if (_showFilter)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: TextField(
                controller: _filterController,
                onChanged: (value) => setState(() => _filterQuery = value),
                decoration: InputDecoration(
                  hintText: 'Tìm trong log (vd: error, warning, step)\u2026',
                  prefixIcon: const Icon(Icons.search_outlined, size: 16),
                  suffixIcon: _filterQuery.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Xoá từ khoá',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            _filterController.clear();
                            setState(() => _filterQuery = '');
                          },
                          icon: const Icon(Icons.close, size: 15),
                        ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                ),
              ),
            ),
          Expanded(
            child: SizedBox(
              width: double.infinity,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: (palette.isClay || palette.isGlass)
                    ? (palette.isGlass && Get.isRegistered<AppSettingsService>()
                        ? Obx(() {
                            final settings = Get.find<AppSettingsService>();
                            settings.glassTransparency.value;
                            settings.glassGloss.value;
                            return Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppCyberTheme.glassWellFill(palette),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: palette.glassRimTop.withValues(
                                    alpha: palette.isDark ? 0.22 : 0.75,
                                  ),
                                ),
                              ),
                              child: Obx(
                                () => _LogLines(
                                  lines: controller.runner.logLines.toList(),
                                  filterQuery: _filterQuery,
                                  emptyLabel: tr('log.empty'),
                                  emptyStyle: AppCyberTheme.dataTextStyle(
                                    color: AppCyberTheme.textMuted,
                                  ),
                                  style: AppCyberTheme.dataTextStyle(
                                    size: 12,
                                    color: AppCyberTheme.textPrimary,
                                  ).copyWith(height: 1.38),
                                ),
                              ),
                            );
                          })
                        : Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: palette.isGlass
                                  ? AppCyberTheme.glassWellFill(palette)
                                  : palette.clayWell,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: palette.isGlass
                                    ? palette.glassRimTop.withValues(
                                        alpha: palette.isDark ? 0.22 : 0.75,
                                      )
                                    : palette.line.withValues(
                                        alpha: palette.isDark ? 0.55 : 0.65,
                                      ),
                              ),
                            ),
                            child: Obx(
                              () => _LogLines(
                                lines: controller.runner.logLines.toList(),
                                filterQuery: _filterQuery,
                                emptyLabel: 'Chưa có output',
                                emptyStyle: AppCyberTheme.dataTextStyle(
                                  color: AppCyberTheme.textMuted,
                                ),
                                style: AppCyberTheme.dataTextStyle(
                                  size: 12,
                                  color: AppCyberTheme.textPrimary,
                                ).copyWith(height: 1.38),
                              ),
                            ),
                          ))
                    : _HudCardShell(
                        padding: const EdgeInsets.all(10),
                        child: Obx(
                          () => _LogLines(
                            lines: controller.runner.logLines.toList(),
                            filterQuery: _filterQuery,
                            emptyLabel: 'Chưa có output',
                            emptyStyle: AppCyberTheme.dataTextStyle(
                              color: AppCyberTheme.textMuted,
                            ),
                            style: AppCyberTheme.dataTextStyle(
                              size: 12,
                              color: palette.hasGlow
                                  ? const Color(0xFFD9EBFF)
                                  : AppCyberTheme.textPrimary,
                            ).copyWith(height: 1.38),
                          ),
                        ),
                      ),
              ),
            ),
          ),
          // Integrated interactive stdin / Yes-No prompt + Stop console bar
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: palette.line)),
            ),
            child: Obx(() {
              final isRunning = controller.runner.isRunning.value;
              final prompt = controller.runner.yesNoPrompt.value;

              if (prompt != null) {
                return Row(
                  children: [
                    Expanded(child: _YesNoPromptActions(prompt: prompt)),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      key: const Key('command-input-stop'),
                      onPressed: isRunning ? controller.stopRun : null,
                      icon: const Icon(Icons.stop_circle_outlined, size: 17),
                      label: Text(tr('common.stop')),
                    ),
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: controller.stdinController,
                      focusNode: _stdinFocusNode,
                      enabled: isRunning,
                      onEditingComplete: () {},
                      onSubmitted: (_) => _sendInput(),
                      style: AppCyberTheme.dataTextStyle(
                        size: 11.5,
                        color: AppCyberTheme.textPrimary,
                      ),
                      decoration: InputDecoration(
                        labelText: tr('log.stdin_hint'),
                        prefixIcon: const Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const Key('command-input-send'),
                    onPressed: isRunning ? _sendInput : null,
                    icon: const Icon(Icons.send_rounded, size: 17),
                    label: Text(tr('common.send')),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.tonalIcon(
                    key: const Key('command-input-stop'),
                    onPressed: isRunning ? controller.stopRun : null,
                    icon: const Icon(Icons.stop_circle_outlined, size: 17),
                    label: const Text('Dừng'),
                  ),
                ],
              );
            }),
          ),
        ],
      ),
    );
  }
}
