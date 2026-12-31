import 'package:flutter/foundation.dart';

import '../models/cleaner_item.dart';
import '../services/disk_cleaner_executor.dart';
import '../services/disk_cleaner_scanner.dart';
import '../services/disk_cleaner_settings_store.dart';

class _DriveSessionState {
  _DriveSessionState({
    required this.rootsText,
    required this.items,
    required this.selected,
    required this.scannedAt,
    required this.startFree,
    required this.disk,
  });

  String rootsText;
  List<CleanerItem> items;
  Set<String> selected;
  DateTime? scannedAt;
  int? startFree;
  DiskUsage disk;
}

/// Owns one disk-cleaning session: what the scan found, what is ticked, and
/// the log of what was deleted. On Windows with multiple drives, keeps
/// independent per-drive scan results, selections, and code roots so switching
/// between `C:`, `D:`, `E:`, ... is instantaneous and non-destructive.
///
/// A [ChangeNotifier] that lives and dies with its page, like the mail
/// cleaner: closing the page stops a scan and stops a clean after the item it
/// is on.
class DiskCleanerController extends ChangeNotifier implements DiskScanSink {
  DiskCleanerController({
    DiskCleanerScanner? scanner,
    DiskCleanerExecutor? executor,
    DiskCleanerSettingsStore? settingsStore,
  }) : scanner = scanner ?? DiskCleanerScanner.forCurrentUser(),
       _settingsStore = settingsStore ?? DiskCleanerSettingsStore() {
    _executor = executor ?? DiskCleanerExecutor(scanner: this.scanner);
  }

  final DiskCleanerScanner scanner;
  late final DiskCleanerExecutor _executor;
  final DiskCleanerSettingsStore _settingsStore;

  /// Ready Windows drives discovered on this PC (empty on macOS/Linux).
  List<WindowsDriveInfo> drives = [];
  String? selectedDriveLetter;
  final Map<String, _DriveSessionState> _driveStates = {};
  final Map<String, List<String>> _savedRootsByDrive = {};
  List<String>? _legacySavedRoots;

  /// Code folders for the active drive (or macOS Home), one per line.
  String rootsText = '';
  bool deep = true;

  /// In the order found; [itemsIn] sorts them for display.
  final List<CleanerItem> items = [];
  final Set<String> selected = {};

  bool running = false;
  String phaseText = '';
  DateTime? scannedAt;
  final List<String> logLines = [];

  DiskUsage disk = DiskUsage.empty;

  /// Free space when the page (or drive) opened, to show what this session gained.
  int? startFree;

  bool _disposed = false;

  String get home => scanner.home;

  WindowsDriveInfo? get selectedDrive {
    if (drives.isEmpty) return null;
    if (selectedDriveLetter != null) {
      for (final d in drives) {
        if (d.letter == selectedDriveLetter) return d;
      }
    }
    return drives.first;
  }

  bool get isWindowsMultiDrive => scanner.isWindows && drives.isNotEmpty;

  List<String> get roots => rootsText
      .split('\n')
      .map((r) => r.trim())
      .where((r) => r.isNotEmpty)
      .toList();

  bool isDriveScanned(String letter) {
    final norm = letter.toUpperCase();
    if (selectedDrive?.letter == norm) return scannedAt != null;
    return _driveStates[norm]?.scannedAt != null;
  }

  int driveCleanableSize(String letter) {
    final norm = letter.toUpperCase();
    final source = selectedDrive?.letter == norm
        ? items
        : (_driveStates[norm]?.items ?? const <CleanerItem>[]);
    return source
        .where((it) => it.canClean && it.status != CleanerItemStatus.done)
        .fold(0, (sum, it) => sum + (it.size ?? 0));
  }

  List<String> _initialRootsForDrive(WindowsDriveInfo drive) {
    final saved = _savedRootsByDrive[drive.letter];
    if (saved != null && saved.isNotEmpty) return saved;
    if (drive.isSystemDrive &&
        _legacySavedRoots != null &&
        _legacySavedRoots!.isNotEmpty) {
      return _legacySavedRoots!;
    }
    return scanner.defaultRootsForDrive(drive);
  }

  Future<void> load() async {
    final settings = await _settingsStore.load();
    deep = settings.deep;
    _legacySavedRoots = settings.roots;
    _savedRootsByDrive
      ..clear()
      ..addAll(settings.rootsByDrive);

    if (scanner.isWindows) {
      drives = await scanner.shell.listWindowsDrives(homePath: home);
    }

    if (drives.isNotEmpty) {
      final preferred = settings.lastDrive;
      final initial = drives.firstWhere(
        (d) => preferred != null && d.letter == preferred,
        orElse: () => drives.firstWhere(
          (d) => d.isSystemDrive,
          orElse: () => drives.first,
        ),
      );
      selectedDriveLetter = initial.letter;
      rootsText = _initialRootsForDrive(initial).join('\n');
      disk = initial.toDiskUsage();
      startFree = disk.free;
      _notify();
      return;
    }

    rootsText = (settings.roots ?? scanner.defaultRoots()).join('\n');
    await refreshDisk();
    startFree = disk.free;
    _notify();
  }

