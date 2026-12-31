part of '../../home_view.dart';

class _RemoteControlOptions extends GetView<HomeController> {
  const _RemoteControlOptions();

  RemoteControlService get remote => Get.find<RemoteControlService>();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final settings = remote.settings.value;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Master status & quick pairing card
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
                        icon: Icons.settings_remote_outlined,
                        title: tr('options.remote_title'),
                      ),
                    ),
                    _MetaChip(
                      icon: settings.enabled
                          ? Icons.power_settings_new_rounded
                          : Icons.pause_circle_outline,
                      label: settings.enabled
                          ? tr('common.enabled')
                          : tr('common.disabled'),
                      highlighted: settings.enabled,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SwitchListTile.adaptive(
                  dense: true,
                  value: settings.enabled,
                  onChanged: remote.setEnabled,
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('options.remote_relay')),
                  subtitle: Text(remote.agentStatus.value),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _showControlPairingDialog(context),
                      icon: const Icon(Icons.qr_code_2_outlined, size: 17),
                      label: Text(tr('options.remote_pair')),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _showAllowedRootsDialog(context),
                      icon: const Icon(Icons.folder_special_outlined, size: 17),
                      label: Text(
                        settings.allowedRoots.isEmpty
                            ? tr('options.remote_roots')
                            : '${trBi('Thư mục', 'Folders')} (${settings.allowedRoots.length})',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _showAllowedAppsDialog(context),
                      icon: const Icon(Icons.apps_outlined, size: 17),
                      label: Text(
                        settings.allowedApps.isEmpty
                            ? tr('options.remote_apps')
                            : '${trBi('Ứng dụng', 'Apps')} (${settings.allowedApps.length})',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          const _RemoteRelayConnectionOptions(),
          const SizedBox(height: 10),

          // 2. Permissions card (grouped cleanly, dimmed when master switch off)
          AnimatedOpacity(
            opacity: settings.enabled ? 1 : 0.6,
            duration: const Duration(milliseconds: 160),
            child: _HudCardShell(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _PanelTitle(
                    icon: Icons.verified_user_outlined,
                    title: tr('options.remote_permissions'),
                  ),
                  const SizedBox(height: 4),
                  Tooltip(
                    message: trBi(
                      'Đóng/thu nhỏ cửa sổ và mở ứng dụng trong danh sách cho phép.',
                      'Close/minimize windows and launch allowed apps.',
                    ),
                    child: SwitchListTile.adaptive(
                      dense: true,
                      value: settings.allowWindowControl,
                      onChanged: settings.enabled
                          ? remote.setAllowWindowControl
                          : null,
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('options.remote_perm_window')),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 3. macOS-specific card: ARF + Remote iOS Build Host
          if (Platform.isMacOS) ...[
            const SizedBox(height: 10),
            _HudCardShell(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _PanelTitle(
                    icon: Icons.laptop_mac_outlined,
                    title: 'macOS · ARF & Build iOS',
                  ),
                  const SizedBox(height: 4),
                  SwitchListTile.adaptive(
                    dense: true,
                    value: settings.allowArf,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('AMC Remote · ARF'),
                    subtitle: const Text(
                      'Nhận lô release từ điện thoại và giữ Mac thức khi chạy nền.',
                    ),
                    onChanged: settings.enabled
                        ? (value) => _configureArf(
                            context,
                            () => remote.configureArf(enabled: value),
                          )
                        : null,
                  ),
                  if (settings.allowArf) ...[
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: settings.enabled
                              ? () => _pairArf(context)
                              : null,
                          icon: const Icon(Icons.phone_iphone, size: 17),
                          label: const Text('Ghép AMC Remote'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _showArfLogs(context, remote.arf),
                          icon: const Icon(
                            Icons.receipt_long_outlined,
                            size: 17,
                          ),
                          label: const Text('Log AMC Remote'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _manageArf(context),
                          icon: const Icon(Icons.apps, size: 17),
                          label: const Text('Icon và quyền Git, Production'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _configureArf(context, () async {
                            await DesktopAutoStartService().setEnabled(true);
                          }),
                          icon: const Icon(Icons.login, size: 17),
                          label: const Text('Tự mở AMC khi đăng nhập Mac'),
                        ),
                      ],
                    ),
                  ],
                  if (!isMacStoreBuild) ...[
                    const Divider(height: 18),
                    SwitchListTile.adaptive(
                      key: const Key('allow-ios-build'),
                      dense: true,
                      value: settings.allowIosBuild,
                      onChanged: settings.enabled
                          ? remote.setAllowIosBuild
                          : null,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Nhận build iOS từ máy khác'),
                      subtitle: Text(
                        settings.allowIosBuild
                            ? 'Mac này là máy build "${settings.desktopId}". Chỉ máy '
                                  'đã ghép bằng mã của Mac này mới gửi được build.'
                            : 'Cho máy Windows đã ghép chạy release iOS trên Mac này '
                                  'qua relay, không cần remote desktop.',
                      ),
                    ),
                    const SizedBox(height: 4),
                    OutlinedButton.icon(
                      key: const Key('pair-ios-build-controller'),
                      onPressed: settings.enabled && settings.allowIosBuild
                          ? () => _showIosBuildPairingDialog(context)
                          : null,
                      icon: const Icon(Icons.dns_outlined, size: 17),
                      label: const Text('Ghép máy điều khiển build'),
                    ),
                  ],
                ],
              ),
            ),
          ],

          const SizedBox(height: 10),
          // 4. Shell boundary note card
          _HudCardShell(
            active: settings.enabled,
            pulse: false,
            padding: const EdgeInsets.all(10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.admin_panel_settings_outlined,
                  size: 17,
                  color: settings.enabled
                      ? AppCyberTheme.neonGreen
                      : AppCyberTheme.textMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    settings.allowedRoots.isEmpty
                        ? 'Shell chỉ chạy trong các thư mục dự án gần đây.'
                        : 'Thư mục shell: ${settings.allowedRoots.length}',
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.8,
                      color: AppCyberTheme.textMuted,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          const _RemoteLinkedDevices(),
        ],
      );
    });
  }

  Future<void> _configureArf(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Đã lưu cấu hình AMC Remote.')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  Future<void> _pairArf(BuildContext context) async {
    final session = await controller.createPhonePairing(
      scopes: const ['arf'],
      desktopId: remote.settings.value.desktopId,
    );
    if (!context.mounted) return;
    if (session == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(controller.notificationStatus.value)),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _PhonePairingDialog(session: session),
    );
  }

  Future<void> _manageArf(BuildContext context) async {
    final apps = remote.arf.catalog();
    final allowed = remote.settings.value.productionApps.toSet();
    final gitApps = remote.settings.value.gitApps.toSet();
    final icons = {...remote.settings.value.appIcons};
    final save = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Quyền AMC Remote theo ứng dụng'),
          content: SizedBox(
            width: 490,
            child: apps.isEmpty
                ? const Text('Thêm dự án CH Play hoặc App Store trước.')
                : ListView(
                    shrinkWrap: true,
                    children: [
                      const Text(
                        'Git cho phép commit, push, tạo PR, cất thay đổi và chuyển hoặc merge vào main.',
                      ),
                      for (final app in apps) ...[
                        const Divider(),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(app.name),
                          subtitle: Text(
                            [?app.package, ?app.bundle].join(' · '),
                          ),
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: const Text('Quản lý Git'),
                          value: gitApps.contains(app.id),
                          onChanged: (value) => update(() {
                            if (value == true) {
                              gitApps.add(app.id);
                            } else {
                              gitApps.remove(app.id);
                            }
                          }),
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: const Text('Phát hành Production'),
                          value: allowed.contains(app.id),
                          onChanged: (value) => update(() {
                            if (value == true) {
                              allowed.add(app.id);
                            } else {
                              allowed.remove(app.id);
                            }
                          }),
                          secondary: IconButton(
                            tooltip: icons.containsKey(app.id)
                                ? 'Dùng lại icon dự án'
                                : 'Chọn icon',
                            icon: Icon(
                              icons.containsKey(app.id)
                                  ? Icons.restore
                                  : Icons.add_photo_alternate_outlined,
                            ),
                            onPressed: () async {
                              if (icons.containsKey(app.id)) {
                                update(() => icons.remove(app.id));
                                return;
                              }
                              final file = await file_selector.openFile(
                                acceptedTypeGroups: const [
                                  file_selector.XTypeGroup(
                                    label: 'Icon',
                                    extensions: ['png', 'jpg', 'jpeg', 'webp'],
                                  ),
                                ],
                              );
                              if (file != null && context.mounted) {
                                update(() => icons[app.id] = file.path);
                              }
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Lưu'),
            ),
          ],
        ),
      ),
    );
    if (save == true && context.mounted) {
      await _configureArf(
        context,
        () => remote.configureArf(
          productionApps: allowed.toList(),
          gitApps: gitApps.toList(),
          icons: icons,
        ),
      );
    }
  }

  Future<void> _showControlPairingDialog(BuildContext context) async {
    // The grant is fixed when the pairing is made: a phone linked today keeps
    // what was enabled today, even if these switches change later.
    final settings = remote.settings.value;
    final session = await controller.createPhonePairing(
      scopes: ['run', if (settings.allowWindowControl) 'window'],
      desktopId: settings.desktopId,
    );
    if (session == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _PhonePairingDialog(session: session),
    );
  }

  /// A code for the desktop that will send iOS builds here. It grants only
  /// that, and only towards this Mac.
  Future<void> _showIosBuildPairingDialog(BuildContext context) async {
    final settings = remote.settings.value;
    final session = await controller.createPhonePairing(
      scopes: const ['ios'],
      desktopId: settings.desktopId,
    );
    if (session == null) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(controller.notificationStatus.value)),
      );
      return;
    }
    final fingerprint = await remote.iosBuildHost.fingerprint();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _IosBuildPairingDialog(
        session: session,
        fingerprint: fingerprint,
        desktopId: settings.desktopId,
      ),
    );
  }

  Future<void> _showAllowedRootsDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => const _AllowedRootsDialog(),
    );
  }

  Future<void> _showAllowedAppsDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => const _AllowedAppsDialog(),
    );
  }
}

