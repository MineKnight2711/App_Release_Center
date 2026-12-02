import 'dart:async';

import 'package:flutter/material.dart';

import '../../../services/remote_app_guard_handler.dart';
import '../../shared/module_widgets.dart';
import '../models/app_guard_remote.dart';
import '../services/app_guard_remote_bridge.dart';
import '../services/app_guard_service.dart';

/// Phase 2C on the App Guard page: which phones hear about the lock, when,
/// and the phones that may answer a frozen app.
class AppGuardPhonesSection extends StatelessWidget {
  const AppGuardPhonesSection({
    super.key,
    required this.service,
    required this.bridge,
  });

  final AppGuardService service;

  /// Null when this AMC has no relay agent (a phone build, or remote control
  /// never set up).
  final AppGuardRemoteBridge? bridge;

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _add(BuildContext context) async {
    final bridge = this.bridge;
    if (bridge == null) return;
    final trusted = await showDialog<AppGuardPhone>(
      context: context,
      builder: (_) => AppGuardAddPhoneDialog(service: service, bridge: bridge),
    );
    if (trusted == null || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Đã tin cậy ${trusted.name}. Trên điện thoại, mở tab Khoá app và bấm '
          '"Mã khớp với máy tính".',
        ),
      ),
    );
  }

  Future<void> _remove(BuildContext context, AppGuardPhone phone) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Bỏ tin cậy ${phone.name}?'),
        content: const Text(
          'Điện thoại này thôi nhận cảnh báo, và lệnh mở khoá từ nó bị từ chối.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Bỏ tin cậy'),
          ),
        ],
      ),
    );
    if (sure == true && context.mounted) {
      await _run(context, () => service.removePhone(phone.deviceId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final phones = service.phones;
    final bridge = this.bridge;
    final remoteOn = bridge?.remote.settings.value.enabled ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(
          'Điện thoại (${phones.length})',
          action: FilledButton.tonalIcon(
            key: const Key('app-guard-add-phone'),
            onPressed: bridge == null || !remoteOn ? null : () => _add(context),
            icon: const Icon(Icons.add_to_home_screen_outlined),
            label: const Text('Thêm điện thoại'),
          ),
        ),
        const SizedBox(height: 10),
        if (bridge == null || !remoteOn) ...[
          const NoticeBox(
            text:
                'Cần bật điều khiển từ xa và ghép điện thoại (Management Remote) '
                'trước: điện thoại nhận cảnh báo và gửi lệnh mở khoá qua relay '
                'đó.',
            tone: NoticeTone.warning,
          ),
          const SizedBox(height: 10),
        ],
        ModuleCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              ListTile(
                title: const Text('Báo cho điện thoại'),
                subtitle: Text(switch (service.alertMode) {
                  AppGuardAlertMode.off => 'Không báo. Nhật ký vẫn ghi.',
                  AppGuardAlertMode.failures =>
                    'Khi sai mật khẩu ${service.alertAfter} lần liền, và mỗi lần '
                        'sai sau đó.',
                  AppGuardAlertMode.every =>
                    'Mỗi lần mở một ứng dụng bị khoá, và mỗi lần sai mật khẩu.',
                }),
                trailing: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    DropdownButton<AppGuardAlertMode>(
                      key: const Key('app-guard-alert-mode'),
                      value: service.alertMode,
                      onChanged: (mode) {
                        if (mode != null) {
                          _run(context, () => service.setAlertMode(mode));
                        }
                      },
                      items: const [
                        DropdownMenuItem(
                          value: AppGuardAlertMode.failures,
                          child: Text('Khi sai nhiều lần'),
                        ),
                        DropdownMenuItem(
                          value: AppGuardAlertMode.every,
                          child: Text('Mỗi lần mở'),
                        ),
                        DropdownMenuItem(
                          value: AppGuardAlertMode.off,
                          child: Text('Tắt'),
                        ),
                      ],
                    ),
                    if (service.alertMode == AppGuardAlertMode.failures)
                      DropdownButton<int>(
                        key: const Key('app-guard-alert-after'),
                        value:
                            appGuardAlertAfterChoices.contains(
                              service.alertAfter,
                            )
                            ? service.alertAfter
                            : null,
                        hint: Text('${service.alertAfter} lần'),
                        onChanged: (value) {
                          if (value != null) {
                            _run(context, () => service.setAlertAfter(value));
                          }
                        },
                        items: [
                          for (final count in appGuardAlertAfterChoices)
                            DropdownMenuItem(
                              value: count,
                              child: Text('$count lần'),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              if (phones.isEmpty)
                const ListTile(
                  title: Text('Chưa tin cậy điện thoại nào.'),
                  subtitle: Text(
                    'Trên điện thoại, mở tab Khoá app và bấm "Bật trên điện '
                    'thoại này", rồi bấm "Thêm điện thoại" ở đây.',
                  ),
                )
              else
                for (final phone in phones)
                  ListTile(
                    key: Key('app-guard-phone-${phone.deviceId}'),
                    leading: const Icon(Icons.smartphone_outlined),
                    title: Text(phone.name),
                    subtitle: Text(
                      'Mã khoá ${phone.keyId.substring(0, 8)} · tin cậy từ '
                      '${_date(phone.addedAt)}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Bỏ tin cậy điện thoại này',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _remove(context, phone),
                    ),
                  ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          service.serviceMode
              ? 'Lệnh mở khoá từ điện thoại do dịch vụ bảo vệ kiểm tra chữ ký. '
                    'Cảnh báo do AMC gửi, nên chỉ đi khi AMC đang chạy.'
              : 'Lệnh mở khoá chỉ có hiệu lực khi được ký bằng khoá của điện thoại '
                    'đã tin cậy, cho đúng ứng dụng đang chờ, và chỉ một lần.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// Lists the phones that published App Guard keys on the relay, each with
/// the safety code to compare with its screen.
class AppGuardAddPhoneDialog extends StatefulWidget {
  const AppGuardAddPhoneDialog({
    super.key,
    required this.service,
    required this.bridge,
  });

  final AppGuardService service;
  final AppGuardRemoteBridge bridge;

  @override
  State<AppGuardAddPhoneDialog> createState() => _AppGuardAddPhoneDialogState();
}

class _AppGuardAddPhoneDialogState extends State<AppGuardAddPhoneDialog> {
  late Future<List<({RelayAppGuardPhone phone, String code})>> _phones =
      _load();
  String? _trusting;
  String? _error;

  Future<List<({RelayAppGuardPhone phone, String code})>> _load() async {
    final phones = await widget.bridge.relayPhones();
    final trusted = {
      for (final phone in widget.service.phones) phone.signPublicKey,
    };
    return [
      for (final phone in phones)
        if (!trusted.contains(phone.signPublicKey))
          (
            phone: phone,
            code: await widget.bridge.safetyCodeFor(
              signPublicKey: phone.signPublicKey,
              boxPublicKey: phone.boxPublicKey,
            ),
          ),
    ];
  }

  Future<void> _trust(RelayAppGuardPhone phone) async {
    setState(() {
      _trusting = phone.deviceId;
      _error = null;
    });
    try {
      final trusted = await widget.bridge.trust(phone);
      if (mounted) Navigator.of(context).pop(trusted);
    } catch (e) {
      if (mounted) {
        setState(() {
          _trusting = null;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Thêm điện thoại'),
      content: SizedBox(
        width: 460,
        child: FutureBuilder<List<({RelayAppGuardPhone phone, String code})>>(
          future: _phones,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 80,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snapshot.hasError) {
              return Text('Không lấy được danh sách: ${snapshot.error}');
            }
            final phones = snapshot.data ?? const [];
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'So mã dưới đây với mã trên điện thoại (tab Khoá app). Chỉ tin '
                  'cậy khi hai mã giống hệt: mã khác nghĩa là khoá đã bị tráo '
                  'trên đường đi.',
                ),
                const SizedBox(height: 12),
                if (phones.isEmpty)
                  const Text(
                    'Chưa có điện thoại nào bật Khoá ứng dụng. Trên điện thoại, '
                    'mở tab Khoá app và bấm "Bật trên điện thoại này", rồi thử '
                    'lại.',
                  )
                else
                  for (final entry in phones)
                    ListTile(
                      key: Key('app-guard-relay-phone-${entry.phone.deviceId}'),
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.smartphone_outlined),
                      title: Text(entry.phone.name),
                      subtitle: SelectableText(
                        entry.code,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontFamily: 'monospace',
                          letterSpacing: 1.2,
                        ),
                      ),
                      trailing: FilledButton(
                        key: Key('app-guard-trust-${entry.phone.deviceId}'),
                        onPressed: _trusting != null
                            ? null
                            : () => unawaited(_trust(entry.phone)),
                        child: const Text('Mã khớp, tin cậy'),
                      ),
                    ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(() => _phones = _load()),
          child: const Text('Tải lại'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Đóng'),
        ),
      ],
    );
  }
}

/// The newest entries of the access log.
class AppGuardLogSection extends StatelessWidget {
  const AppGuardLogSection({super.key, required this.service, this.count = 30});

  final AppGuardService service;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = service.recentLog(count);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Nhật ký truy cập'),
        const SizedBox(height: 10),
        if (entries.isEmpty)
          const NoticeBox(
            text:
                'Chưa có gì. Mỗi lần mở ứng dụng bị khoá, nhập mật khẩu, huỷ, '
                'hết giờ hay mở khoá từ điện thoại đều được ghi ở đây (không ghi '
                'mật khẩu).',
          )
        else
          ModuleCard(
            key: const Key('app-guard-log'),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final entry in entries)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      entry.warning
                          ? Icons.warning_amber_outlined
                          : switch (entry.kind) {
                              AppGuardLogKind.held => Icons.lock_outline,
                              AppGuardLogKind.unlocked =>
                                Icons.lock_open_outlined,
                              AppGuardLogKind.phoneApproved ||
                              AppGuardLogKind.phoneDenied =>
                                Icons.smartphone_outlined,
                              _ => Icons.close,
                            },
                      color: entry.warning ? theme.colorScheme.error : null,
                    ),
                    title: Text(entry.subject),
                    subtitle: Text(entry.label),
                    trailing: Text(
                      _time(entry.at),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

String _two(int value) => value.toString().padLeft(2, '0');

String _date(DateTime at) {
  final local = at.toLocal();
  return '${_two(local.day)}/${_two(local.month)}/${local.year}';
}

String _time(DateTime at) {
  final local = at.toLocal();
  return '${_two(local.hour)}:${_two(local.minute)}:${_two(local.second)} · '
      '${_two(local.day)}/${_two(local.month)}';
}
