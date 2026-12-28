import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/plan_reminder.dart';
import '../models/work_item.dart';
import '../services/deadline.dart';
import '../services/quick_add_parser.dart';
import '../theme/studio_surfaces.dart';
import '../theme/studio_tokens.dart';
import 'deadline_picker.dart';
import 'quick_add_field.dart';
import 'studio_popover.dart';
import 'ticket_card.dart';

/// Payload emitted by inline 1-step creation inside a column or Quick-Capture.
class QuickCreateDraft {
  const QuickCreateDraft({
    required this.parsed,
    this.type = WorkType.task,
    this.projectId,
    this.due,
    this.priority,
    this.blockedReason = '',
    this.openAfter = false,
  });

  final QuickAdd parsed;
  final WorkType type;
  final String? projectId;
  final DuePick? due;
  final String? priority;
  final String blockedReason;
  final bool openAfter;
}

class KanbanColumn extends StatefulWidget {
  const KanbanColumn({
    super.key,
    required this.status,
    required this.items,
    required this.all,
    required this.onOpen,
    required this.onMove,
    required this.onCreate,
    required this.dragPosition,
    this.onQuickAdd,
    this.onDue,
    this.onClearDue,
    this.onMoveProject,
    this.projectLabel,
    this.onToggleCollapse,
    this.collapsed = false,
    this.reminders = const [],
    this.projects = const [],
    this.defaultProjectId,
    this.showProjectPicker = false,
    this.remindersEnabled = false,
    this.enabled = true,
    this.reorder = true,
  });

  final List<PlanReminder> reminders;
  final List<StudioProject> projects;
  final String? defaultProjectId;
  final bool showProjectPicker;
  final bool remindersEnabled;
  final WorkStatus status;
  final List<WorkItem> items;
  final List<WorkItem> all;
  final ValueChanged<WorkItem> onOpen;
  final void Function(WorkItem, WorkStatus, String?) onMove;

  /// Full create dialog fallback; [onQuickAdd] is the primary 1-step inline path.
  final VoidCallback? onCreate;
  final Future<void> Function(QuickCreateDraft draft)? onQuickAdd;
  final void Function(WorkItem, Rect?)? onDue;
  final ValueChanged<WorkItem>? onClearDue;

  /// Available even when the column is read-only (archive).
  final ValueChanged<WorkItem>? onMoveProject;
  final String? Function(WorkItem)? projectLabel;
  final VoidCallback? onToggleCollapse;
  final bool collapsed;
  final ValueNotifier<Offset?> dragPosition;
  final bool enabled, reorder;

  @override
  State<KanbanColumn> createState() => _KanbanColumnState();
}

enum _AddPosition { none, top, bottom }

class _KanbanColumnState extends State<KanbanColumn> {
  final scroll = ScrollController();
  final viewport = GlobalKey();
  Timer? ticker;
  _AddPosition _addPosition = _AddPosition.none;

  // Trello-like live drop-preview state
  bool _hoveringColumn = false;
  String? _hoverBeforeId;
  bool _hoverAtEnd = false;
  String? _draggingId;
  String? _cardUnderPointer;
  bool _placeholderUnderPointer = false;

  @override
  void initState() {
    super.initState();
    widget.dragPosition.addListener(_dragChanged);
  }

  void _dragChanged() {
    ticker?.cancel();
    if (widget.dragPosition.value != null) {
      ticker = Timer.periodic(
        const Duration(milliseconds: 24),
        (_) => _autoScroll(),
      );
    } else if (_hoveringColumn || _hoverBeforeId != null || _hoverAtEnd) {
      if (mounted) {
        setState(() {
          _hoveringColumn = false;
          _hoverBeforeId = null;
          _hoverAtEnd = false;
          _draggingId = null;
          _cardUnderPointer = null;
          _placeholderUnderPointer = false;
        });
      }
    }
  }

