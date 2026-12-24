part of '../../home_view.dart';

class _NotificationOptions extends StatefulWidget {
  const _NotificationOptions();

  @override
  State<_NotificationOptions> createState() => _NotificationOptionsState();
}

class _NotificationOptionsState extends State<_NotificationOptions> {
  bool? _showServerConfigOverride;

  HomeController get controller => Get.find<HomeController>();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final settings = controller.notificationSettings.value;
      final devices = controller.linkedNotificationDevices.toList();
      final selectedDeviceIds = settings.selectedDeviceIds.toSet();
      final showServerConfig =
          _showServerConfigOverride ?? !settings.hasEndpoint;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _HudCardShell(
            active: settings.enabled,
            pulse: false,
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _PanelTitle(
                        icon: Icons.notifications_active_outlined,
                        title: tr('options.tab_notifications'),
                      ),
                    ),
                    _MetaChip(
                      icon: settings.hasEndpoint
                          ? Icons.check_circle_outline
                          : Icons.cloud_off_outlined,
                      label: settings.hasEndpoint
                          ? tr('common.configured')
                          : tr('common.not_configured'),
                      highlighted: settings.hasEndpoint,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Tooltip(
                  message: trBi(
                    'Gửi trạng thái lệnh tới các điện thoại đã chọn.',
                    'Push command status alerts to selected phones.',
                  ),
                  child: SwitchListTile.adaptive(
                    dense: true,
                    value: settings.enabled,
                    onChanged: controller.setNotificationsEnabled,
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('options.notify_status')),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _showPhonePairingDialog(context),
                      icon: const Icon(Icons.qr_code_2_outlined, size: 17),
                      label: Text(tr('options.notify_link_phone')),
                    ),
                    OutlinedButton.icon(
                      onPressed: settings.hasSelectedDevices
                          ? controller.sendTestNotification
                          : null,
                      icon: const Icon(Icons.send_to_mobile_outlined, size: 17),
                      label: Text(tr('common.test')),
                    ),
                    // Release pushes go to Android phones that opted in, not to
                    // the web push devices selected below.
                    OutlinedButton.icon(
                      key: const Key('test-release-push'),
                      onPressed: settings.hasEndpoint
                          ? controller.sendTestReleasePush
                          : null,
                      icon: const Icon(
                        Icons.notifications_active_outlined,
                        size: 17,
                      ),
                      label: const Text('Thử báo release (Android)'),
                    ),
                  ],
                ),
                if (controller.notificationStatus.value.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    controller.notificationStatus.value,
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.6,
                      color: AppCyberTheme.textMuted,
                      weight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          _HudCardShell(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _OptionsAccordionHeader(
                  key: const Key('toggle-notification-server-accordion'),
                  icon: Icons.cloud_queue_outlined,
                  title: tr('options.notify_push_server'),
                  expanded: showServerConfig,
                  statusIcon: settings.hasEndpoint
                      ? Icons.link_outlined
                      : Icons.settings_outlined,
                  statusLabel: settings.hasEndpoint
                      ? tr('common.ready')
                      : trBi('Cần nhập', 'Setup needed'),
                  statusHighlighted: settings.hasEndpoint,
                  onToggle: () => setState(
                    () => _showServerConfigOverride = !showServerConfig,
                  ),
                ),
                if (showServerConfig) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: controller.notificationEndpointController,
                    style: AppCyberTheme.dataTextStyle(
                      size: 11.5,
                      color: AppCyberTheme.textPrimary,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Serverless endpoint',
                      hintText: 'https://your-site.web.app/api',
                      prefixIcon: Icon(Icons.cloud_queue_outlined),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: controller.notificationTokenController,
                    obscureText: true,
                    style: AppCyberTheme.dataTextStyle(
                      size: 11.5,
                      color: AppCyberTheme.textPrimary,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Desktop API token',
                      prefixIcon: Icon(Icons.key_outlined),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.tonalIcon(
                      onPressed: controller.saveNotificationConfiguration,
                      icon: const Icon(Icons.save_outlined, size: 17),
                      label: const Text('Lưu'),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          _HudCardShell(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _PanelTitle(
                        icon: Icons.devices_outlined,
                        title: tr('options.notify_linked_devices'),
                      ),
                    ),
                    _MetaChip(
                      icon: Icons.phone_iphone_outlined,
                      label: '${devices.length}',
                      highlighted: devices.isNotEmpty,
                    ),
                    const SizedBox(width: 4),
                    Tooltip(
                      message: 'Làm mới thiết bị',
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 30,
                          height: 30,
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: controller.isLoadingNotificationDevices.value
                            ? null
                            : controller.refreshLinkedNotificationDevices,
                        icon: controller.isLoadingNotificationDevices.value
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh_outlined, size: 17),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (devices.isEmpty)
                  Text(
                    'Chưa liên kết điện thoại nào',
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.8,
                      color: AppCyberTheme.textMuted,
                    ),
                  )
                else
                  Column(
                    children: devices.map((device) {
                      final selected = selectedDeviceIds.contains(device.id);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _HudCardShell(
                          active: selected,
                          pulse: false,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 7,
                          ),
                          child: Row(
                            children: [
                              Checkbox(
                                value: selected,
                                visualDensity: VisualDensity.compact,
                                onChanged: (value) =>
                                    controller.toggleNotificationDevice(
                                      device.id,
                                      value ?? false,
                                    ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                Icons.phone_iphone_outlined,
                                size: 18,
                                color: selected
                                    ? AppCyberTheme.neonGreen
                                    : AppCyberTheme.textMuted,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      device.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppCyberTheme.dataTextStyle(
                                        size: 11.4,
                                        color: AppCyberTheme.textPrimary,
                                        weight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      device.detail,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppCyberTheme.dataTextStyle(
                                        size: 10.4,
                                        color: AppCyberTheme.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Bỏ liên kết',
                                visualDensity: VisualDensity.compact,
                                onPressed: () =>
                                    controller.unlinkNotificationDevice(device),
                                icon: const Icon(
                                  Icons.link_off_outlined,
                                  size: 18,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
              ],
            ),
          ),
        ],
      );
    });
  }

  Future<void> _showPhonePairingDialog(BuildContext context) async {
    final session = await controller.createPhonePairing();
    if (session == null || !context.mounted) return;

    await showDialog<void>(
      context: context,
      builder: (_) => _PhonePairingDialog(session: session),
    );
  }
}

class _PhonePairingDialog extends StatefulWidget {
  const _PhonePairingDialog({required this.session});

  final NotificationPairingSession session;

  @override
  State<_PhonePairingDialog> createState() => _PhonePairingDialogState();
}

class _PhonePairingDialogState extends State<_PhonePairingDialog> {
  Timer? _pollTimer;
  Timer? _countdownTimer;
  bool _isPolling = false;
  NotificationPairingStatus _status = NotificationPairingStatus.pending;
  LinkedNotificationDevice? _device;
  Duration _initialRemaining = Duration.zero;
  Duration _remaining = Duration.zero;

  HomeController get controller => Get.find<HomeController>();

  @override
  void initState() {
    super.initState();
    _remaining = _remainingUntilExpiry();
    _initialRemaining = _remaining;
    _countdownTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _syncRemaining(),
    );
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    unawaited(_poll());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _countdownTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final statusLabel = switch (_status) {
      NotificationPairingStatus.pending => 'Đang chờ điện thoại',
      NotificationPairingStatus.linked => 'Linked ${_device?.label ?? ''}',
      NotificationPairingStatus.expired => 'Mã ghép đã hết hạn',
    };
    final countdownLabel = _status == NotificationPairingStatus.linked
        ? 'Đã liên kết'
        : _status == NotificationPairingStatus.expired
        ? 'Hết hạn'
        : 'Hết hạn sau ${_formatRemaining(_remaining)}';
    final countdownColor = _status == NotificationPairingStatus.linked
        ? AppCyberTheme.neonGreen
        : _status == NotificationPairingStatus.expired
        ? Theme.of(context).colorScheme.error
        : _isExpiringSoon
        ? const Color(0xFFF79009)
        : AppCyberTheme.electricBlue;

    return AlertDialog(
      backgroundColor: AppCyberTheme.panelBackgroundStrong,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppCyberTheme.palette.cardBorder),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      title: const _PanelTitle(
        icon: Icons.qr_code_2_outlined,
        title: 'Liên kết điện thoại',
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: QrImageView(
                  data: widget.session.pairingUrl,
                  version: QrVersions.auto,
                  size: 220,
                  backgroundColor: Colors.white,
                  eyeStyle: const QrEyeStyle(color: Colors.black),
                  dataModuleStyle: const QrDataModuleStyle(color: Colors.black),
                ),
              ),
            ),
            const SizedBox(height: 14),
            SelectableText(
              widget.session.pairingCode,
              style: AppCyberTheme.dataTextStyle(
                size: 26,
                color: AppCyberTheme.textPrimary,
                weight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 8),
            _MetaChip(
              icon: _status == NotificationPairingStatus.linked
                  ? Icons.check_circle_outline
                  : _status == NotificationPairingStatus.expired
                  ? Icons.error_outline
                  : Icons.hourglass_top_outlined,
              label: statusLabel,
              highlighted: _status == NotificationPairingStatus.linked,
            ),
            const SizedBox(height: 10),
            _PairingCountdown(
              label: countdownLabel,
              progress: _countdownProgress,
              color: countdownColor,
            ),
            const SizedBox(height: 10),
            SelectableText(
              widget.session.pairingUrl,
              maxLines: 2,
              style: AppCyberTheme.dataTextStyle(
                size: 10.8,
                color: AppCyberTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: widget.session.pairingUrl));
          },
          icon: const Icon(Icons.content_copy_outlined),
          label: const Text('Sao chép link'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close_outlined),
          label: const Text('Đóng'),
        ),
      ],
    );
  }

  bool get _isExpiringSoon =>
      _status == NotificationPairingStatus.pending &&
      _remaining <= const Duration(seconds: 60);

  double get _countdownProgress {
    if (_status == NotificationPairingStatus.linked) return 1;
    final totalMillis = _initialRemaining.inMilliseconds;
    if (totalMillis <= 0) return 0;
    return (_remaining.inMilliseconds / totalMillis).clamp(0.0, 1.0).toDouble();
  }

  void _syncRemaining({bool expireWhenElapsed = true}) {
    final clamped = _remainingUntilExpiry();
    if (!mounted) {
      _remaining = clamped;
      return;
    }

    setState(() {
      _remaining = clamped;
      if (expireWhenElapsed &&
          clamped == Duration.zero &&
          _status == NotificationPairingStatus.pending) {
        _status = NotificationPairingStatus.expired;
      }
    });

    if (_status == NotificationPairingStatus.expired) {
      _pollTimer?.cancel();
      _countdownTimer?.cancel();
    }
  }

  Duration _remainingUntilExpiry() {
    final nextRemaining = widget.session.expiresAt.difference(DateTime.now());
    return nextRemaining.isNegative ? Duration.zero : nextRemaining;
  }

  Future<void> _poll() async {
    if (_isPolling || _status != NotificationPairingStatus.pending) return;
    _isPolling = true;
    try {
      final result = await controller.pollPhonePairing(
        widget.session.pairingId,
      );
      if (!mounted || result == null) return;
      if (_status == NotificationPairingStatus.expired &&
          result.status == NotificationPairingStatus.pending) {
        return;
      }

      setState(() {
        _status = result.status;
        _device = result.device;
      });

      if (result.status != NotificationPairingStatus.pending) {
        _pollTimer?.cancel();
        _countdownTimer?.cancel();
      }
      if (result.status == NotificationPairingStatus.linked && mounted) {
        await Future<void>.delayed(const Duration(milliseconds: 800));
        if (mounted) Navigator.of(context).pop();
      }
    } finally {
      _isPolling = false;
    }
  }
}

