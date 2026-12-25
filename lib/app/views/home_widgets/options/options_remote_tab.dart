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
                      'Tắt, khởi động lại, ngủ, khóa máy (áp dụng cho máy ghép sau khi bật).',
                      'Shutdown, restart, sleep, lock (for phones paired after enabling).',
                    ),
                    child: SwitchListTile.adaptive(
                      dense: true,
                      value: settings.allowPowerControl,
                      onChanged: settings.enabled
                          ? remote.setAllowPowerControl
                          : null,
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('options.remote_perm_power')),
                    ),
                  ),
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
                  Tooltip(
                    message: trBi(
                      'Yêu cầu Credential Provider và ghép lại điện thoại sau khi bật.',
                      'Requires Windows Credential Provider and re-pairing.',
                    ),
                    child: SwitchListTile.adaptive(
                      dense: true,
                      value: settings.allowRemoteUnlock,
                      onChanged: settings.enabled
                          ? remote.setAllowRemoteUnlock
                          : null,
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('options.remote_perm_unlock')),
                    ),
                  ),
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    onPressed: settings.enabled
                        ? () async {
                            try {
                              await remote.installRemoteUnlockProvider();
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Đã cài bộ mở khóa Windows thành công.',
                                  ),
                                ),
                              );
                            } catch (error) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(error.toString()),
                                  backgroundColor: Theme.of(
                                    context,
                                  ).colorScheme.error,
                                ),
                              );
                            }
                          }
                        : null,
                    icon: const Icon(Icons.key_outlined, size: 17),
                    label: const Text('Cài mở khóa Windows'),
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
      scopes: [
        'run',
        if (settings.allowPowerControl) 'power',
        if (settings.allowWindowControl) 'window',
        if (settings.allowRemoteUnlock) 'unlock',
      ],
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