  void _autoScroll() {
    final position = widget.dragPosition.value;
    final box = viewport.currentContext?.findRenderObject() as RenderBox?;
    if (position == null || box == null || !scroll.hasClients) return;
    final local = box.globalToLocal(position);
    if (local.dx < 0 ||
        local.dx > box.size.width ||
        local.dy < 0 ||
        local.dy > box.size.height) {
      return;
    }
    const zone = 68.0;
    double delta = 0;
    if (local.dy < zone) {
      final strength = ((zone - local.dy) / zone).clamp(0.2, 1.0);
      delta = -16.0 * strength;
    } else if (local.dy > box.size.height - zone) {
      final strength = ((local.dy - (box.size.height - zone)) / zone).clamp(
        0.2,
        1.0,
      );
      delta = 16.0 * strength;
    }
    if (delta != 0) {
      scroll.jumpTo(
        (scroll.offset + delta).clamp(0, scroll.position.maxScrollExtent),
      );
    }
  }

  @override
  void dispose() {
    ticker?.cancel();
    widget.dragPosition.removeListener(_dragChanged);
    scroll.dispose();
    super.dispose();
  }

  bool _accept(WorkItem item, {bool insertion = false}) =>
      widget.enabled &&
      !item.archived &&
      (widget.reorder || item.status != widget.status) &&
      (!insertion || widget.reorder);

  void _clearHover() {
    _cardUnderPointer = null;
    _placeholderUnderPointer = false;
    if (_hoveringColumn || _hoverBeforeId != null || _hoverAtEnd) {
      setState(() {
        _hoveringColumn = false;
        _hoverBeforeId = null;
        _hoverAtEnd = false;
        _draggingId = null;
      });
    }
  }

  void _setHoverSlot({
    required String draggingId,
    required String? beforeId,
    required bool atEnd,
  }) {
    if (_hoveringColumn &&
        _draggingId == draggingId &&
        _hoverBeforeId == beforeId &&
        _hoverAtEnd == atEnd) {
      return;
    }
    setState(() {
      _hoveringColumn = true;
      _draggingId = draggingId;
      _hoverBeforeId = beforeId;
      _hoverAtEnd = atEnd;
    });
  }

  bool _isNoOpSlot(String draggingId, String? beforeId) {
    final idx = widget.items.indexWhere((i) => i.id == draggingId);
    if (idx < 0) return false;
    if (beforeId == draggingId) return true;
    final nextId = idx + 1 < widget.items.length
        ? widget.items[idx + 1].id
        : null;
    return beforeId == nextId;
  }

  void _commitMove(WorkItem item, String? beforeId) {
    _clearHover();
    if (item.status == widget.status && _isNoOpSlot(item.id, beforeId)) return;
    widget.onMove(item, widget.status, widget.reorder ? beforeId : null);
  }