class _RemoteRelayConnectionOptions extends StatefulWidget {
  const _RemoteRelayConnectionOptions();

  @override
  State<_RemoteRelayConnectionOptions> createState() =>
      _RemoteRelayConnectionOptionsState();
}

class _RemoteRelayConnectionOptionsState
    extends State<_RemoteRelayConnectionOptions> {
  bool? _expanded;

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<HomeController>();
    return Obx(() {
      final configured = controller.notificationSettings.value.hasEndpoint;
      final expanded = _expanded ?? !configured;
      final status = controller.notificationStatus.value;
      return _HudCardShell(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _OptionsAccordionHeader(
              key: const Key('toggle-remote-relay-accordion'),
              icon: Icons.cloud_queue_outlined,
              title: trBi('Kết nối relay', 'Relay connection'),
              expanded: expanded,
              statusIcon: configured
                  ? Icons.link_outlined
                  : Icons.settings_outlined,
              statusLabel: configured
                  ? tr('common.ready')
                  : trBi('Cần nhập', 'Setup needed'),
              statusHighlighted: configured,
              onToggle: () => setState(() => _expanded = !expanded),
            ),
            if (expanded) ...[
              const SizedBox(height: 10),
              TextField(
                key: const Key('remote-relay-endpoint'),
                controller: controller.notificationEndpointController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Serverless endpoint',
                  prefixIcon: Icon(Icons.cloud_queue_outlined),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('remote-relay-token'),
                controller: controller.notificationTokenController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Desktop API token',
                  prefixIcon: Icon(Icons.key_outlined),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  key: const Key('save-remote-relay'),
                  onPressed: () async {
                    try {
                      await controller.saveNotificationConfiguration();
                    } catch (error) {
                      controller.notificationStatus.value = error.toString();
                    }
                  },
                  icon: const Icon(Icons.save_outlined, size: 17),
                  label: Text(trBi('Lưu', 'Save')),
                ),
              ),
            ],
            if (status.isNotEmpty) ...[const SizedBox(height: 8), Text(status)],
          ],
        ),
      );
    });
  }
}

