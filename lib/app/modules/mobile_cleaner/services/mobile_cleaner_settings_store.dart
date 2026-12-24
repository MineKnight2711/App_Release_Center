import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/auto_clean_rule.dart';

/// Persists Mobile Cleaner preferences (auto-clean rules, large file threshold,
/// last backup folder, recent Wi-Fi ADB hosts) across sessions.
class MobileCleanerSettingsStore {
  static const _key = 'mobile_cleaner.settings.v1';

  Future<MobileCleanerSettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return const MobileCleanerSettings();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return const MobileCleanerSettings();
      }
      return MobileCleanerSettings.fromJson(decoded);
    } catch (_) {
      return const MobileCleanerSettings();
    }
  }

  Future<void> save(MobileCleanerSettings settings) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(settings.toJson()));
    } catch (_) {
      // Saving preferences is best-effort and never blocks cleaning.
    }
  }
}