  void _openQuickAdd(_AddPosition pos) {
    if (widget.onQuickAdd == null) {
      widget.onCreate?.call();
      return;
    }
    setState(() => _addPosition = pos);
    if (pos == _AddPosition.bottom) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients) {
          scroll.animateTo(
            scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
  }

  Widget _placeholder(Color color, String? beforeId) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    return DragTarget<WorkItem>(
      onWillAcceptWithDetails: (d) => _accept(d.data, insertion: true),
      onMove: (_) => _placeholderUnderPointer = true,
      onLeave: (_) => _placeholderUnderPointer = false,
      onAcceptWithDetails: (d) => _commitMove(d.data, beforeId),
      builder: (context, _, _) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: DashedBorderBox(
          color: color.withValues(alpha: 0.85),
          fillColor: color.withValues(alpha: palette.isDark ? 0.14 : 0.09),
          radius: tokens.radiusCard,
          strokeWidth: 1.5,
          child: SizedBox(
            height: 54,
            width: double.infinity,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_circle_outline_rounded, size: 16, color: color),
                  const SizedBox(width: 6),
                  Text(
                    'Thả vào vị trí này',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cardDropTarget(int index, WorkItem item, Color statusColor) {
    final showPlaceholderBefore =
        widget.reorder &&
        _hoveringColumn &&
        !_hoverAtEnd &&
        _hoverBeforeId == item.id &&
        _draggingId != null &&
        !_isNoOpSlot(_draggingId!, item.id);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 130),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: showPlaceholderBefore
              ? _placeholder(statusColor, item.id)
              : const SizedBox.shrink(),
        ),
        Builder(
          builder: (cardContext) => DragTarget<WorkItem>(
            onWillAcceptWithDetails: (d) =>
                _accept(d.data) && d.data.id != item.id,
            onMove: (details) {
              if (!_accept(details.data)) return;
              _cardUnderPointer = item.id;
              if (!widget.reorder) {
                _setHoverSlot(
                  draggingId: details.data.id,
                  beforeId: null,
                  atEnd: true,
                );
                return;
              }
              final box = cardContext.findRenderObject() as RenderBox?;
              final pointer = widget.dragPosition.value ?? details.offset;
              var insertBefore = item.id;
              var atEnd = false;
              if (box != null && box.hasSize) {
                final local = box.globalToLocal(pointer);
                if (local.dy >= box.size.height * 0.5) {
                  if (index + 1 < widget.items.length) {
                    insertBefore = widget.items[index + 1].id;
                  } else {
                    atEnd = true;
                  }
                }
              }
              _setHoverSlot(
                draggingId: details.data.id,
                beforeId: atEnd ? null : insertBefore,
                atEnd: atEnd,
              );
            },
            onLeave: (_) {
              if (_cardUnderPointer == item.id) _cardUnderPointer = null;
            },
            onAcceptWithDetails: (details) {
              if (!widget.reorder) {
                _commitMove(details.data, null);
                return;
              }
              final beforeId = _hoverAtEnd
                  ? null
                  : (_hoverBeforeId ?? item.id);
              _commitMove(details.data, beforeId);
            },
            builder: (context, _, _) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _ticket(item),
            ),
          ),
        ),
      ],
    );
  }

  Widget _endDropZone(Color statusColor) {
    final showEndPlaceholder =
        _hoveringColumn &&
        _hoverAtEnd &&
        _draggingId != null &&
        (!widget.reorder || !_isNoOpSlot(_draggingId!, null));
    return DragTarget<WorkItem>(
      onWillAcceptWithDetails: (d) => _accept(d.data),
      onMove: (d) {
        if (_accept(d.data)) {
          _setHoverSlot(draggingId: d.data.id, beforeId: null, atEnd: true);
        }
      },
      onAcceptWithDetails: (d) => _commitMove(d.data, null),
      builder: (context, _, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 130),
            curve: Curves.easeOutCubic,
            child: showEndPlaceholder
                ? _placeholder(statusColor, null)
                : const SizedBox(height: 10),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final color = tokens.status(widget.status);
    final theme = Theme.of(context);

    return DragTarget<WorkItem>(
      onWillAcceptWithDetails: (d) => _accept(d.data),
      onMove: (d) {
        if (!_accept(d.data)) return;
        if (!_hoveringColumn ||
            (_cardUnderPointer == null && !_placeholderUnderPointer)) {
          _setHoverSlot(draggingId: d.data.id, beforeId: null, atEnd: true);
        }
      },
      onLeave: (_) => _clearHover(),
      onAcceptWithDetails: (d) {
        final beforeId =
            widget.reorder && _hoveringColumn && !_hoverAtEnd
                ? _hoverBeforeId
                : null;
        _commitMove(d.data, beforeId);
      },
      builder: (context, candidates, _) {
        final isDragOver = candidates.isNotEmpty || _hoveringColumn;

        if (widget.collapsed) {
          return SizedBox(
            key: ValueKey('column-${widget.status.name}'),
            width: StudioTokens.railWidth,
            child: StudioSurface(
              active: isDragOver,
              accentColor: color,
              child: Tooltip(
                message: isDragOver
                    ? 'Thả vào ${widget.status.label}'
                    : 'Mở rộng ${widget.status.label}',
                child: InkWell(
                  borderRadius: BorderRadius.circular(tokens.radiusPanel),
                  onTap: widget.onToggleCollapse,
                  child: Column(
                    children: [
                      Container(
                        height: 3.5,
                        decoration: BoxDecoration(
                          color: color.withValues(
                            alpha: isDragOver ? 1.0 : 0.85,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: color.withValues(
                                    alpha: widget.items.isNotEmpty ? 0.18 : 0.08,
                                  ),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${widget.items.length}',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: widget.items.isNotEmpty
                                        ? color
                                        : tokens.muted,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: StudioTokens.tabular,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Expanded(
                                child: Center(
                                  child: RotatedBox(
                                    quarterTurns: 1,
                                    child: Text(
                                      widget.status.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(
                                            color: isDragOver
                                                ? color
                                                : palette.textPrimary,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                              if (isDragOver)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Icon(
                                    Icons.download_rounded,
                                    size: 16,
                                    color: color,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        final canAdd = widget.onQuickAdd != null || widget.onCreate != null;
        return SizedBox(
          key: ValueKey('column-${widget.status.name}'),
          width: StudioTokens.columnWidth,
          child: StudioSurface(
            active: isDragOver,
            accentColor: color,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Status accent top line
                Container(
                  height: 3,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        color.withValues(alpha: isDragOver ? 1.0 : 0.90),
                        color.withValues(alpha: isDragOver ? 0.80 : 0.35),
                      ],
                    ),
                  ),
                ),

                // Column Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 9, 6, 8),
                  child: Row(
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          boxShadow: palette.hasGlow
                              ? [
                                  BoxShadow(
                                    color: color.withValues(alpha: 0.55),
                                    blurRadius: 6,
                                  ),
                                ]
                              : const [],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                widget.status.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: palette.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 7),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: widget.items.isNotEmpty
                                    ? color.withValues(
                                        alpha: palette.isDark ? 0.18 : 0.12,
                                      )
                                    : palette.surfaceHighest.withValues(
                                        alpha: 0.6,
                                      ),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: widget.items.isNotEmpty
                                      ? color.withValues(alpha: 0.35)
                                      : tokens.line.withValues(alpha: 0.5),
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                '${widget.items.length}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: widget.items.isNotEmpty
                                      ? color
                                      : tokens.muted,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: StudioTokens.tabular,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Thêm vào ${widget.status.label}',
                        style: tokens.quietIcon,
                        onPressed: canAdd
                            ? () => _openQuickAdd(_AddPosition.top)
                            : null,
                        icon: const Icon(Icons.add_rounded, size: 18),
                      ),
                      if (widget.onToggleCollapse != null)
                        IconButton(
                          tooltip: 'Thu gọn cột',
                          style: tokens.quietIcon,
                          onPressed: widget.onToggleCollapse,
                          icon: const Icon(
                            Icons.keyboard_double_arrow_left_rounded,
                            size: 17,
                          ),
                        ),
                    ],
                  ),
                ),

                // Inline composer when triggered from column header '+'
                if (_addPosition == _AddPosition.top &&
                    widget.onQuickAdd != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                    child: _QuickAdd(
                      status: widget.status,
                      projects: widget.projects,
                      defaultProjectId: widget.defaultProjectId,
                      showProjectPicker: widget.showProjectPicker,
                      remindersEnabled: widget.remindersEnabled,
                      onSubmit: widget.onQuickAdd!,
                      onFull: widget.onCreate,
                      onClose: () => setState(() => _addPosition = _AddPosition.none),
                    ),
                  ),

                // Scrollable card stack
                Expanded(
                  child: SizedBox(
                    key: viewport,
                    child: Scrollbar(
                      controller: scroll,
                      child: ListView(
                        controller: scroll,
                        padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                        children: [
                          if (widget.items.isEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 140),
                                child: DashedBorderBox(
                                  color: isDragOver
                                      ? color
                                      : tokens.line.withValues(alpha: 0.7),
                                  fillColor: isDragOver
                                      ? color.withValues(
                                          alpha: palette.isDark ? 0.14 : 0.08,
                                        )
                                      : Colors.transparent,
                                  radius: tokens.radiusCard,
                                  strokeWidth: isDragOver ? 1.6 : 1.1,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 22,
                                    ),
                                    child: Column(
                                      children: [
                                        Icon(
                                          isDragOver
                                              ? Icons.move_to_inbox_rounded
                                              : Icons.drag_indicator_rounded,
                                          size: 20,
                                          color: isDragOver
                                              ? color
                                              : tokens.faint,
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          isDragOver
                                              ? 'Thả vào ${widget.status.label}'
                                              : (widget.enabled
                                                    ? 'Kéo thẻ vào đây'
                                                    : 'Trống'),
                                          textAlign: TextAlign.center,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: isDragOver
                                                    ? color
                                                    : tokens.faint,
                                                fontWeight: isDragOver
                                                    ? FontWeight.w600
                                                    : FontWeight.w500,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else ...[
                            for (var i = 0; i < widget.items.length; i++)
                              _cardDropTarget(i, widget.items[i], color),
                            _endDropZone(color),
                          ],

                          // Inline composer when triggered from bottom '+ Thêm thẻ'
                          if (_addPosition == _AddPosition.bottom &&
                              widget.onQuickAdd != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: _QuickAdd(
                                status: widget.status,
                                projects: widget.projects,
                                defaultProjectId: widget.defaultProjectId,
                                showProjectPicker: widget.showProjectPicker,
                                remindersEnabled: widget.remindersEnabled,
                                onSubmit: widget.onQuickAdd!,
                                onFull: widget.onCreate,
                                onClose: () => setState(
                                  () => _addPosition = _AddPosition.none,
                                ),
                              ),
                            ),

                          // Trello-style footer "+ Thêm thẻ" button
                          if (canAdd && _addPosition == _AddPosition.none)
                            _AddCardFooterButton(
                              accentColor: color,
                              onTap: () => _openQuickAdd(_AddPosition.bottom),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _ticket(WorkItem item) {
    final reminder = widget.reminders
        .where((r) => r.itemId == item.id && r.active)
        .firstOrNull;
    final projLabel = widget.projectLabel?.call(item);
    final card = TicketCard(
      item: item,
      reminder: reminder,
      all: widget.all,
      onOpen: () => widget.onOpen(item),
      onStatus: widget.enabled ? (s) => widget.onMove(item, s, null) : null,
      onDue: widget.enabled && widget.onDue != null
          ? (rect) => widget.onDue!(item, rect)
          : null,
      onClearDue: widget.enabled && widget.onClearDue != null
          ? () => widget.onClearDue!(item)
          : null,
      onMoveProject: widget.onMoveProject == null
          ? null
          : () => widget.onMoveProject!(item),
      projectLabel: projLabel,
      draggable: widget.enabled,
    );
    if (!widget.enabled) return card;

    final tokens = StudioTokens.of(context);
    final statusColor = tokens.status(widget.status);
    return Draggable<WorkItem>(
      data: item,
      maxSimultaneousDrags: 1,
      onDragStarted: () => setState(() => _draggingId = item.id),
      onDragUpdate: (d) => widget.dragPosition.value = d.globalPosition,
      onDragEnd: (_) {
        widget.dragPosition.value = null;
        _clearHover();
      },
      onDraggableCanceled: (_, _) {
        widget.dragPosition.value = null;
        _clearHover();
      },
      feedback: Transform.rotate(
        angle: 0.032,
        child: Material(
          color: Colors.transparent,
          child: SizedBox(
            width: StudioTokens.columnWidth - 20,
            child: TicketCard(
              item: item,
              reminder: reminder,
              all: widget.all,
              projectLabel: projLabel,
              onOpen: () {},
              draggable: true,
              dragging: true,
            ),
          ),
        ),
      ),
      childWhenDragging: DashedBorderBox(
        color: statusColor.withValues(alpha: 0.4),
        fillColor: statusColor.withValues(alpha: 0.05),
        radius: tokens.radiusCard,
        strokeWidth: 1.2,
        child: Opacity(opacity: 0.16, child: card),
      ),
      child: card,
    );
  }
}

class _AddCardFooterButton extends StatefulWidget {
  const _AddCardFooterButton({required this.accentColor, required this.onTap});
  final Color accentColor;
  final VoidCallback onTap;

  @override
  State<_AddCardFooterButton> createState() => _AddCardFooterButtonState();
}

class _AddCardFooterButtonState extends State<_AddCardFooterButton> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    return MouseRegion(
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: hovered
                ? widget.accentColor.withValues(
                    alpha: palette.isDark ? 0.14 : 0.09,
                  )
                : Colors.transparent,
            borderRadius: BorderRadius.circular(tokens.radiusControl),
          ),
          child: Row(
            children: [
              Icon(
                Icons.add_rounded,
                size: 17,
                color: hovered ? widget.accentColor : tokens.muted,
              ),
              const SizedBox(width: 6),
              Text(
                'Thêm thẻ',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: hovered ? palette.textPrimary : tokens.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 1-step Trello-style inline composer card:
/// - Type title + Enter -> creates immediately & stays open for the next card!
/// - Ctrl/Cmd+Enter -> creates and opens TicketEditor!
/// - Optional 1-click micro-pills for Type (Task/Note/Plan), Project, Priority & Due.
class _QuickAdd extends StatefulWidget {
  const _QuickAdd({
    required this.status,
    required this.projects,
    required this.defaultProjectId,
    required this.showProjectPicker,
    required this.remindersEnabled,
    required this.onSubmit,
    required this.onClose,
    this.onFull,
  });

  final WorkStatus status;
  final List<StudioProject> projects;
  final String? defaultProjectId;
  final bool showProjectPicker;
  final bool remindersEnabled;
  final Future<void> Function(QuickCreateDraft) onSubmit;
  final VoidCallback onClose;
  final VoidCallback? onFull;

  @override
  State<_QuickAdd> createState() => _QuickAddState();
}

class _QuickAddState extends State<_QuickAdd> {
  final input = QuickAddController();
  final reasonInput = TextEditingController();
  final focus = FocusNode();
  bool busy = false;
  WorkType type = WorkType.task;
  String? selectedProjectId;
  String? selectedPriority;
  DuePick? selectedDue;

  @override
  void initState() {
    super.initState();
    selectedProjectId =
        widget.defaultProjectId ?? widget.projects.firstOrNull?.id;
    input.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    input.dispose();
    reasonInput.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> _pickDue(BuildContext anchor) async {
    final draft = WorkItem(id: '', projectId: '', title: '-');
    if (selectedDue?.at != null) {
      setDue(draft, selectedDue!.at, allDay: selectedDue!.allDay);
    }
    final pick = await showDeadlinePicker(
      context,
      draft,
      anchor: rectOf(anchor),
      reminders: widget.remindersEnabled,
    );
    if (pick != null && mounted) {
      setState(() => selectedDue = pick.at == null ? null : pick);
      focus.requestFocus();
    }
  }

  void _cyclePriority() {
    setState(() {
      selectedPriority = switch (selectedPriority) {
        null => 'P1',
        'P1' => 'P0',
        'P0' => 'P3',
        _ => null,
      };
    });
    focus.requestFocus();
  }

  Future<void> _submit({bool openAfter = false}) async {
    final parsed = input.parsed;
    if (parsed.title.isEmpty || busy) return;
    setState(() => busy = true);
    try {
      await widget.onSubmit(
        QuickCreateDraft(
          parsed: parsed,
          type: type,
          projectId: selectedProjectId,
          due: selectedDue,
          priority: selectedPriority,
          blockedReason: reasonInput.text.trim(),
          openAfter: openAfter,
        ),
      );
      input.clear();
      reasonInput.clear();
      selectedDue = null;
      selectedPriority = null;
      if (openAfter && mounted) {
        widget.onClose();
        return;
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (!openAfter) focus.requestFocus();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final theme = Theme.of(context);
    final parsed = input.parsed;
    final canSubmit = parsed.title.isNotEmpty && !busy;
    final project = widget.projects
        .where((p) => p.id == selectedProjectId)
        .firstOrNull;
    final priorityAccent =
        selectedPriority != null ? tokens.priority(selectedPriority!) : null;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
            _submit(openAfter: true),
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () =>
            _submit(openAfter: true),
      },
      child: StudioCardSurface(
        active: true,
        accentColor: tokens.status(widget.status),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const ValueKey('quick-add'),
                controller: input,
                focusNode: focus,
                autofocus: true,
                enabled: !busy,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 4),
                  hintText: 'Nhập tiêu đề… ($quickAddHint)',
                  hintStyle: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.faint,
                  ),
                ),
              ),
              if (widget.status == WorkStatus.blocked) ...[
                const SizedBox(height: 4),
                TextField(
                  controller: reasonInput,
                  enabled: !busy,
                  onSubmitted: (_) => _submit(),
                  style: theme.textTheme.bodySmall,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'Lý do bị chặn…',
                    prefixIcon: Icon(
                      Icons.block_rounded,
                      size: 14,
                      color: tokens.status(WorkStatus.blocked),
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                  ),
                ),
              ],
              if (parsed.hasProperties)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: QuickAddSummary(parsed),
                ),
              const SizedBox(height: 8),
              // Compact 1-click options row
              Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // 1-click type selector
                  for (final t in const [
                    WorkType.task,
                    WorkType.note,
                    WorkType.plan,
                  ])
                    _MiniPill(
                      icon: workTypeIcon(t),
                      label: workTypeLabels[t]!,
                      selected: type == t,
                      color: tokens.workTypeColor(t),
                      onTap: () {
                        setState(() => type = t);
                        focus.requestFocus();
                      },
                    ),
                  if (widget.showProjectPicker && widget.projects.length > 1)
                    PopupMenuButton<String>(
                      tooltip: 'Chọn dự án cho thẻ này',
                      onSelected: (id) {
                        setState(() => selectedProjectId = id);
                        focus.requestFocus();
                      },
                      itemBuilder: (_) => [
                        for (final p in widget.projects)
                          CheckedPopupMenuItem(
                            value: p.id,
                            checked: p.id == selectedProjectId,
                            child: Text(p.name, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      child: IgnorePointer(
                        child: _MiniPill(
                          icon: Icons.folder_outlined,
                          label: project?.name ?? 'Dự án',
                          selected: false,
                          color: palette.accent,
                          onTap: () {},
                        ),
                      ),
                    ),
                  _MiniPill(
                    icon: Icons.flag_outlined,
                    label: selectedPriority ?? 'P2',
                    selected: selectedPriority != null,
                    color: priorityAccent ?? tokens.muted,
                    tooltip: 'Đổi ưu tiên nhanh',
                    onTap: _cyclePriority,
                  ),
                  Builder(
                    builder: (btnContext) => _MiniPill(
                      icon: Icons.event_outlined,
                      label: selectedDue?.at == null
                          ? 'Hạn'
                          : dueDate(selectedDue!.at!),
                      selected: selectedDue?.at != null,
                      color: palette.warning,
                      tooltip: 'Đặt hạn',
                      onTap: () => _pickDue(btnContext),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  SizedBox(
                    height: 28,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 28),
                        padding: const EdgeInsets.symmetric(horizontal: 11),
                        disabledBackgroundColor: tokens.inputWell,
                        disabledForegroundColor: tokens.muted,
                        textStyle: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      onPressed: canSubmit ? () => _submit() : null,
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Thêm'),
                          SizedBox(width: 4),
                          Icon(Icons.keyboard_return_rounded, size: 13),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Tooltip(
                    message: 'Tạo và mở chi tiết (Ctrl+Enter)',
                    child: IconButton(
                      style: tokens.quietIcon,
                      iconSize: 15,
                      onPressed: canSubmit
                          ? () => _submit(openAfter: true)
                          : null,
                      icon: const Icon(Icons.open_in_new_rounded),
                    ),
                  ),
                  const Spacer(),
                  if (widget.onFull != null)
                    Tooltip(
                      message: 'Mở hộp thoại đầy đủ',
                      child: IconButton(
                        style: tokens.quietIcon,
                        iconSize: 15,
                        onPressed: () {
                          widget.onClose();
                          widget.onFull!();
                        },
                        icon: const Icon(Icons.tune_rounded),
                      ),
                    ),
                  Tooltip(
                    message: 'Đóng (Esc)',
                    child: IconButton(
                      style: tokens.quietIcon,
                      iconSize: 16,
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close_rounded),
                    ),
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

class _MiniPill extends StatelessWidget {
  const _MiniPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final fg = selected ? color : tokens.muted;
    final pill = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(tokens.radiusChip),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: palette.isDark ? 0.18 : 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(tokens.radiusChip),
          border: Border.all(
            color: selected
                ? color.withValues(alpha: 0.5)
                : tokens.line.withValues(alpha: 0.7),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 3.5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 92),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontSize: 10.8,
                  color: fg,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return tooltip == null ? pill : Tooltip(message: tooltip, child: pill);
  }
}
