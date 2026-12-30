import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:app_management_center/app/services/pro_subscription_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
