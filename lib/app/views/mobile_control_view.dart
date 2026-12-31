import 'dart:async';
import 'dart:io';

import '../modules/arf/mobile.dart';

import 'package:app_management_center/app/models/app_lock.dart';
import 'package:app_management_center/app/modules/app_guard/models/app_guard_remote.dart';
import 'package:app_management_center/app/modules/app_guard/services/app_guard_phone_service.dart';
import 'package:app_management_center/app/modules/mobile_cleaner/views/on_device_cleaner_view.dart';
import 'package:app_management_center/app/services/app_lock_service.dart';
import 'package:app_management_center/app/models/release_notification.dart';
import 'package:app_management_center/app/models/remote_control.dart';
import 'package:app_management_center/app/services/remote_control_service.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/views/app_settings_dialog.dart';
import 'package:app_management_center/app/views/mobile_release_tab.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

part 'mobile_app_guard_tab.dart';

class MobileControlView extends StatefulWidget {
  const MobileControlView({super.key});

  @override
  State<MobileControlView> createState() => _MobileControlViewState();
}

class _MobileControlViewState extends State<MobileControlView> {
  final _endpointController = TextEditingController();
  final _pairingCodeController = TextEditingController();
  final _pairingIdController = TextEditingController();
  final _shellController = TextEditingController();
  final _cwdController = TextEditingController();
  final _stdinController = TextEditingController();
  Timer? _refreshTimer;
  bool _isWorking = false;
  String? _selectedProjectPath;

  RemoteControlService get remote => Get.find<RemoteControlService>();