/// The code and key fingerprint a Mac build host shows to the desktop that
/// will drive it.
class _IosBuildPairingDialog extends StatefulWidget {
  const _IosBuildPairingDialog({
    required this.session,
    required this.fingerprint,
    required this.desktopId,
  });

  final NotificationPairingSession session;
  final String fingerprint;
  final String desktopId;

  @override
  State<_IosBuildPairingDialog> createState() => _IosBuildPairingDialogState();
}

class _IosBuildPairingDialogState extends State<_IosBuildPairingDialog> {
  Timer? _pollTimer;
  bool _isPolling = false;
  NotificationPairingStatus _status = NotificationPairingStatus.pending;
  String _deviceLabel = '';

  HomeController get controller => Get.find<HomeController>();

  @override
  void initState() {
    super.initState();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  /// Watches the pairing without saving the desktop as a notification target:
  /// it drives builds, it is not a phone to push to.
  Future<void> _poll() async {
    if (_isPolling || _status != NotificationPairingStatus.pending) return;
    _isPolling = true;
    try {
      final result = await controller.notifications.pollPairing(
        widget.session.pairingId,
      );
      if (!mounted) return;
      setState(() {
        _status = result.status;
        _deviceLabel = result.device?.label ?? '';
      });
      if (result.status != NotificationPairingStatus.pending) {
        _pollTimer?.cancel();
      }
    } catch (_) {
      // The next tick tries again; the code stays valid meanwhile.
    } finally {
      _isPolling = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final expires = widget.session.expiresAt.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    final (statusIcon, statusLabel) = switch (_status) {
      NotificationPairingStatus.pending => (
        Icons.hourglass_top_outlined,
        'Đang chờ máy điều khiển · hết hạn lúc '
            '${two(expires.hour)}:${two(expires.minute)}',
      ),
      NotificationPairingStatus.linked => (
        Icons.check_circle_outline,
        'Đã ghép ${_deviceLabel.isEmpty ? 'máy điều khiển' : _deviceLabel}',
      ),
      NotificationPairingStatus.expired => (
        Icons.error_outline,
        'Mã ghép đã hết hạn',
      ),
    };
    final hint = Theme.of(context).textTheme.bodySmall;
    return AlertDialog(
      key: const Key('ios-build-pairing-dialog'),
      backgroundColor: AppCyberTheme.panelBackgroundStrong,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppCyberTheme.palette.cardBorder),
      ),
      title: const _PanelTitle(
        icon: Icons.dns_outlined,
        title: 'Ghép máy điều khiển build',
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Trên máy Windows: mở Release iOS → Máy build → Ghép Mac, rồi '
              'nhập mã này.',
            ),
            const SizedBox(height: 14),
            Center(
              child: SelectableText(
                widget.session.pairingCode,
                style: AppCyberTheme.dataTextStyle(
                  size: 30,
                  color: AppCyberTheme.textPrimary,
                  weight: FontWeight.w900,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Sau khi ghép, máy Windows hiện mã khoá. Mã đó phải giống:',
              style: hint,
            ),
            const SizedBox(height: 6),
            SelectableText(
              widget.fingerprint,
              style: AppCyberTheme.dataTextStyle(
                size: 17,
                color: AppCyberTheme.textPrimary,
                weight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 12),
            _MetaChip(
              icon: statusIcon,
              label: statusLabel,
              highlighted: _status == NotificationPairingStatus.linked,
            ),
            const SizedBox(height: 8),
            Text(
              'Máy build: ${widget.desktopId}. Máy điều khiển chỉ được chạy '
              'release iOS trên Mac này, không có quyền chạy lệnh khác.',
              style: hint,
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: () => Clipboard.setData(
            ClipboardData(text: widget.session.pairingCode),
          ),
          icon: const Icon(Icons.content_copy_outlined),
          label: const Text('Sao chép mã'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close_outlined),
          label: const Text('Đóng'),
        ),
      ],
    );
  }
}

class _PairingCountdown extends StatelessWidget {
  const _PairingCountdown({
    required this.label,
    required this.progress,
    required this.color,
  });

  final String label;
  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return _HudCardShell(
      active: true,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.timer_outlined, size: 15, color: color),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppCyberTheme.dataTextStyle(
                    size: 11,
                    color: AppCyberTheme.textPrimary,
                    weight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              minHeight: 5,
              value: progress,
              color: color,
              backgroundColor: color.withValues(alpha: 0.16),
            ),
          ),
        ],
      ),
    );
  }
}

String _formatRemaining(Duration duration) {
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  if (duration.inHours > 0) {
    final hours = duration.inHours.toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }
  return '$minutes:$seconds';
}
