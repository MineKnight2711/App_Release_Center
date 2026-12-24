import 'package:app_management_center/app/l10n/strings/common_strings.dart';
import 'package:app_management_center/app/l10n/strings/options_strings.dart';
import 'package:app_management_center/app/l10n/strings/settings_pro_strings.dart';
import 'package:app_management_center/app/l10n/strings/shell_strings.dart';
import 'package:app_management_center/app/services/app_locale_service.dart';

/// Central EN/VI localization registry for AMC.
///
/// Works identically with or without a [BuildContext] (safe inside controllers,
/// services, enum extensions, and isolated widget tests).
class AppL10n {
  const AppL10n._();

  static final Map<String, String> viStrings = Map<String, String>.unmodifiable({
    ...commonViStrings,
    ...shellViStrings,
    ...settingsProViStrings,
    ...optionsViStrings,
  });

  static final Map<String, String> enStrings = Map<String, String>.unmodifiable({
    ...commonEnStrings,
    ...shellEnStrings,
    ...settingsProEnStrings,
    ...optionsEnStrings,
  });

  static bool get isEnglish =>
      AppLocaleService.currentLanguage == AppLanguage.en;

  static String lookup(
    String key, [
    Map<String, Object?> params = const {},
  ]) {
    final table = isEnglish ? enStrings : viStrings;
    var resolved = table[key] ?? viStrings[key] ?? key;
    if (params.isNotEmpty) {
      params.forEach((name, value) {
        resolved = resolved.replaceAll('{$name}', '${value ?? ''}');
      });
    }
    return resolved;
  }
}

/// Concise dictionary lookup for localized AMC UI strings.
String tr(String key, [Map<String, Object?> params = const {}]) =>
    AppL10n.lookup(key, params);

/// Concise bilingual helper for module-local labels and dialogs.
/// Automatically resolves to [en] when English is active and [vi] otherwise.
String trBi(String vi, String en) => AppL10n.isEnglish ? en : vi;
