import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../../../disk_cleaner/models/cleaner_item.dart';
import '../../../shared/module_widgets.dart';
import '../../models/mobile_device.dart';

/// Displays the connected device's internal storage bar, multi-category
/// breakdown legend, and free space gained during this cleaning session.
class StorageSummaryCard extends StatelessWidget {
  const StorageSummaryCard({
    super.key,
    required this.storage,
    required this.gainedBytes,
    this.device,
  });

  final DeviceStorageUsage storage;
  final int gainedBytes;
  final MobileDevice? device;

  static Color colorForSegment(StorageSegmentKind kind, ColorScheme scheme) {
    return switch (kind) {
      StorageSegmentKind.images => const Color(0xFF38BDF8),
      StorageSegmentKind.videos => const Color(0xFFA855F7),
      StorageSegmentKind.apps => const Color(0xFF22C55E),
      StorageSegmentKind.documentsAudio => const Color(0xFFF59E0B),
      StorageSegmentKind.apksArchives => const Color(0xFFEC4899),
      StorageSegmentKind.junk => const Color(0xFFEF4444),
      StorageSegmentKind.other => scheme.outline,
      StorageSegmentKind.free => AppCyberTheme.palette.line,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final segments = storage.segments.where((s) => s.bytes > 0).toList();

    return ModuleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 11,
              child: segments.isEmpty || storage.total <= 0
                  ? LinearProgressIndicator(
                      value: storage.usedRatio,
                      minHeight: 11,
                      backgroundColor: AppCyberTheme.palette.line,
                    )
                  : Row(
                      children: [
                        for (final seg in segments)
                          Expanded(
                            flex: _flexFor(seg.bytes, storage.total),
                            child: Tooltip(
                              message:
                                  '${seg.label}: ${formatBytes(seg.bytes)}',
                              child: Container(
                                color: colorForSegment(seg.kind, scheme),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: storage.hasData ? formatBytes(storage.free) : '—',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const TextSpan(text: '  trống'),
                  ],
                ),
              ),
              if (storage.hasData)
                Text(
                  'đã dùng ${formatBytes(storage.used)} / ${formatBytes(storage.total)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              if (gainedBytes > 1000 * 1000)
                Text(
                  '+${formatBytes(gainedBytes)} giải phóng',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: AppCyberTheme.success,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              if (device != null && device!.osVersion.isNotEmpty)
                Text(
                  '${device!.displayName} · Android ${device!.osVersion}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          if (segments.any((s) => s.kind != StorageSegmentKind.free)) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 14,
              runSpacing: 6,
              children: [
                for (final seg in segments)
                  if (seg.kind != StorageSegmentKind.free)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: colorForSegment(seg.kind, scheme),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '${seg.label} (${formatBytes(seg.bytes)})',
                            style: theme.textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static int _flexFor(int bytes, int total) {
    if (total <= 0 || bytes <= 0) return 1;
    final permille = ((bytes / total) * 1000).round();
    return permille < 4 ? 4 : permille;
  }
}