class _RemoteLinkedDevices extends GetView<HomeController> {
  const _RemoteLinkedDevices();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final devices = controller.linkedNotificationDevices.toList();
      final canRefresh =
          controller.notificationSettings.value.hasEndpoint &&
          !controller.isLoadingNotificationDevices.value;
      return _HudCardShell(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: _PanelTitle(
                    icon: Icons.devices_outlined,
                    title: trBi('Thiết bị liên kết', 'Linked devices'),
                  ),
                ),
                IconButton(
                  tooltip: trBi('Làm mới thiết bị', 'Refresh devices'),
                  onPressed: canRefresh
                      ? controller.refreshLinkedNotificationDevices
                      : null,
                  icon: const Icon(Icons.refresh_outlined, size: 17),
                ),
              ],
            ),
            if (devices.isEmpty)
              Text(trBi('Chưa có thiết bị liên kết.', 'No linked devices.')),
            for (final device in devices)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(device.label),
                subtitle: Text(device.detail),
                trailing: IconButton(
                  tooltip: trBi('Bỏ liên kết', 'Unlink'),
                  onPressed: () => controller.unlinkNotificationDevice(device),
                  icon: const Icon(Icons.link_off_outlined, size: 18),
                ),
              ),
          ],
        ),
      );
    });
  }
}

