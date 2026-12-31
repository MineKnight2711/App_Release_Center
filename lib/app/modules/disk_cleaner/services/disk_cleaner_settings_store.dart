import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// What the scan form should already hold the next time it opens.
class DiskCleanerSettings {
  const DiskCleanerSettings({
    this.roots,
    this.deep = true,
    this.rootsByDrive = const {},
    this.lastDrive,
  });

  factory DiskCleanerSettings.fromJson(Map<String, dynamic> json) {
    final roots = json['roots'];
    final rawMap = json['rootsByDrive'];
    final parsedByDrive = <String, List<String>>{};
    if (rawMap is Map) {
      for (final entry in rawMap.entries) {
        final key = entry.key.toString().trim().toUpperCase();
        if (key.isEmpty || entry.value is! List) continue;
        final list = (entry.value as List)
            .whereType<String>()
            .map((r) => r.trim())
            .where((r) => r.isNotEmpty)
            .toList();
        if (list.isNotEmpty) parsedByDrive[key] = list;
      }
    }
    final rawLast = json['lastDrive'];
    return DiskCleanerSettings(
      roots: roots is List
          ? roots.whereType<String>().where((r) => r.trim().isNotEmpty).toList()
          : null,
      deep: json['deep'] as bool? ?? true,
      rootsByDrive: parsedByDrive,
      lastDrive: rawLast is String && rawLast.trim().isNotEmpty
          ? rawLast.trim().toUpperCase()
          : null,
    );
  }

  /// Null until the user has scanned once; the defaults are then guessed from
  /// the usual code folders.
  final List<String>? roots;

  /// Also look for files over 1 GB and the biggest folders in Home / drive.
  final bool deep;

  /// Per-drive remembered roots on Windows (keyed by uppercase drive letter,
  /// e.g. `{'C': ['~/Work'], 'E': ['E:\\Projects']}`).
  final Map<String, List<String>> rootsByDrive;

  /// Last selected Windows drive letter (e.g. `'C'`, `'E'`).
  final String? lastDrive;

  Map<String, dynamic> toJson() => {
    'roots': roots,
    'deep': deep,
    if (rootsByDrive.isNotEmpty) 'rootsByDrive': rootsByDrive,
    if (lastDrive != null) 'lastDrive': lastDrive,
  };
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
