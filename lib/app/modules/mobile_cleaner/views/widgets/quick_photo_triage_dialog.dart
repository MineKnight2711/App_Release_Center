import 'dart:async';
import 'dart:io';

import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../disk_cleaner/models/cleaner_item.dart';
import '../../controllers/mobile_cleaner_controller.dart';
import '../../models/mobile_file_entry.dart';
import '../../models/photo_triage.dart';
import 'confirm_mobile_action_dialog.dart';

class _UndoMarkEntry {
  const _UndoMarkEntry({
    required this.path,
    required this.previousMark,
    required this.index,
  });

  final String path;
  final PhotoMarkKind? previousMark;
  final int index;
}

/// High-speed keyboard-driven photo triage & quick-delete mode:
/// - `K` / `↑`: Mark Keep (protected) & advance
/// - `D` / `↓` / `Delete`: Mark Delete & advance
/// - `R` / `Space`: Mark Review & advance
/// - `←` / `→`: Navigate photos
/// - `Z`: Undo previous mark
/// - Pre-fetches the next 3 photos in the background for zero-lag switching.
class QuickPhotoTriageDialog extends StatefulWidget {
  const QuickPhotoTriageDialog({
    super.key,
    required this.controller,
    required this.initialPhotos,
    this.initialIndex = 0,
    required this.onDeleteBatch,
  });

  final MobileCleanerController controller;
  final List<MobileFileEntry> initialPhotos;
  final int initialIndex;
  final Future<void> Function(List<MobileFileEntry> targets) onDeleteBatch;

  static Future<void> show(
    BuildContext context, {
    required MobileCleanerController controller,
    required List<MobileFileEntry> photos,
    int initialIndex = 0,
    required Future<void> Function(List<MobileFileEntry> targets) onDeleteBatch,
  }) {
    if (photos.isEmpty) return Future.value();
    return showDialog<void>(
      context: context,
      builder: (_) => QuickPhotoTriageDialog(
        controller: controller,
        initialPhotos: photos,
        initialIndex: initialIndex,
        onDeleteBatch: onDeleteBatch,
      ),
    );
  }

  @override
  State<QuickPhotoTriageDialog> createState() => _QuickPhotoTriageDialogState();
}

class _QuickPhotoTriageDialogState extends State<QuickPhotoTriageDialog> {
  late List<MobileFileEntry> _photos = [...widget.initialPhotos];
  late int _index = widget.initialIndex.clamp(
    0,
    widget.initialPhotos.isEmpty ? 0 : widget.initialPhotos.length - 1,
  );
  final List<_UndoMarkEntry> _undoStack = [];
  final FocusNode _focusNode = FocusNode();

  String? _thumbPath;
  bool _loading = false;
  bool _deletingNow = false;
  String? _feedback;

  MobileCleanerController get _c => widget.controller;

  MobileFileEntry? get _current =>
      _photos.isEmpty ? null : _photos[_index.clamp(0, _photos.length - 1)];

