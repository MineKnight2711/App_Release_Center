import 'dart:io';

import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../../../disk_cleaner/models/cleaner_item.dart';
import '../../../shared/module_widgets.dart';
import '../../controllers/mobile_cleaner_controller.dart';
import '../../models/mobile_file_entry.dart';
import '../../models/photo_triage.dart';
import 'duplicate_photos_sliver.dart';

/// Sub-tab C: Categorized Images (with marking & quick triage), Duplicate
/// Photos, Videos, Large Files, APKs, Documents, Audio, Archives, and a manual
/// Folder Browser with lazy thumbnail previews.
class MediaFilesTab extends StatelessWidget {
  const MediaFilesTab({
    super.key,
    required this.controller,
    required this.onPreviewFile,
    required this.onBackupOne,
    required this.onDeleteOne,
    required this.onOpenQuickTriage,
    required this.onDeleteMarkedPhotos,
    required this.onDeleteDuplicateExtras,
  });

  final MobileCleanerController controller;
  final void Function(List<MobileFileEntry> list, int index) onPreviewFile;
  final Future<void> Function(MobileFileEntry entry) onBackupOne;
  final Future<void> Function(MobileFileEntry entry) onDeleteOne;
  final void Function(List<MobileFileEntry> photos) onOpenQuickTriage;
  final Future<void> Function(List<MobileFileEntry> marked) onDeleteMarkedPhotos;
  final Future<void> Function(List<MobileFileEntry> extras) onDeleteDuplicateExtras;

