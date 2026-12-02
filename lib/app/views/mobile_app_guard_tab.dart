part of 'mobile_control_view.dart';

/// Asks the phone's own lock before an App Guard answer goes out.
typedef AppGuardConfirm = Future<bool> Function(AppLockReason reason);

/// The phone's App Guard tab (Phase 2C): turning it on for this phone, the
/// safety code to compare with the desktop, the frozen apps waiting on the
/// desktop with Open / Close, and the recent access log.
///
/// Opening an app asks for the phone's biometrics or screen lock every time,
/// whatever the app-lock settings say: the answer stands in for the App Guard
/// password. Closing one follows the app-lock setting for sensitive actions.
class MobileAppGuardTab extends StatefulWidget {
  const MobileAppGuardTab({
    super.key,
    required this.remote,
    this.phone,
    this.confirm,
  });

  final RemoteControlService remote;
  final AppGuardPhoneService? phone;
  final AppGuardConfirm? confirm;

  @override
  State<MobileAppGuardTab> createState() => _MobileAppGuardTabState();
}

class _MobileAppGuardTabState extends State<MobileAppGuardTab> {
  late final AppGuardPhoneService _phone =
      widget.phone ?? AppGuardPhoneService(remote: widget.remote);
  AppGuardPhoneView? _view;
  Worker? _worker;
  int _generation = 0;
  bool _busy = false;
  bool _push = true;
  int? _answering;
  String _status = '';

  /// A snapshot this old means the desktop stopped reporting.
  static const _staleAfter = Duration(seconds: 45);

  @override
  void initState() {
    super.initState();
    _worker = ever(widget.remote.desktopState, (_) => unawaited(_reload()));
    unawaited(_reload());
  }

  @override
  void dispose() {
    _worker?.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final generation = ++_generation;
    final view = await _phone.read(widget.remote.desktopState.value);
    if (!mounted || generation != _generation) return;
    setState(() => _view = view);
  }

  Future<void> _refresh() async {
    try {
      await widget.remote.refreshMobileDesktopState();
    } catch (error) {
      if (mounted) setState(() => _status = error.toString());
    }
    await _reload();
  }

  Future<bool> _confirm(AppLockReason reason) async {
    final confirm = widget.confirm;
    if (confirm != null) return confirm(reason);
    if (!Get.isRegistered<AppLockService>()) {
      // Opening a locked app without proving who holds the phone is the one
      // thing this tab must never do.
      return reason != AppLockReason.appGuardApprove;
    }
    final lock = Get.find<AppLockService>();
    return reason == AppLockReason.appGuardApprove
        ? lock.confirmUnconditionally(reason)
        : lock.confirmSensitiveAction(reason);
  }

  Future<void> _work(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _status = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _reload();
  }

  Future<void> _enable() => _work(() async {
    await _phone.enable(push: _push);
    _status = await _phone.pushEnabled()
        ? 'Đã bật. Điện thoại sẽ rung khi có cảnh báo.'
        : 'Đã bật, nhưng chưa nhận thông báo đẩy (chưa được phép hoặc bản '
              'app chưa có Firebase). Mở app để xem.';
    await widget.remote.refreshMobileDesktopState();
  });

  Future<void> _disable() => _work(() async {
    await _phone.disable();
    _status =
        'Đã tắt trên điện thoại này. Trên máy tính, gỡ điện thoại khỏi '
        'trang Khoá ứng dụng để nó thôi tin khoá cũ.';
  });

  Future<void> _confirmDesktop(String desktopId, String desktopKey) =>
      _work(() async {
        await _phone.confirmDesktop(desktopId, desktopKey);
        _status = 'Đã xác nhận máy tính.';
      });

