import 'dart:io';

import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../../../disk_cleaner/models/cleaner_item.dart';
import '../../../shared/module_widgets.dart';
import '../../controllers/mobile_cleaner_controller.dart';
import '../../models/mobile_file_entry.dart';
import '../../models/photo_triage.dart';

/// Sliver UI inside the "Ảnh trùng" view of `MediaFilesTab` for configuring
/// duplicate detection modes, comparing duplicate groups side-by-side, picking
/// which copy to keep, and deleting all extra copies in 1 click.
class DuplicatePhotosSliver extends StatelessWidget {
  const DuplicatePhotosSliver({
    super.key,
    required this.controller,
    required this.onPreviewFile,
    required this.onDeleteExtraCopies,
  });

  final MobileCleanerController controller;
  final void Function(List<MobileFileEntry> entries, int index) onPreviewFile;
  final Future<void> Function(List<MobileFileEntry> extras) onDeleteExtraCopies;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final theme = Theme.of(context);
    final opts = c.duplicateOptions;
    final groups = c.duplicateGroups;

    final allSafeExtras = <MobileFileEntry>[
      for (final g in groups)
        for (final extra in g.extraCopies)
          if (c.photoMarkOf(extra.path) != PhotoMarkKind.keep) extra,
    ];
    final safeExtraBytes = allSafeExtras.fold<int>(
      0,
      (sum, f) => sum + f.sizeBytes,
    );

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ModuleCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Tiêu chí nhận diện:',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    FilterChip(
                      label: const Text('Trùng 100% (Hash)'),
                      selected: opts.includeExactHash,
                      onSelected: c.busy
                          ? null
                          : (v) => c.updateDuplicateOptions(
                              opts.copyWith(includeExactHash: v),
                            ),
                    ),
                    FilterChip(
                      label: const Text('Trùng tên / Bản nén'),
                      selected: opts.includeSameName,
                      onSelected: c.busy
                          ? null
                          : (v) => c.updateDuplicateOptions(
                              opts.copyWith(includeSameName: v),
                            ),
                    ),
                    FilterChip(
                      label: Text(
                        'Chụp liên tiếp (≤ ${opts.burstWindowSeconds}s)',
                      ),
                      selected: opts.includeBurstShots,
                      onSelected: c.busy
                          ? null
                          : (v) => c.updateDuplicateOptions(
                              opts.copyWith(includeBurstShots: v),
                            ),
                    ),
                    Tooltip(
                      message:
                          'Tải thumbnail (tối đa ${opts.maxVisualScanCount} ảnh) '
                          'và so sánh bố cục bằng dHash 64-bit để tìm ảnh tương '
                          'tự dù đã nén/đổi tên. Chậm hơn quét nhanh.',
                      child: FilterChip(
                        label: const Text('Tương tự thị giác (dHash)'),
                        selected: opts.includeVisualSimilar,
                        onSelected: c.busy
                            ? null
                            : (v) => c.updateDuplicateOptions(
                                opts.copyWith(includeVisualSimilar: v),
                              ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: c.busy || !c.hasReadyDevice
                          ? null
                          : c.scanDuplicatePhotos,
                      icon: const Icon(Icons.find_replace_rounded, size: 18),
                      label: Text(
                        c.duplicatesScanned ? 'Quét lại ảnh trùng' : 'Quét ảnh trùng',
                      ),
                    ),
                    if (allSafeExtras.isNotEmpty) ...[
                      OutlinedButton.icon(
                        onPressed: c.busy
                            ? null
                            : c.markDuplicateExtrasForDelete,
                        icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                        label: Text(
                          'Giữ bản tốt nhất · Chọn ${allSafeExtras.length} bản thừa '
                          '(~${formatBytes(safeExtraBytes)})',
                        ),
                      ),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: theme.colorScheme.error,
                          foregroundColor: theme.colorScheme.onError,
                        ),
                        onPressed: c.busy
                            ? null
                            : () => onDeleteExtraCopies(allSafeExtras),
                        icon: const Icon(
                          Icons.delete_sweep_outlined,
                          size: 18,
                        ),
                        label: Text('Xoá ${allSafeExtras.length} bản thừa'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 10)),
        if (!c.duplicatesScanned)
          SliverToBoxAdapter(
            child: ModuleCard(
              padding: const EdgeInsets.all(28),
              child: Column(
                children: [
                  Icon(
                    Icons.compare_rounded,
                    size: 40,
                    color: AppCyberTheme.info,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Nhận diện ảnh trùng & chụp liên tiếp',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Bấm "Quét ảnh trùng" để tính mã băm trực tiếp trên điện '
                    'thoại (không cần tải file), phát hiện ảnh gửi trùng qua '
                    'Zalo/Messenger và các loạt ảnh chụp liên tiếp.',
                    style: theme.textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          )
        else if (groups.isEmpty)
          SliverToBoxAdapter(
            child: ModuleCard(
              padding: const EdgeInsets.all(28),
              child: Center(
                child: Text(
                  'Tuyệt vời! Không phát hiện nhóm ảnh trùng nào theo tiêu chí đang bật.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: AppCyberTheme.success,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: groups.length,
            itemBuilder: (context, index) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _DuplicateGroupCard(
                group: groups[index],
                controller: c,
                onPreviewFile: onPreviewFile,
              ),
            ),
          ),
      ],
    );
  }
}

class _DuplicateGroupCard extends StatelessWidget {
  const _DuplicateGroupCard({
    required this.group,
    required this.controller,
    required this.onPreviewFile,
  });

  final DuplicatePhotoGroup group;
  final MobileCleanerController controller;
  final void Function(List<MobileFileEntry> entries, int index) onPreviewFile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kindColor = switch (group.kind) {
      DuplicateMatchKind.exact => AppCyberTheme.danger,
      DuplicateMatchKind.sameNameCopy => AppCyberTheme.warning,
      DuplicateMatchKind.burstShot => AppCyberTheme.info,
      DuplicateMatchKind.visualSimilar => const Color(0xFFA855F7),
    };

    return ModuleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip(label: group.kind.label, color: kindColor),
              Text(
                '${group.entries.length} ảnh · thu hồi ~${formatBytes(group.reclaimableBytes)}',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                group.reason,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var i = 0; i < group.entries.length; i++)
                _DuplicateCompareCard(
                  key: ValueKey('${group.id}:${group.entries[i].path}'),
                  group: group,
                  entry: group.entries[i],
                  controller: controller,
                  onTapPreview: () => onPreviewFile(group.entries, i),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DuplicateCompareCard extends StatefulWidget {
  const _DuplicateCompareCard({
    super.key,
    required this.group,
    required this.entry,
    required this.controller,
    required this.onTapPreview,
  });

  final DuplicatePhotoGroup group;
  final MobileFileEntry entry;
  final MobileCleanerController controller;
  final VoidCallback onTapPreview;

  @override
  State<_DuplicateCompareCard> createState() => _DuplicateCompareCardState();
}

class _DuplicateCompareCardState extends State<_DuplicateCompareCard> {
  String? _thumbPath;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadThumb();
  }

  Future<void> _loadThumb() async {
    final deviceId = widget.controller.selectedDeviceId;
    if (deviceId == null) return;
    final cached = widget.controller.previewService.cachedThumbnailPath(
      deviceId,
      widget.entry,
    );
    if (cached != null && File(cached).existsSync()) {
      _thumbPath = cached;
      return;
    }
    if (widget.controller.previewService.isKnownUnavailable(
      deviceId,
      widget.entry,
    )) {
      return;
    }
    setState(() => _loading = true);
    final path = await widget.controller.previewService.ensureThumbnail(
      deviceId,
      widget.entry,
    );
    if (!mounted) return;
    setState(() {
      _thumbPath = path;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = widget.entry;
    final c = widget.controller;
    final isKeep = widget.group.recommendedKeepPath == entry.path;
    final selected = c.selectedFilePaths.contains(entry.path);
    final mark = c.photoMarkOf(entry.path);

    return SizedBox(
      width: 212,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          color: AppCyberTheme.panelBackgroundStrong,
          border: Border.all(
            color: isKeep
                ? AppCyberTheme.success.withValues(alpha: 0.8)
                : selected
                ? theme.colorScheme.error.withValues(alpha: 0.8)
                : AppCyberTheme.palette.line,
            width: isKeep || selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 126,
              child: InkWell(
                onTap: widget.onTapPreview,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildThumb(theme),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: isKeep
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AppCyberTheme.success,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: const Text(
                                'Đề xuất giữ',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            )
                          : Container(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.52),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Checkbox(
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                                value: selected,
                                onChanged: c.busy
                                    ? null
                                    : (v) => c.toggleFileSelected(
                                        entry,
                                        v ?? false,
                                      ),
                              ),
                            ),
                    ),
                    if (mark != null)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: _MarkPill(mark: mark),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSurface,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    entry.relativeParent,
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.5,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        formatBytes(entry.sizeBytes),
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      if (!isKeep)
                        TextButton(
                          onPressed: c.busy
                              ? null
                              : () => c.setDuplicateGroupKeep(
                                  widget.group.id,
                                  entry.path,
                                ),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text(
                            'Giữ bản này',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThumb(ThemeData theme) {
    final path = _thumbPath;
    if (path != null && File(path).existsSync()) {
      return Image.file(
        File(path),
        cacheWidth: 320,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _placeholder(theme),
      );
    }
    if (_loading) {
      return Container(
        color: Colors.black.withValues(alpha: 0.16),
        child: const Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return _placeholder(theme);
  }

  Widget _placeholder(ThemeData theme) {
    return Container(
      color: Colors.black.withValues(alpha: 0.18),
      child: Center(
        child: Icon(
          Icons.image_outlined,
          size: 30,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _MarkPill extends StatelessWidget {
  const _MarkPill({required this.mark});

  final PhotoMarkKind mark;

  @override
  Widget build(BuildContext context) {
    final (color, icon) = switch (mark) {
      PhotoMarkKind.keep => (AppCyberTheme.success, Icons.bookmark_rounded),
      PhotoMarkKind.review => (AppCyberTheme.warning, Icons.flag_rounded),
      PhotoMarkKind.markedDelete => (
        AppCyberTheme.danger,
        Icons.delete_outline_rounded,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: Colors.white),
          const SizedBox(width: 3),
          Text(
            mark.label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