  static const _largeThresholdOptions = [
    (20 * 1000 * 1000, '> 20 MB'),
    (50 * 1000 * 1000, '> 50 MB'),
    (100 * 1000 * 1000, '> 100 MB'),
    (500 * 1000 * 1000, '> 500 MB'),
    (1000 * 1000 * 1000, '> 1 GB'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final theme = Theme.of(context);

    if (!c.hasScanned) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        sliver: SliverToBoxAdapter(
          child: ModuleCard(
            padding: const EdgeInsets.all(28),
            child: Center(
              child: Text(
                'Bấm "Quét thiết bị" để phân loại hình ảnh, video, tệp lớn, '
                'APK, tài liệu và duyệt thư mục thủ công trên điện thoại.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      );
    }

    final files = c.filteredMediaFiles;
    final isImagesTab = c.mediaTab == MobileMediaViewTab.images;
    final isDuplicatesTab = c.mediaTab == MobileMediaViewTab.duplicates;
    final isVisualMedia =
        isImagesTab || c.mediaTab == MobileMediaViewTab.videos;
    final showGrid = isVisualMedia && c.mediaGridView;
    final markedDelete = c.markedDeletePhotos;

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: ModuleCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tab in MobileMediaViewTab.values)
                        ChoiceChip(
                          avatar: Icon(_tabIcon(tab), size: 15),
                          label: Text(_tabLabel(c, tab)),
                          selected: c.mediaTab == tab,
                          onSelected: (_) => c.setMediaTab(tab),
                        ),
                    ],
                  ),
                  if (isImagesTab) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('Đánh dấu:', style: theme.textTheme.bodySmall),
                        for (final sub in PhotoSubFilter.values)
                          ChoiceChip(
                            label: Text(
                              '${sub.label} (${c.countForPhotoSubFilter(sub)})',
                            ),
                            selected: c.photoSubFilter == sub,
                            onSelected: (_) => c.setPhotoSubFilter(sub),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: c.busy || files.isEmpty
                              ? null
                              : () => onOpenQuickTriage(files),
                          icon: const Icon(Icons.bolt_rounded, size: 17),
                          label: Text('Xoá ảnh nhanh (${files.length})'),
                        ),
                        OutlinedButton.icon(
                          onPressed: c.busy || c.allImages.length < 2
                              ? null
                              : () {
                                  c.setMediaTab(MobileMediaViewTab.duplicates);
                                  if (!c.duplicatesScanned) {
                                    c.scanDuplicatePhotos();
                                  }
                                },
                          icon: const Icon(Icons.compare_rounded, size: 17),
                          label: Text(
                            c.duplicatesScanned && c.duplicateExtraCount > 0
                                ? 'Xem ảnh trùng (${c.duplicateExtraCount} bản thừa)'
                                : 'Tìm ảnh trùng',
                          ),
                        ),
                        if (markedDelete.isNotEmpty)
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: theme.colorScheme.error,
                              foregroundColor: theme.colorScheme.onError,
                            ),
                            onPressed: c.busy
                                ? null
                                : () => onDeleteMarkedPhotos(markedDelete),
                            icon: const Icon(
                              Icons.delete_sweep_outlined,
                              size: 17,
                            ),
                            label: Text(
                              'Xoá ${markedDelete.length} ảnh đánh dấu '
                              '(${formatBytes(c.markedDeletePhotosSize)})',
                            ),
                          ),
                        if (c.currentPhotoMarks.isNotEmpty)
                          TextButton(
                            onPressed: c.busy
                                ? null
                                : () => c.clearPhotoMarks(),
                            child: const Text('Bỏ tất cả đánh dấu'),
                          ),
                      ],
                    ),
                  ],
                  if (isVisualMedia) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('Nguồn:', style: theme.textTheme.bodySmall),
                        ChoiceChip(
                          label: const Text('Tất cả'),
                          selected: c.mediaSourceFilter == null,
                          onSelected: (_) => c.setMediaSourceFilter(null),
                        ),
                        for (final src in const [
                          MobileMediaSource.camera,
                          MobileMediaSource.screenshots,
                          MobileMediaSource.screenRecordings,
                          MobileMediaSource.messaging,
                          MobileMediaSource.downloads,
                          MobileMediaSource.other,
                        ])
                          ChoiceChip(
                            label: Text(src.label),
                            selected: c.mediaSourceFilter == src,
                            onSelected: (_) => c.setMediaSourceFilter(src),
                          ),
                      ],
                    ),
                  ],
                  if (c.mediaTab == MobileMediaViewTab.largeFiles) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('Ngưỡng tệp lớn:', style: theme.textTheme.bodySmall),
                        for (final (bytes, label) in _largeThresholdOptions)
                          ChoiceChip(
                            label: Text(label),
                            selected: c.settings.largeFileMinBytes == bytes,
                            onSelected: (_) => c.setLargeFileMinBytes(bytes),
                          ),
                      ],
                    ),
                  ],
                  if (c.mediaTab == MobileMediaViewTab.browser) ...[
                    const SizedBox(height: 8),
                    _BreadcrumbBar(controller: c),
                  ],
                  if (!isDuplicatesTab) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: 220,
                            maxWidth: 340,
                          ),
                          child: TextField(
                            onChanged: c.setFileSearch,
                            decoration: const InputDecoration(
                              hintText: 'Tìm tên tệp hoặc thư mục…',
                              prefixIcon: Icon(Icons.search_rounded, size: 17),
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 220,
                          child: DropdownButtonFormField<MobileFileSort>(
                            initialValue: c.fileSort,
                            isExpanded: true,
                            isDense: true,
                            decoration: const InputDecoration(
                              labelText: 'Sắp xếp',
                              isDense: true,
                            ),
                            items: [
                              for (final sort in MobileFileSort.values)
                                DropdownMenuItem(
                                  value: sort,
                                  child: Text(
                                    sort.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) c.setFileSort(v);
                            },
                          ),
                        ),
                        if (files.isNotEmpty)
                          OutlinedButton.icon(
                            onPressed: c.busy ? null : c.selectAllFilteredFiles,
                            icon: const Icon(
                              Icons.select_all_rounded,
                              size: 16,
                            ),
                            label: Text('Chọn tất cả (${files.length})'),
                          ),
                        if (isVisualMedia)
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(
                                value: true,
                                icon: Icon(Icons.grid_view_rounded, size: 16),
                                label: Text('Lưới'),
                              ),
                              ButtonSegment(
                                value: false,
                                icon: Icon(Icons.view_list_rounded, size: 16),
                                label: Text('Danh sách'),
                              ),
                            ],
                            selected: {c.mediaGridView},
                            onSelectionChanged: (s) =>
                                c.setMediaGridView(s.first),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 10)),
          if (isDuplicatesTab)
            DuplicatePhotosSliver(
              controller: c,
              onPreviewFile: onPreviewFile,
              onDeleteExtraCopies: onDeleteDuplicateExtras,
            )
          else if (c.mediaTab == MobileMediaViewTab.browser)
            _buildFolderBrowserSliver(context, files)
          else if (files.isEmpty)
            SliverToBoxAdapter(
              child: ModuleCard(
                padding: const EdgeInsets.all(28),
                child: Center(
                  child: Text(
                    'Không có tệp nào trong mục này.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            )
          else if (showGrid)
            _buildMediaGridSliver(context, files)
          else
            _buildFileListSliver(context, files),
        ],
      ),
    );
  }

  Widget _buildMediaGridSliver(
    BuildContext context,
    List<MobileFileEntry> files,
  ) {
    return SliverGrid.builder(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 195,
        childAspectRatio: 0.86,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: files.length,
      itemBuilder: (context, index) {
        final entry = files[index];
        return _MediaGridTile(
          key: ValueKey(entry.path),
          entry: entry,
          controller: controller,
          onTapPreview: () => onPreviewFile(files, index),
        );
      },
    );
  }

  Widget _buildFileListSliver(
    BuildContext context,
    List<MobileFileEntry> files,
  ) {
    return SliverList.builder(
      itemCount: files.length,
      itemBuilder: (context, index) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: ModuleCard(
          padding: EdgeInsets.zero,
          child: _FileListRow(
            entry: files[index],
            controller: controller,
            first: true,
            onPreview: () => onPreviewFile(files, index),
            onBackup: () => onBackupOne(files[index]),
            onDelete: () => onDeleteOne(files[index]),
          ),
        ),
      ),
    );
  }

  Widget _buildFolderBrowserSliver(
    BuildContext context,
    List<MobileFileEntry> files,
  ) {
    final subfolders = controller.currentSubfolders;
    final totalCount = subfolders.length + files.length;
    if (totalCount == 0) {
      return SliverToBoxAdapter(
        child: ModuleCard(
          padding: const EdgeInsets.all(28),
          child: Center(
            child: Text(
              'Thư mục này trống.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );
    }

    return SliverList.builder(
      itemCount: totalCount,
      itemBuilder: (context, index) {
        if (index < subfolders.length) {
          final folder = subfolders[index];
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: ModuleCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                dense: true,
                leading: Icon(
                  Icons.folder_rounded,
                  color: AppCyberTheme.warning,
                ),
                title: Text(
                  folder.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text('${folder.fileCount} tệp'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      formatBytes(folder.totalBytes),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right_rounded, size: 18),
                  ],
                ),
                onTap: () => controller.openFolder(folder.path),
              ),
            ),
          );
        }
        final fileIdx = index - subfolders.length;
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: ModuleCard(
            padding: EdgeInsets.zero,
            child: _FileListRow(
              entry: files[fileIdx],
              controller: controller,
              first: true,
              onPreview: () => onPreviewFile(files, fileIdx),
              onBackup: () => onBackupOne(files[fileIdx]),
              onDelete: () => onDeleteOne(files[fileIdx]),
            ),
          ),
        );
      },
    );
  }

  static String _tabLabel(MobileCleanerController c, MobileMediaViewTab tab) {
    if (tab == MobileMediaViewTab.browser) return tab.label;
    if (tab == MobileMediaViewTab.duplicates) {
      if (!c.duplicatesScanned) return tab.label;
      return '${tab.label} (${c.duplicateExtraCount} · '
          '${formatBytes(c.duplicateReclaimableBytes)})';
    }
    return '${tab.label} (${c.countForMediaTab(tab)} · '
        '${formatBytes(c.bytesForMediaTab(tab))})';
  }

  static IconData _tabIcon(MobileMediaViewTab tab) {
    return switch (tab) {
      MobileMediaViewTab.images => Icons.image_outlined,
      MobileMediaViewTab.duplicates => Icons.compare_rounded,
      MobileMediaViewTab.videos => Icons.videocam_outlined,
      MobileMediaViewTab.largeFiles => Icons.data_usage_rounded,
      MobileMediaViewTab.apks => Icons.android_outlined,
      MobileMediaViewTab.documents => Icons.description_outlined,
      MobileMediaViewTab.audio => Icons.audiotrack_outlined,
      MobileMediaViewTab.archives => Icons.folder_zip_outlined,
      MobileMediaViewTab.browser => Icons.folder_open_rounded,
    };
  }
}

