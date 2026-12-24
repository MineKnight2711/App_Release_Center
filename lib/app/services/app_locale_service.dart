import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Supported UI languages for AMC.
enum AppLanguage {
  vi('vi', 'Tiếng Việt'),
  en('en', 'English');

  const AppLanguage(this.code, this.nativeLabel);

  final String code;
  final String nativeLabel;

  Locale get locale => Locale(code);

  static AppLanguage fromCode(String? raw) {
    final normalized = raw?.trim().toLowerCase() ?? '';
    return normalized.startsWith('en') ? AppLanguage.en : AppLanguage.vi;
  }
}

/// Persists and broadcasts the active UI language (`vi` / `en`) across the
/// entire desktop & mobile app with live rebuild and zero restart.
class AppLocaleService extends GetxService {
  static const localePrefKey = 'app_locale_code';

  final language = AppLanguage.vi.obs;
  SharedPreferences? _prefs;

  Locale get locale => language.value.locale;
  bool get isEnglish => language.value == AppLanguage.en;
  bool get isVietnamese => language.value == AppLanguage.vi;

  /// Safe reactive read of the active language. Falls back to Vietnamese when
  /// [AppLocaleService] is not registered (e.g., isolated unit/widget tests).
  static AppLanguage get currentLanguage {
    if (Get.isRegistered<AppLocaleService>()) {
      return Get.find<AppLocaleService>().language.value;
    }
    return AppLanguage.vi;
  }

  Future<AppLocaleService> init() async {
    _prefs = await SharedPreferences.getInstance();
    language.value = AppLanguage.fromCode(_prefs?.getString(localePrefKey));
    Get.locale = language.value.locale;
    return this;
  }

  Future<void> setLanguage(AppLanguage next) async {
    if (language.value == next) return;
    language.value = next;
    Get.locale = next.locale;
    _rebuildMountedElements();
    await _prefs?.setString(localePrefKey, next.code);
  }

  /// Cleanly marks mounted widgets dirty so even non-Obx subtrees refresh
  /// localized labels immediately without triggering `performReassemble()`
  /// (which resets hot-reload hooks and breaks widget tests).
  void _rebuildMountedElements() {
    try {
      final binding = WidgetsBinding.instance;
      void markDirty(Element element) {
        if (!element.mounted) return;
        element.markNeedsBuild();
        element.visitChildren(markDirty);
      }

      if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        binding.addPostFrameCallback((_) {
          final root = binding.rootElement;
          if (root != null) markDirty(root);
        });
      } else {
        final root = binding.rootElement;
        if (root != null) markDirty(root);
      }
    } catch (_) {
      // Safe no-op in headless unit tests without an initialized WidgetsBinding.
    }
  }

  Future<void> toggleLanguage() {
    return setLanguage(isEnglish ? AppLanguage.vi : AppLanguage.en);
  }
}
