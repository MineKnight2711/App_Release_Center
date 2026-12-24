import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/models/auth_models.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/views/home_view.dart';
import 'package:app_management_center/app/views/login_view.dart';
import 'package:app_management_center/app/views/window_chrome.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class AuthGate extends StatelessWidget {
  const AuthGate({
    super.key,
    required this.backendConfigured,
    this.backendConfigurationError,
  });

  final bool backendConfigured;
  final String? backendConfigurationError;

  @override
  Widget build(BuildContext context) {
    final auth = Get.find<AuthService>();

    return Obx(() {
      return switch (auth.authStatus.value) {
        AuthStatus.authenticated => const HomeView(),
        AuthStatus.teamRequired => const TeamSetupView(),
        AuthStatus.unauthenticated => LoginView(
          backendConfigured: backendConfigured,
          backendConfigurationError: backendConfigurationError,
        ),
        AuthStatus.unavailable => LoginView(
          backendConfigured: backendConfigured,
          backendConfigurationError: backendConfigurationError,
        ),
        AuthStatus.initializing => const _AuthLoadingView(),
      };
    });
  }
}

class _AuthLoadingView extends StatelessWidget {
  const _AuthLoadingView();

  @override
  Widget build(BuildContext context) {
    final themeService = Get.find<ThemeService>();
    final _ = themeService.choice.value;

    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: AppCyberTheme.backdropGradientColors,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Column(
          children: [
            const StandaloneWindowTitleBar(),
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox.square(
                      dimension: 32,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: AppCyberTheme.neonGreen,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      tr('auth.loading'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
