import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/services/app_locale_service.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:app_management_center/app/services/pro_subscription_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/views/app_settings_view.dart';
import 'package:app_management_center/app/views/login_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the market workspace respects the Mac App Store build flag', () async {
    SharedPreferences.setMockInitialValues({});
    final shell = AppShellController(store: await ProjectStoreService().init());

    shell.openTool('goldPrice', marketAsset: 'fuel');

    expect(shell.activeToolId.value, isMacStoreBuild ? isNull : 'goldPrice');
    expect(shell.marketOpenNonce.value, isMacStoreBuild ? 0 : 1);
  });

  testWidgets('login and Security open the localized AMC privacy policy', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(Get.reset);
    final locale = Get.put(await AppLocaleService().init());
    final shell = Get.put(
      AppShellController(store: await ProjectStoreService().init()),
    );
    final openedUrls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (call) async {
        expect(call.method, 'launch');
        openedUrls.add(call.arguments['url'] as String);
        return true;
      },
    );

    await tester.pumpWidget(
      const MaterialApp(home: LoginView(backendConfigured: false)),
    );
    final loginLink = find.byKey(const Key('login-privacy-policy'));
    expect(loginLink, isMacStoreBuild ? findsOneWidget : findsNothing);
    if (isMacStoreBuild) await tester.tap(loginLink);

    await locale.setLanguage(AppLanguage.en);
    shell.openSettings(section: ShellSettingsSection.security);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AppSettingsView(onClose: () {})),
      ),
    );
    final settingsLink = find.byKey(const Key('security-privacy-policy'));
    expect(settingsLink, isMacStoreBuild ? findsOneWidget : findsNothing);
    if (isMacStoreBuild) await tester.tap(settingsLink);

    expect(
      openedUrls,
      isMacStoreBuild
          ? [
              'https://mineknight2711.github.io/App_Release_Center/#privacy-vi',
              'https://mineknight2711.github.io/App_Release_Center/#privacy-en',
            ]
          : isEmpty,
    );
  });

  test(
    'the Mac App Store build exposes only free themes and omits billing',
    () async {
      SharedPreferences.setMockInitialValues({'theme_choice': 'glassDark'});
      final theme = await ThemeService().init();
      expect(
        AppThemeChoice.available.contains(AppThemeChoice.glassDark),
        !isMacStoreBuild,
      );
      expect(
        ShellSettingsSection.available.contains(ShellSettingsSection.billing),
        !isMacStoreBuild,
      );
      expect(
        theme.choice.value,
        isMacStoreBuild ? AppThemeChoice.console : AppThemeChoice.glassDark,
      );
      if (isMacStoreBuild) {
        expect(isCurrentUserPro(), isFalse);
        expect(
          isThemeUnlockedForCurrentUser(AppThemeChoice.glassDark),
          isFalse,
        );
        await theme.setChoice(AppThemeChoice.clayDark);
        expect(theme.choice.value, AppThemeChoice.console);
      }
    },
  );
}
