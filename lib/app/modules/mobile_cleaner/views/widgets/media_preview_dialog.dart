import 'dart:io';

import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../disk_cleaner/models/cleaner_item.dart';
import '../../controllers/mobile_cleaner_controller.dart';
import '../../models/mobile_file_entry.dart';
import '../../models/photo_triage.dart';

/// Lightbox preview dialog for inspecting an image, video, or large file from
/// the connected mobile device with quick Prev/Next, Open, Backup, and Delete.
class MediaPreviewDialog extends StatefulWidget {
  const MediaPreviewDialog({
    super.key,
    required this.controller,
    required this.entries,
    required this.initialIndex,
    required this.onBackupOne,
    required this.onDeleteOne,
  });

  final MobileCleanerController controller;
  final List<MobileFileEntry> entries;
  final int initialIndex;
  final Future<void> Function(MobileFileEntry entry) onBackupOne;
  final Future<bool> Function(MobileFileEntry entry) onDeleteOne;

  static Future<void> show(
    BuildContext context, {
    required MobileCleanerController controller,
    required List<MobileFileEntry> entries,
    required int initialIndex,
    required Future<void> Function(MobileFileEntry entry) onBackupOne,
    required Future<bool> Function(MobileFileEntry entry) onDeleteOne,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => MediaPreviewDialog(
        controller: controller,
        entries: entries,
        initialIndex: initialIndex,
        onBackupOne: onBackupOne,
        onDeleteOne: onDeleteOne,
      ),
    );
  }

  @override
  State<MediaPreviewDialog> createState() => _MediaPreviewDialogState();
}

class _MediaPreviewDialogState extends State<MediaPreviewDialog> {
  late int _index = widget.initialIndex.clamp(0, widget.entries.length - 1);
  String? _thumbPath;
  bool _loading = false;
  bool _openingExternal = false;
  String? _statusMessage;

  MobileFileEntry get _current => widget.entries[_index];

  @override
  void initState() {
    super.initState();
    _loadPreview();
  }

  Future<void> _loadPreview({bool forceLarge = false}) async {
    final deviceId = widget.controller.selectedDeviceId;
    if (deviceId == null) return;
    final entry = _current;
    final cached = widget.controller.previewService.cachedThumbnailPath(
      deviceId,
      entry,
    );
    if (cached != null && File(cached).existsSync()) {
      setState(() {
        _thumbPath = cached;
        _loading = false;
        _statusMessage = null;
      });
      return;
    }
    if (!entry.isPreviewableImage && !entry.isVideo) {
      setState(() {
        _thumbPath = null;
        _loading = false;
        _statusMessage = null;
      });
      return;
    }
    setState(() {
      _thumbPath = null;
      _loading = true;
      _statusMessage = null;
    });
    final path = await widget.controller.previewService.ensureThumbnail(
      deviceId,
      entry,
      forceLarge: forceLarge || entry.isPreviewableImage,
    );
    if (!mounted || _current.path != entry.path) return;
    setState(() {
      _thumbPath = path;
      _loading = false;
    });
  }

