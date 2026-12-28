import 'dart:async';
import 'package:flutter/material.dart';
import '../../../theme/cyber_theme.dart';
import '../models/plan_reminder.dart';
import '../models/work_item.dart';
import '../repositories/local_plan_repository.dart';
import '../services/deadline.dart';
import '../services/plan_progress_service.dart';
import '../theme/studio_surfaces.dart';
import '../theme/studio_tokens.dart';
import '../widgets/studio_chip.dart';
import 'ticket_editor.dart';

class TodayView extends StatefulWidget {
  const TodayView({super.key, required this.repository, this.projectId});
  final LocalPlanRepository repository;
  final String? projectId;

  @override
  State<TodayView> createState() => _TodayViewState();
}

class _TodayViewState extends State<TodayView> {
  List<WorkItem> items = [];
  List<StudioProject> projects = [];
  List<PlanReminder> reminders = [];
  String? projectId, error;
  bool loading = true;
  StreamSubscription<void>? subscription;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    projectId = widget.projectId;
    subscription = widget.repository.changes.listen((_) => _load());
    timer = Timer.periodic(const Duration(minutes: 1), (_) => _load());
    _load();
  }

  Future<void> _load() async {
    try {
      final all = await widget.repository.items();
      final scheduled = await widget.repository.reminders.all();
      final registry = await widget.repository.projects();
      if (mounted) {
        setState(() {
          items = all;
          reminders = scheduled;
          projects = registry;
          loading = false;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          loading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    subscription?.cancel();
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final now = DateTime.now();

    bool today(DateTime d) {
      final l = d.toLocal();
      return l.year == now.year && l.month == now.month && l.day == now.day;
    }

    final scoped = items
        .where(
          (i) => !i.archived && (projectId == null || i.projectId == projectId),
        )
        .toList();

    final groups = <({String title, Color color, IconData icon, List<WorkItem> items})>[
      (
        title: 'Quá hạn',
        color: palette.danger,
        icon: Icons.warning_amber_rounded,
        items: scoped
            .where(
              (i) =>
                  i.status != WorkStatus.done &&
                  i.dueAtUtc != null &&
                  DateTime.parse(i.dueAtUtc!).isBefore(now),
            )
            .toList(),
      ),
      (
        title: 'Đến hạn hôm nay',
        color: palette.warning,
        icon: Icons.today_outlined,
        items: scoped
            .where(
              (i) =>
                  i.status != WorkStatus.done &&
                  i.dueAtUtc != null &&
                  today(DateTime.parse(i.dueAtUtc!)),
            )
            .toList(),
      ),
      (
        title: 'Nhắc hôm nay',
        color: palette.accent,
        icon: Icons.notifications_active_outlined,
        items: scoped
            .where(
              (i) => reminders.any(
                (r) => r.itemId == i.id && r.active && today(r.eligibleAt),
              ),
            )
            .toList(),
      ),
      (
        title: 'Nhắc sắp tới',
        color: palette.info,
        icon: Icons.schedule_rounded,
        items: scoped
            .where(
              (i) => reminders.any(
                (r) =>
                    r.itemId == i.id &&
                    r.active &&
                    r.eligibleAt.isAfter(now) &&
                    !today(r.eligibleAt),
              ),
            )
            .toList(),
      ),
      (
        title: 'Bị chặn',
        color: tokens.status(WorkStatus.blocked),
        icon: Icons.block_rounded,
        items: scoped.where((i) => i.status == WorkStatus.blocked).toList(),
      ),
      (
        title: 'Đã hoàn tất hôm nay',
        color: palette.success,
        icon: Icons.check_circle_outline_rounded,
        items: scoped
            .where(
              (i) =>
                  i.status == WorkStatus.done &&
                  i.completedAt != null &&
                  today(DateTime.parse(i.completedAt!)),
            )
            .toList(),
      ),
    ];

    final count = groups
        .expand((g) => g.items)
        .map((i) => i.id)
        .toSet()
        .length;

    return Scaffold(
      backgroundColor: palette.base,
      appBar: AppBar(
        backgroundColor: palette.panel,
        shape: Border(bottom: BorderSide(color: tokens.line)),
        title: Row(
          children: [
            Icon(Icons.today_outlined, size: 18, color: palette.accent),
            const SizedBox(width: 8),
            const Text('Plan Studio · Hôm nay'),
          ],
        ),
        actions: [
          IconButton(
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Làm mới',
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 920),
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    StudioSurface(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: projectId ?? '',
                              decoration: const InputDecoration(
                                labelText: 'Dự án',
                                isDense: true,
                                prefixIcon: Icon(
                                  Icons.folder_outlined,
                                  size: 18,
                                ),
                              ),
                              items: [
                                const DropdownMenuItem(
                                  value: '',
                                  child: Text('Tất cả dự án'),
                                ),
                                for (final p in projects)
                                  DropdownMenuItem(
                                    value: p.id,
                                    child: Text(p.name),
                                  ),
                              ],
                              onChanged: (id) => setState(
                                () => projectId = id == '' ? null : id,
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '$count công việc',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: palette.accent,
                                  fontFeatures: StudioTokens.tabular,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                studioDate(now),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.muted,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          error!,
                          style: TextStyle(color: palette.danger),
                        ),
                      ),
                    for (final group in groups) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 22, bottom: 10),
                        child: Row(
                          children: [
                            Icon(group.icon, size: 17, color: group.color),
                            const SizedBox(width: 8),
                            Text(
                              group.title,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7.5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: group.color.withValues(
                                  alpha: group.items.isNotEmpty ? 0.16 : 0.08,
                                ),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${group.items.length}',
                                style: AppCyberTheme.dataTextStyle(
                                  size: 11,
                                  color: group.items.isNotEmpty
                                      ? group.color
                                      : tokens.muted,
                                  weight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (group.items.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Text(
                            'Không có công việc.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.faint,
                            ),
                          ),
                        ),
                      for (final item in _sorted(group.items))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _todayRow(context, item, now),
                        ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }

  Widget _todayRow(BuildContext context, WorkItem item, DateTime now) {
    final theme = Theme.of(context);
    final tokens = StudioTokens.of(context);
    final p = PlanProgress(item, items);
    final next = reminders
        .where((r) => r.itemId == item.id && r.active)
        .firstOrNull;
    final statusColor = tokens.status(item.status);
    final subtitle = next == null
        ? (item.dueAtUtc == null ? 'Chưa đặt lịch' : 'Hạn ${dueFull(item)}')
        : '${next.state == ReminderState.snoozed ? 'Nhắc lại' : 'Nhắc'} '
              '${studioDate(next.eligibleAt)} · ${next.repeatLabel}';

    return StudioCardSurface(
      accentColor: statusColor,
      child: InkWell(
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        onTap: () async {
          await showTicketEditor(context, widget.repository, item);
          await _load();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              Icon(
                workTypeIcon(item.type),
                size: 17,
                color: tokens.workTypeColor(item.type),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          item.code,
                          style: AppCyberTheme.dataTextStyle(
                            size: 11,
                            color: tokens.muted,
                            weight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${item.priority} · ${item.status.label} · ${p.label} · $subtitle',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (item.dueAtUtc != null) ...[
                const SizedBox(width: 8),
                DeadlineChip(item: item, now: now),
              ],
              const SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded, size: 18, color: tokens.muted),
            ],
          ),
        ),
      ),
    );
  }

  List<WorkItem> _sorted(List<WorkItem> values) => values
    ..sort((a, b) {
      final date = (a.dueAtUtc ?? '9999').compareTo(b.dueAtUtc ?? '9999');
      return date == 0 ? a.priority.compareTo(b.priority) : date;
    });
}