class _AllowedRootsDialog extends StatefulWidget {
  const _AllowedRootsDialog();

  @override
  State<_AllowedRootsDialog> createState() => _AllowedRootsDialogState();
}

class _AllowedRootsDialogState extends State<_AllowedRootsDialog> {
  late final TextEditingController _controller;

  RemoteControlService get remote => Get.find<RemoteControlService>();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: remote.settings.value.allowedRoots.join('\n'),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppCyberTheme.panelBackgroundStrong,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppCyberTheme.palette.cardBorder),
      ),
      title: const _PanelTitle(
        icon: Icons.folder_special_outlined,
        title: 'Thư mục cho phép',
      ),
      content: SizedBox(
        width: 460,
        child: TextField(
          controller: _controller,
          minLines: 6,
          maxLines: 10,
          style: AppCyberTheme.dataTextStyle(
            size: 11.5,
            color: AppCyberTheme.textPrimary,
          ),
          decoration: const InputDecoration(
            labelText: 'Mỗi dòng một thư mục',
            alignLabelWithHint: true,
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Huỷ'),
        ),
        FilledButton.icon(
          onPressed: () async {
            await remote.saveAllowedRoots(
              _controller.text.split(RegExp(r'\r?\n')),
            );
            if (context.mounted) Navigator.of(context).pop();
          },
          icon: const Icon(Icons.save_outlined),
          label: const Text('Lưu'),
        ),
      ],
    );
  }
}

class _AllowedAppsDialog extends StatefulWidget {
  const _AllowedAppsDialog();

  @override
  State<_AllowedAppsDialog> createState() => _AllowedAppsDialogState();
}

class _AllowedAppsDialogState extends State<_AllowedAppsDialog> {
  late final TextEditingController _controller;

  RemoteControlService get remote => Get.find<RemoteControlService>();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: remote.settings.value.allowedApps.join('\n'),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppCyberTheme.panelBackgroundStrong,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppCyberTheme.palette.cardBorder),
      ),
      title: const _PanelTitle(
        icon: Icons.apps_outlined,
        title: 'Ứng dụng cho phép',
      ),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Điện thoại chỉ mở được các ứng dụng liệt kê ở đây.',
              style: AppCyberTheme.dataTextStyle(
                size: 10.8,
                color: AppCyberTheme.textMuted,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _controller,
              minLines: 6,
              maxLines: 10,
              style: AppCyberTheme.dataTextStyle(
                size: 11.5,
                color: AppCyberTheme.textPrimary,
              ),
              decoration: const InputDecoration(
                labelText: 'Mỗi dòng một đường dẫn .exe',
                alignLabelWithHint: true,
              ),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Huỷ'),
        ),
        FilledButton.icon(
          onPressed: () async {
            await remote.saveAllowedApps(
              _controller.text.split(RegExp(r'\r?\n')),
            );
            if (context.mounted) Navigator.of(context).pop();
          },
          icon: const Icon(Icons.save_outlined),
          label: const Text('Lưu'),
        ),
      ],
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