  @override
  void initState() {
    super.initState();
    _endpointController.text =
        remote.mobileSettings.value.endpointBaseUrl.isEmpty
        ? RemoteControlService.relayEndpoint
        : remote.mobileSettings.value.endpointBaseUrl;
    _startRefreshTimer();
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _endpointController.dispose();
    _pairingCodeController.dispose();
    _pairingIdController.dispose();
    _shellController.dispose();
    _cwdController.dispose();
    _stdinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = AppCyberTheme.palette;
    final isBasic = palette.isProBasic;
    return Obx(() {
      final mobileSettings = remote.mobileSettings.value;
      final state = remote.desktopState.value;
      final command = remote.activeMobileCommand.value;

      if (mobileSettings.isLinked && mobileSettings.arfDesktopId.isNotEmpty) {
        return ArfMobile(
          key: ValueKey(mobileSettings.deviceId),
          host: mobileSettings.arfDesktopId,
          deviceId: mobileSettings.deviceId,
          send: remote.arfControl,
          online:
              state?.desktopId == mobileSettings.arfDesktopId &&
              state?.online == true,
          unlink: remote.clearMobileLink,
          settings: const AppSettingsButton(),
          cleaner: IconButton(
            key: const Key('arf-open-cleaner-btn'),
            icon: const Icon(Icons.cleaning_services_outlined),
            tooltip: 'Dọn dẹp bộ nhớ',
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const OnDeviceCleanerPage()),
            ),
          ),
          notifications: remote.releasePushDevice.supported
              ? IconButton(
                  icon: Icon(
                    mobileSettings.releasePushEnabled
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_outlined,
                  ),
                  tooltip: 'Thông báo tiến trình',
                  onPressed: () => _showArfNotifications(context),
                )
              : null,
        );
      }
      return Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        appBar: AppBar(
          toolbarHeight: isBasic ? 48 : null,
          backgroundColor: isBasic ? palette.base : null,
          shape: isBasic
              ? Border(bottom: BorderSide(color: palette.line, width: 1))
              : null,
          title: Text(isBasic ? 'AMC' : 'Điều khiển release'),
          actions: [
            IconButton(
              key: const Key('mobile-open-cleaner-btn'),
              tooltip: 'Dọn dẹp bộ nhớ',
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const OnDeviceCleanerPage()),
              ),
              icon: const Icon(Icons.cleaning_services_outlined),
            ),
            const AppSettingsButton(),
            IconButton(
              tooltip: 'Làm mới',
              onPressed: _isWorking ? null : () => unawaited(_refresh()),
              icon: const Icon(Icons.refresh_outlined),
            ),
            if (mobileSettings.isLinked)
              IconButton(
                tooltip: 'Bỏ liên kết',
                onPressed: () => unawaited(remote.clearMobileLink()),
                icon: const Icon(Icons.link_off_outlined),
              ),
          ],
        ),
        body: SafeArea(
          child: mobileSettings.isLinked
              ? _buildConsole(context, state, command)
              : _buildUnlinkedShell(context),
        ),
      );
    });
  }

  Widget _buildUnlinkedShell(BuildContext context) {
    final isBasic = AppCyberTheme.isProBasic;
    final palette = AppCyberTheme.palette;
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          TabBar(
            tabs: isBasic
                ? const [
                    Tab(key: Key('mobile-tab-pairing'), text: 'Ghép máy'),
                    Tab(key: Key('mobile-tab-cleaner'), text: 'Dọn dẹp'),
                  ]
                : const [
                    Tab(
                      key: Key('mobile-tab-pairing'),
                      icon: Icon(Icons.link_outlined),
                      text: 'Ghép máy',
                    ),
                    Tab(
                      key: Key('mobile-tab-cleaner'),
                      icon: Icon(Icons.cleaning_services_outlined),
                      text: 'Dọn dẹp',
                    ),
                  ],
          ),
          if (isBasic) Divider(height: 1, color: palette.line),
          Expanded(
            child: TabBarView(
              children: [
                _buildPairing(context),
                const OnDeviceCleanerView(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPairing(BuildContext context) {
    final isBasic = AppCyberTheme.isProBasic;
    return ListView(
      padding: EdgeInsets.all(isBasic ? 20 : 16),
      children: [
        _SectionTitle(icon: Icons.link_outlined, title: 'Ghép điện thoại'),
        if (!isBasic) ...[
          const SizedBox(height: 12),
          Text(
            'Dán cả link ghép từ máy tính vào ô nào cũng được — ba ô sẽ tự điền.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _endpointController,
          keyboardType: TextInputType.url,
          // Paste the whole pairing link here and the other two fill in.
          onChanged: _absorbPairingLink,
          decoration: InputDecoration(
            labelText: 'Relay endpoint',
            hintText: isBasic ? null : 'https://amc-relay.example.workers.dev/api',
            prefixIcon: const Icon(Icons.cloud_queue_outlined),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _pairingCodeController,
          textCapitalization: TextCapitalization.characters,
          onChanged: _absorbPairingLink,
          decoration: InputDecoration(
            labelText: 'Mã ghép',
            hintText: isBasic ? null : '8 ký tự',
            prefixIcon: const Icon(Icons.password_outlined),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _pairingIdController,
          decoration: InputDecoration(
            labelText: isBasic
                ? 'Pairing id'
                : 'Pairing id (không bắt buộc)',
            helperText: isBasic
                ? null
                : 'Bỏ trống cũng được. Chỉ cần khi có nhiều mã ghép cùng hiệu lực.',
            helperMaxLines: 2,
            prefixIcon: const Icon(Icons.tag_outlined),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _isWorking ? null : () => unawaited(_link()),
          icon: _isWorking
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.phone_android_outlined),
          label: const Text('Liên kết'),
        ),
        const SizedBox(height: 12),
        Obx(() => _StatusText(remote.mobileStatus.value)),
      ],
    );
  }

  Widget _buildConsole(
    BuildContext context,
    RemoteDesktopState? state,
    RemoteCommand? command,
  ) {
    final isBasic = AppCyberTheme.isProBasic;
    final palette = AppCyberTheme.palette;
    return DefaultTabController(
      length: 5,
      child: Column(
        children: [
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: isBasic
                ? const [
                    Tab(text: 'Máy'),
                    Tab(text: 'Release'),
                    Tab(text: 'Chạy'),
                    Tab(text: 'Khoá'),
                    Tab(key: Key('mobile-tab-cleaner'), text: 'Dọn dẹp'),
                  ]
                : const [
                    Tab(
                      icon: Icon(Icons.desktop_windows_outlined),
                      text: 'Máy tính',
                    ),
                    Tab(
                      icon: Icon(Icons.rocket_launch_outlined),
                      text: 'Release',
                    ),
                    Tab(icon: Icon(Icons.terminal_outlined), text: 'Chạy'),
                    Tab(
                      icon: Icon(Icons.lock_clock_outlined),
                      text: 'Khoá app',
                    ),
                    Tab(
                      key: Key('mobile-tab-cleaner'),
                      icon: Icon(Icons.cleaning_services_outlined),
                      text: 'Dọn dẹp',
                    ),
                  ],
          ),
          if (isBasic) Divider(height: 1, color: palette.line),
          Expanded(
            child: TabBarView(
              children: [
                _buildMachineTab(context, state),
                MobileReleaseTab(remote: remote),
                _buildRunTab(context, state, command),
                MobileAppGuardTab(remote: remote),
                const OnDeviceCleanerView(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMachineTab(BuildContext context, RemoteDesktopState? state) {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          _DesktopStatusCard(state: state),
          if (remote.releasePushDevice.supported) ...[
            const SizedBox(height: 14),
            _ReleasePushPanel(
              enabled: remote.mobileSettings.value.releasePushEnabled,
              busy: remote.releasePushBusy.value,
              status: remote.releasePushStatus.value,
              onChanged: _setReleasePush,
              onTest: (outcome) => unawaited(remote.testReleasePush(outcome)),
              onSettings: () =>
                  unawaited(remote.releasePushDevice.openSettings()),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRunTab(
    BuildContext context,
    RemoteDesktopState? state,
    RemoteCommand? command,
  ) {
    final projects = state?.projects ?? const <RemoteProjectSummary>[];
    final selectedProject = _selectedProject(projects);
    if (selectedProject != null && _cwdController.text.isEmpty) {
      _cwdController.text = selectedProject.path;
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          _ShellPanel(
            project: selectedProject,
            cwdController: _cwdController,
            shellController: _shellController,
            onRun: _isWorking ? null : _runShell,
          ),
          const SizedBox(height: 14),
          _ProjectActionsPanel(
            projects: projects,
            selectedProjectPath: selectedProject?.path,
            onSelected: (path) {
              setState(() {
                _selectedProjectPath = path;
                _cwdController.text = path;
              });
            },
            onRunScript: _isWorking ? null : _runScript,
            onRunLane: _isWorking ? null : _runLane,
          ),
          const SizedBox(height: 14),
          _CommandPanel(
            command: command,
            desktopState: state,
            stdinController: _stdinController,
            onSendInput: command?.isActive == true ? _sendInput : null,
            onStop: command?.isActive == true ? _stopCommand : null,
            onYes: command?.isActive == true
                ? () => _sendInputValue('y')
                : null,
            onNo: command?.isActive == true ? () => _sendInputValue('n') : null,
          ),
        ],
      ),
    );
  }

  RemoteProjectSummary? _selectedProject(List<RemoteProjectSummary> projects) {
    if (projects.isEmpty) return null;
    final selectedPath = _selectedProjectPath;
    if (selectedPath != null) {
      for (final project in projects) {
        if (project.path == selectedPath) return project;
      }
    }
    _selectedProjectPath = projects.first.path;
    return projects.first;
  }

  /// Fills the whole form when a pairing link is pasted into either text
  /// field, so the id and code never have to be typed out by hand.
  void _absorbPairingLink(String value) {
    final link = PairingLink.tryParse(value);
    if (link == null) return;
    setState(() {
      _endpointController.text = link.endpointBaseUrl;
      _pairingCodeController.text = link.pairingCode;
      _pairingIdController.text = link.pairingId;
    });
  }

  Future<void> _link() async {
    await _withBusy(() async {
      await remote.linkMobileDevice(
        endpointBaseUrl: _endpointController.text,
        pairingCode: _pairingCodeController.text,
        pairingId: _pairingIdController.text,
        deviceName: Platform.localHostname.isEmpty
            ? (Platform.isIOS ? 'iPhone' : 'Điện thoại Android')
            : Platform.localHostname,
      );
      await _refresh();
    });
  }

  Future<void> _refresh() async {
    if (!remote.mobileSettings.value.isLinked) return;
    await _withBusy(() async {
      await remote.refreshMobileDesktopState();
      final active = remote.activeMobileCommand.value;
      if (active != null && active.commandId.isNotEmpty) {
        await remote.refreshMobileCommand(active.commandId);
      }
    }, showBusy: false);
  }

  Future<void> _showArfNotifications(BuildContext context) => showDialog<void>(
    context: context,
    builder: (dialog) => Obx(
      () => AlertDialog(
        title: const Text('Thông báo tiến trình'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Theo dõi release'),
              subtitle: const Text(
                'Xem bước đang chạy và nhận kết quả khi rời app.',
              ),
              value: remote.mobileSettings.value.releasePushEnabled,
              onChanged: remote.releasePushBusy.value ? null : _setReleasePush,
            ),
            if (remote.releasePushStatus.value.isNotEmpty)
              Text(remote.releasePushStatus.value),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => unawaited(remote.releasePushDevice.openSettings()),
            child: const Text('Cài đặt Android'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Đóng'),
          ),
        ],
      ),
    ),
  );

  Future<void> _setReleasePush(bool enabled) async {
    try {
      await remote.setReleasePushEnabled(enabled);
    } catch (_) {
      // The card shows the reason; nothing else to undo.
    }
  }

  Future<void> _runShell() async {
    final command = _shellController.text.trim();
    if (command.isEmpty) return;
    await _withBusy(() async {
      await remote.enqueueShellCommand(
        command: command,
        workingDirectory: _cwdController.text.trim(),
      );
      _shellController.clear();
    });
  }

  Future<void> _runScript(
    RemoteProjectSummary project,
    RemoteScriptSummary script,
  ) async {
    await _withBusy(
      () => remote.enqueueScript(project: project, script: script),
    );
  }

  Future<void> _runLane(
    RemoteProjectSummary project,
    RemoteFastlaneSummary lane,
  ) async {
    await _withBusy(
      () => remote.enqueueFastlaneLane(project: project, lane: lane),
    );
  }

  Future<void> _sendInput() async {
    final value = _stdinController.text;
    if (value.trim().isEmpty) return;
    _stdinController.clear();
    await _sendInputValue(value);
  }

  Future<void> _sendInputValue(String value) async {
    final command = remote.activeMobileCommand.value;
    if (command == null) return;
    await _withBusy(
      () => remote.sendMobileInput(command.commandId, value),
      showBusy: false,
    );
  }

  Future<void> _stopCommand() async {
    final command = remote.activeMobileCommand.value;
    if (command == null) return;
    await _withBusy(
      () => remote.stopMobileCommand(command.commandId),
      showBusy: false,
    );
  }

  Future<void> _withBusy(
    Future<void> Function() action, {
    bool showBusy = true,
  }) async {
    if (_isWorking && showBusy) return;
    if (showBusy && mounted) setState(() => _isWorking = true);
    try {
      await action();
    } catch (error) {
      remote.mobileStatus.value = explainRemoteControlError('$error');
    } finally {
      if (showBusy && mounted) setState(() => _isWorking = false);
    }
  }

  void _startRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(_refresh()),
    );
  }
}

class _DesktopStatusCard extends StatelessWidget {
  const _DesktopStatusCard({required this.state});

  final RemoteDesktopState? state;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final online = state?.online == true && state?.remoteControlEnabled == true;
    final (icon, color, badge) = online
        ? (Icons.cloud_done_outlined, const Color(0xFF039855), 'Online')
        : (Icons.cloud_off_outlined, Colors.orange, 'Offline');

    if (palette.isProBasic) {
      return _PanelShell(
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state?.displayName ?? 'Offline',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.uiTextStyle(
                      size: 14.5,
                      weight: FontWeight.w700,
                      color: palette.textPrimary,
                    ),
                  ),
                  if ((state?.status ?? '').isNotEmpty)
                    Text(
                      state!.status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 12,
                        color: palette.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            Text(
              badge,
              style: AppCyberTheme.dataTextStyle(
                size: 11.2,
                weight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      );
    }

    return _PanelShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  state?.displayName ?? 'Không thấy máy tính',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              _StatusBadge(label: badge),
            ],
          ),
          const SizedBox(height: 10),
          Text(state?.status ?? 'Đang chờ tín hiệu'),
          const SizedBox(height: 8),
          Text('${state?.projects.length ?? 0} projects available'),
          _BuildStampLine(
            stamp: state?.buildStamp,
            online: state?.online == true,
          ),
        ],
      ),
    );
  }
}

/// Release finished / failed notifications, each with its own sound and buzz.
class _ReleasePushPanel extends StatelessWidget {
  const _ReleasePushPanel({
    required this.enabled,
    required this.busy,
    required this.status,
    required this.onChanged,
    required this.onTest,
    required this.onSettings,
  });

  final bool enabled;
  final bool busy;
  final String status;
  final ValueChanged<bool> onChanged;
  final ValueChanged<ReleasePushOutcome> onTest;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return _PanelShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionTitle(
            icon: Icons.notifications_active_outlined,
            title: 'Thông báo release',
          ),
          // Its own Material: the panel's coloured box would hide the ink.
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              key: const Key('release-push-switch'),
              value: enabled,
              onChanged: busy ? null : onChanged,
              contentPadding: EdgeInsets.zero,
              title: const Text('Báo khi release xong hoặc lỗi'),
              subtitle: const Text(
                'Chuông "ting ting" khi xong, ba tiếng chuông rơi xuống và '
                'rung dài khi lỗi. Nhận cả khi app đang đóng.',
              ),
            ),
          ),
          _StatusText(status),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => onTest(ReleasePushOutcome.succeeded),
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Thử: xong'),
              ),
              OutlinedButton.icon(
                onPressed: () => onTest(ReleasePushOutcome.failed),
                icon: const Icon(Icons.error_outline),
                label: const Text('Thử: lỗi'),
              ),
              TextButton.icon(
                onPressed: onSettings,
                icon: const Icon(Icons.tune),
                label: const Text('Âm thanh & rung'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Shows which desktop build is answering.
///
/// A desktop running an older copy behaves like a broken feature: the phone
/// asks for something the build does not have, nothing happens, and there is
/// nothing on screen to suggest why. Naming the build makes that visible.
class _BuildStampLine extends StatelessWidget {
  const _BuildStampLine({required this.stamp, required this.online});

  final DateTime? stamp;
  final bool online;

  @override
  Widget build(BuildContext context) {
    final value = stamp;

    // A build too old to report its own date is exactly the case this line
    // exists for, so staying silent here defeated the purpose: the indicator
    // disappeared precisely when the desktop was stale.
    if (value == null) {
      if (!online) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          'Không rõ bản build — máy tính đang chạy bản cũ chưa gửi thông tin '
          'này. Build lại rồi mở đúng bản mới.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.error,
          ),
        ),
      );
    }

    final age = DateTime.now().difference(value);
    final stale = age.inDays >= 1;
    final day = '${value.day}/${value.month}';
    final time =
        '${value.hour.toString().padLeft(2, '0')}:'
        '${value.minute.toString().padLeft(2, '0')}';

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        stale
            ? 'Máy đang chạy bản build $day $time — đã ${age.inDays} ngày. '
                  'Cài lại bản mới nếu bạn vừa build.'
            : 'Bản build $day $time',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: stale ? Theme.of(context).colorScheme.error : null,
        ),
      ),
    );
  }
}

class _ShellPanel extends StatelessWidget {
  const _ShellPanel({
    required this.project,
    required this.cwdController,
    required this.shellController,
    required this.onRun,
  });

  final RemoteProjectSummary? project;
  final TextEditingController cwdController;
  final TextEditingController shellController;
  final VoidCallback? onRun;

  @override
  Widget build(BuildContext context) {
    return _PanelShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionTitle(icon: Icons.terminal_outlined, title: 'Shell'),
          const SizedBox(height: 10),
          TextField(
            controller: cwdController,
            decoration: const InputDecoration(
              labelText: 'Thư mục làm việc',
              prefixIcon: Icon(Icons.folder_outlined),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: shellController,
            minLines: 2,
            maxLines: 5,
            decoration: InputDecoration(
              labelText: project == null ? 'Lệnh' : 'Lệnh cho ${project!.name}',
              prefixIcon: const Icon(Icons.code_outlined),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: onRun,
              icon: const Icon(Icons.play_arrow_outlined),
              label: const Text('Chạy shell'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProjectActionsPanel extends StatelessWidget {
  const _ProjectActionsPanel({
    required this.projects,
    required this.selectedProjectPath,
    required this.onSelected,
    required this.onRunScript,
    required this.onRunLane,
  });

  final List<RemoteProjectSummary> projects;
  final String? selectedProjectPath;
  final ValueChanged<String> onSelected;
  final void Function(RemoteProjectSummary project, RemoteScriptSummary script)?
  onRunScript;
  final void Function(RemoteProjectSummary project, RemoteFastlaneSummary lane)?
  onRunLane;

  @override
  Widget build(BuildContext context) {
    final project = projects.isEmpty
        ? null
        : projects.firstWhere(
            (entry) => entry.path == selectedProjectPath,
            orElse: () => projects.first,
          );

    return _PanelShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionTitle(icon: Icons.account_tree_outlined, title: 'Thao tác'),
          const SizedBox(height: 10),
          if (projects.isEmpty)
            const Text('Máy tính chưa gửi về dự án nào.')
          else ...[
            DropdownButtonFormField<String>(
              initialValue: project?.path,
              items: projects
                  .map(
                    (project) => DropdownMenuItem(
                      value: project.path,
                      child: Text(project.name),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value != null) onSelected(value);
              },
              decoration: const InputDecoration(
                labelText: 'Dự án',
                prefixIcon: Icon(Icons.folder_open_outlined),
              ),
            ),
            const SizedBox(height: 12),
            ...project!.scripts.map(
              (script) => _ActionTile(
                icon: Icons.play_circle_outline,
                title: script.label,
                subtitle: script.fileName,
                onTap: onRunScript == null
                    ? null
                    : () => onRunScript!(project, script),
              ),
            ),
            ...project.fastlaneLanes.map(
              (lane) => _ActionTile(
                icon: Icons.alt_route_outlined,
                title: lane.label,
                subtitle: lane.command,
                onTap: onRunLane == null
                    ? null
                    : () => onRunLane!(project, lane),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CommandPanel extends StatelessWidget {
  const _CommandPanel({
    required this.command,
    required this.desktopState,
    required this.stdinController,
    required this.onSendInput,
    required this.onStop,
    required this.onYes,
    required this.onNo,
  });

  final RemoteCommand? command;
  final RemoteDesktopState? desktopState;
  final TextEditingController stdinController;
  final VoidCallback? onSendInput;
  final VoidCallback? onStop;
  final VoidCallback? onYes;
  final VoidCallback? onNo;

  @override
  Widget build(BuildContext context) {
    final lines = command?.logLines.isNotEmpty == true
        ? command!.logLines
        : desktopState?.logLines ?? const <String>[];
    final prompt = command?.yesNoPrompt ?? desktopState?.yesNoPrompt;

    return _PanelShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: _SectionTitle(
                  icon: Icons.receipt_long_outlined,
                  title: 'Chạy',
                ),
              ),
              if (command != null) _StatusBadge(label: command!.status),
            ],
          ),
          if (prompt != null) ...[
            const SizedBox(height: 10),
            Text(prompt),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onNo,
                    icon: const Icon(Icons.close_outlined),
                    label: const Text('Không'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onYes,
                    icon: const Icon(Icons.check_outlined),
                    label: const Text('Có'),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: stdinController,
                  enabled: onSendInput != null,
                  decoration: const InputDecoration(
                    labelText: 'Gửi cho script',
                    prefixIcon: Icon(Icons.keyboard_outlined),
                  ),
                  onSubmitted: (_) => onSendInput?.call(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Gửi',
                onPressed: onSendInput,
                icon: const Icon(Icons.send_outlined),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Dừng',
                onPressed: onStop,
                icon: const Icon(Icons.stop_circle_outlined),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 180, maxHeight: 360),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                lines.isEmpty ? 'Chưa có output' : lines.join('\n'),
                style: AppCyberTheme.dataTextStyle(size: 11.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: IconButton.filledTonal(
        onPressed: onTap,
        icon: const Icon(Icons.play_arrow_outlined),
      ),
    );
  }
}

class _PanelShell extends StatelessWidget {
  const _PanelShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    if (palette.isProBasic) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.line, width: 1)),
        ),
        child: child,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: Padding(padding: const EdgeInsets.all(14), child: child),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    if (palette.isProBasic) {
      return Text(
        title,
        style: AppCyberTheme.uiTextStyle(
          size: 12,
          weight: FontWeight.w700,
          color: palette.textMuted,
        ),
      );
    }
    return Row(
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: 8),
        Text(title, style: Theme.of(context).textTheme.titleMedium),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        child: Text(label, style: Theme.of(context).textTheme.labelSmall),
      ),
    );
  }
}

class _StatusText extends StatelessWidget {
  const _StatusText(this.value);

  final String value;

  @override
  Widget build(BuildContext context) {
    if (value.isEmpty) return const SizedBox.shrink();
    return Text(value, style: Theme.of(context).textTheme.bodySmall);
  }
}
