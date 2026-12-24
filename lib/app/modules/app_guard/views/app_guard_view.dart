import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:amc_app_guard/amc_app_guard.dart';
import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/app_background_service.dart';
import '../../shared/module_widgets.dart';
import '../models/app_guard_models.dart';
import '../services/app_guard_password.dart';
import '../services/app_guard_remote_bridge.dart';
import '../services/app_guard_service.dart';
import 'app_guard_remote_sections.dart';

/// Opens App Guard inside the desktop workspace host (or pushes a route in
/// standalone/test contexts).
Future<void> showAppGuard(BuildContext context, {AppGuardService? service}) {
  if (service == null && Get.isRegistered<AppShellController>()) {
    Get.find<AppShellController>().openTool('appGuard');
    return Future.value();
  }
  return Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => AppGuardView(service: service)),
  );
}

/// Asked before AMC quits while App Guard is on: quitting stops the guard,
/// so it takes the same password as turning it off.
Future<bool> confirmAppGuardQuit() async {
  final service = AppGuardService.current;
  // With the service installed, quitting AMC does not stop the lock.
  if (service == null || !service.active || service.serviceMode) return true;
  final context = Get.key.currentContext;
  if (context == null) return true;
  try {
    await AppBackgroundService.shared.restore();
  } catch (_) {}
  if (!context.mounted) return true;
  return await showAppGuardPasswordDialog(
        context,
        service: service,
        title: 'Thoát AMC?',
        message:
            'Khoá ứng dụng đang bật. Thoát AMC sẽ ngừng khoá cho tới khi AMC '
            'chạy lại. Nhập mật khẩu để thoát.',
        confirmLabel: 'Thoát AMC',
      ) ==
      true;
}

/// Asks for the App Guard password. Returns true once it was right, or,
/// with [action], once [action] ran with it without throwing.
Future<bool?> showAppGuardPasswordDialog(
  BuildContext context, {
  required AppGuardService service,
  required String title,
  required String message,
  String confirmLabel = 'Xác nhận',
  Future<void> Function(String password)? action,
}) => showDialog<bool>(
  context: context,
  barrierDismissible: action == null,
  builder: (_) => _PasswordDialog(
    service: service,
    title: title,
    message: message,
    confirmLabel: confirmLabel,
    action: action,
  ),
);

class AppGuardView extends StatefulWidget {
  const AppGuardView({
    super.key,
    this.service,
    this.bridge,
    this.embedded = false,
  });

  /// Injected by the tests; left null the page uses the app-wide service.
  final AppGuardService? service;

  /// The relay side (Phase 2C); left null the page uses the app-wide one.
  final AppGuardRemoteBridge? bridge;

  /// True when hosted directly inside the desktop workspace frame.
  final bool embedded;

  @override
  State<AppGuardView> createState() => _AppGuardViewState();
}

class _AppGuardViewState extends State<AppGuardView> {
  AppGuardService? get _service => widget.service ?? AppGuardService.current;

  /// Opening the page takes the password once; the page stays open until it
  /// is left.
  bool _unlocked = false;
  bool _resetting = false;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    // With the service installed, the page shows what the service sees: it
    // asks again every two seconds while open, and never otherwise.
    _refresh = Timer.periodic(const Duration(seconds: 2), (_) {
      final service = _service;
      if (service != null && service.serviceMode) unawaited(service.refresh());
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final service = _service;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        title: Text(tr('tools.app_guard_title')),
        actions: [
          if (service != null && service.hasPassword && _unlocked)
            IconButton(
              tooltip: 'Khoá trang này',
              icon: const Icon(Icons.lock_outline),
              onPressed: () => setState(() => _unlocked = false),
            ),
        ],
      ),
      body: service == null || !service.supported
          ? const _Centered(
              child: NoticeBox(
                text: 'Khoá ứng dụng chỉ chạy trên Windows và macOS.',
                tone: NoticeTone.warning,
              ),
            )
          : ListenableBuilder(
              listenable: service,
              builder: (context, _) {
                if (!service.ready) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (!service.hasPassword || _resetting) {
                  return _Centered(
                    child: _PasswordSetup(
                      service: service,
                      resetting: _resetting,
                      onDone: () => setState(() {
                        _resetting = false;
                        _unlocked = true;
                      }),
                      onCancel: _resetting
                          ? () => setState(() => _resetting = false)
                          : null,
                    ),
                  );
                }
                if (!_unlocked) {
                  return _Centered(
                    child: _UnlockPane(
                      service: service,
                      onUnlocked: () => setState(() => _unlocked = true),
                      onReset: () => setState(() => _resetting = true),
                    ),
                  );
                }
                return _ManagePane(
                  service: service,
                  bridge: widget.bridge ?? AppGuardRemoteBridge.current,
                );
              },
            ),
    );
  }
}

