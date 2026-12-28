import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../theme/cyber_theme.dart';
import '../models/plan_reminder.dart';
import '../models/work_item.dart';
import '../services/deadline.dart';
import '../services/plan_progress_service.dart';
import '../theme/studio_surfaces.dart';
import '../theme/studio_tokens.dart';
import 'studio_chip.dart';
import 'studio_popover.dart';

/// Card actions. [onDue] receives the card's rect to anchor the picker.
class TicketCard extends StatefulWidget {
  const TicketCard({
    super.key,
    required this.item,
    required this.all,
    required this.onOpen,
    this.onStatus,
    this.onDue,
    this.onClearDue,
    this.onMoveProject,
    this.projectLabel,
    this.reminder,
    this.now,
    this.draggable = false,
    this.dragging = false,
  });
  final PlanReminder? reminder;
  final WorkItem item;
  final List<WorkItem> all;
  final VoidCallback onOpen;
  final ValueChanged<WorkStatus>? onStatus;
  final ValueChanged<Rect?>? onDue;
  final VoidCallback? onClearDue;
  final VoidCallback? onMoveProject;

  /// Shown next to the code when the board spans several projects.
  final String? projectLabel;
  final DateTime? now;
  final bool draggable;
  final bool dragging;

  @override
  State<TicketCard> createState() => _TicketCardState();
}

class _TicketCardState extends State<TicketCard> {
  bool hovered = false, focused = false;
  bool get _actions =>
      widget.onStatus != null ||
      widget.onDue != null ||
      widget.onMoveProject != null;

