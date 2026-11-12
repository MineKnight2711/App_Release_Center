import 'package:flutter/foundation.dart';

import '../models/cleaner_item.dart';
import '../services/disk_cleaner_executor.dart';
import '../services/disk_cleaner_scanner.dart';
import '../services/disk_cleaner_settings_store.dart';

/// Owns one disk-cleaning session: what the scan found, what is ticked, and
/// the log of what was deleted.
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

  /// Code folders, one per line, as the user typed them.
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

  /// Free space when the page opened, to show what this session gained.
  int? startFree;

  bool _disposed = false;

  String get home => scanner.home;

  List<String> get roots => rootsText
      .split('\n')
      .map((r) => r.trim())
      .where((r) => r.isNotEmpty)
      .toList();

  Future<void> load() async {
    final settings = await _settingsStore.load();
    rootsText = (settings.roots ?? scanner.defaultRoots()).join('\n');
    deep = settings.deep;
    await refreshDisk();
    startFree = disk.free;
    _notify();
  }

  Future<void> refreshDisk() async {
    disk = await scanner.shell.diskUsage(home);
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
    final chosen = roots.isEmpty ? scanner.defaultRoots() : roots;
    running = true;
    items.clear();
    selected.clear();
    phaseText = '';
    _notify();

    final started = DateTime.now();
    try {
      await _settingsStore.save(DiskCleanerSettings(roots: chosen, deep: deep));
    } catch (_) {
      // Remembering the folders is a convenience; the scan goes on without it.
    }
    _log('Bắt đầu quét: ${chosen.join(', ')}');
    try {
      await scanner.scan(roots: chosen, deep: deep, sink: this);
      if (_disposed) return;
      scannedAt = DateTime.now();
      final seconds = scannedAt!.difference(started).inSeconds;
      _log(
        'Quét xong ${items.length} mục trong ${seconds}s — có thể dọn tối đa '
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

    final before = disk.free;
    _log('Bắt đầu dọn ${todo.length} mục …');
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
      'Xong. Ổ trống thêm ${formatBytes(gained > 0 ? gained : 0)} (hiện còn '
      'trống ${formatBytes(disk.free)}).',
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
          ? null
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
        extra += ' ($failures file không xoá được — thiếu quyền?)';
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
      // Finder failing to open is not worth interrupting the user over.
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
