import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/controllers/home_controller.dart';
import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../../analytics/feature_analytics_service.dart';
import '../controllers/plan_board_controller.dart';
import '../models/work_item.dart';
import '../repositories/local_plan_repository.dart';
import '../repositories/plan_repository.dart';
import '../services/bulk_add_parser.dart';
import '../services/deadline.dart';
import '../services/plan_studio_runtime.dart';
import '../theme/studio_surfaces.dart';
import '../theme/studio_tokens.dart';
import '../widgets/bulk_create_dialog.dart';
import '../widgets/deadline_picker.dart';
import '../widgets/kanban_column.dart';
import '../widgets/project_dialogs.dart';
import '../widgets/quick_add_field.dart';
import '../widgets/studio_palette.dart';
import '../widgets/studio_popover.dart';
import 'reminder_settings_view.dart';
import 'ticket_editor.dart';
import 'today_view.dart';

Future<void> showPlanStudio(
  BuildContext context, {
  String? projectPath,
  String? initialItemId,
}) {
  if (Get.isRegistered<AppShellController>()) {
    Get.find<AppShellController>().openTool(
      'planStudio',
      planProject: projectPath,
      planItemId: initialItemId,
    );
    return Future.value();
  }
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => PlanStudioView(
        initialProjectPath: projectPath,
        initialItemId: initialItemId,
      ),
    ),
  );
}

enum BoardSort {
  manual,
  due,
  priority;

  String get label => switch (this) {
    BoardSort.manual => trBi('Thủ công', 'Manual'),
    BoardSort.due => trBi('Theo hạn', 'By due'),
    BoardSort.priority => trBi('Theo ưu tiên', 'By priority'),
  };
}

class PlanStudioView extends StatefulWidget {
  const PlanStudioView({
    super.key,
    this.initialProjectPath,
    this.repository,
    this.initialItemId,
    this.embedded = false,
    this.onClose,
  });
  final String? initialItemId;
  final String? initialProjectPath;
  final PlanRepository? repository;
  final bool embedded;
  final VoidCallback? onClose;

  @override
  State<PlanStudioView> createState() => _PlanStudioViewState();
}

class _PlanStudioViewState extends State<PlanStudioView> {
  static const _collapsedKey = 'plan_studio.collapsed_columns';
  PlanBoardController? board;
  String? projectId, lastCreateProjectId, initError, label, priority;
  String query = '';
  WorkType? type;
  DueFilter? dueFilter;
  BoardSort sort = BoardSort.manual;
  bool archived = false, onlyBlocked = false;
  Set<String> collapsed = {};

  final search = TextEditingController();
  final searchFocus = FocusNode();
  final quickCapture = QuickAddController();
  final quickCaptureFocus = FocusNode();
  WorkType quickCaptureType = WorkType.task;
  WorkStatus quickCaptureStatus = WorkStatus.backlog;
  String? quickCapturePriority;
  DuePick? quickCaptureDue;
  String? quickCaptureProjectId;
  bool quickCaptureBusy = false;

  final scroll = ScrollController();
  final viewport = GlobalKey();
  final dragPosition = ValueNotifier<Offset?>(null);
  Timer? ticker, clockTicker;
  StreamSubscription<void>? changes;
  PlanStudioRuntime? runtime;
  Worker? _shellOpenWorker;

  @override
  void initState() {
    super.initState();
    if (Get.isRegistered<FeatureAnalyticsService>()) {
      Get.find<FeatureAnalyticsService>().opened(
        feature: AnalyticsFeature.planCreate,
      );
    }
    quickCapture.addListener(_quickCaptureChanged);
    quickCaptureFocus.addListener(_quickCaptureChanged);
    _init();
    _loadCollapsed();
    clockTicker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
    dragPosition.addListener(_dragChanged);
    if (widget.embedded && Get.isRegistered<AppShellController>()) {
      final shell = Get.find<AppShellController>();
      _shellOpenWorker = ever<int>(shell.planOpenNonce, (_) {
        unawaited(_applyShellOpenRequest(shell));
      });
    }
  }

  void _quickCaptureChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _applyShellOpenRequest(AppShellController shell) async {
    final controller = board;
    if (controller == null || !mounted) return;
    final itemId = shell.planInitialItemId.value;
    if (itemId != null && itemId.isNotEmpty) {
      final item = controller.items.where((i) => i.id == itemId).firstOrNull;
      if (item != null) {
        setState(() => projectId = item.projectId);
        await _open(item);
      }
      shell.planInitialItemId.value = null;
    }
  }

  Future<void> _init() async {
    setState(() => initError = null);
    PlanRepository? repository;
    try {
      if (widget.repository == null) runtime = await PlanStudioRuntime.open();
      repository = widget.repository ?? runtime!.repository;
      if (widget.initialProjectPath != null) {
        projectId = (await repository.ensureProject(
          widget.initialProjectPath!,
        )).id;
        lastCreateProjectId = projectId;
      }
      final controller = PlanBoardController(
        repository,
        analytics: Get.isRegistered<FeatureAnalyticsService>()
            ? Get.find<FeatureAnalyticsService>()
            : null,
      );
      await controller.load();
      if (!mounted) {
        controller.dispose();
        return;
      }
      setState(() => board = controller);
      if (repository is LocalPlanRepository) {
        changes = repository.changes.listen((_) {
          if (mounted) controller.load();
        });
      }
      if (widget.initialItemId != null) {
        final item = controller.items
            .where((i) => i.id == widget.initialItemId)
            .firstOrNull;
        if (item != null) {
          projectId = item.projectId;
          await _open(item);
        }
      }
    } catch (e) {
      if (mounted) setState(() => initError = '$e');
    }
  }