class _BreadcrumbBar extends StatelessWidget {
  const _BreadcrumbBar({required this.controller});

  final MobileCleanerController controller;

  @override
  Widget build(BuildContext context) {
    final current = controller.currentBrowseDir;
    final relative = current == androidStorageRoot
        ? ''
        : current.substring('$androidStorageRoot/'.length);
    final segments = relative.isEmpty ? const <String>[] : relative.split('/');

    return Row(
      children: [
        IconButton(
          tooltip: 'Lên thư mục cha',
          onPressed: current == androidStorageRoot
              ? null
              : controller.navigateUpFolder,
          icon: const Icon(Icons.arrow_upward_rounded, size: 17),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                TextButton(
                  onPressed: () => controller.openFolder(androidStorageRoot),
                  child: const Text('Bộ nhớ trong'),
                ),
                for (var i = 0; i < segments.length; i++) ...[
                  const Icon(Icons.chevron_right_rounded, size: 16),
                  TextButton(
                    onPressed: () => controller.openFolder(
                      '$androidStorageRoot/${segments.take(i + 1).join('/')}',
                    ),
                    child: Text(segments[i]),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MediaGridTile extends StatefulWidget {
  const _MediaGridTile({
    super.key,
    required this.entry,
    required this.controller,
    required this.onTapPreview,
  });

  final MobileFileEntry entry;
  final MobileCleanerController controller;
  final VoidCallback onTapPreview;

  @override
  State<_MediaGridTile> createState() => _MediaGridTileState();
}

class _MediaGridTileState extends State<_MediaGridTile> {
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
    final selected = c.selectedFilePaths.contains(entry.path);
    final mark = c.photoMarkOf(entry.path);
    final isImage = entry.category == MobileFileCategory.image;

    return Container(
      decoration: AppCyberTheme.gridShellDecoration(active: selected),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTapPreview,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _buildThumbVisual(theme, entry),
                  Positioned(
                    top: 4,
                    left: 4,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Checkbox(
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        value: selected,
                        onChanged: c.busy
                            ? null
                            : (v) => c.toggleFileSelected(entry, v ?? false),
                      ),
                    ),
                  ),
                  if (mark != null)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: _PhotoMarkBadge(mark: mark),
                    ),
                  if (isImage)
                    Positioned(
                      bottom: 5,
                      right: 5,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _QuickCornerIcon(
                            tooltip: 'Đánh dấu Giữ lại',
                            icon: mark == PhotoMarkKind.keep
                                ? Icons.bookmark_rounded
                                : Icons.bookmark_border_rounded,
                            active: mark == PhotoMarkKind.keep,
                            activeColor: AppCyberTheme.success,
                            onTap: c.busy
                                ? null
                                : () => c.togglePhotoMark(
                                    entry.path,
                                    PhotoMarkKind.keep,
                                  ),
                          ),
                          const SizedBox(width: 4),
                          _QuickCornerIcon(
                            tooltip: 'Đánh dấu xoá',
                            icon: Icons.delete_sweep_outlined,
                            active: mark == PhotoMarkKind.markedDelete,
                            activeColor: AppCyberTheme.danger,
                            onTap: c.busy
                                ? null
                                : () => c.togglePhotoMark(
                                    entry.path,
                                    PhotoMarkKind.markedDelete,
                                  ),
                          ),
                        ],
                      ),
                    ),
                  if (entry.isVideo)
                    Positioned(
                      bottom: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.play_arrow_rounded,
                              size: 13,
                              color: Colors.white,
                            ),
                            Text(
                              entry.extension.toUpperCase(),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.source.label,
                          style: theme.textTheme.labelSmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        formatBytes(entry.sizeBytes),
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: theme.colorScheme.onSurface,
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

  Widget _buildThumbVisual(ThemeData theme, MobileFileEntry entry) {
    final path = _thumbPath;
    if (path != null && File(path).existsSync()) {
      return Image.file(
        File(path),
        cacheWidth: 320,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _placeholder(theme, entry),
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
    return _placeholder(theme, entry);
  }

  Widget _placeholder(ThemeData theme, MobileFileEntry entry) {
    return Container(
      color: Colors.black.withValues(alpha: 0.18),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              entry.isVideo
                  ? Icons.movie_creation_outlined
                  : Icons.image_outlined,
              size: 32,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 4),
            Text(
              entry.extension.toUpperCase(),
              style: theme.textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _FileListRow extends StatelessWidget {
  const _FileListRow({
    required this.entry,
    required this.controller,
    required this.first,
    required this.onPreview,
    required this.onBackup,
    required this.onDelete,
  });

  final MobileFileEntry entry;
  final MobileCleanerController controller;
  final bool first;
  final VoidCallback onPreview;
  final VoidCallback onBackup;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final selected = controller.selectedFilePaths.contains(entry.path);
    final mark = controller.photoMarkOf(entry.path);
    final isImage = entry.category == MobileFileCategory.image;
    final mod = entry.modifiedAt;
    String two(int v) => v.toString().padLeft(2, '0');
    final dateText = '${two(mod.day)}/${two(mod.month)}/${mod.year}';

    return Container(
      decoration: BoxDecoration(
        border: first
            ? null
            : Border(top: BorderSide(color: AppCyberTheme.palette.line)),
      ),
      padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
      child: Row(
        children: [
          Checkbox(
            value: selected,
            onChanged: controller.busy
                ? null
                : (v) => controller.toggleFileSelected(entry, v ?? false),
          ),
          Icon(_iconForCategory(entry.category), size: 20, color: muted),
          const SizedBox(width: 10),
          Expanded(
            child: InkWell(
              onTap: onPreview,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          entry.name,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (mark != null) ...[
                        const SizedBox(width: 8),
                        _PhotoMarkBadge(mark: mark),
                      ],
                    ],
                  ),
                  Text(
                    '${entry.relativeParent} · ${entry.category.label} · $dateText',
                    style: AppCyberTheme.dataTextStyle(size: 11, color: muted),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 86,
            child: Text(
              formatBytes(entry.sizeBytes),
              textAlign: TextAlign.right,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (isImage) ...[
            IconButton(
              tooltip: 'Đánh dấu Giữ lại',
              onPressed: controller.busy
                  ? null
                  : () => controller.togglePhotoMark(
                      entry.path,
                      PhotoMarkKind.keep,
                    ),
              icon: Icon(
                mark == PhotoMarkKind.keep
                    ? Icons.bookmark_rounded
                    : Icons.bookmark_border_rounded,
                size: 17,
                color: mark == PhotoMarkKind.keep ? AppCyberTheme.success : null,
              ),
            ),
            IconButton(
              tooltip: 'Đánh dấu xoá',
              onPressed: controller.busy
                  ? null
                  : () => controller.togglePhotoMark(
                      entry.path,
                      PhotoMarkKind.markedDelete,
                    ),
              icon: Icon(
                Icons.delete_sweep_outlined,
                size: 17,
                color: mark == PhotoMarkKind.markedDelete
                    ? AppCyberTheme.danger
                    : null,
              ),
            ),
          ],
          IconButton(
            tooltip: 'Xem trước',
            onPressed: onPreview,
            icon: const Icon(Icons.visibility_outlined, size: 17),
          ),
          IconButton(
            tooltip: 'Sao lưu về máy tính',
            onPressed: controller.busy ? null : onBackup,
            icon: const Icon(Icons.download_outlined, size: 17),
          ),
          IconButton(
            tooltip: 'Xoá tệp',
            onPressed: controller.busy ? null : onDelete,
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 17,
              color: theme.colorScheme.error,
            ),
          ),
        ],
      ),
    );
  }

  static IconData _iconForCategory(MobileFileCategory cat) {
    return switch (cat) {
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

class _PhotoMarkBadge extends StatelessWidget {
  const _PhotoMarkBadge({required this.mark});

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

class _QuickCornerIcon extends StatelessWidget {
  const _QuickCornerIcon({
    required this.tooltip,
    required this.icon,
    required this.active,
    required this.activeColor,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final bool active;
  final Color activeColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: active
                ? activeColor
                : Colors.black.withValues(alpha: 0.58),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(icon, size: 14, color: Colors.white),
        ),
      ),
    );
  }
}