  /// Switches the active Windows drive, preserving scan results and custom
  /// roots for every drive visited during this session.
  void selectDrive(String letter) {
    if (running) return;
    final targetLetter = letter.trim().toUpperCase();
    final current = selectedDrive;
    if (current == null || current.letter == targetLetter) return;
    final nextIdx = drives.indexWhere((d) => d.letter == targetLetter);
    if (nextIdx < 0) return;
    final nextDrive = drives[nextIdx];

    // Snapshot current drive state before switching.
    _driveStates[current.letter] = _DriveSessionState(
      rootsText: rootsText,
      items: List<CleanerItem>.from(items),
      selected: Set<String>.from(selected),
      scannedAt: scannedAt,
      startFree: startFree,
      disk: disk,
    );

    selectedDriveLetter = nextDrive.letter;
    final restored = _driveStates[nextDrive.letter];
    if (restored != null) {
      rootsText = restored.rootsText;
      items
        ..clear()
        ..addAll(restored.items);
      selected
        ..clear()
        ..addAll(restored.selected);
      scannedAt = restored.scannedAt;
      startFree = restored.startFree;
      disk = nextDrive.toDiskUsage();
    } else {
      rootsText = _initialRootsForDrive(nextDrive).join('\n');
      items.clear();
      selected.clear();
      scannedAt = null;
      disk = nextDrive.toDiskUsage();
      startFree = nextDrive.free;
    }
    _notify();
  }

  /// Re-queries Windows drives (e.g. after connecting a USB drive or freeing
  /// space) and refreshes the active drive's free/used metrics.
  Future<void> refreshDrives() async {
    if (running) return;
    if (!scanner.isWindows) {
      await refreshDisk();
      return;
    }
    final latest = await scanner.shell.listWindowsDrives(homePath: home);
    if (_disposed) return;
    if (latest.isEmpty) {
      await refreshDisk();
      return;
    }
    drives = latest;
    final currentLetter = selectedDriveLetter;
    final stillPresent =
        currentLetter != null && drives.any((d) => d.letter == currentLetter);
    if (!stillPresent) {
      final fallback = drives.firstWhere(
        (d) => d.isSystemDrive,
        orElse: () => drives.first,
      );
      selectedDriveLetter = fallback.letter;
      rootsText = _initialRootsForDrive(fallback).join('\n');
      items.clear();
      selected.clear();
      scannedAt = null;
      disk = fallback.toDiskUsage();
      startFree = fallback.free;
    } else {
      final active = selectedDrive!;
      disk = active.toDiskUsage();
      startFree ??= active.free;
    }
    _notify();
  }

  Future<void> refreshDisk() async {
    final active = selectedDrive;
    final targetPath = active?.rootPath ?? home;
    final measured = await scanner.shell.diskUsage(targetPath);
    if (_disposed) return;
    if (active != null && measured.total > 0) {
      final updated = active.copyWith(
        total: measured.total,
        used: measured.used,
        free: measured.free,
      );
      final idx = drives.indexWhere((d) => d.letter == active.letter);
      if (idx >= 0) {
        drives = List<WindowsDriveInfo>.from(drives)..[idx] = updated;
      }
      disk = updated.toDiskUsage();
    } else {
      disk = measured;
    }
    _notify();
  }

  void setDeep(bool value) {
    deep = value;
    _notify();
  }

  // ------------------------------------------------------------- reading

  List<CleanerItem> itemsIn(CleanerGroup group) {
    final list = items.where((it) => it.group == group).toList();
    list.sort((a, b) => (b.size ?? -1).compareTo(a.size ?? -1));
    return list;
  }

  /// Bytes the group still holds, leaving out what was already cleaned.
  int groupSize(CleanerGroup group) => items
      .where((it) => it.group == group && it.status != CleanerItemStatus.done)
      .fold(0, (sum, it) => sum + (it.size ?? 0));

  List<CleanerItem> get selectedItems =>
      items.where((it) => selected.contains(it.id) && it.isCleanable).toList();

  int get selectedSize =>
      selectedItems.fold(0, (sum, it) => sum + (it.size ?? 0));

  /// Bytes the cleanable items found could free, at most.
  int get cleanableSize => items
      .where((it) => it.canClean)
      .fold(0, (sum, it) => sum + (it.size ?? 0));

  // ----------------------------------------------------------- selection

  void toggle(CleanerItem item, bool on) {
    if (on && item.isCleanable) {
      selected.add(item.id);
    } else {
      selected.remove(item.id);
    }
    _notify();
  }

  void selectSafe(CleanerGroup group) {
    for (final it in items) {
      if (it.group == group &&
          it.safety == CleanerSafety.safe &&
          it.isCleanable) {
        selected.add(it.id);
      }
    }
    _notify();
  }

  void clearSelection() {
    selected.clear();
    _notify();
  }

  // ---------------------------------------------------------------- scan