  void _step(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= widget.entries.length) return;
    setState(() => _index = next);
    _loadPreview();
  }

  Future<void> _openExternally() async {
    final deviceId = widget.controller.selectedDeviceId;
    if (deviceId == null || _openingExternal) return;
    setState(() {
      _openingExternal = true;
      _statusMessage = 'Đang tải tạm về máy tính để mở …';
    });
    try {
      await widget.controller.previewService.openOnDesktop(deviceId, _current);
      if (mounted) {
        setState(() => _statusMessage = 'Đã mở bằng ứng dụng mặc định.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'Không mở được tệp: $e');
      }
    } finally {
      if (mounted) setState(() => _openingExternal = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final entry = _current;
        final isImage = entry.category == MobileFileCategory.image;
        final currentMark = widget.controller.photoMarkOf(entry.path);
        final mod = entry.modifiedAt;
        String two(int v) => v.toString().padLeft(2, '0');
        final modText =
            '${two(mod.day)}/${two(mod.month)}/${mod.year} '
            '${two(mod.hour)}:${two(mod.minute)}';

        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _step(-1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => _step(1),
            if (isImage) ...{
              const SingleActivator(LogicalKeyboardKey.keyK): () =>
                  widget.controller.togglePhotoMark(
                    entry.path,
                    PhotoMarkKind.keep,
                  ),
              const SingleActivator(LogicalKeyboardKey.keyR): () =>
                  widget.controller.togglePhotoMark(
                    entry.path,
                    PhotoMarkKind.review,
                  ),
              const SingleActivator(LogicalKeyboardKey.keyD): () =>
                  widget.controller.togglePhotoMark(
                    entry.path,
                    PhotoMarkKind.markedDelete,
                  ),
            },
          },
          child: Focus(
            autofocus: true,
            child: Dialog(
              insetPadding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 840, maxHeight: 700),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(_iconFor(entry.category), size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.name,
                                  style: theme.textTheme.titleMedium,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  '${entry.relativeParent} · ${formatBytes(entry.sizeBytes)} · $modText',
                                  style: theme.textTheme.bodySmall,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          if (widget.entries.length > 1) ...[
                            Text(
                              '${_index + 1} / ${widget.entries.length}',
                              style: theme.textTheme.bodySmall,
                            ),
                            const SizedBox(width: 6),
                            IconButton(
                              tooltip: 'Tệp trước (←)',
                              onPressed: _index > 0 ? () => _step(-1) : null,
                              icon: const Icon(Icons.chevron_left_rounded),
                            ),
                            IconButton(
                              tooltip: 'Tệp tiếp theo (→)',
                              onPressed: _index < widget.entries.length - 1
                                  ? () => _step(1)
                                  : null,
                              icon: const Icon(Icons.chevron_right_rounded),
                            ),
                          ],
                          IconButton(
                            tooltip: 'Đóng',
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.28),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppCyberTheme.palette.line,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: _buildPreviewBody(context, entry),
                        ),
                      ),
                      if (isImage) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Đánh dấu nhanh:',
                              style: theme.textTheme.bodySmall,
                            ),
                            ChoiceChip(
                              avatar: Icon(
                                Icons.bookmark_rounded,
                                size: 15,
                                color: AppCyberTheme.success,
                              ),
                              label: const Text('Giữ lại (K)'),
                              selected: currentMark == PhotoMarkKind.keep,
                              onSelected: (_) => widget.controller
                                  .togglePhotoMark(
                                    entry.path,
                                    PhotoMarkKind.keep,
                                  ),
                            ),
                            ChoiceChip(
                              avatar: Icon(
                                Icons.flag_rounded,
                                size: 15,
                                color: AppCyberTheme.warning,
                              ),
                              label: const Text('Xem lại (R)'),
                              selected: currentMark == PhotoMarkKind.review,
                              onSelected: (_) => widget.controller
                                  .togglePhotoMark(
                                    entry.path,
                                    PhotoMarkKind.review,
                                  ),
                            ),
                            ChoiceChip(
                              avatar: Icon(
                                Icons.delete_sweep_rounded,
                                size: 15,
                                color: AppCyberTheme.danger,
                              ),
                              label: const Text('Đánh dấu xoá (D)'),
                              selected:
                                  currentMark == PhotoMarkKind.markedDelete,
                              onSelected: (_) => widget.controller
                                  .togglePhotoMark(
                                    entry.path,
                                    PhotoMarkKind.markedDelete,
                                  ),
                            ),
                          ],
                        ),
                      ],
                      if (_statusMessage != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _statusMessage!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: SelectableText(
                              entry.path,
                              style: AppCyberTheme.dataTextStyle(
                                size: 11.5,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          OutlinedButton.icon(
                            onPressed: _openingExternal
                                ? null
                                : _openExternally,
                            icon: Icon(
                              entry.isVideo
                                  ? Icons.play_circle_outline_rounded
                                  : Icons.open_in_new_rounded,
                              size: 17,
                            ),
                            label: Text(
                              entry.isVideo
                                  ? 'Phát trên máy tính'
                                  : 'Mở trên máy tính',
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: () => widget.onBackupOne(entry),
                            icon: const Icon(Icons.download_rounded, size: 17),
                            label: const Text('Sao lưu'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: theme.colorScheme.error,
                              foregroundColor: theme.colorScheme.onError,
                            ),
                            onPressed: () async {
                              final deleted = await widget.onDeleteOne(entry);
                              if (deleted && context.mounted) {
                                Navigator.pop(context);
                              }
                            },
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 17,
                            ),
                            label: const Text('Xoá'),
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

  Widget _buildPreviewBody(BuildContext context, MobileFileEntry entry) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 10),
            Text('Đang tải xem trước từ điện thoại …'),
          ],
        ),
      );
    }

    final path = _thumbPath;
    if (path != null && File(path).existsSync()) {
      return Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            minScale: 0.5,
            maxScale: 4,
            child: Center(
              child: Image.file(
                File(path),
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => _fallbackPlaceholder(theme, entry),
              ),
            ),
          ),
          if (entry.isVideo)
            Center(
              child: FilledButton.icon(
                onPressed: _openingExternal ? null : _openExternally,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Phát video trên máy tính'),
              ),
            ),
        ],
      );
    }

    return _fallbackPlaceholder(theme, entry);
  }

  Widget _fallbackPlaceholder(ThemeData theme, MobileFileEntry entry) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _iconFor(entry.category),
            size: 54,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 10),
          Text(
            entry.isVideo
                ? 'Video ${entry.extension.toUpperCase()} · ${formatBytes(entry.sizeBytes)}'
                : 'Tệp ${entry.extension.isEmpty ? entry.category.label : entry.extension.toUpperCase()} · ${formatBytes(entry.sizeBytes)}',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Text(
            entry.isVideo
                ? 'Bấm "Phát trên máy tính" hoặc "Tải khung hình xem trước" '
                      'để kiểm tra nội dung trước khi xoá.'
                : 'Bấm "Mở trên máy tính" để kiểm tra tệp bằng ứng dụng mặc định.',
            style: theme.textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          if (entry.isVideo) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _loadPreview(forceLarge: true),
              icon: const Icon(Icons.image_search_rounded, size: 17),
              label: const Text('Tải khung hình xem trước'),
            ),
          ],
        ],
      ),
    );
  }

  static IconData _iconFor(MobileFileCategory category) {
    return switch (category) {
      MobileFileCategory.image => Icons.image_outlined,
      MobileFileCategory.video => Icons.videocam_outlined,
      MobileFileCategory.audio => Icons.audiotrack_outlined,
      MobileFileCategory.document => Icons.description_outlined,
      MobileFileCategory.archive => Icons.folder_zip_outlined,
      MobileFileCategory.apk => Icons.android_outlined,
      MobileFileCategory.junk => Icons.cleaning_services_outlined,
      MobileFileCategory.other => Icons.insert_drive_file_outlined,
    };
  }
}