  Future<void> _answer(
    AppGuardPhoneReady ready,
    AppGuardHoldOffer hold,
    AppGuardDecisionKind decision,
  ) async {
    final approve = decision == AppGuardDecisionKind.approve;
    final app = hold.app.isEmpty ? 'ứng dụng' : hold.app;
    if (!await _confirm(
      approve ? AppLockReason.appGuardApprove : AppLockReason.appGuardDeny,
    )) {
      if (!mounted) return;
      setState(
        () => _status = approve
            ? 'Chưa xác thực nên chưa mở khoá. Điện thoại cần có vân tay, '
                  'khuôn mặt hoặc khoá màn hình để mở khoá từ xa.'
            : 'Chưa xác thực nên chưa gửi lệnh.',
      );
      return;
    }
    setState(() {
      _answering = hold.holdId;
      _status = approve ? 'Đang mở khoá $app…' : 'Đang đóng $app…';
    });
    try {
      await _phone.decide(
        desktopId: ready.desktopId,
        hold: hold,
        decision: decision,
        receivedAt: ready.receivedAt,
      );
      _status = approve
          ? 'Đã mở khoá $app trên máy tính.'
          : 'Đã đóng $app trên máy tính.';
      await widget.remote.refreshMobileDesktopState();
    } catch (error) {
      _status = error.toString();
    } finally {
      if (mounted) setState(() => _answering = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (view == null)
            const _PanelShell(child: LinearProgressIndicator())
          else
            ..._sections(context, view),
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              _status,
              key: const Key('app-guard-status'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _sections(BuildContext context, AppGuardPhoneView view) {
    switch (view) {
      case AppGuardPhoneOff():
        return [_offPanel(context)];
      case AppGuardPhoneNoDesktop():
        return [
          const _PanelShell(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SectionTitle(
                  icon: Icons.lock_clock_outlined,
                  title: 'Khoá ứng dụng',
                ),
                SizedBox(height: 8),
                Text(
                  'Máy tính chưa báo Khoá ứng dụng. Cần AMC bản mới trên máy '
                  'tính, điều khiển từ xa đang bật, và Khoá ứng dụng đã khởi '
                  'động.',
                ),
              ],
            ),
          ),
          _offButton(),
        ];
      case AppGuardPhoneAwaitingTrust(:final code):
        return [
          _PanelShell(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _SectionTitle(
                  icon: Icons.verified_user_outlined,
                  title: 'Chờ máy tính tin cậy',
                ),
                const SizedBox(height: 8),
                const Text(
                  'Trên máy tính, mở Khoá ứng dụng → Điện thoại → Thêm điện '
                  'thoại, chọn máy này và kiểm tra mã bên dưới trùng với mã '
                  'trên máy tính.',
                ),
                const SizedBox(height: 12),
                _CodeLine(code),
              ],
            ),
          ),
          _offButton(),
        ];
      case AppGuardPhoneConfirm(:final code, :final desktopKey, :final changed):
        final desktopId = widget.remote.desktopState.value?.desktopId ?? '';
        return [
          _PanelShell(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SectionTitle(
                  icon: changed
                      ? Icons.gpp_maybe_outlined
                      : Icons.verified_user_outlined,
                  title: changed
                      ? 'Khoá của máy tính đã đổi'
                      : 'Xác nhận máy tính',
                ),
                const SizedBox(height: 8),
                Text(
                  changed
                      ? 'Máy tính đang dùng một khoá khác khoá điện thoại đã '
                            'xác nhận. Chỉ xác nhận lại nếu bạn vừa cài lại AMC '
                            'và mã dưới đây trùng với mã trên máy tính.'
                      : 'Máy tính đã tin cậy điện thoại này. So mã dưới đây '
                            'với mã trên trang Khoá ứng dụng của máy tính.',
                ),
                const SizedBox(height: 12),
                _CodeLine(code),
                const SizedBox(height: 12),
                FilledButton.icon(
                  key: const Key('app-guard-confirm-desktop'),
                  onPressed: _busy || desktopId.isEmpty
                      ? null
                      : () => unawaited(_confirmDesktop(desktopId, desktopKey)),
                  icon: const Icon(Icons.check),
                  label: const Text('Mã khớp với máy tính'),
                ),
              ],
            ),
          ),
          _offButton(),
        ];
      case AppGuardPhoneFailed(:final message):
        return [
          _PanelShell(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _SectionTitle(
                  icon: Icons.error_outline,
                  title: 'Khoá ứng dụng',
                ),
                const SizedBox(height: 8),
                Text(message),
              ],
            ),
          ),
          _offButton(),
        ];
      case AppGuardPhoneReady():
        return _readySections(context, view);
    }
  }

  Widget _offPanel(BuildContext context) {
    return _PanelShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionTitle(
            icon: Icons.lock_clock_outlined,
            title: 'Khoá ứng dụng trên máy tính',
          ),
          const SizedBox(height: 8),
          const Text(
            'Nhận cảnh báo khi ai đó mở hoặc đoán mật khẩu một ứng dụng bị '
            'khoá trên máy tính, và mở khoá hay đóng ứng dụng đó từ điện '
            'thoại. Mọi thứ được mã hoá đầu-cuối: relay không đọc được tên '
            'ứng dụng, cũng không giả được lệnh mở khoá.',
          ),
          if (widget.remote.releasePushDevice.supported)
            Material(
              type: MaterialType.transparency,
              child: CheckboxListTile(
                key: const Key('app-guard-push'),
                value: _push,
                onChanged: _busy ? null : (v) => setState(() => _push = v!),
                contentPadding: EdgeInsets.zero,
                title: const Text('Rung khi có cảnh báo, kể cả khi app đóng'),
              ),
            ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const Key('app-guard-enable'),
            onPressed: _busy ? null : () => unawaited(_enable()),
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.phonelink_lock_outlined),
            label: const Text('Bật trên điện thoại này'),
          ),
        ],
      ),
    );
  }

  Widget _offButton() => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      key: const Key('app-guard-disable'),
      onPressed: _busy ? null : () => unawaited(_disable()),
      icon: const Icon(Icons.phonelink_erase_outlined),
      label: const Text('Tắt trên điện thoại này'),
    ),
  );

  List<Widget> _readySections(BuildContext context, AppGuardPhoneReady ready) {
    final snapshot = ready.snapshot;
    final theme = Theme.of(context);
    final age = DateTime.now().difference(snapshot.at);
    final stale = age > _staleAfter;
    final machine = snapshot.machine.isEmpty ? 'Máy tính' : snapshot.machine;
    return [
      _PanelShell(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _SectionTitle(icon: Icons.lock_clock_outlined, title: machine),
            const SizedBox(height: 6),
            Text(
              [
                snapshot.enabled
                    ? 'Khoá ứng dụng đang bật'
                    : 'Khoá ứng dụng đang tắt',
                snapshot.serviceMode ? 'dịch vụ bảo vệ' : 'trong AMC',
                'cập nhật ${_ago(age)}',
              ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
            if (stale)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Máy tính chưa báo lại từ lúc đó. Có thể AMC đã tắt hoặc '
                  'mất mạng; dữ liệu dưới đây có thể đã cũ.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            if (snapshot.lockedFor != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Đang khoá tạm vì sai mật khẩu nhiều lần '
                  '(${snapshot.failures} lần liền).',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      _PanelShell(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _SectionTitle(
              icon: Icons.hourglass_top_outlined,
              title: 'Đang chờ mở khoá',
            ),
            const SizedBox(height: 8),
            if (snapshot.pending.isEmpty)
              Text(
                'Không có ứng dụng nào đang chờ.',
                style: theme.textTheme.bodySmall,
              )
            else
              for (final hold in snapshot.pending)
                _holdTile(context, ready, hold),
          ],
        ),
      ),
      const SizedBox(height: 14),
      _PanelShell(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _SectionTitle(
              icon: Icons.receipt_long_outlined,
              title: 'Nhật ký gần đây',
            ),
            const SizedBox(height: 8),
            if (snapshot.log.isEmpty)
              Text('Chưa có gì.', style: theme.textTheme.bodySmall)
            else
              for (final entry in snapshot.log) _AppGuardLogLine(entry),
          ],
        ),
      ),
      const SizedBox(height: 6),
      _offButton(),
    ];
  }

  Widget _holdTile(
    BuildContext context,
    AppGuardPhoneReady ready,
    AppGuardHoldOffer hold,
  ) {
    final theme = Theme.of(context);
    final answering = _answering == hold.holdId;
    final busy = _answering != null;
    final app = hold.app.isEmpty ? 'Ứng dụng' : hold.app;
    return Padding(
      key: Key('app-guard-hold-${hold.holdId}'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(app, style: theme.textTheme.titleSmall)),
              if (hold.relock) const _StatusBadge(label: 'khoá lại'),
            ],
          ),
          Text(
            hold.relock
                ? 'Bị khoá lại khi đang mở · ${_ago(hold.waiting)}'
                : 'Đang chờ mật khẩu · ${_ago(hold.waiting)}',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: Key('app-guard-approve-${hold.holdId}'),
                onPressed: busy
                    ? null
                    : () => unawaited(
                        _answer(ready, hold, AppGuardDecisionKind.approve),
                      ),
                icon: answering
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.lock_open_outlined),
                label: const Text('Mở khoá'),
              ),
              OutlinedButton.icon(
                key: Key('app-guard-deny-${hold.holdId}'),
                onPressed: busy
                    ? null
                    : () => unawaited(
                        _answer(ready, hold, AppGuardDecisionKind.deny),
                      ),
                icon: const Icon(Icons.close),
                label: const Text('Đóng ứng dụng'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _ago(Duration age) {
  final seconds = age.inSeconds < 0 ? 0 : age.inSeconds;
  if (seconds < 60) return '$seconds giây trước';
  if (seconds < 3600) return '${seconds ~/ 60} phút trước';
  return '${seconds ~/ 3600} giờ trước';
}

String _clockLabel(DateTime at) {
  final local = at.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)} · '
      '${two(local.day)}/${two(local.month)}';
}

class _CodeLine extends StatelessWidget {
  const _CodeLine(this.code);
  final String code;

  @override
  Widget build(BuildContext context) {
    return SelectableText(
      code,
      key: const Key('app-guard-code'),
      style: Theme.of(context).textTheme.titleLarge?.copyWith(
        fontFamily: 'monospace',
        letterSpacing: 1.5,
      ),
    );
  }
}

class _AppGuardLogLine extends StatelessWidget {
  const _AppGuardLogLine(this.entry);
  final AppGuardLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = entry.warning ? theme.colorScheme.error : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            entry.warning
                ? Icons.warning_amber_outlined
                : entry.kind == AppGuardLogKind.held
                ? Icons.lock_outline
                : Icons.circle_outlined,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${entry.subject}: ${entry.label}',
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
          const SizedBox(width: 8),
          Text(_clockLabel(entry.at), style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }
}
