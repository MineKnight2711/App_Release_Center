import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:flutter/material.dart';

class AccountDeletionButton extends StatelessWidget {
  const AccountDeletionButton({super.key, required this.auth});

  final AuthService auth;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const Key('delete-amc-account'),
    onPressed: () => showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AccountDeletionDialog(auth: auth),
    ),
    style: OutlinedButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.error,
    ),
    icon: const Icon(Icons.delete_forever_outlined),
    label: Text(trBi('Xóa tài khoản', 'Delete account')),
  );
}

class _AccountDeletionDialog extends StatefulWidget {
  const _AccountDeletionDialog({required this.auth});

  final AuthService auth;

  @override
  State<_AccountDeletionDialog> createState() => _AccountDeletionDialogState();
}

class _AccountDeletionDialogState extends State<_AccountDeletionDialog> {
  final _password = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _deleteAccount() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.auth.deleteAccount(password: _password.text);
      if (mounted) Navigator.of(context).pop();
    } on AuthServiceException catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_submitting,
    child: AlertDialog(
      title: Text(trBi('Xóa tài khoản AMC?', 'Delete your AMC account?')),
      scrollable: true,
      content: SizedBox(
        width: 430,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              trBi(
                'Tài khoản và dữ liệu cá nhân trên máy chủ AMC sẽ bị xóa vĩnh viễn. '
                    'Bạn sẽ đăng xuất trên mọi thiết bị. Tệp dự án trên máy vẫn còn.',
                'Your account and personal data on AMC servers will be permanently deleted. '
                    'You will be signed out on all devices. Project files on this device will remain.',
              ),
            ),
            const SizedBox(height: 12),
            Text(
              trBi(
                'Nhóm do bạn tạo sẽ bị xóa nếu không còn thành viên hoạt động. '
                    'Nhóm còn thành viên sẽ giữ dữ liệu dùng chung. Nếu bạn là quản trị viên cuối cùng, '
                    'quyền quản trị sẽ chuyển cho thành viên hoạt động lâu nhất.',
                'Teams you created will be deleted if no other active members remain. '
                    'Shared data stays with teams that still have members. If you are the last active admin, '
                    'the longest-standing active member will become an admin.',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('delete-account-password'),
              controller: _password,
              enabled: !_submitting,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: trBi('Mật khẩu hiện tại', 'Current password'),
                errorText: _error,
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text(trBi('Hủy', 'Cancel')),
        ),
        FilledButton(
          key: const Key('confirm-delete-account'),
          onPressed: _submitting || _password.text.isEmpty
              ? null
              : _deleteAccount,
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          child: Text(
            _submitting
                ? trBi('Đang xóa…', 'Deleting…')
                : trBi('Xóa vĩnh viễn', 'Delete permanently'),
          ),
        ),
      ],
    ),
  );
}
