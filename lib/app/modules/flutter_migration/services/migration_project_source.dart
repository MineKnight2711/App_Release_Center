import 'dart:io';

import 'package:app_management_center/app/controllers/home_controller.dart';
import 'package:app_management_center/app/modules/git_manager/services/git_catalog_store.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:file_selector/file_selector.dart' as file_selector;
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/migration_models.dart';

/// Aggregates local Flutter Android projects from AMC's active workspace,
/// recent projects, saved store/Git Manager catalogs, and user-picked folders.
class MigrationProjectSource {
  MigrationProjectSource({
    ProjectStoreService? store,
    GitCatalogStore? gitCatalogStore,
    String? Function()? activeProjectPathReader,
    Future<SharedPreferences> Function()? prefsLoader,
    Future<String?> Function({String? initialDirectory})? directoryPicker,
  }) : _store = store,
       _gitCatalogStore = gitCatalogStore,
       _activeProjectPathReader = activeProjectPathReader,
       _prefsLoader = prefsLoader ?? SharedPreferences.getInstance,
       _directoryPicker = directoryPicker;

  static const _customFoldersPrefKey = 'flutter_migration_custom_projects_v1';

  final ProjectStoreService? _store;
  final GitCatalogStore? _gitCatalogStore;
  final String? Function()? _activeProjectPathReader;
  final Future<SharedPreferences> Function() _prefsLoader;
  final Future<String?> Function({String? initialDirectory})? _directoryPicker;

  Future<List<MigrationProjectCandidate>> loadCandidates() async {
    final result = <MigrationProjectCandidate>[];
    final seen = <String>{};

    void tryAdd(String? rawPath, MigrationProjectOrigin origin, {String? name}) {
      if (rawPath == null || rawPath.trim().isEmpty) return;
      final normalized = p.normalize(rawPath.trim());
      final key = normalized.toLowerCase();
      if (!seen.add(key)) return;

      final dir = Directory(normalized);
      if (!dir.existsSync()) return;

      final pubspecFile = File(p.join(normalized, 'pubspec.yaml'));
      final androidDir = Directory(p.join(normalized, 'android'));
      final hasPubspec = pubspecFile.existsSync();
      final hasAndroid = androidDir.existsSync();
      if (!hasPubspec || !hasAndroid) return;

      final pkgName = _readPubspecName(pubspecFile);
      result.add(
        MigrationProjectCandidate(
          path: normalized,
          name: (name != null && name.trim().isNotEmpty)
              ? name.trim()
              : p.basename(normalized),
          origin: origin,
          hasPubspec: hasPubspec,
          hasAndroid: hasAndroid,
          packageName: pkgName,
        ),
      );
    }

    // 1. Currently open project in AMC.
    final activePath = _activeProjectPathReader != null
        ? _activeProjectPathReader()
        : (Get.isRegistered<HomeController>()
              ? Get.find<HomeController>().project.value?.path
              : null);
    tryAdd(activePath, MigrationProjectOrigin.active);

    // 2. Recent projects + saved CH Play / App Store projects.
    final store =
        _store ??
        (Get.isRegistered<ProjectStoreService>()
            ? Get.find<ProjectStoreService>()
            : null);
    if (store != null) {
      tryAdd(store.lastProjectPath, MigrationProjectOrigin.recent);
      for (final recent in store.recentProjectPaths) {
        tryAdd(recent, MigrationProjectOrigin.recent);
      }
      for (final chPlay in store.chPlayProjects) {
        tryAdd(chPlay.path, MigrationProjectOrigin.store, name: chPlay.name);
      }
      for (final appStore in store.appStoreProjects) {
        tryAdd(appStore.path, MigrationProjectOrigin.store, name: appStore.name);
      }
    }

    // 3. Local Git Manager catalog entries (if available).
    try {
      final catalogStore = _gitCatalogStore ?? GitCatalogStore();
      final repos = await catalogStore.load(autoDiscoverLocal: !isMacStoreBuild);
      for (final repo in repos) {
        if (repo.localPath != null && repo.localPath!.trim().isNotEmpty) {
          tryAdd(
            repo.localPath,
            MigrationProjectOrigin.gitCatalog,
            name: repo.name,
          );
        }
      }
    } catch (_) {
      // Git catalog is optional; never block migration discovery on it.
    }

    // 4. Custom folders previously picked inside Migration Flutter Android.
    try {
      final prefs = await _prefsLoader();
      final saved = prefs.getStringList(_customFoldersPrefKey) ?? const [];
      for (final customPath in saved) {
        tryAdd(customPath, MigrationProjectOrigin.folderPicker);
      }
    } catch (_) {
      // Ignore storage read errors in minimal test setups.
    }

    return result;
  }