class _Centered extends StatelessWidget {
  const _Centered({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: child,
      ),
    ),
  );
}

class _PasswordSetup extends StatefulWidget {
  const _PasswordSetup({
    required this.service,
    required this.resetting,
    required this.onDone,
    this.onCancel,
  });

  final AppGuardService service;
  final bool resetting;
  final VoidCallback onDone;
  final VoidCallback? onCancel;

  @override
  State<_PasswordSetup> createState() => _PasswordSetupState();
}

class _PasswordSetupState extends State<_PasswordSetup> {
  final _first = TextEditingController();
  final _second = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_first.text != _second.text) {
      setState(() => _error = 'Hai lần nhập không khớp.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.setPassword(_first.text);
      widget.onDone();
    } on AppGuardException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ModuleCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            Icons.lock_person_outlined,
            size: 40,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text(
            widget.resetting
                ? trBi('Đặt mật khẩu mới', 'Set new password')
                : trBi(
                    'Tạo mật khẩu khoá ứng dụng',
                    'Create App Guard password',
                  ),
            style: theme.textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            trBi(
              'Dùng để mở ứng dụng đã khoá và thoát AMC khi đang bật bảo vệ (lưu băm Argon2id).',
              'Used to unlock guarded apps and quit AMC while protection is active (Argon2id hashed).',
            ),
            style: theme.textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          TextField(
            key: const Key('app-guard-new-password'),
            controller: _first,
            obscureText: true,
            autofocus: true,
            decoration: InputDecoration(
              labelText:
                  'Mật khẩu (ít nhất ${AppGuardPasswordHasher.minLength} ký tự)',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('app-guard-confirm-password'),
            controller: _second,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Nhập lại'),
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              if (widget.onCancel != null)
                TextButton(
                  onPressed: widget.onCancel,
                  child: const Text('Huỷ'),
                ),
              const Spacer(),
              FilledButton(
                key: const Key('app-guard-save-password'),
                onPressed: _busy ? null : _save,
                child: _busy
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Lưu mật khẩu'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _UnlockPane extends StatefulWidget {
  const _UnlockPane({
    required this.service,
    required this.onUnlocked,
    required this.onReset,
  });

  final AppGuardService service;
  final VoidCallback onUnlocked;
  final VoidCallback onReset;

  @override
  State<_UnlockPane> createState() => _UnlockPaneState();
}

class _UnlockPaneState extends State<_UnlockPane> {
  final _password = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_password.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final check = await widget.service.checkPassword(_password.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (check.ok) {
      widget.onUnlocked();
    } else {
      _password.clear();
      setState(() => _error = check.error);
    }
  }

  Future<void> _forgot() async {
    final service = widget.service;
    if (!await service.systemAuthAvailable()) {
      setState(
        () => _error = Platform.isMacOS
            ? 'Máy chưa bật Touch ID hoặc mật khẩu đăng nhập cho ứng dụng.'
            : 'Windows Hello (PIN, vân tay hoặc khuôn mặt) chưa được thiết lập.',
      );
      return;
    }
    if (!await service.confirmSystemOwner()) {
      if (mounted) {
        setState(() => _error = 'Xác thực chủ máy không thành công.');
      }
      return;
    }
    if (service.serviceMode) {
      // The service holds the password: an administrator clears it there
      // (UAC), which also switches the guard off until a new one is set.
      setState(() => _busy = true);
      try {
        await service.resetServicePassword();
      } on AppGuardException catch (e) {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = e.message;
          });
        }
        return;
      }
      if (!mounted) return;
      setState(() => _busy = false);
    }
    widget.onReset();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final locked = widget.service.lockedUntil != null;
    return ModuleCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.lock_outline, size: 40, color: theme.colorScheme.primary),
          const SizedBox(height: 12),
          Text(
            'Nhập mật khẩu khoá ứng dụng',
            style: theme.textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          TextField(
            key: const Key('app-guard-unlock-password'),
            controller: _password,
            obscureText: true,
            autofocus: true,
            enabled: !_busy && !locked,
            decoration: const InputDecoration(labelText: 'Mật khẩu'),
            onSubmitted: (_) => _unlock(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Flexible so a narrow window wraps this text instead of
              // pushing the unlock button out of the card.
              Flexible(
                child: TextButton(
                  onPressed: _busy ? null : _forgot,
                  child: Text(
                    Platform.isMacOS
                        ? 'Quên mật khẩu? Dùng Touch ID'
                        : 'Quên mật khẩu? Dùng Windows Hello',
                    softWrap: true,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                key: const Key('app-guard-unlock'),
                onPressed: _busy || locked ? null : _unlock,
                child: const Text('Mở'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ManagePane extends StatelessWidget {
  const _ManagePane({required this.service, this.bridge});

  final AppGuardService service;
  final AppGuardRemoteBridge? bridge;

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } on AppGuardException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _add(BuildContext context) async {
    final app = await showDialog<AppDescriptor>(
      context: context,
      builder: (_) => _AppPickerDialog(service: service),
    );
    if (app == null || !context.mounted) return;
    await _run(context, () async {
      await service.addApp(app);
    });
  }

  Future<void> _changePassword(BuildContext context) async {
    final ok = await showAppGuardPasswordDialog(
      context,
      service: service,
      title: 'Đổi mật khẩu',
      message: 'Nhập mật khẩu hiện tại trước.',
    );
    if (ok != true || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: _PasswordSetup(
            service: service,
            resetting: true,
            onDone: () => Navigator.of(dialogContext).pop(),
            onCancel: () => Navigator.of(dialogContext).pop(),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final apps = service.apps;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        ModuleCard(
          child: Row(
            children: [
              Icon(
                service.enabled ? Icons.shield : Icons.shield_outlined,
                color: service.enabled
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                size: 32,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      service.enabled ? 'Đang khoá' : 'Đang tắt',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      service.enabled
                          ? 'Mở một ứng dụng trong danh sách sẽ bị đóng băng '
                                'tới khi nhập đúng mật khẩu. Đã mở thì giữ tới '
                                'khi đóng hẳn ứng dụng.'
                          : 'Bật để bắt đầu khoá các ứng dụng bên dưới.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Switch(
                key: const Key('app-guard-enabled'),
                value: service.enabled,
                onChanged: (value) =>
                    _run(context, () => service.setEnabled(value)),
              ),
            ],
          ),
        ),
        if (service.serviceWarning != null) ...[
          const SizedBox(height: 12),
          NoticeBox(text: service.serviceWarning!, tone: NoticeTone.warning),
        ],
        if (service.lastError != null) ...[
          const SizedBox(height: 12),
          NoticeBox(text: service.lastError!, tone: NoticeTone.danger),
        ],
        if (service.enabled && service.autoStartWarning != null) ...[
          const SizedBox(height: 12),
          NoticeBox(
            text:
                'Chưa bật được khởi động cùng máy: ${service.autoStartWarning}. '
                'Sau khi khởi động lại máy, khoá chỉ chạy khi bạn mở AMC.',
            tone: NoticeTone.warning,
          ),
        ],
        for (final miss in service.unprotected.take(3)) ...[
          const SizedBox(height: 12),
          NoticeBox(
            text:
                '${service.appById(miss.ruleId)?.name ?? miss.path} vừa mở nhưng '
                'không khoá được${miss.reason == 'access_denied' ? ' vì nó chạy quyền quản trị (Run as administrator)' : ''}.',
            tone: NoticeTone.warning,
          ),
        ],
        const SizedBox(height: 20),
        SectionLabel(
          'Ứng dụng bị khoá (${apps.length})',
          action: FilledButton.tonalIcon(
            key: const Key('app-guard-add'),
            onPressed: () => _add(context),
            icon: const Icon(Icons.add),
            label: const Text('Thêm ứng dụng'),
          ),
        ),
        const SizedBox(height: 10),
        if (apps.isEmpty)
          const NoticeBox(
            text: 'Chưa có ứng dụng nào. Bấm "Thêm ứng dụng" để chọn.',
          )
        else
          ModuleCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final app in apps)
                  ListTile(
                    leading: _AppIcon(bytes: app.icon),
                    title: Text(app.name),
                    subtitle: Text(
                      [
                        if (service.unlockedRules.contains(app.id))
                          'Đang mở khoá',
                        if (service.pending.any((h) => h.ruleId == app.id))
                          'Đang chờ mật khẩu',
                        app.path,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Switch(
                          value: app.enabled,
                          onChanged: (value) => _run(
                            context,
                            () => service.setAppEnabled(app.id, value),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Bỏ khoá ứng dụng này',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () =>
                              _run(context, () => service.removeApp(app.id)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 20),
        const SectionLabel('Khoá chặt hơn'),
        const SizedBox(height: 10),
        ModuleCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              SwitchListTile(
                key: const Key('app-guard-relock-on-lock'),
                title: const Text('Khoá lại khi khoá màn hình'),
                subtitle: const Text(
                  'Ứng dụng đang mở bị đóng băng lại và hỏi mật khẩu sau khi mở '
                  'khoá máy. Không tự đóng ứng dụng.',
                ),
                value: service.config.relockOnScreenLock,
                onChanged: (value) =>
                    _run(context, () => service.setRelockOnScreenLock(value)),
              ),
              ListTile(
                title: const Text('Mỗi lần mở khoá kéo dài tối đa'),
                subtitle: const Text(
                  'Hết giờ, ứng dụng bị đóng băng lại và hỏi mật khẩu.',
                ),
                trailing: DropdownButton<int>(
                  key: const Key('app-guard-unlock-limit'),
                  value: service.config.maxUnlockMinutes,
                  onChanged: (value) {
                    if (value != null) {
                      _run(context, () => service.setMaxUnlockMinutes(value));
                    }
                  },
                  items: [
                    for (final minutes in AppGuardConfig.unlockLimits)
                      DropdownMenuItem(
                        value: minutes,
                        child: Text(
                          minutes == 0 ? 'Tới khi đóng app' : '$minutes phút',
                        ),
                      ),
                  ],
                ),
              ),
              if (service.uacSupported) _UacSetting(service: service),
              if (service.serviceSupported) _ServiceSetting(service: service),
              ListTile(
                title: const Text('Khoá mọi trình duyệt'),
                subtitle: const Text(
                  'Khoá Chrome mà để Edge hay Firefox mở thì không khoá được gì.',
                ),
                trailing: OutlinedButton(
                  key: const Key('app-guard-lock-browsers'),
                  onPressed: () => _run(context, () async {
                    final added = await service.lockAllBrowsers();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            added == 0
                                ? 'Không có trình duyệt nào mới để khoá.'
                                : 'Đã khoá thêm $added trình duyệt.',
                          ),
                        ),
                      );
                    }
                  }),
                  child: const Text('Khoá tất cả'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const SectionLabel('Mật khẩu'),
        const SizedBox(height: 10),
        ModuleCard(
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Sai 5 lần liên tiếp sẽ phải chờ 30 giây, sau đó thời gian '
                  'chờ tăng dần tới 15 phút.',
                ),
              ),
              OutlinedButton(
                onPressed: () => _changePassword(context),
                child: const Text('Đổi mật khẩu'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        AppGuardPhonesSection(service: service, bridge: bridge),
        const SizedBox(height: 20),
        AppGuardLogSection(service: service),
        const SizedBox(height: 20),
        NoticeBox(
          text: Platform.isMacOS
              ? 'Khoá này chặn người dùng phổ thông. Người biết dùng Activity '
                    'Monitor vẫn có thể tắt AMC; tài khoản quản trị luôn vượt qua được.'
              : service.serviceMode
              ? 'Khoá chạy trong dịch vụ Windows (quyền SYSTEM): tắt AMC, sửa cài '
                    'đặt hay chạy ứng dụng bằng quyền quản trị đều không mở được. '
                    'Tài khoản quản trị vẫn gỡ được dịch vụ, nên hãy bật "Bắt '
                    'Windows hỏi mật khẩu" ở trên.'
              : 'Khoá này chặn người dùng phổ thông. Người biết dùng Task Manager '
                    'vẫn có thể tắt AMC; tài khoản quản trị luôn vượt qua được. '
                    'Ứng dụng chạy quyền quản trị không khoá được.',
          icon: Icons.info_outline,
        ),
      ],
    );
  }
}

/// The App Guard service (Windows): install it to move the lock into a
/// SYSTEM service, or remove it to go back to AMC guarding in-process.
class _ServiceSetting extends StatefulWidget {
  const _ServiceSetting({required this.service});
  final AppGuardService service;

  @override
  State<_ServiceSetting> createState() => _ServiceSettingState();
}

class _ServiceSettingState extends State<_ServiceSetting> {
  bool _busy = false;

  Future<void> _install() async {
    final service = widget.service;
    setState(() => _busy = true);
    final done = await showAppGuardPasswordDialog(
      context,
      service: service,
      title: 'Cài dịch vụ bảo vệ',
      message:
          'Windows sẽ hỏi quyền quản trị. Dịch vụ giữ mật khẩu này và tự kiểm '
          'tra nó; từ đó tắt AMC cũng không mở được ứng dụng bị khoá.',
      confirmLabel: 'Cài',
      action: service.installService,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (done == true) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Đã cài dịch vụ bảo vệ.')));
    }
  }

  Future<void> _uninstall() async {
    final service = widget.service;
    setState(() => _busy = true);
    final done = await showAppGuardPasswordDialog(
      context,
      service: service,
      title: 'Gỡ dịch vụ bảo vệ?',
      message:
          'Sau khi gỡ, AMC tự khoá trong lúc nó chạy, như trước. Windows sẽ hỏi '
          'quyền quản trị.',
      confirmLabel: 'Gỡ dịch vụ',
      action: (password) async {
        final check = await service.checkPassword(password);
        if (!check.ok) throw AppGuardException(check.error ?? 'Sai mật khẩu.');
        await service.uninstallService();
      },
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (done == true) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Đã gỡ dịch vụ bảo vệ.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    final status = service.serviceStatus;
    final on = service.serviceMode;
    return ListTile(
      key: const Key('app-guard-service'),
      title: Text(on ? 'Dịch vụ bảo vệ đang chạy' : 'Dịch vụ bảo vệ (SYSTEM)'),
      subtitle: Text(
        on
            ? status?.mode == 'console'
                  ? 'Bản chạy thử trong console (không phải dịch vụ đã cài).'
                  : 'Khoá do Windows giữ, kể cả khi AMC đã tắt.'
                        '${status != null && !status.etw ? ' Đang dò tiến trình mỗi 150 ms.' : ''}'
            : 'Chuyển khoá vào một dịch vụ Windows: tắt AMC, sửa file cài đặt '
                  'hay "Run as administrator" không còn mở được ứng dụng bị khoá. '
                  'Nên thử trên máy ảo trước.',
      ),
      trailing: on
          ? OutlinedButton(
              key: const Key('app-guard-service-uninstall'),
              onPressed: _busy ? null : _uninstall,
              child: const Text('Gỡ dịch vụ'),
            )
          : FilledButton.tonal(
              key: const Key('app-guard-service-install'),
              onPressed: _busy ? null : _install,
              child: const Text('Cài dịch vụ bảo vệ'),
            ),
    );
  }
}

/// Whether Windows asks for its password before giving out administrator
/// rights. Read from the registry; changed through one UAC prompt.
class _UacSetting extends StatefulWidget {
  const _UacSetting({required this.service});
  final AppGuardService service;

  @override
  State<_UacSetting> createState() => _UacSettingState();
}

class _UacSettingState extends State<_UacSetting> {
  bool? _required;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final value = await widget.service.uacRequiresPassword();
    if (mounted) setState(() => _required = value);
  }

  Future<void> _set(bool value) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.setUacRequiresPassword(value);
    } on AppGuardException catch (e) {
      _error = e.message;
    }
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      key: const Key('app-guard-uac'),
      title: const Text('Bắt Windows hỏi mật khẩu khi cần quyền quản trị'),
      subtitle: Text(
        _error ??
            'Mặc định Windows chỉ hỏi "Yes/No", nên ai đang ngồi máy cũng có '
                'quyền quản trị để tắt khoá. Bật để phải nhập mật khẩu Windows.',
        style: _error == null
            ? null
            : TextStyle(color: Theme.of(context).colorScheme.error),
      ),
      value: _required ?? false,
      onChanged: _required == null || _busy ? null : _set,
    );
  }
}

class _AppIcon extends StatelessWidget {
  const _AppIcon({required this.bytes});
  final List<int>? bytes;

  @override
  Widget build(BuildContext context) {
    final data = bytes;
    return SizedBox.square(
      dimension: 32,
      child: data == null
          ? const Icon(Icons.apps_outlined)
          : Image.memory(
              data is Uint8List ? data : Uint8List.fromList(data),
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const Icon(Icons.apps_outlined),
            ),
    );
  }
}

class _AppPickerDialog extends StatefulWidget {
  const _AppPickerDialog({required this.service});
  final AppGuardService service;

  @override
  State<_AppPickerDialog> createState() => _AppPickerDialogState();
}

class _AppPickerDialogState extends State<_AppPickerDialog> {
  late final Future<List<AppDescriptor>> _installed = widget.service
      .installedApps();
  late final Future<List<AppDescriptor>> _running = widget.service
      .runningApps();
  final _query = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _pick(AppDescriptor app) {
    final refused = AppGuardService.refusal(app);
    if (refused != null) {
      setState(() => _error = refused);
      return;
    }
    Navigator.of(context).pop(app);
  }

  Future<void> _browse() async {
    final file = await openFile(
      acceptedTypeGroups: [
        Platform.isMacOS
            ? const XTypeGroup(
                label: 'Ứng dụng',
                uniformTypeIdentifiers: ['com.apple.application-bundle'],
              )
            : const XTypeGroup(label: 'Ứng dụng', extensions: ['exe']),
      ],
      initialDirectory: Platform.isMacOS ? '/Applications' : null,
    );
    if (file == null) return;
    final app = await widget.service.describe(file.path);
    if (!mounted) return;
    if (app == null) {
      setState(() => _error = 'Không đọc được ứng dụng này.');
      return;
    }
    _pick(app);
  }

  Widget _list(Future<List<AppDescriptor>> source) {
    return FutureBuilder<List<AppDescriptor>>(
      future: source,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Text('Không đọc được danh sách: ${snapshot.error}'),
          );
        }
        final all = snapshot.data;
        if (all == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final query = _query.text.trim().toLowerCase();
        final locked = widget.service.apps;
        final apps =
            all
                .where(
                  (a) =>
                      query.isEmpty ||
                      a.name.toLowerCase().contains(query) ||
                      a.path.toLowerCase().contains(query),
                )
                .toList()
              ..sort(
                (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
              );
        if (apps.isEmpty) {
          return const Center(child: Text('Không có ứng dụng phù hợp.'));
        }
        return ListView.builder(
          itemCount: apps.length,
          itemBuilder: (context, index) {
            final app = apps[index];
            final already = locked.any((g) => g.sameAppAs(app));
            return ListTile(
              dense: true,
              leading: _AppIcon(bytes: app.icon),
              title: Text(app.name),
              subtitle: Text(
                app.path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: already ? const Text('Đã khoá') : null,
              enabled: !already,
              onTap: () => _pick(app),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 620),
        child: DefaultTabController(
          length: 2,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Chọn ứng dụng cần khoá',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _query,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Tìm theo tên',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const TabBar(
                  tabs: [
                    Tab(text: 'Đã cài'),
                    Tab(text: 'Đang chạy'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [_list(_installed), _list(_running)],
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _browse,
                      icon: const Icon(Icons.folder_open_outlined),
                      label: Text(
                        Platform.isMacOS
                            ? 'Chọn file .app…'
                            : 'Chọn file .exe…',
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Đóng'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({
    required this.service,
    required this.title,
    required this.message,
    required this.confirmLabel,
    this.action,
  });

  final AppGuardService service;
  final String title;
  final String message;
  final String confirmLabel;
  final Future<void> Function(String password)? action;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_password.text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final action = widget.action;
    if (action != null) {
      try {
        await action(_password.text);
      } on AppGuardException catch (e) {
        if (!mounted) return;
        _password.clear();
        setState(() {
          _busy = false;
          _error = e.message;
        });
        return;
      }
      if (mounted) Navigator.of(context).pop(true);
      return;
    }
    final check = await widget.service.checkPassword(_password.text);
    if (!mounted) return;
    if (check.ok) {
      Navigator.of(context).pop(true);
      return;
    }
    _password.clear();
    setState(() {
      _busy = false;
      _error = check.error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: const Icon(Icons.lock_outline),
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.message),
          const SizedBox(height: 14),
          TextField(
            key: const Key('app-guard-dialog-password'),
            controller: _password,
            obscureText: true,
            autofocus: true,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Mật khẩu khoá ứng dụng',
            ),
            onSubmitted: (_) => _confirm(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          key: const Key('app-guard-dialog-confirm'),
          onPressed: _busy ? null : _confirm,
          child: _busy && widget.action != null
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