  // Collapsed columns are a per-machine view preference; losing it is harmless.
  Future<void> _loadCollapsed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_collapsedKey);
      if (saved != null && mounted) setState(() => collapsed = saved.toSet());
    } catch (_) {}
  }

  void _persistCollapsed() {
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList(_collapsedKey, collapsed.toList());
      } catch (_) {}
    }());
  }

  String _columnKey(WorkStatus status) => '${projectId ?? '*'}|${status.name}';

  void _toggleColumn(WorkStatus status) {
    final key = _columnKey(status);
    setState(
      () => collapsed.contains(key) ? collapsed.remove(key) : collapsed.add(key),
    );
    _persistCollapsed();
  }

  void _toggleEmptyColumns(List<WorkItem> visibleItems) {
    final emptyStatuses = [
      for (final s in WorkStatus.values)
        if (!visibleItems.any((i) => i.status == s)) s,
    ];
    final anyCollapsed = WorkStatus.values.any(
      (s) => collapsed.contains(_columnKey(s)),
    );
    setState(() {
      if (anyCollapsed) {
        for (final s in WorkStatus.values) {
          collapsed.remove(_columnKey(s));
        }
      } else {
        for (final s in emptyStatuses) {
          collapsed.add(_columnKey(s));
        }
      }
    });
    _persistCollapsed();
  }

  void _dragChanged() {
    ticker?.cancel();
    if (dragPosition.value != null) {
      ticker = Timer.periodic(const Duration(milliseconds: 24), (_) {
        final box = viewport.currentContext?.findRenderObject() as RenderBox?;
        if (box == null || dragPosition.value == null || !scroll.hasClients) {
          return;
        }
        final local = box.globalToLocal(dragPosition.value!);
        const zone = 76.0;
        double delta = 0;
        if (local.dx < zone) {
          final strength = ((zone - local.dx) / zone).clamp(0.25, 1.0);
          delta = -18.0 * strength;
        } else if (local.dx > box.size.width - zone) {
          final strength = ((local.dx - (box.size.width - zone)) / zone).clamp(
            0.25,
            1.0,
          );
          delta = 18.0 * strength;
        }
        if (delta != 0) {
          scroll.jumpTo(
            (scroll.offset + delta).clamp(0, scroll.position.maxScrollExtent),
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _shellOpenWorker?.dispose();
    ticker?.cancel();
    dragPosition.removeListener(_dragChanged);
    dragPosition.dispose();
    scroll.dispose();
    search.dispose();
    searchFocus.dispose();
    quickCapture.removeListener(_quickCaptureChanged);
    quickCapture.dispose();
    quickCaptureFocus.removeListener(_quickCaptureChanged);
    quickCaptureFocus.dispose();
    changes?.cancel();
    clockTicker?.cancel();
    board?.dispose();
    super.dispose();
  }

  void _message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(value)));
    }
  }

  Future<void> _run(Future<void> Function() work) async {
    try {
      await work();
    } catch (e) {
      _message('$e');
    }
  }

  Future<void> _open(WorkItem item, {bool compose = false}) async {
    await showTicketEditor(context, board!.repository, item, compose: compose);
    if (mounted) await board!.load();
  }

  bool get _reminders => board?.repository is LocalPlanRepository;

  Set<int> _dueOffsets(WorkItem item) => {
    for (final r in board!.reminders)
      if (r.itemId == item.id && r.active && r.offsetMinutes != null)
        r.offsetMinutes!,
  };

  /// Smart default project so users can create tickets in 1 step even when
  /// viewing "Tất cả dự án". Priority order:
  /// 1) explicitly selected board project, 2) explicit override,
  /// 3) last created-in project, 4) active AMC Home project, 5) first project.
  String? _resolveTargetProjectId(
    PlanBoardController board, {
    String? overrideId,
  }) {
    final ids = {for (final proj in board.projects) proj.id};
    if (overrideId != null && ids.contains(overrideId)) return overrideId;
    if (projectId != null && ids.contains(projectId)) return projectId;
    if (lastCreateProjectId != null && ids.contains(lastCreateProjectId)) {
      return lastCreateProjectId;
    }
    if (Get.isRegistered<HomeController>()) {
      final homePath = Get.find<HomeController>().project.value?.path;
      if (homePath != null && homePath.isNotEmpty) {
        final norm = p.normalize(p.absolute(homePath)).toLowerCase();
        final match = board.projects
            .where((proj) => p.normalize(proj.path).toLowerCase() == norm)
            .firstOrNull;
        if (match != null) return match.id;
      }
    }
    return board.projects.firstOrNull?.id;
  }

  /// Saves a new ticket; blocked needs its reason before the first commit.
  Future<WorkItem?> _insert(
    String title,
    WorkType type,
    WorkStatus status, {
    String? targetProjectId,
    DuePick? due,
    String? priority,
    List<String> labels = const [],
    String blockedReason = '',
    AnalyticsSource source = AnalyticsSource.module,
  }) async {
    final resolvedId = _resolveTargetProjectId(
      board!,
      overrideId: targetProjectId,
    );
    if (resolvedId == null) {
      final linked = await _linkFolder();
      if (linked == null || !mounted) return null;
      return _insert(
        title,
        type,
        status,
        targetProjectId: linked.id,
        due: due,
        priority: priority,
        labels: labels,
        blockedReason: blockedReason,
        source: source,
      );
    }
    final project = board!.projects.firstWhere((p) => p.id == resolvedId);
    final item = WorkItem(
      id: const Uuid().v4(),
      projectId: project.id,
      title: title,
      type: type,
      status: status,
      priority: priority ?? 'P2',
      labels: labels,
      blockedReason: blockedReason,
      draft: type == WorkType.plan
          ? {'context': '${project.name}\n${project.path}'}
          : {},
    );
    if (due?.at != null) setDue(item, due!.at, allDay: due.allDay);
    if (status == WorkStatus.blocked && item.blockedReason.trim().isEmpty) {
      final reason = await _textDialog(
        'Lý do bị chặn',
        'Điều gì cần giải quyết để tiếp tục?',
      );
      if (reason == null) return null;
      item.blockedReason = reason;
    }
    final saved = await board!.create(item, source: source);
    lastCreateProjectId = project.id;
    if (due != null && due.offsets.isNotEmpty) {
      final errors = await board!.commit(
        () => addDueReminders(board!.repository, saved, due.offsets),
      );
      if (errors.isNotEmpty) _message(errors.join('\n'));
    }
    return saved;
  }

  /// 1-step focus into the always-ready Quick-Capture bar (zero popups!).
  void _focusQuickCapture({
    WorkType initialType = WorkType.task,
    WorkStatus? status,
  }) {
    if (archived) return;
    setState(() {
      quickCaptureType = initialType;
      if (status != null) quickCaptureStatus = status;
    });
    quickCaptureFocus.requestFocus();
  }

  Future<void> _submitQuickCapture({bool openAfter = false}) async {
    final board = this.board;
    if (board == null || quickCaptureBusy || archived) return;

    // Multi-line paste -> seamlessly offer/create bulk batch!
    final raw = quickCapture.text;
    if (raw.contains('\n')) {
      final bulkLines = parseBulkAdd(raw, DateTime.now());
      final uniqueCount = bulkLines.where((l) => !l.duplicate).length;
      if (uniqueCount > 1) {
        quickCapture.clear();
        await _bulkCreate(status: quickCaptureStatus, initialText: raw);
        return;
      }
    }

    final parsed = quickCapture.parsed;
    if (parsed.title.isEmpty) return;

    setState(() => quickCaptureBusy = true);
    try {
      final due =
          quickCaptureDue ??
          (parsed.due == null
              ? null
              : DuePick(parsed.due, allDay: parsed.allDay));
      final saved = await _insert(
        parsed.title,
        quickCaptureType,
        quickCaptureStatus,
        targetProjectId: quickCaptureProjectId,
        due: due,
        priority: parsed.priority ?? quickCapturePriority,
        labels: parsed.labels,
        source: AnalyticsSource.quickAdd,
      );
      if (saved != null && mounted) {
        quickCapture.clear();
        quickCaptureDue = null;
        quickCapturePriority = null;
        // Make sure target column is visible if it was collapsed
        collapsed.remove(_columnKey(saved.status));
        if (openAfter || saved.type == WorkType.plan) {
          await _open(saved, compose: saved.type == WorkType.plan);
        } else {
          quickCaptureFocus.requestFocus();
        }
      }
    } catch (e) {
      _message('$e');
    } finally {
      if (mounted) setState(() => quickCaptureBusy = false);
    }
  }

  /// Full modal create dialog (kept for explicit detailed creation / AI plan).
  Future<void> _create({
    WorkType initialType = WorkType.task,
    WorkStatus status = WorkStatus.backlog,
  }) => _run(() async {
    final defaultProjectId = _resolveTargetProjectId(board!);
    if (defaultProjectId == null) {
      final linked = await _linkFolder();
      if (linked == null || !mounted) return;
      setState(() {
        projectId = linked.id;
        lastCreateProjectId = linked.id;
      });
    }
    if (!mounted) return;
    final result = await showDialog<_NewTicket>(
      context: context,
      builder: (_) => _CreateTicketDialog(
        type: initialType,
        reminders: _reminders,
        projects: projectId == null ? board!.projects : const [],
        initialProjectId: _resolveTargetProjectId(board!),
      ),
    );
    if (result == null) return;
    final saved = await _insert(
      result.title,
      result.type,
      status,
      targetProjectId: result.projectId,
      due: result.due,
      priority: result.priority,
      labels: result.labels,
    );
    if (saved != null &&
        mounted &&
        (result.open || saved.type == WorkType.plan)) {
      await _open(saved, compose: saved.type == WorkType.plan);
    }
  });

  Future<void> _quickAdd(QuickCreateDraft draft, WorkStatus status) async {
    try {
      final due =
          draft.due ??
          (draft.parsed.due == null
              ? null
              : DuePick(draft.parsed.due, allDay: draft.parsed.allDay));
      final saved = await _insert(
        draft.parsed.title,
        draft.type,
        status,
        targetProjectId: draft.projectId,
        source: AnalyticsSource.quickAdd,
        priority: draft.parsed.priority ?? draft.priority,
        labels: draft.parsed.labels,
        blockedReason: draft.blockedReason,
        due: due,
      );
      if (saved != null &&
          mounted &&
          (draft.openAfter || saved.type == WorkType.plan)) {
        await _open(saved, compose: saved.type == WorkType.plan);
      }
    } catch (e) {
      _message('$e');
    }
  }

  Future<void> _bulkCreate({
    WorkStatus status = WorkStatus.backlog,
    String initialText = '',
  }) => _run(() async {
    var targetProjectId = _resolveTargetProjectId(board!);
    if (targetProjectId == null) {
      final linked = await _linkFolder();
      if (linked == null || !mounted) return;
      targetProjectId = linked.id;
      setState(() => lastCreateProjectId = linked.id);
    }
    if (!mounted) return;
    final drafts = await showBulkCreateDialog(
      context,
      projectId: targetProjectId,
      projects: projectId == null ? board!.projects : const [],
      items: board!.items,
      status: status,
      initialText: initialText,
    );
    if (drafts == null || drafts.isEmpty) return;
    final created = await board!.createMany(drafts);
    if (created.isNotEmpty) lastCreateProjectId = created.first.projectId;
    _message('Đã tạo ${created.length} task.');
  });

  Future<void> _setDue(WorkItem item, Rect? anchor) => _run(() async {
    final pick = await showDeadlinePicker(
      context,
      item,
      anchor: anchor,
      reminders: _reminders && !item.archived && item.status != WorkStatus.done,
      existingOffsets: _dueOffsets(item),
    );
    if (pick == null) return;
    final errors = await board!.commit(
      () => applyDuePick(board!.repository, item, pick),
    );
    if (errors.isNotEmpty) _message(errors.join('\n'));
  });

  Future<void> _clearDue(WorkItem item) => _run(
    () => board!.commit(
      () => applyDuePick(board!.repository, item, const DuePick.clear()),
    ),
  );

  Future<void> _move(WorkItem item, WorkStatus status, String? before) =>
      _run(() async {
        var reason = item.blockedReason;
        if (status == WorkStatus.blocked && reason.trim().isEmpty) {
          final answer = await _textDialog(
            'Lý do bị chặn',
            'Điều gì cần giải quyết để tiếp tục?',
          );
          if (answer == null) return;
          reason = answer;
        }
        await board!.commit(
          () => board!.repository.move(
            item.id,
            item.revision,
            status,
            beforeId: before,
            reason: reason,
          ),
        );
      });

  Future<String?> _textDialog(String title, String hint, {String value = ''}) =>
      showDialog<String>(
        context: context,
        builder: (_) => _TextDialog(title: title, hint: hint, value: value),
      );

  /// Links a folder as a project (or finds the one already linked).
  Future<StudioProject?> _linkFolder() async {
    final path = await getDirectoryPath();
    if (path == null) return null;
    return board!.commit(() => board!.repository.ensureProject(path));
  }

  Future<void> _addProject() => _run(() async {
    final project = await _linkFolder();
    if (project != null && mounted) {
      setState(() {
        projectId = project.id;
        lastCreateProjectId = project.id;
      });
    }
  });

  Future<void> _renameProject() => _run(() async {
    final project = board!.projects.where((p) => p.id == projectId).firstOrNull;
    if (project == null) return;
    final name = await showRenameProjectDialog(context, project);
    if (name == null) return;
    final renamed = await board!.commit(
      () => board!.repository.renameProject(project.id, name),
    );
    _message('Đã đổi tên dự án thành “${renamed.name}”.');
  });

  Future<void> _moveProject(WorkItem item) => _run(() async {
    final target = await showMoveToProjectDialog(
      context,
      item: item,
      projects: board!.projects,
      all: board!.items,
      addProject: () async {
        try {
          return await _linkFolder();
        } catch (e) {
          _message('$e');
          return null;
        }
      },
    );
    if (target == null) return;
    final moved = await board!.commit(
      () => board!.repository.moveToProject(
        item.id,
        item.revision,
        target.projectId,
        withChildren: target.withChildren,
      ),
    );
    if (!mounted || moved.isEmpty) return;
    final name = board!.projects
        .firstWhere((p) => p.id == target.projectId)
        .name;
    final what = moved.length == 1
        ? item.code
        : '${item.code} và ${moved.length - 1} task con';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Đã chuyển $what sang $name.'),
        action: projectId == null
            ? null
            : SnackBarAction(
                label: 'Mở dự án',
                onPressed: () => setState(() => projectId = target.projectId),
              ),
      ),
    );
  });

  Future<void> _menu(String action) => _run(() async {
    if (action == 'export') {
      final source = await board!.repository.exportBackup();
      final path = await getSaveLocation(
        suggestedName: 'plan-studio-backup.json',
        acceptedTypeGroups: [
          const XTypeGroup(label: 'JSON', extensions: ['json']),
        ],
      );
      if (path != null) {
        await File(path.path).writeAsString(source, flush: true);
        _message('Đã xuất backup.');
      }
    } else if (action == 'import') {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(label: 'JSON backup', extensions: ['json']),
        ],
      );
      if (file == null) return;
      final source = await file.readAsString();
      final parsed = jsonDecode(source) as Map<String, dynamic>;
      if (![1, 2, 3].contains(parsed['schemaVersion']) ||
          parsed['tickets'] is! List ||
          parsed['projects'] is! List) {
        throw const FormatException('Backup không hợp lệ.');
      }
      final current = board!.items.map((i) => i.id).toSet();
      final count = (parsed['tickets'] as List).length;
      final conflicts = (parsed['tickets'] as List)
          .where((i) => current.contains(i['id']))
          .length;
      if (!mounted) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Nhập backup'),
          content: Text(
            '$count ticket trong file; $conflicts ID đã tồn tại sẽ được bỏ qua. Chỉ thêm bản ghi mới. Xung đột dự án sẽ hủy toàn bộ lượt nhập.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Nhập'),
            ),
          ],
        ),
      );
      if (yes == true) {
        final added = await board!.commit(
          () => board!.repository.importBackup(source),
        );
        _message('Đã nhập $added ticket.');
      }
    } else if (action == 'markdown') {
      final targetProject = _resolveTargetProjectId(board!);
      if (targetProject == null) {
        _message('Thêm dự án trước khi nhập plan.');
        return;
      }
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(label: 'Markdown', extensions: ['md', 'markdown']),
        ],
      );
      if (file == null) return;
      final body = await file.readAsString();
      final item = WorkItem(
        id: const Uuid().v4(),
        projectId: targetProject,
        title: file.name,
        type: WorkType.plan,
        body: body,
      );
      await board!.commit(() => board!.repository.save(item));
    } else if (action == 'relink') {
      if (projectId == null) return;
      final path = await getDirectoryPath();
      if (path != null) {
        await board!.commit(
          () => board!.repository.relinkProject(projectId!, path),
        );
      }
    } else if (action == 'rename') {
      await _renameProject();
    } else if (action == 'palette') {
      _palette();
    } else if (action == 'shortcuts') {
      await showShortcutHelp(context);
    } else if (action == 'reminders' && runtime != null) {
      await showReminderSettings(context, runtime!);
    }
  });

  void _openToday() {
    final repository = board?.repository;
    if (repository is! LocalPlanRepository) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TodayView(repository: repository, projectId: projectId),
      ),
    );
  }

  void _clearFilters() => setState(() {
    search.clear();
    query = '';
    label = priority = null;
    type = null;
    dueFilter = null;
    onlyBlocked = false;
  });

  void _palette() {
    final board = this.board;
    if (board == null) return;
    final now = DateTime.now();
    String projectName(String id) =>
        board.projects.where((p) => p.id == id).firstOrNull?.name ?? '';
    showStudioPalette(context, [
      PaletteEntry(
        icon: Icons.add_rounded,
        title: 'Tạo task',
        shortcut: 'N',
        run: () => _focusQuickCapture(initialType: WorkType.task),
      ),
      PaletteEntry(
        icon: Icons.playlist_add_rounded,
        title: 'Tạo task hàng loạt',
        shortcut: 'Shift+N',
        run: () => _bulkCreate(),
      ),
      PaletteEntry(
        icon: Icons.sticky_note_2_outlined,
        title: 'Tạo note',
        run: () => _focusQuickCapture(initialType: WorkType.note),
      ),
      PaletteEntry(
        icon: Icons.auto_awesome_outlined,
        title: 'Tạo plan bằng AI',
        run: () => _create(initialType: WorkType.plan),
      ),
      if (board.repository is LocalPlanRepository)
        PaletteEntry(
          icon: Icons.today_outlined,
          title: 'Mở Hôm nay',
          run: _openToday,
        ),
      PaletteEntry(
        icon: Icons.warning_amber_rounded,
        title: 'Lọc: quá hạn',
        run: () => setState(() => dueFilter = DueFilter.overdue),
      ),
      PaletteEntry(
        icon: Icons.schedule_rounded,
        title: 'Lọc: đến hạn 7 ngày tới',
        run: () => setState(() => dueFilter = DueFilter.week),
      ),
      PaletteEntry(
        icon: Icons.block_rounded,
        title: 'Lọc: bị chặn',
        run: () => setState(() => onlyBlocked = true),
      ),
      PaletteEntry(
        icon: Icons.swap_vert_rounded,
        title: 'Sắp theo hạn',
        run: () => setState(() => sort = BoardSort.due),
      ),
      PaletteEntry(
        icon: Icons.filter_alt_off_outlined,
        title: 'Xóa bộ lọc',
        run: _clearFilters,
      ),
      PaletteEntry(
        icon: Icons.inventory_2_outlined,
        title: archived ? 'Quay lại board đang làm' : 'Xem ticket lưu trữ',
        run: () => setState(() => archived = !archived),
      ),
      for (final p in board.projects)
        PaletteEntry(
          icon: Icons.folder_outlined,
          title: 'Chuyển dự án: ${p.name}',
          subtitle: p.path,
          run: () => setState(() => projectId = p.id),
        ),
      if (projectId != null)
        PaletteEntry(
          icon: Icons.edit_outlined,
          title: 'Đổi tên dự án hiện tại',
          run: _renameProject,
        ),
      PaletteEntry(
        icon: Icons.keyboard_outlined,
        title: 'Phím tắt',
        shortcut: '?',
        run: () => showShortcutHelp(context),
      ),
      PaletteEntry(
        icon: Icons.download_outlined,
        title: 'Xuất backup JSON',
        run: () => _menu('export'),
      ),
      for (final i in board.items)
        if (!i.archived && (projectId == null || i.projectId == projectId))
          PaletteEntry(
            ticket: true,
            icon: workTypeIcon(i.type),
            title: '${i.code} · ${i.title}',
            subtitle: [
              i.status.label,
              if (i.dueAtUtc != null) 'Hạn ${dueLabel(i, now)}',
              if (projectId == null) projectName(i.projectId),
            ].join(' · '),
            run: () => _open(i),
          ),
    ]);
  }

  /// Board shortcuts. Ctrl+K works everywhere; single keys are skipped while a
  /// text field has focus so typing is never swallowed.
  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent || board == null) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed && event.logicalKey == LogicalKeyboardKey.keyK) {
      _palette();
      return KeyEventResult.handled;
    }
    final focus = FocusManager.instance.primaryFocus?.context;
    final typing =
        focus != null &&
        (focus.widget is EditableText ||
            focus.findAncestorStateOfType<EditableTextState>() != null);
    if (typing ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    switch (event.character) {
      case '/':
        searchFocus.requestFocus();
        return KeyEventResult.handled;
      case '?':
        showShortcutHelp(context);
        return KeyEventResult.handled;
      case 'n' || 'N' when !archived:
        if (keys.isShiftPressed) {
          _bulkCreate();
        } else {
          _focusQuickCapture(initialType: WorkType.task);
        }
        return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.activePalette;
    return Scaffold(
      backgroundColor: widget.embedded ? Colors.transparent : palette.base,
      body: SafeArea(
        top: !widget.embedded,
        bottom: !widget.embedded,
        child: board == null
            ? Center(
                child: initError == null
                    ? const CircularProgressIndicator()
                    : StudioSurface(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Không mở được kho Plan Studio:\n$initError',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: _init,
                              child: const Text('Thử lại'),
                            ),
                          ],
                        ),
                      ),
              )
            : Focus(
                autofocus: true,
                onKeyEvent: _key,
                child: AnimatedBuilder(
                  animation: board!,
                  builder: (context, _) => _content(),
                ),
              ),
      ),
    );
  }

  List<WorkItem> _sorted(List<WorkItem> items) {
    int rank(String p) => ['P0', 'P1', 'P2', 'P3'].indexOf(p);
    return switch (sort) {
      BoardSort.manual => items,
      BoardSort.due =>
        items..sort((a, b) {
          final d = (a.dueAt ?? DateTime(9999)).compareTo(
            b.dueAt ?? DateTime(9999),
          );
          return d != 0 ? d : rank(a.priority).compareTo(rank(b.priority));
        }),
      BoardSort.priority =>
        items..sort((a, b) {
          final p = rank(a.priority).compareTo(rank(b.priority));
          return p != 0 ? p : a.order.compareTo(b.order);
        }),
    };
  }

  Widget _content() {
    final board = this.board!;
    final scheme = Theme.of(context).colorScheme;
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final now = DateTime.now();

    final inProject = board.items
        .where((i) => projectId == null || i.projectId == projectId)
        .toList();
    final open = inProject.where((i) => !i.archived).toList();
    final scoped = inProject.where((i) => i.archived == archived).toList();
    final q = query.toLowerCase();
    final filtered = scoped
        .where(
          (i) =>
              (type == null || i.type == type) &&
              (priority == null || i.priority == priority) &&
              (label == null || i.labels.contains(label)) &&
              (dueFilter == null || matchesDueFilter(i, dueFilter!, now)) &&
              (!onlyBlocked || i.status == WorkStatus.blocked) &&
              '${i.code} ${i.title} ${i.body} ${i.labels.join(' ')}'
                  .toLowerCase()
                  .contains(q),
        )
        .toList();

    final filtering =
        query.isNotEmpty ||
        label != null ||
        type != null ||
        priority != null ||
        dueFilter != null ||
        onlyBlocked;

    // Drag & drop + quick-create work in both single-project and All Projects!
    final canMove = !archived && !board.writing && !board.loading;
    final reorder = sort == BoardSort.manual && canMove;

    final overdue = open
        .where((i) => dueState(i, now) == DueState.overdue)
        .length;
    final week = open
        .where((i) => matchesDueFilter(i, DueFilter.week, now))
        .length;
    final blocked = open.where((i) => i.status == WorkStatus.blocked).length;
    final labels = {for (final i in open) ...i.labels}.toList()..sort();
    final anyCollapsed = WorkStatus.values.any(
      (s) => collapsed.contains(_columnKey(s)),
    );
    final emptyColumnCount = WorkStatus.values
        .where((s) => !filtered.any((i) => i.status == s))
        .length;
    final defaultCreateProjectId = _resolveTargetProjectId(board);
    final hPad = widget.embedded ? 14.0 : 18.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Unified Command Header
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, widget.embedded ? 10 : 8, hPad, 0),
          child: _toolbar(
            board,
            totalVisible: filtered.length,
            dueSoon:
                overdue +
                open.where((i) => dueState(i, now) == DueState.today).length,
          ),
        ),

        // Subtle writing/loading progress bar
        SizedBox(
          height: 3,
          child: board.writing || board.loading
              ? Padding(
                  padding: EdgeInsets.symmetric(horizontal: hPad + 4),
                  child: const LinearProgressIndicator(minHeight: 2),
                )
              : null,
        ),

        // Runtime banner (only on Windows or on genuine errors)
        if (runtime != null) _runtimeBanner(scheme, hPad),

        // 2. Always-ready 1-step Quick-Capture Bar (zero popups!)
        if (!archived)
          Padding(
            padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 0),
            child: _quickCaptureBar(
              board,
              defaultProjectId: defaultCreateProjectId,
            ),
          ),

        // 3. Compact Health + Filter + Board Controls Strip
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 10),
          child: LayoutBuilder(
            builder: (context, constraints) => Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (constraints.maxWidth < 1040) ...[
                  _TypeQuickFilter(
                    value: type,
                    onChanged: (v) => setState(() => type = v),
                  ),
                  _stripDivider(tokens),
                ],
                if (overdue > 0 || dueFilter == DueFilter.overdue)
                  _Pill(
                    key: const ValueKey('health-overdue'),
                    icon: Icons.warning_amber_rounded,
                    text: '$overdue quá hạn',
                    tone: tokens.due(DueState.overdue),
                    selected: dueFilter == DueFilter.overdue,
                    onTap: () => setState(
                      () => dueFilter = dueFilter == DueFilter.overdue
                          ? null
                          : DueFilter.overdue,
                    ),
                  ),
                if (week > 0 || dueFilter == DueFilter.week)
                  _Pill(
                    key: const ValueKey('health-week'),
                    icon: Icons.schedule_rounded,
                    text: '$week đến hạn 7 ngày',
                    tone: tokens.due(DueState.today),
                    selected: dueFilter == DueFilter.week,
                    onTap: () => setState(
                      () => dueFilter = dueFilter == DueFilter.week
                          ? null
                          : DueFilter.week,
                    ),
                  ),
                if (blocked > 0 || onlyBlocked)
                  _Pill(
                    key: const ValueKey('health-blocked'),
                    icon: Icons.block_rounded,
                    text: '$blocked bị chặn',
                    tone: tokens.tone(tokens.status(WorkStatus.blocked)),
                    selected: onlyBlocked,
                    onTap: () => setState(() => onlyBlocked = !onlyBlocked),
                  ),
                if (overdue + week + blocked > 0 ||
                    dueFilter != null ||
                    onlyBlocked)
                  _stripDivider(tokens),
                _FilterMenu<String>(
                  label: 'Ưu tiên',
                  value: priority,
                  options: const {
                    'P0': 'P0 · Khẩn cấp',
                    'P1': 'P1 · Cao',
                    'P2': 'P2 · Bình thường',
                    'P3': 'P3 · Thấp',
                  },
                  onChanged: (v) => setState(() => priority = v),
                ),
                _FilterMenu<String>(
                  label: 'Nhãn',
                  value: label,
                  options: {for (final l in labels) l: '#$l'},
                  empty: 'Chưa có nhãn nào',
                  onChanged: (v) => setState(() => label = v),
                ),
                _FilterMenu<DueFilter>(
                  label: 'Hạn',
                  value: dueFilter,
                  options: {for (final f in DueFilter.values) f: f.label},
                  onChanged: (v) => setState(() => dueFilter = v),
                ),
                _FilterMenu<BoardSort>(
                  label: 'Sắp',
                  value: sort,
                  options: {for (final s in BoardSort.values) s: s.label},
                  clearable: false,
                  icon: Icons.swap_vert_rounded,
                  onChanged: (v) => setState(() => sort = v!),
                ),
                _Pill(
                  icon: Icons.inventory_2_outlined,
                  text: 'Lưu trữ',
                  selected: archived,
                  onTap: () => setState(() => archived = !archived),
                ),
                if (anyCollapsed || emptyColumnCount > 0)
                  _Pill(
                    icon: anyCollapsed
                        ? Icons.unfold_more_rounded
                        : Icons.compress_rounded,
                    text: anyCollapsed
                        ? 'Mở tất cả cột'
                        : 'Gọn $emptyColumnCount cột trống',
                    onTap: () => _toggleEmptyColumns(filtered),
                  ),
                if (filtering)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                    ),
                    onPressed: _clearFilters,
                    icon: const Icon(Icons.filter_alt_off_outlined, size: 15),
                    label: const Text('Xóa lọc'),
                  ),
                if (archived)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(
                      'Đang xem lưu trữ · mở thẻ để khôi phục',
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: palette.textMuted),
                    ),
                  )
                else if (sort != BoardSort.manual)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(
                      'Đang sắp ${sort.label.toLowerCase()} · kéo để đổi cột',
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: palette.textMuted),
                    ),
                  ),
              ],
            ),
          ),
        ),

        if (board.error != null)
          Padding(
            padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 8),
            child: SelectableText(
              board.error!,
              style: TextStyle(color: scheme.error),
            ),
          ),

        // 4. Trello-style Kanban Board
        Expanded(
          child: SizedBox(
            key: viewport,
            child: Scrollbar(
              controller: scroll,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: scroll,
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final status in WorkStatus.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: KanbanColumn(
                          status: status,
                          items: _sorted(
                            filtered.where((i) => i.status == status).toList(),
                          ),
                          all: board.items,
                          reminders: board.reminders,
                          projects: board.projects,
                          defaultProjectId: defaultCreateProjectId,
                          showProjectPicker:
                              projectId == null && board.projects.length > 1,
                          remindersEnabled: _reminders,
                          collapsed: collapsed.contains(_columnKey(status)),
                          onToggleCollapse: () => _toggleColumn(status),
                          onOpen: (i) => _open(i),
                          onMove: _move,
                          onDue: _setDue,
                          onClearDue: _clearDue,
                          onMoveProject: board.writing || board.loading
                              ? null
                              : _moveProject,
                          projectLabel: projectId == null
                              ? (i) => board.projects
                                    .where((p) => p.id == i.projectId)
                                    .firstOrNull
                                    ?.name
                              : null,
                          onCreate: canMove
                              ? () => _create(status: status)
                              : null,
                          onQuickAdd: canMove
                              ? (draft) => _quickAdd(draft, status)
                              : null,
                          dragPosition: dragPosition,
                          enabled: canMove,
                          reorder: reorder,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _stripDivider(StudioTokens tokens) => Container(
    width: 1,
    height: 18,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: tokens.line,
  );

  /// Always-ready 1-step Quick-Capture Bar: click or press N -> type -> Enter!
  Widget _quickCaptureBar(
    PlanBoardController board, {
    required String? defaultProjectId,
  }) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final theme = Theme.of(context);

    if (board.projects.isEmpty) {
      return StudioSurface(
        radius: tokens.radiusControl,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        enableBlur: false,
        child: Row(
          children: [
            Icon(
              Icons.create_new_folder_outlined,
              size: 17,
              color: palette.accent,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Chưa có thư mục dự án nào — gắn 1 dự án để bắt đầu tạo & kéo thả task.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.textMuted,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              onPressed: _addProject,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Thêm dự án'),
            ),
          ],
        ),
      );
    }

    final parsed = quickCapture.parsed;
    final hasText = quickCapture.text.trim().isNotEmpty;
    final multiLineCount = quickCapture.text.contains('\n')
        ? parseBulkAdd(
            quickCapture.text,
            DateTime.now(),
          ).where((l) => !l.duplicate).length
        : 0;
    final effectiveProjectId = quickCaptureProjectId ?? defaultProjectId;
    final targetProject = board.projects
        .where((p) => p.id == effectiveProjectId)
        .firstOrNull;
    final typeColor = tokens.workTypeColor(quickCaptureType);
    final statusColor = tokens.status(quickCaptureStatus);
    final priorityColor = quickCapturePriority == null
        ? null
        : tokens.priority(quickCapturePriority!);
    final isFocused = quickCaptureFocus.hasFocus;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          quickCapture.clear();
          quickCaptureFocus.unfocus();
        },
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
            _submitQuickCapture(openAfter: true),
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () =>
            _submitQuickCapture(openAfter: true),
      },
      child: StudioSurface(
        radius: tokens.radiusControl + 2,
        active: isFocused,
        accentColor: typeColor,
        enableBlur: false,
        fillOverride: palette.isGlass
            ? AppCyberTheme.glassCardFill(palette)
            : (palette.isClay
                  ? palette.panelStrong
                  : (palette.isDark ? palette.panelStrong : Colors.white)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // 1-click Type Switcher inside Quick-Capture
                PopupMenuButton<WorkType>(
                  tooltip: 'Đổi loại thẻ nhanh',
                  onSelected: (t) {
                    setState(() => quickCaptureType = t);
                    quickCaptureFocus.requestFocus();
                  },
                  itemBuilder: (_) => [
                    for (final t in const [
                      WorkType.task,
                      WorkType.note,
                      WorkType.plan,
                    ])
                      CheckedPopupMenuItem(
                        value: t,
                        checked: quickCaptureType == t,
                        child: Row(
                          children: [
                            Icon(
                              workTypeIcon(t),
                              size: 16,
                              color: tokens.workTypeColor(t),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              t == WorkType.plan
                                  ? 'Plan (AI)'
                                  : workTypeLabels[t]!,
                            ),
                          ],
                        ),
                      ),
                  ],
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: typeColor.withValues(
                        alpha: palette.isDark ? 0.16 : 0.11,
                      ),
                      borderRadius: BorderRadius.circular(tokens.radiusChip),
                      border: Border.all(
                        color: typeColor.withValues(alpha: 0.42),
                        width: 0.9,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          workTypeIcon(quickCaptureType),
                          size: 14,
                          color: typeColor,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          workTypeLabels[quickCaptureType]!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: typeColor,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Icon(Icons.expand_more, size: 14, color: typeColor),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),

                // Main 1-step input field
                Expanded(
                  child: TextField(
                    key: const ValueKey('quick-capture'),
                    controller: quickCapture,
                    focusNode: quickCaptureFocus,
                    enabled: !quickCaptureBusy && !board.writing,
                    minLines: 1,
                    maxLines: 3,
                    keyboardType: TextInputType.text,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submitQuickCapture(),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 6),
                      hintText:
                          'Thêm nhanh ${workTypeLabels[quickCaptureType]!.toLowerCase()}… gõ rồi Enter  ($quickAddHint)',
                      hintStyle: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.faint,
                      ),
                    ),
                  ),
                ),

                // Compact inline 1-click selectors (shown cleanly without modals)
                LayoutBuilder(
                  builder: (context, _) {
                    final wide = MediaQuery.sizeOf(context).width >= 820;
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (projectId == null &&
                            board.projects.length > 1 &&
                            (wide || isFocused || hasText)) ...[
                          PopupMenuButton<String>(
                            tooltip: 'Dự án lưu thẻ mới',
                            onSelected: (id) {
                              setState(() {
                                quickCaptureProjectId = id;
                                lastCreateProjectId = id;
                              });
                              quickCaptureFocus.requestFocus();
                            },
                            itemBuilder: (_) => [
                              for (final p in board.projects)
                                CheckedPopupMenuItem(
                                  value: p.id,
                                  checked: p.id == effectiveProjectId,
                                  child: Text(
                                    p.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            child: _QuickMetaChip(
                              icon: Icons.folder_outlined,
                              label: targetProject?.name ?? 'Dự án',
                              color: palette.accent,
                              active: true,
                            ),
                          ),
                          const SizedBox(width: 5),
                        ],
                        if (wide || isFocused || hasText) ...[
                          PopupMenuButton<WorkStatus>(
                            tooltip: 'Cột đích',
                            onSelected: (s) {
                              setState(() => quickCaptureStatus = s);
                              quickCaptureFocus.requestFocus();
                            },
                            itemBuilder: (_) => [
                              for (final s in WorkStatus.values)
                                CheckedPopupMenuItem(
                                  value: s,
                                  checked: s == quickCaptureStatus,
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.circle,
                                        size: 8,
                                        color: tokens.status(s),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(s.label),
                                    ],
                                  ),
                                ),
                            ],
                            child: _QuickMetaChip(
                              icon: Icons.circle,
                              iconSize: 8,
                              label: quickCaptureStatus.label,
                              color: statusColor,
                              active: quickCaptureStatus != WorkStatus.backlog,
                            ),
                          ),
                          const SizedBox(width: 5),
                          InkWell(
                            borderRadius: BorderRadius.circular(
                              tokens.radiusChip,
                            ),
                            onTap: () {
                              setState(() {
                                quickCapturePriority =
                                    switch (quickCapturePriority) {
                                      null => 'P1',
                                      'P1' => 'P0',
                                      'P0' => 'P3',
                                      _ => null,
                                    };
                              });
                              quickCaptureFocus.requestFocus();
                            },
                            child: Tooltip(
                              message: 'Đổi ưu tiên nhanh (P2 → P1 → P0)',
                              child: _QuickMetaChip(
                                icon: Icons.flag_outlined,
                                label: quickCapturePriority ?? 'P2',
                                color: priorityColor ?? tokens.muted,
                                active: quickCapturePriority != null,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Builder(
                            builder: (btnCtx) => InkWell(
                              borderRadius: BorderRadius.circular(
                                tokens.radiusChip,
                              ),
                              onTap: () async {
                                final draft = WorkItem(
                                  id: '',
                                  projectId: '',
                                  title: '-',
                                );
                                if (quickCaptureDue?.at != null) {
                                  setDue(
                                    draft,
                                    quickCaptureDue!.at,
                                    allDay: quickCaptureDue!.allDay,
                                  );
                                }
                                final pick = await showDeadlinePicker(
                                  context,
                                  draft,
                                  anchor: rectOf(btnCtx),
                                  reminders: _reminders,
                                );
                                if (pick != null && mounted) {
                                  setState(
                                    () => quickCaptureDue = pick.at == null
                                        ? null
                                        : pick,
                                  );
                                  quickCaptureFocus.requestFocus();
                                }
                              },
                              child: Tooltip(
                                message: 'Đặt hạn nhanh',
                                child: _QuickMetaChip(
                                  icon: Icons.event_outlined,
                                  label: quickCaptureDue?.at == null
                                      ? 'Hạn'
                                      : dueDate(quickCaptureDue!.at!),
                                  color: palette.warning,
                                  active: quickCaptureDue?.at != null,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        SizedBox(
                          height: 30,
                          child: FilledButton(
                            key: const ValueKey('quick-capture-submit'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 30),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              disabledBackgroundColor: tokens.inputWell,
                              disabledForegroundColor: tokens.muted,
                              textStyle: const TextStyle(
                                fontSize: 11.8,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            onPressed:
                                (parsed.title.isNotEmpty ||
                                        multiLineCount > 1) &&
                                    !quickCaptureBusy
                                ? () => _submitQuickCapture()
                                : null,
                            child: multiLineCount > 1
                                ? Text('Tạo $multiLineCount task')
                                : const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text('Thêm'),
                                      SizedBox(width: 4),
                                      Icon(
                                        Icons.keyboard_return_rounded,
                                        size: 13,
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
            if (parsed.hasProperties)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: QuickAddSummary(parsed),
              ),
          ],
        ),
      ),
    );
  }

  Widget _runtimeBanner(ColorScheme scheme, double hPad) => ListenableBuilder(
    listenable: runtime!,
    builder: (context, _) {
      final message =
          runtime!.error ??
          runtime!.scheduler?.error ??
          PlanStudioRuntime.startupError.value;
      // On macOS/Linux, the Windows reminder popup daemon is intentionally not
      // started — do not show a noisy "Nhắc hẹn chưa khởi động." banner.
      if (message == null && !Platform.isWindows) {
        return const SizedBox.shrink();
      }
      if (message == null && runtime!.scheduler != null && !runtime!.paused) {
        return const SizedBox.shrink();
      }
      return Padding(
        padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 0),
        child: StudioSurface(
          radius: StudioTokens.of(context).radiusControl,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          enableBlur: false,
          child: Row(
            children: [
              Icon(
                Icons.notifications_paused_outlined,
                size: 16,
                color: message == null ? scheme.onSurfaceVariant : scheme.error,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message ??
                      (runtime!.paused
                          ? 'Nhắc hẹn đang tạm ngưng.'
                          : 'Nhắc hẹn chưa khởi động.'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: message == null
                        ? scheme.onSurfaceVariant
                        : scheme.error,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _toolbar(
    PlanBoardController board, {
    required int totalVisible,
    required int dueSoon,
  }) {
    final theme = Theme.of(context);
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final project = board.projects.where((p) => p.id == projectId).firstOrNull;

    final picker = PopupMenuButton<String>(
      tooltip: 'Chọn dự án',
      enabled: !board.writing,
      onSelected: (v) => switch (v) {
        '+add' => _addProject(),
        '+rename' => _renameProject(),
        _ => setState(() {
          projectId = v == '' ? null : v;
          if (projectId != null) lastCreateProjectId = projectId;
        }),
      },
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: '',
          checked: projectId == null,
          child: Text('Tất cả dự án (${board.projects.length})'),
        ),
        for (final p in board.projects)
          CheckedPopupMenuItem(
            value: p.id,
            checked: p.id == projectId,
            child: Text(p.name, overflow: TextOverflow.ellipsis),
          ),
        const PopupMenuDivider(),
        if (project != null)
          PopupMenuItem(
            value: '+rename',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.edit_outlined, size: 18),
              title: Text(
                'Đổi tên “${project.name}”…',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        const PopupMenuItem(
          value: '+add',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.create_new_folder_outlined, size: 18),
            title: Text('Thêm dự án…'),
          ),
        ),
      ],
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: (palette.isClay || palette.isGlass)
              ? palette.panelStrong
              : tokens.inputWell,
          borderRadius: BorderRadius.circular(tokens.radiusControl),
          border: Border.all(color: tokens.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.folder_outlined, size: 15, color: palette.accent),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                project?.name ?? 'Tất cả dự án',
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1),
              decoration: BoxDecoration(
                color: palette.accentSoft,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$totalVisible',
                style: AppCyberTheme.dataTextStyle(
                  size: 10.2,
                  color: palette.accent,
                  weight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.expand_more, size: 17, color: tokens.muted),
          ],
        ),
      ),
    );

    final searchField = SizedBox(
      height: 36,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (query.isNotEmpty) setState(() => query = '');
            search.clear();
            searchFocus.unfocus();
          },
        },
        child: TextField(
          controller: search,
          focusNode: searchFocus,
          onChanged: (v) => setState(() => query = v),
          onSubmitted: (_) => searchFocus.unfocus(),
          style: theme.textTheme.bodyMedium,
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: tokens.inputWell,
            hintText: 'Tìm ticket…',
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 17,
              color: tokens.muted,
            ),
            contentPadding: const EdgeInsets.symmetric(vertical: 8),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(tokens.radiusControl),
              borderSide: BorderSide(color: tokens.line),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(tokens.radiusControl),
              borderSide: BorderSide(color: tokens.line),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(tokens.radiusControl),
              borderSide: BorderSide(color: palette.accent, width: 1.2),
            ),
            suffixIcon: query.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(8),
                    child: Container(
                      width: 20,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: tokens.line),
                      ),
                      child: Text(
                        '/',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11,
                          color: tokens.muted,
                        ),
                      ),
                    ),
                  )
                : IconButton(
                    tooltip: 'Xóa tìm kiếm',
                    iconSize: 15,
                    onPressed: () => setState(() {
                      search.clear();
                      query = '';
                    }),
                    icon: const Icon(Icons.close_rounded),
                  ),
          ),
        ),
      ),
    );

    Widget? buildToday(bool showLabel) {
      if (board.repository is! LocalPlanRepository) return null;
      return Tooltip(
        message: 'Hôm nay',
        child: InkWell(
          onTap: _openToday,
          borderRadius: BorderRadius.circular(tokens.radiusControl),
          child: Container(
            height: 36,
            padding: EdgeInsets.symmetric(horizontal: showLabel ? 10 : 9),
            decoration: BoxDecoration(
              color: dueSoon > 0
                  ? palette.warningSoft
                  : ((palette.isClay || palette.isGlass)
                        ? palette.panelStrong
                        : Colors.transparent),
              borderRadius: BorderRadius.circular(tokens.radiusControl),
              border: Border.all(
                color: dueSoon > 0 ? palette.warningBorder : tokens.line,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Badge(
                  isLabelVisible: dueSoon > 0,
                  label: Text('$dueSoon'),
                  child: Icon(
                    Icons.today_outlined,
                    size: 17,
                    color: dueSoon > 0 ? palette.warning : palette.textPrimary,
                  ),
                ),
                if (showLabel) ...[
                  const SizedBox(width: 7),
                  Text(
                    'Hôm nay',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: dueSoon > 0
                          ? palette.warning
                          : palette.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final create = _CreateButton(
      onCreate: archived
          ? null
          : (t) => t == WorkType.plan
                ? _create(initialType: WorkType.plan)
                : _focusQuickCapture(initialType: t),
      onDetailedCreate: archived ? null : () => _create(),
      onBulk: archived ? null : _bulkCreate,
    );

    final more = PopupMenuButton<String>(
      tooltip: 'Backup và dữ liệu',
      onSelected: _menu,
      itemBuilder: (_) => [
        const PopupMenuItem(
          enabled: false,
          height: 32,
          child: Row(
            children: [
              Icon(Icons.lock_outline, size: 15),
              SizedBox(width: 8),
              Text('Dữ liệu lưu trên máy này'),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'palette',
          child: Text('Bảng lệnh  ·  Ctrl+K'),
        ),
        const PopupMenuItem(value: 'shortcuts', child: Text('Phím tắt  ·  ?')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'export', child: Text('Xuất backup JSON')),
        const PopupMenuItem(value: 'import', child: Text('Nhập backup JSON')),
        const PopupMenuItem(
          value: 'markdown',
          child: Text('Nhập plan Markdown'),
        ),
        PopupMenuItem(
          value: 'rename',
          enabled: projectId != null,
          child: const Text('Đổi tên dự án…'),
        ),
        PopupMenuItem(
          value: 'relink',
          enabled: projectId != null,
          child: const Text('Gắn lại thư mục dự án'),
        ),
        if (Platform.isWindows && runtime != null) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: 'reminders',
            child: Text('Cài đặt nhắc hẹn'),
          ),
        ],
      ],
      child: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: (palette.isClay || palette.isGlass)
              ? palette.panelStrong
              : Colors.transparent,
          borderRadius: BorderRadius.circular(tokens.radiusControl),
          border: Border.all(color: tokens.line),
        ),
        child: Icon(Icons.more_horiz, size: 18, color: palette.textMuted),
      ),
    );

    final brand = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!widget.embedded && Navigator.of(context).canPop())
          const BackButton()
        else
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.accentSoft,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.accentBorder),
            ),
            child: Icon(
              Icons.view_kanban_rounded,
              size: 17,
              color: palette.accent,
            ),
          ),
        const SizedBox(width: 9),
        Text(
          'Plan Studio',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
            color: palette.textPrimary,
          ),
        ),
      ],
    );

    return StudioSurface(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 900) {
            final showTypeInline = constraints.maxWidth >= 1040;
            final showTodayLabel = constraints.maxWidth >= 1160;
            final todayBtn = buildToday(showTodayLabel);
            return Row(
              children: [
                brand,
                const SizedBox(width: 14),
                Flexible(child: picker),
                if (showTypeInline) ...[
                  const SizedBox(width: 10),
                  _TypeQuickFilter(
                    value: type,
                    onChanged: (v) => setState(() => type = v),
                  ),
                ],
                const Spacer(),
                SizedBox(
                  width: constraints.maxWidth >= 1200 ? 240 : 195,
                  child: searchField,
                ),
                if (todayBtn != null) ...[
                  const SizedBox(width: 8),
                  todayBtn,
                ],
                const SizedBox(width: 8),
                create,
                const SizedBox(width: 6),
                more,
              ],
            );
          }
          final todayBtn = buildToday(false);
          return Column(
            children: [
              Row(
                children: [
                  brand,
                  const Spacer(),
                  if (todayBtn != null) ...[todayBtn, const SizedBox(width: 6)],
                  create,
                  const SizedBox(width: 6),
                  more,
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Flexible(child: picker),
                  const SizedBox(width: 8),
                  Expanded(child: searchField),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 1-click segmented switcher for All / Plan / Task / Note.
class _TypeQuickFilter extends StatelessWidget {
  const _TypeQuickFilter({required this.value, required this.onChanged});
  final WorkType? value;
  final ValueChanged<WorkType?> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: tokens.inputWell,
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        border: Border.all(color: tokens.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in const <(WorkType?, String, IconData?)>[
            (null, 'Tất cả', null),
            (WorkType.plan, 'Plan', Icons.layers_outlined),
            (WorkType.task, 'Task', Icons.check_box_outline_blank),
            (WorkType.note, 'Note', Icons.sticky_note_2_outlined),
          ])
            Builder(
              builder: (context) {
                final selected = value == entry.$1;
                final tint = entry.$1 == null
                    ? palette.accent
                    : tokens.workTypeColor(entry.$1!);
                return InkWell(
                  borderRadius: BorderRadius.circular(tokens.radiusControl - 2),
                  onTap: () => onChanged(entry.$1),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 130),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? tint.withValues(alpha: palette.isDark ? 0.22 : 0.14)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(
                        tokens.radiusControl - 2,
                      ),
                      border: Border.all(
                        color: selected
                            ? tint.withValues(alpha: 0.5)
                            : Colors.transparent,
                        width: 0.9,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (entry.$3 != null) ...[
                          Icon(
                            entry.$3,
                            size: 13,
                            color: selected ? tint : tokens.muted,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          entry.$2,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontSize: 11.8,
                            color: selected ? tint : tokens.muted,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _QuickMetaChip extends StatelessWidget {
  const _QuickMetaChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.active,
    this.iconSize = 13,
  });

  final IconData icon;
  final double iconSize;
  final String label;
  final Color color;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final fg = active ? color : tokens.muted;
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: active
            ? color.withValues(alpha: palette.isDark ? 0.16 : 0.10)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(tokens.radiusChip),
        border: Border.all(
          color: active ? color.withValues(alpha: 0.45) : tokens.line,
          width: 0.85,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: iconSize, color: fg),
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 96),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontSize: 11,
                color: fg,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Cohesive, theme-matched "+ Tạo task | ▾" split button with uniform height,
/// radius, shadow, and hover response across all 7 AMC themes.
class _CreateButton extends StatelessWidget {
  const _CreateButton({
    required this.onCreate,
    required this.onDetailedCreate,
    required this.onBulk,
  });
  final ValueChanged<WorkType>? onCreate;
  final VoidCallback? onDetailedCreate;
  final VoidCallback? onBulk;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final scheme = Theme.of(context).colorScheme;
    final enabled = onCreate != null;

    final bg = !enabled
        ? scheme.onSurface.withValues(alpha: 0.12)
        : palette.isClay
        ? (palette.isDark ? const Color(0xFF3B82F6) : palette.accent)
        : palette.isGlass
        ? const Color(0xFF0EA5E9)
        : palette.isDark
        ? palette.accent
        : palette.textPrimary;
    final fg = !enabled
        ? scheme.onSurface.withValues(alpha: 0.38)
        : (palette.isClay || palette.isGlass)
        ? Colors.white
        : palette.isDark
        ? const Color(0xFF06131C)
        : Colors.white;
    final radius = BorderRadius.circular(tokens.radiusControl);

    return Container(
      height: 36,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: radius,
        border: palette.isGlass && enabled
            ? Border.all(color: Colors.white.withValues(alpha: 0.32), width: 1)
            : null,
        boxShadow: !enabled
            ? const []
            : palette.hasGlow
            ? [
                BoxShadow(
                  color: palette.accent.withValues(alpha: 0.32),
                  blurRadius: 14,
                  spreadRadius: -3,
                ),
              ]
            : (palette.isClay || palette.isGlass)
            ? [
                BoxShadow(
                  color: palette.accent.withValues(alpha: 0.30),
                  blurRadius: 12,
                  spreadRadius: -3,
                  offset: const Offset(0, 3),
                ),
              ]
            : const [],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: 'Tạo task nhanh (N)',
              child: InkWell(
                onTap: enabled ? () => onCreate!(WorkType.task) : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_rounded, size: 17, color: fg),
                      const SizedBox(width: 5),
                      Text(
                        'Tạo task',
                        style: TextStyle(
                          fontSize: 12.2,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.15,
                          color: fg,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Container(
              width: 1,
              height: 20,
              color: fg.withValues(alpha: 0.24),
            ),
            PopupMenuButton<Object>(
              tooltip: 'Tạo loại khác',
              enabled: enabled,
              onSelected: (v) {
                if (v == _bulk) {
                  onBulk?.call();
                } else if (v == _detailed) {
                  onDetailedCreate?.call();
                } else {
                  onCreate?.call(v as WorkType);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: WorkType.task,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.check_box_outline_blank, size: 18),
                    title: Text('Task nhanh'),
                    trailing: Text('N'),
                  ),
                ),
                PopupMenuItem(
                  value: WorkType.note,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.sticky_note_2_outlined, size: 18),
                    title: Text('Note nhanh'),
                  ),
                ),
                PopupMenuItem(
                  value: WorkType.plan,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.auto_awesome_outlined, size: 18),
                    title: Text('Plan bằng AI'),
                  ),
                ),
                PopupMenuDivider(),
                PopupMenuItem(
                  value: _detailed,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.tune_rounded, size: 18),
                    title: Text('Tạo với đầy đủ thuộc tính…'),
                  ),
                ),
                PopupMenuItem(
                  value: _bulk,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.playlist_add_rounded, size: 18),
                    title: Text('Tạo hàng loạt'),
                    trailing: Text('Shift+N'),
                  ),
                ),
              ],
              child: SizedBox(
                width: 30,
                height: 36,
                child: Icon(Icons.expand_more, size: 18, color: fg),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Toolbar pill: neutral by default, tinted when [selected] or given a [tone].
class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.text,
    this.icon,
    this.tone,
    this.selected = false,
    this.trailing,
    this.onTap,
  });
  final String text;
  final IconData? icon;
  final ToneColors? tone;
  final bool selected;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    final fg = tone?.fg ?? (selected ? palette.accent : palette.textPrimary);
    final bg = selected
        ? (tone?.fg ?? palette.accent).withValues(
            alpha: palette.isDark ? 0.18 : 0.12,
          )
        : tone?.bg ??
              ((palette.isClay || palette.isGlass)
                  ? palette.panelStrong.withValues(alpha: 0.72)
                  : Colors.transparent);
    final border = selected
        ? (tone?.fg ?? palette.accent).withValues(alpha: 0.58)
        : tone?.border ?? tokens.line;

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        side: BorderSide(color: border),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14.5, color: fg),
                const SizedBox(width: 5.5),
              ],
              Text(
                text,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: fg,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  fontFeatures: StudioTokens.tabular,
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterMenu<T> extends StatelessWidget {
  const _FilterMenu({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.clearable = true,
    this.icon,
    this.empty,
  });
  final String label;
  final T? value;
  final Map<T, String> options;
  final ValueChanged<T?> onChanged;
  final bool clearable;
  final IconData? icon;
  final String? empty;

  @override
  Widget build(BuildContext context) {
    final active = clearable && value != null;
    final text = value == null ? label : '$label: ${options[value] ?? value}';
    return PopupMenuButton<Object>(
      tooltip: 'Lọc theo ${label.toLowerCase()}',
      onSelected: (v) => onChanged(v == _clear ? null : v as T),
      itemBuilder: (_) => [
        if (active) const PopupMenuItem(value: _clear, child: Text('Bỏ lọc')),
        if (options.isEmpty && empty != null)
          PopupMenuItem(enabled: false, child: Text(empty!)),
        for (final e in options.entries)
          CheckedPopupMenuItem<Object>(
            value: e.key as Object,
            checked: e.key == value,
            child: Text(e.value),
          ),
      ],
      child: IgnorePointer(
        child: _Pill(
          icon: icon,
          text: text,
          selected: active,
          trailing: const Padding(
            padding: EdgeInsets.only(left: 2),
            child: Icon(Icons.expand_more, size: 15),
          ),
          onTap: () {},
        ),
      ),
    );
  }
}

const _clear = Object();
const _bulk = Object();
const _detailed = Object();

class _NewTicket {
  const _NewTicket(
    this.title,
    this.type, {
    this.projectId,
    this.due,
    this.priority,
    this.labels = const [],
    this.open = false,
  });
  final String title;
  final WorkType type;
  final String? projectId;
  final DuePick? due;
  final String? priority;
  final List<String> labels;

  /// Ctrl+Enter / "Tạo & mở": open the editor after creating.
  final bool open;
}

class _CreateTicketDialog extends StatefulWidget {
  const _CreateTicketDialog({
    required this.type,
    this.reminders = false,
    this.projects = const [],
    this.initialProjectId,
  });
  final WorkType type;
  final bool reminders;
  final List<StudioProject> projects;
  final String? initialProjectId;

  @override
  State<_CreateTicketDialog> createState() => _CreateTicketDialogState();
}

class _CreateTicketDialogState extends State<_CreateTicketDialog> {
  final title = QuickAddController();
  late WorkType type = widget.type;
  late String? projectId =
      widget.initialProjectId ?? widget.projects.firstOrNull?.id;
  DuePick? due;

  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  WorkItem get _draft {
    final item = WorkItem(id: '', projectId: '', title: '-');
    if (due?.at != null) setDue(item, due!.at, allDay: due!.allDay);
    return item;
  }

  Future<void> _pickDue(BuildContext button) async {
    final pick = await showDeadlinePicker(
      context,
      _draft,
      anchor: rectOf(button),
      reminders: widget.reminders,
    );
    if (pick != null) setState(() => due = pick.at == null ? null : pick);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final palette = tokens.palette;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
            _submit(open: true),
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () =>
            _submit(open: true),
      },
      child: AlertDialog(
        title: const Text('Tạo mới'),
        content: SizedBox(
          width: 470,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.projects.length > 1) ...[
                DropdownButtonFormField<String>(
                  initialValue: projectId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Dự án',
                    isDense: true,
                    prefixIcon: Icon(Icons.folder_outlined, size: 18),
                  ),
                  items: [
                    for (final p in widget.projects)
                      DropdownMenuItem(
                        value: p.id,
                        child: Text(p.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setState(() => projectId = v),
                ),
                const SizedBox(height: 12),
              ],
              SegmentedButton<WorkType>(
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: palette.accentSoft,
                  selectedForegroundColor: palette.accent,
                  foregroundColor: palette.textPrimary,
                ),
                segments: [
                  for (final t in [WorkType.task, WorkType.note, WorkType.plan])
                    ButtonSegment(
                      value: t,
                      icon: Icon(workTypeIcon(t), size: 16),
                      label: Text(
                        t == WorkType.plan
                            ? 'Plan bằng AI'
                            : workTypeLabels[t]!,
                      ),
                    ),
                ],
                selected: {type},
                onSelectionChanged: (s) => setState(() => type = s.single),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: title,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  labelText: 'Tiêu đề',
                  hintText: 'Viết test thanh toán  $quickAddHint',
                ),
              ),
              if (title.parsed.hasProperties)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: QuickAddSummary(title.parsed),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Builder(
                    builder: (button) => OutlinedButton.icon(
                      key: const ValueKey('create-due'),
                      onPressed: () => _pickDue(button),
                      icon: const Icon(Icons.event_outlined, size: 17),
                      label: Text(
                        due?.at == null
                            ? 'Đặt hạn'
                            : '${dueFullAt(due!.at!, allDay: due!.allDay)}'
                                  '${due!.offsets.isEmpty ? '' : ' · ${due!.offsets.length} nhắc'}',
                      ),
                    ),
                  ),
                  if (due != null)
                    IconButton(
                      tooltip: 'Bỏ hạn',
                      iconSize: 17,
                      onPressed: () => setState(() => due = null),
                      icon: const Icon(Icons.close_rounded),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Enter để tạo · Ctrl+Enter để tạo và mở chi tiết\n'
                '!p0–!p3 ưu tiên · #nhãn · ^mai, ^t6, ^25/10 17h cho hạn',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Hủy'),
          ),
          TextButton(
            onPressed: title.parsed.title.isEmpty
                ? null
                : () => _submit(open: true),
            child: const Text('Tạo & mở'),
          ),
          FilledButton(
            onPressed: title.parsed.title.isEmpty ? null : _submit,
            child: const Text('Tạo'),
          ),
        ],
      ),
    );
  }

  /// A deadline picked with the button wins over one typed inline.
  void _submit({bool open = false}) {
    final parsed = title.parsed;
    if (parsed.title.isEmpty) return;
    Navigator.pop(
      context,
      _NewTicket(
        parsed.title,
        type,
        projectId: projectId,
        due:
            due ??
            (parsed.due == null
                ? null
                : DuePick(parsed.due, allDay: parsed.allDay)),
        priority: parsed.priority,
        labels: parsed.labels,
        open: open,
      ),
    );
  }
}

class _TextDialog extends StatefulWidget {
  const _TextDialog({required this.title, required this.hint, this.value = ''});
  final String title, hint, value;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final input = TextEditingController(text: widget.value);

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 420,
      child: TextField(
        controller: input,
        autofocus: true,
        minLines: 2,
        maxLines: 5,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(hintText: widget.hint),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Hủy'),
      ),
      FilledButton(
        onPressed: input.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, input.text.trim()),
        child: const Text('Lưu'),
      ),
    ],
  );
}