  /// Opens the platform directory picker, validates that the folder is a
  /// Flutter Android project, persists it, and returns the candidate.
  Future<({MigrationProjectCandidate? candidate, String? error})>
  pickAndAddProject({String? initialDirectory}) async {
    final String? picked;
    if (_directoryPicker != null) {
      picked = await _directoryPicker(initialDirectory: initialDirectory);
    } else if (isMacStoreBuild) {
      picked = await MacStoreRepositoryAccess.pick(
        title: 'Chọn thư mục project Flutter Android',
        initialDirectory: initialDirectory,
      );
    } else {
      picked = await file_selector.getDirectoryPath(
        confirmButtonText: 'Chọn project',
        initialDirectory: initialDirectory,
      );
    }

    if (picked == null || picked.trim().isEmpty) {
      return (candidate: null, error: null);
    }
    return addCustomProjectPath(picked);
  }

  Future<({MigrationProjectCandidate? candidate, String? error})>
  addCustomProjectPath(String rawPath) async {
    final normalized = p.normalize(rawPath.trim());
    final dir = Directory(normalized);
    if (!dir.existsSync()) {
      return (
        candidate: null,
        error: 'Thư mục không tồn tại: $normalized',
      );
    }
    final pubspec = File(p.join(normalized, 'pubspec.yaml'));
    if (!pubspec.existsSync()) {
      return (
        candidate: null,
        error: 'Thư mục không có pubspec.yaml (không phải project Flutter): $normalized',
      );
    }
    final androidDir = Directory(p.join(normalized, 'android'));
    if (!androidDir.existsSync()) {
      return (
        candidate: null,
        error: 'Project không có thư mục android/: $normalized',
      );
    }

    try {
      final prefs = await _prefsLoader();
      final existing = prefs.getStringList(_customFoldersPrefKey) ?? const [];
      final lower = normalized.toLowerCase();
      final next = [
        normalized,
        ...existing.where((e) => p.normalize(e).toLowerCase() != lower),
      ].take(32).toList();
      await prefs.setStringList(_customFoldersPrefKey, next);
    } catch (_) {
      // Non-fatal if preferences are unavailable.
    }

    return (
      candidate: MigrationProjectCandidate(
        path: normalized,
        name: p.basename(normalized),
        origin: MigrationProjectOrigin.folderPicker,
        hasPubspec: true,
        hasAndroid: true,
        packageName: _readPubspecName(pubspec),
      ),
      error: null,
    );
  }

  Future<void> removeCustomProjectPath(String path) async {
    try {
      final prefs = await _prefsLoader();
      final existing = prefs.getStringList(_customFoldersPrefKey) ?? const [];
      final lower = p.normalize(path).toLowerCase();
      final next = existing
          .where((e) => p.normalize(e).toLowerCase() != lower)
          .toList();
      await prefs.setStringList(_customFoldersPrefKey, next);
    } catch (_) {
      // Non-fatal.
    }
  }

  static String _readPubspecName(File pubspec) {
    try {
      for (final line in pubspec.readAsLinesSync()) {
        final match = RegExp(r'^\s*name\s*:\s*([^\s#]+)').firstMatch(line);
        if (match != null) {
          return match.group(1)!.replaceAll(RegExp(r'''^['"]|['"]$'''), '');
        }
      }
    } on FileSystemException {
      return '';
    }
    return '';
  }
}