  Future<void> _menu(Offset position) async {
    final tokens = StudioTokens.of(context);
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final item = widget.item;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        position & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        if (widget.onStatus != null) ...[
          const PopupMenuItem(
            enabled: false,
            height: 28,
            child: Text('Chuyển sang'),
          ),
          for (final s in WorkStatus.values)
            PopupMenuItem(
              value: 'status:${s.name}',
              enabled: s != item.status,
              height: 36,
              child: Row(
                children: [
                  Icon(Icons.circle, size: 9, color: tokens.status(s)),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(s.label, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
        ],
        if (widget.onDue != null) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'due',
            height: 36,
            child: Row(
              children: [
                const Icon(Icons.event_outlined, size: 17),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    item.dueAtUtc == null ? 'Đặt hạn…' : 'Sửa hạn…',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          if (item.dueAtUtc != null && widget.onClearDue != null)
            const PopupMenuItem(
              value: 'clear-due',
              height: 36,
              child: Row(
                children: [
                  Icon(Icons.event_busy_outlined, size: 17),
                  SizedBox(width: 10),
                  Flexible(
                    child: Text('Bỏ hạn', overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
        ],
        if (widget.onMoveProject != null) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: 'move-project',
            height: 36,
            child: Row(
              children: [
                Icon(Icons.drive_file_move_outline, size: 17),
                SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'Chuyển sang dự án…',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
    if (!mounted || action == null) return;
    if (action == 'due') {
      widget.onDue?.call(rectOf(context));
    } else if (action == 'clear-due') {
      widget.onClearDue?.call();
    } else if (action == 'move-project') {
      widget.onMoveProject?.call();
    } else if (action.startsWith('status:')) {
      widget.onStatus?.call(WorkStatus.values.byName(action.substring(7)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final item = widget.item;
    final now = widget.now ?? DateTime.now();
    final statusColor = tokens.status(item.status);
    final typeColor = tokens.workTypeColor(item.type);
    final priorityColor = tokens.priority(item.priority);
    final stripeColor =
        priorityColor ??
        (item.type == WorkType.plan
            ? typeColor.withValues(alpha: 0.78)
            : item.type == WorkType.note
            ? typeColor.withValues(alpha: 0.72)
            : null);

    final progress = PlanProgress(item, widget.all);
    final parent = widget.all.where((i) => i.id == item.parentId).firstOrNull;
    final childDue = item.type == WorkType.plan && item.dueAtUtc == null
        ? nearestChildDue(item, widget.all)
        : null;
    final lateChildren = item.type == WorkType.plan
        ? overdueChildren(item, widget.all, now)
        : 0;
    final reminder = widget.reminder;
    final muted = tokens.muted;
    final neutral = ToneColors(
      muted,
      palette.isDark
          ? palette.surfaceHighest.withValues(alpha: 0.45)
          : palette.surfaceHighest,
      tokens.line,
    );

    final meta = <Widget>[
      if (item.dueAtUtc != null) DeadlineChip(item: item, now: now),
      if (childDue != null)
        StudioChip(
          label: 'Task ${dueLabel(childDue, now)}',
          icon: Icons.subdirectory_arrow_right_rounded,
          tone: tokens.due(dueState(childDue, now)),
          tooltip:
              'Hạn gần nhất của task: ${childDue.code} · ${dueFull(childDue)}',
        ),
      if (lateChildren > 0)
        StudioChip(
          label: '$lateChildren task trễ',
          tone: tokens.due(DueState.overdue),
        ),
      if (reminder != null)
        StudioChip(
          label: _reminderShort(reminder.eligibleAt, now),
          icon: reminder.intervalMinutes == null
              ? Icons.alarm_rounded
              : Icons.repeat_rounded,
          tone: tokens.tone(palette.accent),
          tooltip:
              '${reminderCountdown(reminder.eligibleAt, now)} · ${studioDate(reminder.eligibleAt)}',
        ),
      if (progress.total > 0)
        StudioChip(
          label: '${progress.done}/${progress.total}',
          leading: SizedBox(
            width: 11,
            height: 11,
            child: CircularProgressIndicator(
              value: progress.fraction,
              strokeWidth: 2,
              color: progress.done == progress.total
                  ? palette.success
                  : statusColor,
              backgroundColor: tokens.line,
            ),
          ),
          tone: neutral,
          tooltip: progress.label,
        ),
      if (item.notes.isNotEmpty)
        StudioChip(
          label: '${item.notes.length}',
          icon: Icons.chat_bubble_outline_rounded,
          tone: neutral,
          tooltip: '${item.notes.length} ghi chú',
        ),
    ];

    final showMenuButton = _actions && (hovered || focused) && !widget.dragging;
    final showGrip =
        widget.draggable && (hovered || widget.dragging) && !focused;
    final headerText = [
      item.code,
      if (item.type != WorkType.task) workTypeLabels[item.type],
      ?widget.projectLabel,
    ].join(' · ');

    return Semantics(
      label:
          '${item.code}, ${item.title}, ${item.status.label}'
          '${item.dueAtUtc == null ? '' : ', hạn ${dueLabel(item, now)}'}',
      button: true,
      child: MouseRegion(
        cursor: widget.dragging
            ? SystemMouseCursors.grabbing
            : (widget.draggable
                  ? SystemMouseCursors.grab
                  : SystemMouseCursors.click),
        onEnter: (_) => setState(() => hovered = true),
        onExit: (_) => setState(() => hovered = false),
        child: StudioCardSurface(
          cardKey: ValueKey('ticket-${item.id}'),
          active: hovered || focused || widget.dragging,
          elevated: widget.dragging,
          accentColor: priorityColor ?? statusColor,
          child: Stack(
              children: [
                CallbackShortcuts(
                  bindings: {
                    if (widget.onDue != null)
                      const SingleActivator(LogicalKeyboardKey.keyD): () =>
                          widget.onDue!(rectOf(context)),
                    if (widget.onMoveProject != null)
                      const SingleActivator(LogicalKeyboardKey.keyM):
                          widget.onMoveProject!,
                    if (widget.onStatus != null)
                      for (var n = 0; n < WorkStatus.values.length; n++)
                        SingleActivator(_digits[n]): () {
                          if (WorkStatus.values[n] != item.status) {
                            widget.onStatus!(WorkStatus.values[n]);
                          }
                        },
                  },
                  child: InkWell(
                    onTap: widget.onOpen,
                    onFocusChange: (v) => setState(() => focused = v),
                    onSecondaryTapUp: _actions
                        ? (d) => _menu(d.globalPosition)
                        : null,
                    borderRadius: BorderRadius.circular(tokens.radiusCard),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        stripeColor == null ? 12 : 14,
                        10,
                        10,
                        11,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. Top meta row: type badge + code/project + priority + actions
                          Row(
                            children: [
                              _TypeIconBadge(
                                type: item.type,
                                color: item.type == WorkType.task
                                    ? statusColor
                                    : typeColor,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  headerText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppCyberTheme.dataTextStyle(
                                    size: 10.8,
                                    color: muted,
                                    weight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (priorityColor != null) ...[
                                const SizedBox(width: 4),
                                Tooltip(
                                  message: 'Ưu tiên ${item.priority}',
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5.5,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: priorityColor.withValues(
                                        alpha: palette.isDark ? 0.18 : 0.12,
                                      ),
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: priorityColor.withValues(
                                          alpha: 0.45,
                                        ),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.flag_rounded,
                                          size: 11,
                                          color: priorityColor,
                                        ),
                                        const SizedBox(width: 2),
                                        Text(
                                          item.priority,
                                          style: AppCyberTheme.dataTextStyle(
                                            size: 10,
                                            color: priorityColor,
                                            weight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                              if (showGrip) ...[
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.drag_indicator_rounded,
                                  size: 15,
                                  color: tokens.faint,
                                ),
                              ],
                              SizedBox(
                                width: showMenuButton ? 24 : 0,
                                height: 22,
                                child: showMenuButton
                                    ? Builder(
                                        builder: (context) => IconButton(
                                          tooltip: 'Thao tác',
                                          style: tokens.quietIcon.copyWith(
                                            minimumSize:
                                                const WidgetStatePropertyAll(
                                                  Size(24, 22),
                                                ),
                                            fixedSize:
                                                const WidgetStatePropertyAll(
                                                  Size(24, 22),
                                                ),
                                          ),
                                          iconSize: 16,
                                          onPressed: () {
                                            final r = rectOf(context);
                                            if (r != null) _menu(r.bottomLeft);
                                          },
                                          icon: const Icon(Icons.more_horiz),
                                        ),
                                      )
                                    : null,
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),

                          // 2. Title
                          Text(
                            item.title,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              fontSize: 13.2,
                              height: 1.38,
                              color: palette.textPrimary,
                            ),
                          ),

                          // Note body preview snippet
                          if (item.type == WorkType.note &&
                              item.body.trim().isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                item.body.replaceAll(RegExp(r'[#*`>]'), ''),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: muted,
                                  height: 1.4,
                                ),
                              ),
                            ),

                          // Plan visual progress bar when it has child tasks
                          if (item.type == WorkType.plan && progress.total > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: progress.fraction,
                                  minHeight: 4,
                                  color: progress.done == progress.total
                                      ? palette.success
                                      : typeColor,
                                  backgroundColor: tokens.line.withValues(
                                    alpha: 0.45,
                                  ),
                                ),
                              ),
                            ),

                          // Blocked callout
                          if (item.status == WorkStatus.blocked &&
                              item.blockedReason.trim().isNotEmpty)
                            Container(
                              margin: const EdgeInsets.only(top: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(
                                  alpha: palette.isDark ? 0.14 : 0.10,
                                ),
                                borderRadius: BorderRadius.circular(
                                  tokens.radiusChip,
                                ),
                                border: Border.all(
                                  color: statusColor.withValues(alpha: 0.35),
                                  width: 0.8,
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 1.5),
                                    child: Icon(
                                      Icons.block_rounded,
                                      size: 13,
                                      color: statusColor,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      item.blockedReason,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: statusColor,
                                            fontWeight: FontWeight.w500,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),

                          // Parent plan link
                          if (parent != null)
                            Container(
                              margin: const EdgeInsets.only(top: 7),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3.5,
                              ),
                              decoration: BoxDecoration(
                                color: palette.accent.withValues(
                                  alpha: palette.isDark ? 0.13 : 0.08,
                                ),
                                borderRadius: BorderRadius.circular(
                                  tokens.radiusChip,
                                ),
                                border: Border.all(
                                  color: palette.accent.withValues(
                                    alpha: palette.isDark ? 0.28 : 0.20,
                                  ),
                                  width: 0.7,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.subdirectory_arrow_right_rounded,
                                    size: 13,
                                    color: palette.accent,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      '${parent.code} · ${parent.title}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            fontSize: 11.2,
                                            color: palette.textPrimary,
                                            fontWeight: FontWeight.w500,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),

                          // 3. Footer chips & styled label tags
                          if (meta.isNotEmpty || item.labels.isNotEmpty) ...[
                            const SizedBox(height: 9),
                            Wrap(
                              spacing: 5,
                              runSpacing: 5,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                ...meta,
                                for (final label in item.labels.take(3))
                                  _LabelTag(label: label),
                                if (item.labels.length > 3)
                                  Tooltip(
                                    message: item.labels.skip(3).join(', '),
                                    child: Text(
                                      '+${item.labels.length - 3}',
                                      style: studioChipText(context, muted),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (stripeColor != null)
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: 3.2,
                    child: IgnorePointer(child: ColoredBox(color: stripeColor)),
                  ),
              ],
            ),
          ),
        ),
      );
  }
}

class _TypeIconBadge extends StatelessWidget {
  const _TypeIconBadge({required this.type, required this.color});
  final WorkType type;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final isSpecial = type != WorkType.task;
    if (!isSpecial) {
      return Icon(workTypeIcon(type), size: 14, color: color);
    }
    return Container(
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(5.5),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 0.8),
      ),
      child: Icon(workTypeIcon(type), size: 12.5, color: color),
    );
  }
}

class _LabelTag extends StatelessWidget {
  const _LabelTag({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
      decoration: BoxDecoration(
        color: palette.info.withValues(alpha: palette.isDark ? 0.15 : 0.10),
        borderRadius: BorderRadius.circular(tokens.radiusChip),
        border: Border.all(
          color: palette.info.withValues(alpha: palette.isDark ? 0.36 : 0.28),
          width: 0.75,
        ),
      ),
      child: Text('#$label', style: studioChipText(context, palette.info)),
    );
  }
}

/// "16:45" today, "Mai 09:00", otherwise "03/10".
String _reminderShort(DateTime at, DateTime now) {
  final l = at.toLocal(), n = now.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  final time = '${two(l.hour)}:${two(l.minute)}';
  final hours = DateTime(
    l.year,
    l.month,
    l.day,
  ).difference(DateTime(n.year, n.month, n.day)).inHours;
  if (hours <= 0) return time;
  if (hours < 48) return 'Mai $time';
  return '${two(l.day)}/${two(l.month)}';
}

const _digits = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
  LogicalKeyboardKey.digit6,
];
