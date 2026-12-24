import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../../../shared/module_widgets.dart';
import '../../controllers/mobile_cleaner_controller.dart';
import '../../models/mobile_device.dart';

/// Dialog for connecting Android devices over Wi-Fi (Android 11+ Wireless
/// Debugging pair+connect, or converting a USB-connected device via `tcpip`).
class WirelessAdbDialog extends StatefulWidget {
  const WirelessAdbDialog({super.key, required this.controller});

  final MobileCleanerController controller;

  static Future<void> show(
    BuildContext context,
    MobileCleanerController controller,
  ) {
    return showDialog<void>(
      context: context,
      builder: (_) => WirelessAdbDialog(controller: controller),
    );
  }

  @override
  State<WirelessAdbDialog> createState() => _WirelessAdbDialogState();
}

class _WirelessAdbDialogState extends State<WirelessAdbDialog> {
  final _pairEndpointCtrl = TextEditingController();
  final _pairCodeCtrl = TextEditingController();
  final _connectEndpointCtrl = TextEditingController();

  bool _working = false;
  String? _message;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    final recent = widget.controller.settings.recentWifiHosts;
    if (recent.isNotEmpty) {
      _connectEndpointCtrl.text = recent.first;
    }
  }

  @override
  void dispose() {
    _pairEndpointCtrl.dispose();
    _pairCodeCtrl.dispose();
    _connectEndpointCtrl.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String> Function() action) async {
    setState(() {
      _working = true;
      _message = null;
      _isError = false;
    });
    try {
      final msg = await action();
      if (!mounted) return;
      setState(() {
        _message = msg;
        _isError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = e.toString();
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = widget.controller.selectedDevice;
    final hasUsbDevice =
        selected != null &&
        selected.isReady &&
        selected.connectionType == MobileConnectionType.usb;
    final recentHosts = widget.controller.settings.recentWifiHosts;

    return AlertDialog(
      icon: const Icon(Icons.wifi_tethering_rounded),
      title: const Text('Kết nối ADB qua Wi-Fi'),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const NoticeBox(
                tone: NoticeTone.info,
                text:
                    'Đảm bảo máy tính và điện thoại đang kết nối cùng một mạng '
                    'Wi-Fi. Trên Android 11+, bật "Gỡ lỗi không dây" (Wireless '
                    'Debugging) trong Tuỳ chọn nhà phát triển.',
              ),
              const SizedBox(height: 14),
              const SectionLabel('Cách 1 · Android 11+ (Ghép đôi & Kết nối)'),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _pairEndpointCtrl,
                      enabled: !_working,
                      style: AppCyberTheme.dataTextStyle(size: 12.5),
                      decoration: const InputDecoration(
                        labelText: 'IP:Port ghép đôi',
                        hintText: '192.168.1.25:37123',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _pairCodeCtrl,
                      enabled: !_working,
                      style: AppCyberTheme.dataTextStyle(size: 12.5),
                      decoration: const InputDecoration(
                        labelText: 'Mã ghép 6 số',
                        hintText: '123456',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _working
                        ? null
                        : () => _run(
                            () => widget.controller.pairWireless(
                              _pairEndpointCtrl.text,
                              _pairCodeCtrl.text,
                            ),
                          ),
                    child: const Text('Ghép đôi'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _connectEndpointCtrl,
                      enabled: !_working,
                      style: AppCyberTheme.dataTextStyle(size: 12.5),
                      decoration: const InputDecoration(
                        labelText: 'IP:Port kết nối',
                        hintText: '192.168.1.25:41234 hoặc :5555',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _working
                        ? null
                        : () => _run(
                            () => widget.controller.connectWireless(
                              _connectEndpointCtrl.text,
                            ),
                          ),
                    icon: const Icon(Icons.link_rounded, size: 17),
                    label: const Text('Kết nối'),
                  ),
                ],
              ),
              if (recentHosts.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final host in recentHosts)
                      ActionChip(
                        avatar: const Icon(Icons.history_rounded, size: 14),
                        label: Text(
                          host,
                          style: AppCyberTheme.dataTextStyle(size: 11.5),
                        ),
                        onPressed: _working
                            ? null
                            : () {
                                _connectEndpointCtrl.text = host;
                                _run(
                                  () => widget.controller.connectWireless(host),
                                );
                              },
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 10),
              const SectionLabel('Cách 2 · Chuyển nhanh từ cáp USB sang Wi-Fi'),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      hasUsbDevice
                          ? 'Đang cắm ${selected.displayName} qua USB. Bấm để '
                                'bật cổng TCP 5555 và tự kết nối qua Wi-Fi.'
                          : 'Cắm điện thoại qua cáp USB trước nếu muốn chuyển '
                                'nhanh sang Wi-Fi (hỗ trợ mọi phiên bản Android).',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: _working || !hasUsbDevice
                        ? null
                        : () => _run(() async {
                            final endpoint = await widget.controller
                                .switchUsbToWifi();
                            _connectEndpointCtrl.text = endpoint;
                            return 'Đã kết nối không dây tại $endpoint — bạn có '
                                'thể rút cáp USB.';
                          }),
                    icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                    label: const Text('USB → Wi-Fi'),
                  ),
                ],
              ),
              if (_working) ...[
                const SizedBox(height: 14),
                const LinearProgressIndicator(),
              ],
              if (_message != null) ...[
                const SizedBox(height: 14),
                NoticeBox(
                  tone: _isError ? NoticeTone.danger : NoticeTone.info,
                  text: _message!,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _working ? null : () => Navigator.pop(context),
          child: const Text('Đóng'),
        ),
      ],
    );
  }
}