  @override
  void initState() {
    super.initState();
    _loadCurrentAndPrefetch();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _loadCurrentAndPrefetch() async {
    final deviceId = _c.selectedDeviceId;
    final entry = _current;
    if (deviceId == null || entry == null) {
      setState(() {
        _thumbPath = null;
        _loading = false;
      });
      return;
    }

    final cached = _c.previewService.cachedThumbnailPath(deviceId, entry);
    if (cached != null && File(cached).existsSync()) {
      setState(() {
        _thumbPath = cached;
        _loading = false;
      });
    } else {
      setState(() {
        _thumbPath = null;
        _loading = true;
      });
      final loaded = await _c.previewService.ensureThumbnail(
        deviceId,
        entry,
        forceLarge: true,
      );
      if (!mounted || _current?.path != entry.path) return;
      setState(() {
        _thumbPath = loaded;
        _loading = false;
      });
    }

    // Background pre-fetch of next 3 photos so K/D/Arrow transitions are instant.
    for (var offset = 1; offset <= 3; offset++) {
      final nextIdx = _index + offset;
      if (nextIdx >= _photos.length) break;
      unawaited(
        _c.previewService.ensureThumbnail(deviceId, _photos[nextIdx]),
      );
    }
  }

  void _step(int delta) {
    if (_photos.isEmpty) return;
    final next = (_index + delta).clamp(0, _photos.length - 1);
    if (next == _index) return;
    setState(() {
      _index = next;
      _feedback = null;
    });
    _loadCurrentAndPrefetch();
  }

  Future<void> _applyMarkAndAdvance(PhotoMarkKind mark) async {
    final entry = _current;
    if (entry == null || _deletingNow) return;
    final prev = _c.photoMarkOf(entry.path);
    _undoStack.add(
      _UndoMarkEntry(path: entry.path, previousMark: prev, index: _index),
    );
    await _c.setPhotoMark(entry.path, mark);
    if (!mounted) return;
    setState(() {
      _feedback = '${entry.name} → ${mark.label}';
    });
    if (_index < _photos.length - 1) {
      _step(1);
    }
  }

  Future<void> _undo() async {
    if (_undoStack.isEmpty || _deletingNow) return;
    final last = _undoStack.removeLast();
    await _c.setPhotoMark(last.path, last.previousMark);
    if (!mounted) return;
    setState(() {
      _index = last.index.clamp(0, _photos.isEmpty ? 0 : _photos.length - 1);
      _feedback = 'Đã hoàn tác đánh dấu trước đó.';
    });
    _loadCurrentAndPrefetch();
  }

  Future<void> _deleteCurrentImmediately() async {
    final entry = _current;
    if (entry == null || _deletingNow || _c.busy) return;

    if (!_c.quickDeleteSkipConfirm) {
      final decision = await ConfirmDeleteFilesDialog.show(
        context,
        files: [entry],
        initialBackupDir: _c.settings.lastBackupDir,
      );
      if (decision == null || !mounted) return;
      setState(() => _deletingNow = true);
      try {
        final res = await _c.deleteFiles(
          [entry],
          backupFirst: decision.backupFirst,
          backupDir: decision.backupDir,
        );
        if (!mounted) return;
        if (res.succeeded > 0) {
          _removeEntryFromSession(entry.path, 'Đã xoá ${entry.name}.');
        }
      } finally {
        if (mounted) setState(() => _deletingNow = false);
      }
      return;
    }

    setState(() => _deletingNow = true);
    try {
      final ok = await _c.quickDeleteSinglePhoto(entry);
      if (!mounted) return;
      if (ok) {
        _removeEntryFromSession(entry.path, 'Đã xoá nhanh ${entry.name}.');
      } else {
        setState(() => _feedback = 'Không xoá được ${entry.name}.');
      }
    } finally {
      if (mounted) setState(() => _deletingNow = false);
    }
  }

  void _removeEntryFromSession(String deletedPath, String message) {
    setState(() {
      _photos = _photos.where((p) => p.path != deletedPath).toList();
      if (_photos.isNotEmpty) {
        _index = _index.clamp(0, _photos.length - 1);
      } else {
        _index = 0;
      }
      _feedback = message;
    });
    _loadCurrentAndPrefetch();
  }

  Future<void> _deleteMarkedBatch() async {
    final marked = _photos
        .where((p) => _c.photoMarkOf(p.path) == PhotoMarkKind.markedDelete)
        .toList();
    if (marked.isEmpty) return;
    await widget.onDeleteBatch(marked);
    if (!mounted) return;
    final surviving = _c.files.map((f) => f.path).toSet();
    setState(() {
      _photos = _photos.where((p) => surviving.contains(p.path)).toList();
      _index = _photos.isEmpty ? 0 : _index.clamp(0, _photos.length - 1);
      _feedback = 'Đã xử lý lô ảnh đánh dấu xoá.';
    });
    _loadCurrentAndPrefetch();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final entry = _current;
        final currentMark = entry == null ? null : _c.photoMarkOf(entry.path);
        final keepCount = _photos
            .where((p) => _c.photoMarkOf(p.path) == PhotoMarkKind.keep)
            .length;
        final reviewCount = _photos
            .where((p) => _c.photoMarkOf(p.path) == PhotoMarkKind.review)
            .length;
        final deleteMarked = _photos
            .where((p) => _c.photoMarkOf(p.path) == PhotoMarkKind.markedDelete)
            .toList();
        final deleteBytes = deleteMarked.fold<int>(
          0,
          (sum, p) => sum + p.sizeBytes,
        );

        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyK): () =>
                _applyMarkAndAdvance(PhotoMarkKind.keep),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                _applyMarkAndAdvance(PhotoMarkKind.keep),
            const SingleActivator(LogicalKeyboardKey.keyD): () =>
                _applyMarkAndAdvance(PhotoMarkKind.markedDelete),
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                _applyMarkAndAdvance(PhotoMarkKind.markedDelete),
            const SingleActivator(LogicalKeyboardKey.delete): () =>
                _applyMarkAndAdvance(PhotoMarkKind.markedDelete),
            const SingleActivator(LogicalKeyboardKey.backspace): () =>
                _applyMarkAndAdvance(PhotoMarkKind.markedDelete),
            const SingleActivator(LogicalKeyboardKey.keyR): () =>
                _applyMarkAndAdvance(PhotoMarkKind.review),
            const SingleActivator(LogicalKeyboardKey.space): () =>
                _applyMarkAndAdvance(PhotoMarkKind.review),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _step(-1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => _step(1),
            const SingleActivator(LogicalKeyboardKey.keyZ): _undo,
          },
          child: Focus(
            focusNode: _focusNode,
            autofocus: true,
            child: Dialog(
              insetPadding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 960,
                  maxHeight: 740,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header & live triage stats
                      Row(
                        children: [
                          Icon(
                            Icons.bolt_rounded,
                            color: AppCyberTheme.warning,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Wrap(
                              spacing: 10,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  'Duyệt & Xoá ảnh nhanh',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (_photos.isNotEmpty)
                                  Text(
                                    'Ảnh ${_index + 1} / ${_photos.length}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                _StatPill(
                                  label: 'Giữ: $keepCount',
                                  color: AppCyberTheme.success,
                                ),
                                _StatPill(
                                  label: 'Xem lại: $reviewCount',
                                  color: AppCyberTheme.warning,
                                ),
                                _StatPill(
                                  label:
                                      'Chờ xoá: ${deleteMarked.length} (${formatBytes(deleteBytes)})',
                                  color: AppCyberTheme.danger,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: 'Hoàn tác (Z)',
                            onPressed: _undoStack.isEmpty ? null : _undo,
                            icon: const Icon(Icons.undo_rounded, size: 18),
                          ),
                          IconButton(
                            tooltip: 'Đóng',
                            onPressed: _deletingNow
                                ? null
                                : () => Navigator.pop(context),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (_photos.isNotEmpty)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: (_index + 1) / _photos.length,
                            minHeight: 5,
                          ),
                        ),
                      const SizedBox(height: 10),
                      // Main image canvas
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.32),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: currentMark == PhotoMarkKind.keep
                                  ? AppCyberTheme.success
                                  : currentMark == PhotoMarkKind.markedDelete
                                  ? AppCyberTheme.danger
                                  : currentMark == PhotoMarkKind.review
                                  ? AppCyberTheme.warning
                                  : AppCyberTheme.palette.line,
                              width: currentMark != null ? 2 : 1,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: entry == null
                              ? Center(
                                  child: Text(
                                    'Đã duyệt hết danh sách ảnh!',
                                    style: theme.textTheme.titleMedium,
                                  ),
                                )
                              : Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    _buildCanvas(theme, entry),
                                    if (currentMark != null)
                                      Positioned(
                                        top: 12,
                                        left: 12,
                                        child: _LargeMarkBanner(
                                          mark: currentMark,
                                        ),
                                      ),
                                    if (_index > 0)
                                      Positioned(
                                        left: 10,
                                        top: 0,
                                        bottom: 0,
                                        child: Center(
                                          child: IconButton.filledTonal(
                                            tooltip: 'Ảnh trước (←)',
                                            onPressed: () => _step(-1),
                                            icon: const Icon(
                                              Icons.chevron_left_rounded,
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (_index < _photos.length - 1)
                                      Positioned(
                                        right: 10,
                                        top: 0,
                                        bottom: 0,
                                        child: Center(
                                          child: IconButton.filledTonal(
                                            tooltip: 'Ảnh tiếp (→)',
                                            onPressed: () => _step(1),
                                            icon: const Icon(
                                              Icons.chevron_right_rounded,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (entry != null)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${entry.name} · ${entry.relativeParent} · '
                                '${formatBytes(entry.sizeBytes)}',
                                style: AppCyberTheme.dataTextStyle(
                                  size: 11.5,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (_feedback != null)
                              Text(
                                _feedback!,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: AppCyberTheme.info,
                                ),
                              ),
                          ],
                        ),
                      const SizedBox(height: 10),
                      // Fast triage buttons
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            style: currentMark == PhotoMarkKind.keep
                                ? OutlinedButton.styleFrom(
                                    backgroundColor: AppCyberTheme.success
                                        .withValues(alpha: 0.2),
                                    side: BorderSide(
                                      color: AppCyberTheme.success,
                                    ),
                                  )
                                : null,
                            onPressed: entry == null || _deletingNow
                                ? null
                                : () =>
                                      _applyMarkAndAdvance(PhotoMarkKind.keep),
                            icon: Icon(
                              Icons.bookmark_added_outlined,
                              size: 17,
                              color: AppCyberTheme.success,
                            ),
                            label: const Text('Giữ lại (K)'),
                          ),
                          OutlinedButton.icon(
                            style: currentMark == PhotoMarkKind.review
                                ? OutlinedButton.styleFrom(
                                    backgroundColor: AppCyberTheme.warning
                                        .withValues(alpha: 0.2),
                                    side: BorderSide(
                                      color: AppCyberTheme.warning,
                                    ),
                                  )
                                : null,
                            onPressed: entry == null || _deletingNow
                                ? null
                                : () => _applyMarkAndAdvance(
                                    PhotoMarkKind.review,
                                  ),
                            icon: Icon(
                              Icons.flag_outlined,
                              size: 17,
                              color: AppCyberTheme.warning,
                            ),
                            label: const Text('Xem lại (R)'),
                          ),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              backgroundColor: AppCyberTheme.danger.withValues(
                                alpha: currentMark == PhotoMarkKind.markedDelete
                                    ? 0.35
                                    : 0.16,
                              ),
                              foregroundColor: AppCyberTheme.danger,
                            ),
                            onPressed: entry == null || _deletingNow
                                ? null
                                : () => _applyMarkAndAdvance(
                                    PhotoMarkKind.markedDelete,
                                  ),
                            icon: const Icon(
                              Icons.delete_sweep_outlined,
                              size: 17,
                            ),
                            label: const Text('Đánh dấu xoá (D)'),
                          ),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: theme.colorScheme.error,
                              foregroundColor: theme.colorScheme.onError,
                            ),
                            onPressed: entry == null || _deletingNow || _c.busy
                                ? null
                                : _deleteCurrentImmediately,
                            icon: const Icon(
                              Icons.delete_forever_outlined,
                              size: 17,
                            ),
                            label: const Text('Xoá ngay ảnh này'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Divider(height: 1),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Tooltip(
                            message:
                                'Khi bật, bấm "Xoá ngay ảnh này" sẽ xoá lập tức '
                                'không hiện hộp thoại xác nhận.',
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Switch(
                                  value: _c.quickDeleteSkipConfirm,
                                  onChanged: _c.setQuickDeleteSkipConfirm,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Xoá ngay không hỏi lại',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          Text(
                            'Phím tắt: K Giữ · D Xoá · R Xem lại · ←/→ Chuyển · Z Hoàn tác',
                            style: theme.textTheme.labelSmall,
                          ),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: theme.colorScheme.error,
                              foregroundColor: theme.colorScheme.onError,
                            ),
                            onPressed: deleteMarked.isEmpty || _c.busy
                                ? null
                                : _deleteMarkedBatch,
                            icon: const Icon(Icons.delete_outline_rounded, size: 17),
                            label: Text(
                              'Xoá ${deleteMarked.length} ảnh đã đánh dấu',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCanvas(ThemeData theme, MobileFileEntry entry) {
    if (_loading || _deletingNow) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 10),
            Text(
              _deletingNow
                  ? 'Đang xoá ${entry.name} …'
                  : 'Đang tải ảnh xem trước …',
            ),
          ],
        ),
      );
    }

    final path = _thumbPath;
    if (path != null && File(path).existsSync()) {
      return InteractiveViewer(
        minScale: 0.5,
        maxScale: 4,
        child: Center(
          child: Image.file(
            File(path),
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => _placeholder(theme, entry),
          ),
        ),
      );
    }
    return _placeholder(theme, entry);
  }

  Widget _placeholder(ThemeData theme, MobileFileEntry entry) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.image_outlined,
            size: 56,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 8),
          Text(entry.name, style: theme.textTheme.titleSmall),
          Text(
            '${entry.extension.toUpperCase()} · ${formatBytes(entry.sizeBytes)}',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _LargeMarkBanner extends StatelessWidget {
  const _LargeMarkBanner({required this.mark});

  final PhotoMarkKind mark;

  @override
  Widget build(BuildContext context) {
    final (color, icon) = switch (mark) {
      PhotoMarkKind.keep => (AppCyberTheme.success, Icons.bookmark_rounded),
      PhotoMarkKind.review => (AppCyberTheme.warning, Icons.flag_rounded),
      PhotoMarkKind.markedDelete => (
        AppCyberTheme.danger,
        Icons.delete_sweep_rounded,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: Colors.white),
          const SizedBox(width: 5),
          Text(
            mark.label.toUpperCase(),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}