  Future<void> scan() async {
    if (running) return;
    final activeDrive = selectedDrive;
    final chosen = roots.isEmpty
        ? (activeDrive != null
              ? scanner.defaultRootsForDrive(activeDrive)
              : scanner.defaultRoots())
        : roots;
    running = true;
    items.clear();
    selected.clear();
    phaseText = '';
    _notify();

    final started = DateTime.now();
    try {
      if (activeDrive != null) {
        _savedRootsByDrive[activeDrive.letter] = chosen;
        if (activeDrive.isSystemDrive) _legacySavedRoots = chosen;
      } else {
        _legacySavedRoots = chosen;
      }
      await _settingsStore.save(
        DiskCleanerSettings(
          roots: _legacySavedRoots,
          deep: deep,
          rootsByDrive: Map<String, List<String>>.from(_savedRootsByDrive),
          lastDrive: activeDrive?.letter,
        ),
      );
    } catch (_) {
      // Remembering the folders is a convenience; the scan goes on without it.
    }
    final drivePrefix = activeDrive != null ? '${activeDrive.displayName} · ' : '';
    _log('Bắt đầu quét $drivePrefix${chosen.join(', ')}');
    try {
      await scanner.scan(
        roots: chosen,
        deep: deep,
        sink: this,
        drive: activeDrive,
      );
      if (_disposed) return;
      scannedAt = DateTime.now();
      final seconds = scannedAt!.difference(started).inSeconds;
      _log(
        'Quét xong ${activeDrive != null ? '${activeDrive.displayName} · ' : ''}'
        '${items.length} mục trong ${seconds}s — có thể dọn tối đa '
        '~${formatBytes(cleanableSize)}.',
      );
    } catch (e) {
      _log('✗ Lỗi: $e');
    } finally {
      running = false;
      phaseText = '';
      _notify();
    }
    await refreshDisk();
  }

  // --------------------------------------------------------------- clean

  Future<void> cleanSelected() async {
    if (running) return;
    final todo = selectedItems;
    if (todo.isEmpty) return;
    running = true;
    selected.clear();
    _notify();

    final activeDrive = selectedDrive;
    final before = disk.free;
    _log(
      'Bắt đầu dọn ${todo.length} mục'
      '${activeDrive != null ? ' trên ${activeDrive.displayName}' : ''} …',
    );
    try {
      for (final item in todo) {
        if (_disposed) return;
        await _cleanOne(item);
      }
    } finally {
      running = false;
      phaseText = '';
      _notify();
    }
    await refreshDisk();
    final gained = disk.free - before;
    _log(
      'Xong. ${activeDrive != null ? activeDrive.displayName : 'Ổ'} trống thêm '
      '${formatBytes(gained > 0 ? gained : 0)} (hiện còn trống '
      '${formatBytes(disk.free)}).',
    );
  }

  Future<void> _cleanOne(CleanerItem item) async {
    item
      ..status = CleanerItemStatus.cleaning
      ..error = null;
    phaseText = 'Đang dọn: ${item.title}';
    _notify();

    final label = item.sub.isEmpty ? item.title : '${item.title} [${item.sub}]';
    try {
      final failures = await _executor.clean(item);
      final old = item.size;
      final now = item.paths.isEmpty
          ? (item.action is RunCommandsAction ? 0 : null)
          : await scanner.shell.du(item.paths);
      final freed = (old != null && now != null) ? old - now : null;
      item
        ..status = CleanerItemStatus.done
        ..freed = (freed != null && freed > 0) ? freed : null
        ..size = now;
      var extra = item.freed == null
          ? ''
          : ' — giải phóng ${formatBytes(item.freed)}';
      if (failures > 0) {
        extra += ' ($failures file không xoá được — đang dùng hoặc thiếu quyền)';
      }
      _log('✓ $label$extra');
    } catch (e) {
      item
        ..status = CleanerItemStatus.error
        ..error = e.toString();
      _log('✗ $label: $e');
    }
    await refreshDisk();
  }

  Future<void> reveal(CleanerItem item) async {
    if (item.paths.isEmpty) return;
    try {
      await scanner.shell.reveal(item.paths.first);
    } catch (_) {
      // Finder / Explorer failing to open is not worth interrupting the user over.
    }
  }

  Future<void> openSystemStorageSettings() async {
    try {
      await scanner.shell.openSystemStorageSettings();
    } catch (_) {
      // System settings launch is best-effort.
    }
  }

  // ---------------------------------------------------------------- sink

  @override
  void addItem(CleanerItem item) {
    items.add(item);
    _notify();
  }

  @override
  void dropItem(CleanerItem item) {
    items.remove(item);
    selected.remove(item.id);
    _notify();
  }

  @override
  void itemChanged(CleanerItem item) => _notify();

  @override
  void phase(String text) {
    phaseText = text;
    _notify();
  }

  @override
  bool get cancelled => _disposed;

  // ------------------------------------------------------------- plumbing

  void _log(String message) {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    logLines.add(
      '${two(now.hour)}:${two(now.minute)}:${two(now.second)}  $message',
    );
    if (logLines.length > 400) {
      logLines.removeRange(0, logLines.length - 400);
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
