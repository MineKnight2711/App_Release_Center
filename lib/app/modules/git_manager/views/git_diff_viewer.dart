import 'package:flutter/material.dart';

import '../../../theme/cyber_theme.dart';
import '../models/git_repo_state.dart';

/// Displays colorized unified diff output inside Git Manager, with an explicit
/// Staged / Unstaged switcher when a file contains changes in both the index
/// and the working tree.
class GitDiffViewer extends StatelessWidget {
  const GitDiffViewer({
    super.key,
    required this.file,
    required this.diffText,
    required this.staged,
    required this.loading,
    required this.onToggleStaged,
  });

  final GitFileChange? file;
  final String diffText;
  final bool staged;
  final bool loading;
  final ValueChanged<bool> onToggleStaged;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    if (file == null) {
      return Center(
        child: Text(
          'Chọn một file bên trái để xem diff.',
          style: AppCyberTheme.uiTextStyle(size: 12.5, color: palette.textMuted),
        ),
      );
    }

    final lines = diffText.isEmpty ? const <String>[] : diffText.split('\n');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: palette.panelStrong,
            border: Border(bottom: BorderSide(color: palette.line)),
          ),
          child: Row(
            children: [
              Icon(Icons.difference_outlined, size: 15, color: palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  file!.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppCyberTheme.dataTextStyle(
                    size: 12,
                    color: palette.textPrimary,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
              if (file!.hasBothStagedAndUnstaged) ...[
                const SizedBox(width: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Unstaged')),
                    ButtonSegment(value: true, label: Text('Staged')),
                  ],
                  selected: {staged},
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onSelectionChanged: (v) => onToggleStaged(v.single),
                ),
              ] else ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: (staged ? palette.success : palette.warning)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    staged ? 'Staged (Index)' : 'Working Tree',
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.5,
                      color: staged ? palette.success : palette.warning,
                      weight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (loading) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: lines.isEmpty
              ? Center(
                  child: Text(
                    loading
                        ? 'Đang tải diff…'
                        : 'Không có thay đổi hiển thị ở chế độ này.',
                    style: AppCyberTheme.uiTextStyle(
                      size: 12,
                      color: palette.textMuted,
                    ),
                  ),
                )
              : SelectionArea(
                  child: ListView.builder(
                    padding: const EdgeInsets.all(10),
                    itemCount: lines.length,
                    itemBuilder: (context, index) {
                      final line = lines[index];
                      Color? bg;
                      Color fg = palette.textPrimary;
                      if (line.startsWith('+++') || line.startsWith('---')) {
                        fg = palette.textMuted;
                      } else if (line.startsWith('@@')) {
                        bg = palette.accent.withValues(alpha: 0.10);
                        fg = palette.accent;
                      } else if (line.startsWith('+')) {
                        bg = palette.success.withValues(alpha: 0.12);
                        fg = palette.success;
                      } else if (line.startsWith('-')) {
                        bg = palette.danger.withValues(alpha: 0.12);
                        fg = palette.danger;
                      }
                      return Container(
                        color: bg,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        child: Text(
                          line,
                          style: AppCyberTheme.dataTextStyle(
                            size: 11.8,
                            color: fg,
                          ).copyWith(height: 1.38),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}
