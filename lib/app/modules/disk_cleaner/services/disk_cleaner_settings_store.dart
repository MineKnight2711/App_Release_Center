import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// What the scan form should already hold the next time it opens.
class DiskCleanerSettings {
  const DiskCleanerSettings({this.roots, this.deep = true});

  factory DiskCleanerSettings.fromJson(Map<String, dynamic> json) {
    final roots = json['roots'];
    return DiskCleanerSettings(
      roots: roots is List
          ? roots.whereType<String>().where((r) => r.trim().isNotEmpty).toList()
          : null,
      deep: json['deep'] as bool? ?? true,
    );
  }

  /// Null until the user has scanned once; the defaults are then guessed from
  /// the usual code folders.
  final List<String>? roots;

  /// Also look for files over 1 GB and the biggest folders in Home.
  final bool deep;

  Map<String, dynamic> toJson() => {'roots': roots, 'deep': deep};
}

class DiskCleanerSettingsStore {
  static const _key = 'disk_cleaner.settings.v1';

  Future<DiskCleanerSettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return const DiskCleanerSettings();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const DiskCleanerSettings();
      return DiskCleanerSettings.fromJson(decoded);
    } catch (_) {
      return const DiskCleanerSettings();
    }
  }

  Future<void> save(DiskCleanerSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(settings.toJson()));
  }
}
