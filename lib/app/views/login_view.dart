import 'dart:async';

import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/views/account_deletion_dialog.dart';
import 'package:app_management_center/app/views/privacy_policy_link.dart';
import 'package:app_management_center/app/views/window_chrome.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

enum _AuthPanelMode { signIn, register }

enum _RegisterTarget { createTeam, joinInvite }

class LoginView extends StatefulWidget {
  const LoginView({
    super.key,
    required this.backendConfigured,
    this.backendConfigurationError,
  });

  final bool backendConfigured;
  final String? backendConfigurationError;

  @override
  State<LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends State<LoginView> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _displayNameController = TextEditingController();
  final _teamNameController = TextEditingController(text: 'Nhóm release');
  final _inviteCodeController = TextEditingController();

  var _mode = _AuthPanelMode.signIn;
  var _registerTarget = _RegisterTarget.createTeam;
  var _obscurePassword = true;
  var _localError = '';

  AuthService get _auth => Get.find<AuthService>();

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _displayNameController.dispose();
    _teamNameController.dispose();
    _inviteCodeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: AppCyberTheme.backdropGradientColors,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              const StandaloneWindowTitleBar(),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: SingleChildScrollView(child: _buildPanel(context)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPanel(BuildContext context) {
    return Container(
      decoration: AppCyberTheme.panelDecoration(active: true),
      padding: const EdgeInsets.all(22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.25),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF3B82F6).withValues(alpha: 0.32),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    'assets/images/amc_logo.png',
                    width: 44,
                    height: 44,
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.high,
                    errorBuilder: (_, _, _) => const SizedBox.square(
                      dimension: 44,
                      child: Icon(Icons.lock_outline),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'App Management Center',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('auth.login_subtitle'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (!widget.backendConfigured) ...[
            _AuthMessage(
              icon: Icons.warning_amber_outlined,
              message:
                  widget.backendConfigurationError ??
                  'Chưa cấu hình server đăng nhập. Đặt AMC_API_BASE_URL rồi '
                      'build và mở lại app.',
            ),
          ] else ...[
            SegmentedButton<_AuthPanelMode>(
              segments: const [
                ButtonSegment(
                  value: _AuthPanelMode.signIn,
                  icon: Icon(Icons.login_outlined),
                  label: Text('Đăng nhập'),
                ),
                ButtonSegment(
                  value: _AuthPanelMode.register,
                  icon: Icon(Icons.person_add_alt_outlined),
                  label: Text('Đăng ký'),
                ),
              ],
              selected: {_mode},
              onSelectionChanged: (value) {
                setState(() {
                  _mode = value.first;
                  _localError = '';
                });
              },
            ),
            const SizedBox(height: 14),
            TextField(
              key: const Key('auth-email'),
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Email',
                prefixIcon: Icon(Icons.alternate_email_outlined),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('auth-password'),
              controller: _passwordController,
              obscureText: _obscurePassword,
              decoration: InputDecoration(
                labelText: 'Mật khẩu',
                prefixIcon: const Icon(Icons.password_outlined),
                suffixIcon: IconButton(
                  tooltip: _obscurePassword ? 'Hiện mật khẩu' : 'Ẩn mật khẩu',
                  onPressed: () {
                    setState(() => _obscurePassword = !_obscurePassword);
                  },
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (_mode == _AuthPanelMode.register) ...[
              const SizedBox(height: 10),
              TextField(
                key: const Key('auth-display-name'),
                controller: _displayNameController,
                decoration: const InputDecoration(
                  labelText: 'Tên hiển thị',
                  prefixIcon: Icon(Icons.badge_outlined),
                ),
              ),
              const SizedBox(height: 12),
              SegmentedButton<_RegisterTarget>(
                segments: const [
                  ButtonSegment(
                    value: _RegisterTarget.createTeam,
                    icon: Icon(Icons.group_add_outlined),
                    label: Text('Tạo nhóm'),
                  ),
                  ButtonSegment(
                    value: _RegisterTarget.joinInvite,
                    icon: Icon(Icons.mark_email_unread_outlined),
                    label: Text('Vào bằng mã mời'),
                  ),
                ],
                selected: {_registerTarget},
                onSelectionChanged: (value) {
                  setState(() {
                    _registerTarget = value.first;
                    _localError = '';
                  });
                },
              ),
              const SizedBox(height: 10),
              if (_registerTarget == _RegisterTarget.createTeam)
                TextField(
                  key: const Key('auth-team-name'),
                  controller: _teamNameController,
                  decoration: const InputDecoration(
                    labelText: 'Tên nhóm',
                    prefixIcon: Icon(Icons.groups_outlined),
                  ),
                )
              else
                TextField(
                  key: const Key('auth-invite-code'),
                  controller: _inviteCodeController,
                  decoration: const InputDecoration(
                    labelText: 'Mã mời',
                    prefixIcon: Icon(Icons.vpn_key_outlined),
                  ),
                  onSubmitted: (_) => _submit(),
                ),
            ],
            const SizedBox(height: 12),
            Obx(() {
              final message = _localError.isNotEmpty
                  ? _localError
                  : _auth.authError.value;
              if (message.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _AuthMessage(
                  icon: Icons.error_outline,
                  message: message,
                  isError: true,
                ),
              );
            }),
            Obx(
              () => FilledButton.icon(
                key: const Key('auth-submit'),
                onPressed: _auth.isBusy.value ? null : _submit,
                icon: _auth.isBusy.value
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        _mode == _AuthPanelMode.signIn
                            ? Icons.login_outlined
                            : Icons.person_add_alt_outlined,
                      ),
                label: Text(
                  _mode == _AuthPanelMode.signIn ? 'Login' : 'Register',
                ),
              ),
            ),
          ],
          if (isMacStoreBuild) ...[
            const SizedBox(height: 8),
            const Align(
              alignment: Alignment.centerLeft,
              child: PrivacyPolicyLink(key: Key('login-privacy-policy')),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _submit() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _localError = 'Phải nhập email và mật khẩu.');
      return;
    }

    setState(() => _localError = '');
    try {
      if (_mode == _AuthPanelMode.signIn) {
        await _auth.signIn(email: email, password: password);
        return;
      }

      final displayName = _displayNameController.text.trim();
      if (_registerTarget == _RegisterTarget.createTeam) {
        final teamName = _teamNameController.text.trim();
        if (teamName.isEmpty) {
          setState(() => _localError = 'Phải nhập tên nhóm.');
          return;
        }
        await _auth.registerWithNewTeam(
          email: email,
          password: password,
          displayName: displayName,
          teamName: teamName,
        );
      } else {
        final inviteCode = _inviteCodeController.text.trim();
        if (inviteCode.isEmpty) {
          setState(() => _localError = 'Phải nhập mã mời.');
          return;
        }
        await _auth.registerWithInvite(
          email: email,
          password: password,
          displayName: displayName,
          inviteCode: inviteCode,
        );
      }
    } on AuthServiceException {
      // AuthService owns the displayed error message.
    }
  }
}

class TeamSetupView extends StatefulWidget {
  const TeamSetupView({super.key});

  @override
  State<TeamSetupView> createState() => _TeamSetupViewState();
}

class _TeamSetupViewState extends State<TeamSetupView> {
  final _teamNameController = TextEditingController(text: 'Nhóm release');
  final _inviteCodeController = TextEditingController();
  var _target = _RegisterTarget.createTeam;
  var _localError = '';

  AuthService get _auth => Get.find<AuthService>();

  @override
  void dispose() {
    _teamNameController.dispose();
    _inviteCodeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = _auth.profile.value;
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: AppCyberTheme.backdropGradientColors,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              const StandaloneWindowTitleBar(),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Container(
                        decoration: AppCyberTheme.panelDecoration(active: true),
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              tr('auth.choose_team'),
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              profile?.email ?? '',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 16),
                            SegmentedButton<_RegisterTarget>(
                              segments: const [
                                ButtonSegment(
                                  value: _RegisterTarget.createTeam,
                                  icon: Icon(Icons.group_add_outlined),
                                  label: Text('Tạo nhóm'),
                                ),
                                ButtonSegment(
                            value: _RegisterTarget.joinInvite,
                            icon: Icon(Icons.mark_email_unread_outlined),
                            label: Text('Vào bằng mã mời'),
                          ),
                        ],
                        selected: {_target},
                        onSelectionChanged: (value) {
                          setState(() {
                            _target = value.first;
                            _localError = '';
                          });
                        },
                      ),
                      const SizedBox(height: 12),
                      if (_target == _RegisterTarget.createTeam)
                        TextField(
                          key: const Key('team-setup-name'),
                          controller: _teamNameController,
                          decoration: const InputDecoration(
                            labelText: 'Tên nhóm',
                            prefixIcon: Icon(Icons.groups_outlined),
                          ),
                        )
                      else
                        TextField(
                          key: const Key('team-setup-invite-code'),
                          controller: _inviteCodeController,
                          decoration: const InputDecoration(
                            labelText: 'Mã mời',
                            prefixIcon: Icon(Icons.vpn_key_outlined),
                          ),
                          onSubmitted: (_) => _submit(),
                        ),
                      const SizedBox(height: 12),
                      Obx(() {
                        final message = _localError.isNotEmpty
                            ? _localError
                            : _auth.authError.value;
                        if (message.isEmpty) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _AuthMessage(
                            icon: Icons.error_outline,
                            message: message,
                            isError: true,
                          ),
                        );
                      }),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => unawaited(_auth.signOut()),
                              icon: const Icon(Icons.logout_outlined),
                              label: const Text('Đăng xuất'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Obx(
                              () => FilledButton.icon(
                                key: const Key('team-setup-submit'),
                                onPressed: _auth.isBusy.value ? null : _submit,
                                icon: _auth.isBusy.value
                                    ? const SizedBox.square(
                                        dimension: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.check_outlined),
                                label: const Text('Tiếp tục'),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (profile != null) ...[
                        const SizedBox(height: 10),
                        AccountDeletionButton(auth: _auth),
                      ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _submit() async {
    setState(() => _localError = '');
    try {
      if (_target == _RegisterTarget.createTeam) {
        final teamName = _teamNameController.text.trim();
        if (teamName.isEmpty) {
          setState(() => _localError = 'Phải nhập tên nhóm.');
          return;
        }
        await _auth.createTeamForCurrentUser(teamName);
      } else {
        final inviteCode = _inviteCodeController.text.trim();
        if (inviteCode.isEmpty) {
          setState(() => _localError = 'Phải nhập mã mời.');
          return;
        }
        await _auth.joinCurrentUserWithInvite(inviteCode);
      }
    } on AuthServiceException {
      // AuthService owns the displayed error message.
    }
  }
}

class _AuthMessage extends StatelessWidget {
  const _AuthMessage({
    required this.icon,
    required this.message,
    this.isError = false,
  });

  final IconData icon;
  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError
        ? Theme.of(context).colorScheme.error
        : AppCyberTheme.electricBlue;
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 19),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: AppCyberTheme.dataTextStyle(
                size: 11.4,
                color: AppCyberTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
