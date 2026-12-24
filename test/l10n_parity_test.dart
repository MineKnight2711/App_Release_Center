import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/services/app_locale_service.dart';
import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/views/app_settings_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
  });

  tearDown(() {
    Get.reset();
  });

  group('AppL10n dictionary parity', () {
    test('viStrings and enStrings contain identical non-empty keys and placeholders', () {
      final viKeys = AppL10n.viStrings.keys.toSet();
      final enKeys = AppL10n.enStrings.keys.toSet();

      expect(
        viKeys.difference(enKeys),
        isEmpty,
        reason: 'Keys present in Vietnamese but missing in English',
      );
      expect(
        enKeys.difference(viKeys),
        isEmpty,
        reason: 'Keys present in English but missing in Vietnamese',
      );

      final placeholderRe = RegExp(r'\{([a-zA-Z0-9_]+)\}');
      for (final key in viKeys) {
        final vi = AppL10n.viStrings[key]!;
        final en = AppL10n.enStrings[key]!;
        expect(vi.trim(), isNotEmpty, reason: 'Empty VI value for $key');
        expect(en.trim(), isNotEmpty, reason: 'Empty EN value for $key');

        final viPlaceholders = placeholderRe
            .allMatches(vi)
            .map((m) => m.group(1)!)
            .toSet();
        final enPlaceholders = placeholderRe
            .allMatches(en)
            .map((m) => m.group(1)!)
            .toSet();
        expect(
          enPlaceholders,
          viPlaceholders,
          reason: 'Placeholder mismatch for $key (vi=$vi, en=$en)',
        );
      }
    });

    test('AppLocaleService persists selection and defaults safely to Vietnamese', () async {
      // Unregistered fallback defaults to Vietnamese
      expect(AppLocaleService.currentLanguage, AppLanguage.vi);
      expect(tr('shell.projects'), 'Dự án');
      expect(tr('tools.empty_match', {'query': 'abc'}), contains('abc'));

      final localeSvc = Get.put(await AppLocaleService().init());
      expect(localeSvc.language.value, AppLanguage.vi);

      await localeSvc.setLanguage(AppLanguage.en);
      expect(localeSvc.isEnglish, isTrue);
      expect(tr('shell.projects'), 'Projects');
      expect(AppThemeChoice.glassDark.label, 'Glass Dark');
      expect(ShellSettingsSection.appearance.label, 'Appearance & Display');

      // Re-init from SharedPreferences preserves English
      Get.reset();
      final restored = Get.put(await AppLocaleService().init());
      expect(restored.language.value, AppLanguage.en);

      await restored.toggleLanguage();
      expect(restored.language.value, AppLanguage.vi);
      expect(tr('shell.projects'), 'Dự án');
    });
  });

  group('Live EN / VI Settings widget switching', () {
    testWidgets(
      'switches Desktop Settings between Vietnamese and English live without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final store = Get.put(await ProjectStoreService().init());
        final theme = Get.put(await ThemeService().init());
        Get.put(await AppSettingsService().init());
        final localeSvc = Get.put(await AppLocaleService().init());
        Get.put(AppShellController(store: store));

        await tester.pumpWidget(
          Obx(() {
            final choice = theme.choice.value;
            final locale = localeSvc.language.value.locale;
            return GetMaterialApp(
              locale: locale,
              fallbackLocale: AppLanguage.vi.locale,
              supportedLocales: const [Locale('vi'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: AppCyberTheme.themeData(choice),
              home: Scaffold(
                body: Column(
                  children: [
                    const _StaticLocalizedProbe(),
                    Expanded(child: AppSettingsView(onClose: () {})),
                  ],
                ),
              ),
            );
          }),
        );
        await tester.pumpAndSettle();

        // Starts in Vietnamese (including const non-Obx probe)
        expect(find.byKey(const Key('static-l10n-probe')), findsOneWidget);
        expect(find.text('Dự án'), findsOneWidget);
        expect(find.text('Cài đặt ứng dụng'), findsOneWidget);
        expect(find.text('Ngôn ngữ hiển thị'), findsOneWidget);
        expect(find.text('Glass Tối'), findsWidgets);
        expect(tester.takeException(), isNull);

        // Switch live to English
        await tester.tap(find.byKey(const Key('settings-language-en')));
        await tester.pumpAndSettle();

        expect(find.text('Projects'), findsOneWidget);
        expect(find.text('App Settings'), findsOneWidget);
        expect(find.text('Display Language'), findsOneWidget);
        expect(find.text('Glass Dark'), findsWidgets);
        expect(find.text('Pro Plan & Billing'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Check narrow viewport in English has zero overflow
        tester.view.physicalSize = const Size(960, 640);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Switch back to Vietnamese
        await tester.tap(find.byKey(const Key('settings-language-vi')));
        await tester.pumpAndSettle();
        expect(find.text('Dự án'), findsOneWidget);
        expect(find.text('Cài đặt ứng dụng'), findsOneWidget);
        expect(find.text('Glass Tối'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _StaticLocalizedProbe extends StatelessWidget {
  const _StaticLocalizedProbe();

  @override
  Widget build(BuildContext context) {
    return Text(tr('shell.projects'), key: const Key('static-l10n-probe'));
  }
}
