import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeService extends GetxService {
  static const _themeKey = 'theme_choice';

  late final SharedPreferences _preferences;

  final choice = AppThemeChoice.console.obs;

  Future<ThemeService> init() async {
    _preferences = await SharedPreferences.getInstance();
    choice.value = _choiceFromKey(_preferences.getString(_themeKey));
    AppCyberTheme.activate(choice.value);
    return this;
  }

  ThemeData get themeData => AppCyberTheme.themeData(choice.value);

  Future<void> setChoice(AppThemeChoice nextChoice) async {
    if (isMacStoreBuild && nextChoice.isPro) return;
    if (choice.value == nextChoice) return;

    final nextTheme = AppCyberTheme.themeData(nextChoice);
    choice.value = nextChoice;
    Get.changeTheme(nextTheme);
    await _preferences.setString(_themeKey, nextChoice.name);
  }

  AppThemeChoice _choiceFromKey(String? key) {
    for (final option in AppThemeChoice.available) {
      if (option.name == key) return option;
    }
    return AppThemeChoice.console;
  }
}
