import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../../../shared/module_widgets.dart';
import '../../controllers/mobile_cleaner_controller.dart';
import '../../models/mobile_device.dart';

/// Top bar for choosing an attached Android device (USB / Wi-Fi / Emulator),
/// refreshing discovery, opening the Wireless ADB dialog, and starting a scan.
class DeviceConnectionBar extends StatelessWidget {
  const DeviceConnectionBar({
    super.key,
    required this.controller,
    required this.onOpenWirelessDialog,
  });

  final MobileCleanerController controller;
  final VoidCallback onOpenWirelessDialog;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = controller.selectedDevice;

    return ModuleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 260, maxWidth: 440),
                child: DropdownButtonFormField<String>(
                  key: ValueKey(
                    'device-dropdown-${controller.devices.length}-${controller.selectedDeviceId}',
                  ),
                  initialValue: controller.selectedDeviceId,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: trBi('Thiết bị di động', 'Mobile device'),
                    prefixIcon: Icon(
                      selected == null
                          ? Icons.smartphone_outlined
                          : selected.isWireless
                          ? Icons.wifi_rounded
                          : selected.connectionType ==
                                MobileConnectionType.emulator
                          ? Icons.developer_mode_outlined
                          : Icons.usb_rounded,
                      size: 18,
                    ),
                    isDense: true,
                  ),
                  hint: Text(
                    controller.toolchainAvailable
                        ? trBi(
                            'Chưa phát hiện thiết bị Android',
                            'No Android device detected',
                          )
                        : trBi('Chưa cài đặt ADB', 'ADB not installed'),
                  ),
                  items: [
                    for (final device in controller.devices)
                      DropdownMenuItem(
                        value: device.id,
                        child: Text(
                          device.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: controller.busy
                      ? null
                      : (id) => controller.selectDevice(id),
                ),
              ),
              OutlinedButton.icon(
                onPressed: controller.busy ? null : controller.refreshDevices,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: Text(tr('common.refresh')),
              ),
              OutlinedButton.icon(
                onPressed: controller.busy || !controller.toolchainAvailable
                    ? null
                    : onOpenWirelessDialog,
                icon: const Icon(Icons.wifi_tethering_rounded, size: 17),
                label: const Text('ADB Wi-Fi'),
              ),
              FilledButton.icon(
                onPressed: controller.busy || !controller.hasReadyDevice
                    ? null
                    : controller.scanDevice,
                icon: const Icon(Icons.search_rounded, size: 18),
                label: Text(
                  controller.hasScanned
                      ? trBi('Quét lại', 'Rescan')
                      : trBi('Quét thiết bị', 'Scan device'),
                ),
              ),
              StatusChip(
                label: 'Android v1 · iOS (v2)',
                icon: Icons.android_rounded,
                color: AppCyberTheme.success,
                tooltip:
                    'Bản v1 hỗ trợ đầy đủ Android qua USB & ADB Wi-Fi; '
                    'hỗ trợ iOS dự kiến ở bản v2.',
              ),
            ],
          ),
          if (!controller.toolchainAvailable) ...[
            const SizedBox(height: 10),
            NoticeBox(
              tone: NoticeTone.danger,
              text: controller.toolchainHint,
            ),
          ] else if (selected != null && selected.guidanceMessage != null) ...[
            const SizedBox(height: 10),
            NoticeBox(
              tone: NoticeTone.warning,
              text: selected.guidanceMessage!,
            ),
          ] else if (controller.devices.isEmpty && !controller.busy) ...[
            const SizedBox(height: 10),
            NoticeBox(
              tone: NoticeTone.info,
              text:
                  'Cắm điện thoại Android qua cáp USB (đã bật USB Debugging '
                  'trong Tuỳ chọn nhà phát triển) hoặc bấm "ADB Wi-Fi" để '
                  'kết nối không dây.',
            ),
          ] else if (selected != null && selected.isWireless) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  Icons.wifi_rounded,
                  size: 14,
                  color: AppCyberTheme.info,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Đang kết nối không dây tới ${selected.id}',
                    style: theme.textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: controller.busy
                      ? null
                      : () => controller.disconnectWireless(selected.id),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('Ngắt Wi-Fi'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
