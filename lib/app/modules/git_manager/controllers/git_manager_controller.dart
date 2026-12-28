import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../../services/mac_store_repository_access.dart';
import '../../disk_cleaner/models/cleaner_item.dart';
import '../models/git_cleanup_models.dart';
import '../models/git_repo_entry.dart';
import '../models/git_repo_state.dart';
import '../services/git_backend.dart';
import '../services/git_catalog_seed.dart';
import '../services/git_catalog_store.dart';
import '../services/git_cli_backend.dart';
import '../services/git_pause_cleanup_service.dart';
import '../services/git_workspace_coordinator.dart';
import '../services/github_pr_service.dart';
import '../services/mac_store_git_backend.dart';

enum GitLocalFilter { all, linked, missing }

typedef GitDirectoryPicker =
    Future<String?> Function({
      required String title,
      String? initialDirectory,
    });

/// Inspection snapshot returned when picking a local folder inside the
/// Add/Edit Repository dialog.
class GitLocalFolderInspection {
  const GitLocalFolderInspection({
    required this.path,
    required this.isGitRepo,
    this.remoteUrl,
    this.suggestedName = '',
    this.suggestedGroup = GitRepoGroup.extended,
    this.suggestedRelativePath,
    this.branch,
    this.existingEntry,
    this.error,
  });

  final String path;
  final bool isGitRepo;
  final String? remoteUrl;
  final String suggestedName;
  final GitRepoGroup suggestedGroup;
  final String? suggestedRelativePath;
  final String? branch;
  final GitRepoEntry? existingEntry;
  final String? error;
}

/// One local Git repository discovered while scanning a parent directory.
class DiscoveredLocalGitRepo {
  DiscoveredLocalGitRepo({
    required this.path,
    required this.name,
    required this.group,
    this.remoteUrl = '',
    this.suggestedRelativePath,
    this.existingUnlinkedEntry,
    this.selected = true,
  });

  final String path;
  final String name;
  GitRepoGroup group;
  final String remoteUrl;
  final String? suggestedRelativePath;

  /// Non-null when this local folder matches a catalog entry that does not
  /// have a linked [GitRepoEntry.localPath] yet (so selecting it links the
  /// existing entry instead of creating a duplicate).
  final GitRepoEntry? existingUnlinkedEntry;
  bool selected;

  String get displayRemote =>
      GitRepoIdentity.tryParse(remoteUrl)?.fullName ??
      (remoteUrl.isNotEmpty ? remoteUrl : 'Local repo (chưa có remote)');
}

/// Owns the Git Manager catalog, repository inspection, Git write workflows,
/// GitHub PR creation, and paused-repo disk cleanup.
class GitManagerController extends ChangeNotifier {
  GitManagerController({
    GitCatalogStore? store,
    GitBackend? backend,
    GitHubPrService? github,
    GitWorkspaceCoordinator? coordinator,
    GitPauseCleanupService? cleanup,
    GitDirectoryPicker? directoryPicker,
  }) : _backend =
           backend ?? (isMacStoreBuild ? MacStoreGitBackend() : GitCliBackend()),
       _github = github ?? GitHubPrService(),
       _coordinator = coordinator ?? GitWorkspaceCoordinator(),
       _directoryPicker = directoryPicker {
    _store = store ?? GitCatalogStore(readRemoteOrigin: _backend.readRemoteUrl);
    _cleanup =
        cleanup ??
        GitPauseCleanupService(backend: _backend, coordinator: _coordinator);
  }

  late final GitCatalogStore _store;
  final GitBackend _backend;
  final GitHubPrService _github;
  final GitWorkspaceCoordinator _coordinator;
  final GitDirectoryPicker? _directoryPicker;
  late final GitPauseCleanupService _cleanup;

  static const _scanIgnoredDirs = <String>{
    '.git',
    '.dart_tool',
    '.gradle',
    '.idea',
    '.vscode',
    '.symlinks',
    '.fvm',
    'build',
    'node_modules',
    'Pods',
    'DerivedData',
    'ios',
    'android',
    'macos',
    'windows',
    'linux',
    'web',
    'lib',
    'test',
  };

  GitBackend get backend => _backend;
  GitHubPrService get github => _github;
  GitCatalogStore get store => _store;

  List<GitRepoEntry> entries = const [];
  String? selectedKey;
  final Map<String, GitRepoStatus> statusByKey = {};
  final Map<String, String> errorByKey = {};
  final Map<String, GitHubRepoAccessStatus> repoAccessByKey = {};

  // Filters
  String searchQuery = '';
  GitRepoGroup? groupFilter;
  GitMaintenanceStatus? maintenanceFilter;
  bool onlyDeployed = false;
  GitLocalFilter localFilter = GitLocalFilter.all;

  // Selected diff state
  String? selectedFilePath;
  bool diffStaged = false;
  String diffText = '';
  bool isLoadingDiff = false;

  // Live operation feedback
  bool isLoadingCatalog = false;
  bool isInspecting = false;
  bool isBusy = false;
  String busyLabel = '';
  String statusBanner = '';
  String errorBanner = '';
  bool needsBookmarkReselect = false;
  String? worktreeMetadataPath;
  List<String> resumeRestoreCommands = const [];

  GitHubAccountStatus githubAccount = const GitHubAccountStatus(
    authenticated: false,
  );

  GitRepoEntry? get selectedRepo {
    final key = selectedKey;
    if (key == null) return null;
    for (final entry in entries) {
      if (entry.key == key) return entry;
    }
    return null;
  }

  GitRepoStatus? get selectedStatus =>
      selectedKey == null ? null : statusByKey[selectedKey!];

  GitFileChange? get selectedFileChange {
    final path = selectedFilePath;
    final status = selectedStatus;
    if (path == null || status == null) return null;
    for (final f in status.files) {
      if (f.path == path) return f;
    }
    return null;
  }

  int get linkedCount => entries.where((e) => e.hasLocalPath).length;
  int get missingCount => entries.length - linkedCount;
  int get deployedCount => entries.where((e) => e.isDeployed).length;

  /// Filtered repository list. A repo that is simultaneously `Còn maintain`
  /// and `Đã triển khai` matches both the maintenance filter and the deployed
  /// filter independently.
  List<GitRepoEntry> get filteredEntries {
    final q = searchQuery.trim().toLowerCase();
    return entries
        .where((e) {
          if (groupFilter != null && e.group != groupFilter) return false;
          if (maintenanceFilter != null &&
              e.maintenanceStatus != maintenanceFilter) {
            return false;
          }
          if (onlyDeployed && !e.isDeployed) return false;
          if (localFilter == GitLocalFilter.linked && !e.hasLocalPath) {
            return false;
          }
          if (localFilter == GitLocalFilter.missing && e.hasLocalPath) {
            return false;
          }
          if (q.isNotEmpty) {
            final haystack = [
              e.name,
              e.key,
              e.remoteUrl,
              e.group.label,
              e.localPath ?? '',
              e.suggestedRelativePath ?? '',
              e.notes,
            ].join(' ').toLowerCase();
            if (!haystack.contains(q)) return false;
          }
          return true;
        })
        .toList(growable: false);
  }

  Future<void> initialize() async {
    isLoadingCatalog = true;
    notifyListeners();
    try {
      entries = await _store.load(autoDiscoverLocal: !isMacStoreBuild);
      if (entries.isNotEmpty && selectedKey == null) {
        selectedKey = entries.first.key;
      }
      unawaited(refreshGitHubAuth());
    } finally {
      isLoadingCatalog = false;
      notifyListeners();
    }
    if (selectedRepo?.hasLocalPath == true) {
      await refreshSelectedRepo();
    }
  }

  Future<void> reimportDefaultCatalog() async {
    isLoadingCatalog = true;
    statusBanner = '';
    errorBanner = '';
    notifyListeners();
    try {
      entries = await _store.importEntries(
        GitCatalogSeed.entries(),
        autoDiscoverLocal: !isMacStoreBuild,
      );
      statusBanner =
          'Đã đồng bộ danh mục ${entries.length} repo ($linkedCount có thư mục local, $missingCount chờ liên kết/clone).';
      if (selectedKey == null && entries.isNotEmpty) {
        selectedKey = entries.first.key;
      }
    } catch (e) {
      errorBanner = 'Nhập danh mục thất bại: $e';
    } finally {
      isLoadingCatalog = false;
      notifyListeners();
    }
    if (selectedRepo?.hasLocalPath == true) {
      await refreshSelectedRepo();
    }
  }

  // ------------------------- Filters & Selection --------------------------

  void setSearchQuery(String value) {
    if (searchQuery == value) return;
    searchQuery = value;
    notifyListeners();
  }

  void setGroupFilter(GitRepoGroup? group) {
    groupFilter = group;
    notifyListeners();
  }

  void setMaintenanceFilter(GitMaintenanceStatus? status) {
    maintenanceFilter = status;
    notifyListeners();
  }

  void setOnlyDeployed(bool value) {
    onlyDeployed = value;
    notifyListeners();
  }

  void setLocalFilter(GitLocalFilter value) {
    localFilter = value;
    notifyListeners();
  }

  void clearFilters() {
    searchQuery = '';
    groupFilter = null;
    maintenanceFilter = null;
    onlyDeployed = false;
    localFilter = GitLocalFilter.all;
    notifyListeners();
  }

  Future<void> selectRepo(String key) async {
    if (selectedKey == key) return;
    selectedKey = key;
    selectedFilePath = null;
    diffText = '';
    errorBanner = '';
    statusBanner = '';
    needsBookmarkReselect = false;
    worktreeMetadataPath = null;
    resumeRestoreCommands = const [];
    notifyListeners();
    await refreshSelectedRepo();
  }

  // ------------------------- Inspection & Diff ----------------------------

  Future<void> refreshSelectedRepo() async {
    final repo = selectedRepo;
    if (repo == null || !repo.hasLocalPath) return;
    isInspecting = true;
    needsBookmarkReselect = false;
    worktreeMetadataPath = null;
    errorByKey.remove(repo.key);
    notifyListeners();
    try {
      final status = await _backend.inspect(repo.localPath!);
      statusByKey[repo.key] = status;
      if (selectedFilePath != null &&
          !status.files.any((f) => f.path == selectedFilePath)) {
        selectedFilePath = null;
        diffText = '';
      }
      if (selectedFilePath == null && status.files.isNotEmpty) {
        final first = status.files.first;
        selectedFilePath = first.path;
        diffStaged = first.isStaged && !first.isUnstaged;
      }
      if (selectedFilePath != null) {
        await loadDiff(selectedFilePath!, staged: diffStaged);
      }
    } on GitOperationException catch (e) {
      errorByKey[repo.key] = e.message;
      errorBanner = e.message;
      needsBookmarkReselect = e.needsBookmarkReselect;
      worktreeMetadataPath = e.worktreeMetadataPath;
    } catch (e) {
      errorByKey[repo.key] = '$e';
      errorBanner = '$e';
    } finally {
      isInspecting = false;
      notifyListeners();
    }
  }

  Future<void> selectFile(GitFileChange file, {bool? staged}) async {
    selectedFilePath = file.path;
    if (staged != null) {
      diffStaged = staged;
    } else if (file.hasBothStagedAndUnstaged) {
      diffStaged = false;
    } else {
      diffStaged = file.isStaged && !file.isUnstaged;
    }
    notifyListeners();
    await loadDiff(file.path, staged: diffStaged);
  }

  Future<void> setDiffMode({required bool staged}) async {
    final path = selectedFilePath;
    if (path == null) return;
    diffStaged = staged;
    notifyListeners();
    await loadDiff(path, staged: staged);
  }

  Future<void> loadDiff(String filePath, {required bool staged}) async {
    final repo = selectedRepo;
    if (repo == null || !repo.hasLocalPath) return;
    isLoadingDiff = true;
    notifyListeners();
    try {
      diffText = await _backend.diff(
        repo.localPath!,
        filePath: filePath,
        staged: staged,
      );
    } catch (e) {
      diffText = 'Không đọc được diff: $e';
    } finally {
      isLoadingDiff = false;
      notifyListeners();
    }
  }

  // ------------------------- Linking, Cloning & External Apps -------------

  /// Picks a directory (using security-scoped `NSOpenPanel` on Mac App Store,
  /// or `file_selector` on direct desktop builds).
  Future<String?> pickDirectory({
    required String title,
    String? initialDirectory,
  }) async {
    if (_directoryPicker != null) {
      return _directoryPicker(
        title: title,
        initialDirectory: initialDirectory,
      );
    }
    if (isMacStoreBuild) {
      return MacStoreRepositoryAccess.pick(
        title: title,
        initialDirectory: initialDirectory,
      );
    }
    return getDirectoryPath(
      confirmButtonText: 'Chọn thư mục',
      initialDirectory: initialDirectory,
    );
  }

  // ------------------------- Add / Edit / Remove / Scan Repos -------------

  static String _normPathKey(String path) {
    final normalized = p.normalize(path.trim());
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  static GitRepoGroup inferGroupForPath(String dirPath, {String name = ''}) {
    final haystack = '${dirPath.replaceAll(r'\', '/')} $name'.toLowerCase();
    if (haystack.contains('miniapp') ||
        haystack.contains('mini_app') ||
        haystack.contains('mini-app')) {
      return GitRepoGroup.miniApp;
    }
    if (haystack.contains('kiosk') || haystack.contains('kios_')) {
      return GitRepoGroup.kiosk;
    }
    if (haystack.contains('legacy')) {
      return GitRepoGroup.legacy;
    }
    final hasMobileMarkers =
        File(p.join(dirPath, 'pubspec.yaml')).existsSync() ||
        Directory(p.join(dirPath, 'android')).existsSync() ||
        Directory(p.join(dirPath, 'ios')).existsSync();
    if (hasMobileMarkers) return GitRepoGroup.mobileApp;
    return GitRepoGroup.extended;
  }

  String? _relativeToSourceRoot(String localPath) {
    final root = _store.defaultSourceRoot.trim();
    if (root.isEmpty) return null;
    final cleanLocal = p.normalize(localPath);
    final cleanRoot = p.normalize(root);
    if (!p.isWithin(cleanRoot, cleanLocal)) return null;
    return p.relative(cleanLocal, from: cleanRoot).replaceAll(r'\', '/');
  }

  /// Checks whether a repository matching [remoteUrl] (canonically) or
  /// [localPath] already exists in the catalog.
  GitRepoEntry? findExistingRepo({
    String? remoteUrl,
    String? localPath,
    String? excludeKey,
  }) {
    final excluded = excludeKey?.trim().toLowerCase();
    final canonicalKey = GitRepoIdentity.canonicalKeyOf(remoteUrl);
    final cleanLocal = localPath?.trim() ?? '';
    final targetLocalKey = cleanLocal.isEmpty ? null : _normPathKey(cleanLocal);
    final syntheticLocalKey = cleanLocal.isEmpty
        ? null
        : GitRepoEntry.buildCatalogKey(localPath: p.normalize(cleanLocal));

    for (final entry in entries) {
      if (excluded != null && entry.key.toLowerCase() == excluded) continue;
      if (canonicalKey != null && entry.key.toLowerCase() == canonicalKey) {
        return entry;
      }
      if (syntheticLocalKey != null &&
          entry.key.toLowerCase() == syntheticLocalKey) {
        return entry;
      }
      if (targetLocalKey != null &&
          entry.hasLocalPath &&
          _normPathKey(entry.localPath!) == targetLocalKey) {
        return entry;
      }
    }
    return null;
  }

  Future<bool> _isValidGitDirectory(String cleanPath) async {
    final gitMarker = p.join(cleanPath, '.git');
    if (Directory(gitMarker).existsSync() || File(gitMarker).existsSync()) {
      return true;
    }
    try {
      await _backend.inspect(cleanPath, commitLimit: 1);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Inspects a user-picked local directory so the Add Repo dialog can
  /// auto-fill remote URL, project name, group, and detect duplicates.
  Future<GitLocalFolderInspection> inspectLocalFolderForAdd(
    String folderPath, {
    String? excludeKey,
  }) async {
    final clean = p.normalize(folderPath.trim());
    if (clean.isEmpty || !Directory(clean).existsSync()) {
      return GitLocalFolderInspection(
        path: clean,
        isGitRepo: false,
        error: 'Thư mục không tồn tại: $clean',
      );
    }

    String? remoteUrl = await _backend.readRemoteUrl(clean);
    if (remoteUrl == null || remoteUrl.trim().isEmpty) {
      try {
        remoteUrl = await GitCatalogStore.readOriginUrlFromDir(clean);
      } catch (_) {}
    }
    remoteUrl = remoteUrl?.trim();
    if (remoteUrl != null && remoteUrl.isEmpty) remoteUrl = null;

    var isGitRepo = remoteUrl != null;
    String? branch;
    if (!isGitRepo) {
      isGitRepo = await _isValidGitDirectory(clean);
    }
    if (!isGitRepo) {
      return GitLocalFolderInspection(
        path: clean,
        isGitRepo: false,
        error:
            'Thư mục này không phải Git repository hợp lệ (không tìm thấy .git).',
      );
    }

    try {
      final status = await _backend.inspect(clean, commitLimit: 1);
      branch = status.branch.isEmpty ? null : status.branch;
      if (remoteUrl == null && status.remoteUrl.trim().isNotEmpty) {
        remoteUrl = status.remoteUrl.trim();
      }
    } catch (_) {
      // Unborn/minimal repo is still valid to add.
    }

    final identity = GitRepoIdentity.tryParse(remoteUrl);
    final suggestedName = identity?.repo ?? p.basename(clean);
    final suggestedGroup = inferGroupForPath(clean, name: suggestedName);
    final existing = findExistingRepo(
      remoteUrl: remoteUrl,
      localPath: clean,
      excludeKey: excludeKey,
    );

    return GitLocalFolderInspection(
      path: clean,
      isGitRepo: true,
      remoteUrl: remoteUrl,
      suggestedName: suggestedName,
      suggestedGroup: suggestedGroup,
      suggestedRelativePath: _relativeToSourceRoot(clean),
      branch: branch,
      existingEntry: existing,
    );
  }

  /// Adds a new repository to the Git Manager catalog, persists it, selects
  /// it, and inspects its Git status when a local folder is linked.
  Future<({
    bool added,
    GitRepoEntry? entry,
    GitRepoEntry? existingEntry,
    String? error,
  })>
  addRepo({
    required String name,
    required GitRepoGroup group,
    String remoteUrl = '',
    String? localPath,
    GitMaintenanceStatus maintenanceStatus = GitMaintenanceStatus.unknown,
    GitDeploymentStatus deploymentStatus = GitDeploymentStatus.unknown,
    String notes = '',
  }) async {
    var cleanRemote = remoteUrl.trim();
    final rawLocal = localPath?.trim() ?? '';
    final cleanLocal = rawLocal.isEmpty ? null : p.normalize(rawLocal);

    if (cleanRemote.isEmpty && cleanLocal == null) {
      return (
        added: false,
        entry: null,
        existingEntry: null,
        error: 'Nhập URL Git remote hoặc chọn thư mục Git trên máy.',
      );
    }

    if (cleanRemote.isNotEmpty && GitRepoIdentity.tryParse(cleanRemote) == null) {
      return (
        added: false,
        entry: null,
        existingEntry: null,
        error:
            'URL Git không hợp lệ. VD: https://github.com/owner/repo hoặc git@github.com:owner/repo.git',
      );
    }

    if (cleanLocal != null) {
      if (!Directory(cleanLocal).existsSync()) {
        return (
          added: false,
          entry: null,
          existingEntry: null,
          error: 'Thư mục không tồn tại: $cleanLocal',
        );
      }
      var detectedRemote = await _backend.readRemoteUrl(cleanLocal);
      if (detectedRemote == null || detectedRemote.trim().isEmpty) {
        try {
          detectedRemote = await GitCatalogStore.readOriginUrlFromDir(
            cleanLocal,
          );
        } catch (_) {}
      }
      detectedRemote = detectedRemote?.trim();
      if (detectedRemote != null && detectedRemote.isEmpty) {
        detectedRemote = null;
      }
      final isGit =
          detectedRemote != null || await _isValidGitDirectory(cleanLocal);
      if (!isGit) {
        return (
          added: false,
          entry: null,
          existingEntry: null,
          error:
              'Thư mục đã chọn không phải Git repository hợp lệ (không tìm thấy .git).',
        );
      }
      if (cleanRemote.isEmpty && detectedRemote != null) {
        cleanRemote = detectedRemote;
      } else if (cleanRemote.isNotEmpty &&
          detectedRemote != null &&
          !GitRepoIdentity.sameRepository(detectedRemote, cleanRemote)) {
        return (
          added: false,
          entry: null,
          existingEntry: null,
          error:
              'Remote của thư mục local ($detectedRemote) không khớp URL đã nhập ($cleanRemote).',
        );
      }
    }

    final identity = GitRepoIdentity.tryParse(cleanRemote);
    final effectiveName = name.trim().isNotEmpty
        ? name.trim()
        : (identity?.repo ?? (cleanLocal != null ? p.basename(cleanLocal) : ''));
    if (effectiveName.isEmpty) {
      return (
        added: false,
        entry: null,
        existingEntry: null,
        error: 'Nhập tên hiển thị cho repository.',
      );
    }

    final existing = findExistingRepo(
      remoteUrl: cleanRemote,
      localPath: cleanLocal,
    );
    if (existing != null) {
      return (
        added: false,
        entry: null,
        existingEntry: existing,
        error: 'Repository đã tồn tại trong danh mục: ${existing.name}.',
      );
    }

    final key = GitRepoEntry.buildCatalogKey(
      remoteUrl: cleanRemote,
      localPath: cleanLocal,
      fallback: effectiveName,
    );
    final entry = GitRepoEntry(
      key: key,
      name: effectiveName,
      group: group,
      remoteUrl: cleanRemote,
      suggestedRelativePath: cleanLocal == null
          ? null
          : _relativeToSourceRoot(cleanLocal),
      localPath: cleanLocal,
      maintenanceStatus: maintenanceStatus,
      deploymentStatus: deploymentStatus,
      notes: notes.trim(),
    );

    entries = await _store.upsert(entry);
    selectedKey = entry.key;
    selectedFilePath = null;
    diffText = '';
    errorBanner = '';
    needsBookmarkReselect = false;
    worktreeMetadataPath = null;
    resumeRestoreCommands = const [];
    if (!filteredEntries.any((e) => e.key == entry.key)) {
      searchQuery = '';
      groupFilter = null;
      maintenanceFilter = null;
      onlyDeployed = false;
      localFilter = GitLocalFilter.all;
    }
    statusBanner = 'Đã thêm repo ${entry.name} vào danh mục.';
    notifyListeners();

    if (entry.hasLocalPath) {
      await refreshSelectedRepo();
    }
    return (
      added: true,
      entry: entry,
      existingEntry: null,
      error: null,
    );
  }

  /// Updates an existing catalog repository's metadata (name, group, remote
  /// URL, optional local folder, maintenance/deployment statuses, and notes).
  Future<({bool updated, GitRepoEntry? entry, String? error})> updateRepo(
    GitRepoEntry original, {
    required String name,
    required GitRepoGroup group,
    required String remoteUrl,
    String? localPath,
    required GitMaintenanceStatus maintenanceStatus,
    required GitDeploymentStatus deploymentStatus,
    required String notes,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      return (
        updated: false,
        entry: null,
        error: 'Tên repository không được để trống.',
      );
    }
    final cleanRemote = remoteUrl.trim();
    final rawLocal = localPath?.trim() ?? '';
    final cleanLocal = rawLocal.isEmpty ? null : p.normalize(rawLocal);

    if (cleanRemote.isEmpty && cleanLocal == null) {
      return (
        updated: false,
        entry: null,
        error: 'Cần có URL Git remote hoặc thư mục local.',
      );
    }
    if (cleanRemote.isNotEmpty && GitRepoIdentity.tryParse(cleanRemote) == null) {
      return (
        updated: false,
        entry: null,
        error:
            'URL Git không hợp lệ. VD: https://github.com/owner/repo hoặc git@github.com:owner/repo.git',
      );
    }

    final collision = findExistingRepo(
      remoteUrl: cleanRemote,
      localPath: cleanLocal,
      excludeKey: original.key,
    );
    if (collision != null) {
      return (
        updated: false,
        entry: null,
        error: 'Trùng với repository khác trong danh mục: ${collision.name}.',
      );
    }

    final nextKey = GitRepoEntry.buildCatalogKey(
      remoteUrl: cleanRemote,
      localPath: cleanLocal,
      fallback: original.key,
    );
    final updated = original.copyWith(
      key: nextKey,
      name: cleanName,
      group: group,
      remoteUrl: cleanRemote,
      localPath: cleanLocal,
      clearLocalPath: cleanLocal == null,
      suggestedRelativePath: cleanLocal != null
          ? (_relativeToSourceRoot(cleanLocal) ?? original.suggestedRelativePath)
          : original.suggestedRelativePath,
      maintenanceStatus: maintenanceStatus,
      deploymentStatus: deploymentStatus,
      notes: notes.trim(),
    );

    entries = await _store.upsert(updated, replaceKey: original.key);
    if (original.key != updated.key) {
      final prevStatus = statusByKey.remove(original.key);
      if (prevStatus != null) statusByKey[updated.key] = prevStatus;
      final prevError = errorByKey.remove(original.key);
      if (prevError != null) errorByKey[updated.key] = prevError;
      final prevAccess = repoAccessByKey.remove(original.key);
      if (prevAccess != null) repoAccessByKey[updated.key] = prevAccess;
      if (selectedKey == original.key) {
        selectedKey = updated.key;
      }
    }
    if (!updated.hasLocalPath) {
      statusByKey.remove(updated.key);
      errorByKey.remove(updated.key);
      if (selectedKey == updated.key) {
        selectedFilePath = null;
        diffText = '';
      }
    }
    statusBanner = 'Đã cập nhật thông tin ${updated.name}.';
    errorBanner = '';
    notifyListeners();

    if (selectedKey == updated.key && updated.hasLocalPath) {
      await refreshSelectedRepo();
    }
    return (updated: true, entry: updated, error: null);
  }

  /// Removes a repository from the Git Manager catalog without deleting any
  /// local files on disk.
  Future<void> removeRepo(GitRepoEntry repo) async {
    entries = await _store.remove(repo.key);
    statusByKey.remove(repo.key);
    errorByKey.remove(repo.key);
    repoAccessByKey.remove(repo.key);

    if (selectedKey == repo.key) {
      selectedFilePath = null;
      diffText = '';
      needsBookmarkReselect = false;
      worktreeMetadataPath = null;
      resumeRestoreCommands = const [];
      final visible = filteredEntries;
      selectedKey = visible.isNotEmpty
          ? visible.first.key
          : (entries.isNotEmpty ? entries.first.key : null);
    }
    statusBanner = 'Đã xoá ${repo.name} khỏi danh mục Git Manager.';
    errorBanner = '';
    notifyListeners();

    if (selectedRepo?.hasLocalPath == true) {
      await refreshSelectedRepo();
    }
  }

  /// Shallowly scans [rootDir] for local Git repositories that are not yet
  /// added (or match an unlinked catalog entry). Pure Dart `.git/config` scan
  /// without spawning subprocesses.
  Future<List<DiscoveredLocalGitRepo>> discoverUnaddedLocalRepos(
    String rootDir, {
    int maxDepth = 2,
  }) async {
    final cleanRoot = p.normalize(rootDir.trim());
    if (cleanRoot.isEmpty || !Directory(cleanRoot).existsSync()) {
      return const [];
    }

    final foundPaths = <String>[];
    final seenPathKeys = <String>{};

    void scan(Directory dir, int depth) {
      final normalized = p.normalize(dir.path);
      final pathKey = _normPathKey(normalized);
      final gitMarker = p.join(normalized, '.git');
      if (Directory(gitMarker).existsSync() || File(gitMarker).existsSync()) {
        if (seenPathKeys.add(pathKey)) {
          foundPaths.add(normalized);
        }
        return;
      }
      if (depth >= maxDepth) return;
      List<FileSystemEntity> children;
      try {
        children = dir.listSync(followLinks: false);
      } on FileSystemException {
        return;
      }
      for (final entity in children) {
        if (entity is! Directory) continue;
        final base = p.basename(entity.path);
        if (base.startsWith('.') || _scanIgnoredDirs.contains(base)) continue;
        scan(entity, depth + 1);
      }
    }

    scan(Directory(cleanRoot), 0);

    final results = <DiscoveredLocalGitRepo>[];
    final seenKeys = <String>{};
    for (final repoPath in foundPaths) {
      String? remoteUrl;
      try {
        remoteUrl = await GitCatalogStore.readOriginUrlFromDir(repoPath);
      } catch (_) {}
      remoteUrl = remoteUrl?.trim() ?? '';

      final existing = findExistingRepo(
        remoteUrl: remoteUrl.isEmpty ? null : remoteUrl,
        localPath: repoPath,
      );
      if (existing != null && existing.hasLocalPath) {
        continue;
      }

      final dedupKey =
          GitRepoIdentity.canonicalKeyOf(remoteUrl) ?? _normPathKey(repoPath);
      if (!seenKeys.add(dedupKey)) continue;

      final identity = GitRepoIdentity.tryParse(remoteUrl);
      final name = existing?.name ?? identity?.repo ?? p.basename(repoPath);
      final group = existing?.group ?? inferGroupForPath(repoPath, name: name);
      results.add(
        DiscoveredLocalGitRepo(
          path: repoPath,
          name: name,
          group: group,
          remoteUrl: remoteUrl,
          suggestedRelativePath: _relativeToSourceRoot(repoPath),
          existingUnlinkedEntry: existing,
        ),
      );
    }

    results.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return results;
  }

  /// Adds (or links, when matching an unlinked catalog record) a batch of
  /// repositories discovered via [discoverUnaddedLocalRepos].
  Future<({int addedCount, int linkedCount, GitRepoEntry? firstEntry})>
  addDiscoveredRepos(List<DiscoveredLocalGitRepo> items) async {
    var addedCount = 0;
    var linkedCount = 0;
    GitRepoEntry? firstEntry;

    var current = await _store.load(autoDiscoverLocal: false);
    final byKey = <String, GitRepoEntry>{
      for (final entry in current) entry.key.toLowerCase(): entry,
    };
    final orderedKeys = <String>[
      for (final entry in current) entry.key.toLowerCase(),
    ];

    for (final item in items) {
      final cleanLocal = p.normalize(item.path.trim());
      if (cleanLocal.isEmpty || !Directory(cleanLocal).existsSync()) continue;
      final cleanRemote = item.remoteUrl.trim();
      final existing = item.existingUnlinkedEntry ??
          findExistingRepo(
            remoteUrl: cleanRemote.isEmpty ? null : cleanRemote,
            localPath: cleanLocal,
          );
      if (existing != null) {
        if (!existing.hasLocalPath) {
          final updated = existing.copyWith(localPath: cleanLocal);
          byKey[existing.key.toLowerCase()] = updated;
          linkedCount++;
          firstEntry ??= updated;
        }
        continue;
      }

      final key = GitRepoEntry.buildCatalogKey(
        remoteUrl: cleanRemote,
        localPath: cleanLocal,
        fallback: item.name,
      );
      if (byKey.containsKey(key)) continue;

      final entry = GitRepoEntry(
        key: key,
        name: item.name.trim().isEmpty ? p.basename(cleanLocal) : item.name.trim(),
        group: item.group,
        remoteUrl: cleanRemote,
        suggestedRelativePath: item.suggestedRelativePath,
        localPath: cleanLocal,
      );
      byKey[key] = entry;
      orderedKeys.add(key);
      addedCount++;
      firstEntry ??= entry;
    }

    if (addedCount > 0 || linkedCount > 0) {
      current = [for (final k in orderedKeys) byKey[k]!];
      await _store.save(current);
      entries = current;
      if (firstEntry != null) {
        selectedKey = firstEntry.key;
        selectedFilePath = null;
        diffText = '';
        if (!filteredEntries.any((e) => e.key == firstEntry!.key)) {
          searchQuery = '';
          groupFilter = null;
          maintenanceFilter = null;
          onlyDeployed = false;
          localFilter = GitLocalFilter.all;
        }
      }
      final parts = <String>[
        if (addedCount > 0) 'đã thêm $addedCount repo mới',
        if (linkedCount > 0) 'đã liên kết $linkedCount repo sẵn có',
      ];
      statusBanner = 'Hoàn tất quét: ${parts.join(', ')}.';
      errorBanner = '';
      notifyListeners();
      if (selectedRepo?.hasLocalPath == true) {
        await refreshSelectedRepo();
      }
    }

    return (
      addedCount: addedCount,
      linkedCount: linkedCount,
      firstEntry: firstEntry,
    );
  }

  /// Verifies that [folderPath] is a valid Git repository whose `origin`
  /// remote matches [repo.remoteUrl] (unless [forceMismatch] is true), then
  /// saves the link.
  Future<({bool linked, String? mismatchRemote, String? error})>
  linkLocalFolder(
    GitRepoEntry repo,
    String folderPath, {
    bool forceMismatch = false,
  }) async {
    final clean = p.normalize(folderPath.trim());
    if (clean.isEmpty || !Directory(clean).existsSync()) {
      return (
        linked: false,
        mismatchRemote: null,
        error: 'Thư mục không tồn tại: $clean',
      );
    }

    final remoteUrl = await _backend.readRemoteUrl(clean);
    if (repo.hasRemoteUrl) {
      if (remoteUrl == null || remoteUrl.trim().isEmpty) {
        return (
          linked: false,
          mismatchRemote: null,
          error:
              'Thư mục này chưa có cấu hình Git remote "origin". Hãy chọn đúng thư mục repo.',
        );
      }

      if (!forceMismatch &&
          !GitRepoIdentity.sameRepository(remoteUrl, repo.remoteUrl)) {
        return (
          linked: false,
          mismatchRemote: remoteUrl,
          error:
              'Remote của thư mục ($remoteUrl) không khớp với ${repo.name} (${repo.remoteUrl}).',
        );
      }
    } else if (remoteUrl == null || remoteUrl.trim().isEmpty) {
      final isGit = await _isValidGitDirectory(clean);
      if (!isGit) {
        return (
          linked: false,
          mismatchRemote: null,
          error: 'Thư mục này không phải Git repository hợp lệ.',
        );
      }
    }

    entries = await _store.upsert(repo.copyWith(localPath: clean));
    statusBanner = 'Đã liên kết ${repo.name} → $clean';
    errorBanner = '';
    needsBookmarkReselect = false;
    worktreeMetadataPath = null;
    notifyListeners();
    if (selectedKey == repo.key) {
      await refreshSelectedRepo();
    }
    return (linked: true, mismatchRemote: null, error: null);
  }

  Future<void> unlinkLocalFolder(GitRepoEntry repo) async {
    entries = await _store.upsert(repo.copyWith(clearLocalPath: true));
    statusByKey.remove(repo.key);
    errorByKey.remove(repo.key);
    if (selectedKey == repo.key) {
      selectedFilePath = null;
      diffText = '';
    }
    statusBanner = 'Đã gỡ liên kết thư mục local của ${repo.name}.';
    notifyListeners();
  }

  Future<GitOperationOutcome> cloneRepo(
    GitRepoEntry repo, {
    required String destinationDir,
  }) async {
    final target = p.normalize(destinationDir.trim());
    if (Directory(target).existsSync() &&
        Directory(target).listSync().isNotEmpty) {
      const err = 'Thư mục đích đã tồn tại và không trống.';
      errorBanner = err;
      notifyListeners();
      return const GitOperationOutcome(succeeded: false, error: err);
    }
    return _runBusy('Đang clone ${repo.name}…', () async {
      final token = await _github.readToken();
      await _backend.clone(repo.remoteUrl, target, token: token);
      entries = await _store.upsert(repo.copyWith(localPath: target));
      final status = await _backend.inspect(target);
      statusByKey[repo.key] = status;
      statusBanner = 'Đã clone ${repo.name} vào $target';
      return GitOperationOutcome(
        succeeded: true,
        stepsCompleted: ['Clone ${repo.repoName}'],
        status: status,
      );
    });
  }

  Future<void> openInFinder(String path) async {
    if (Platform.isMacOS) {
      await Process.run('open', [path]);
    } else if (Platform.isWindows) {
      await Process.run('explorer', [path]);
    } else {
      await launchUrl(Uri.file(path));
    }
  }

  Future<void> openInIde(String path, {String ide = 'code'}) async {
    if (Platform.isMacOS) {
      final appName = switch (ide) {
        'cursor' => 'Cursor',
        'android_studio' => 'Android Studio',
        _ => 'Visual Studio Code',
      };
      final res = await Process.run('open', ['-a', appName, path]);
      if (res.exitCode != 0) {
        errorBanner = 'Không mở được $appName. Thử mở bằng Finder hoặc chọn IDE khác.';
        notifyListeners();
      }
      return;
    }
    try {
      await Process.start(ide, [path], runInShell: true);
    } catch (e) {
      errorBanner = 'Không mở được IDE ($ide): $e';
      notifyListeners();
    }
  }

  Future<void> openOnGitHub(GitRepoEntry repo) async {
    final uri = Uri.tryParse(repo.githubWebUrl);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> openUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  // ------------------------- Statuses & Pause Cleanup ---------------------

  /// Updates the repository's maintenance lifecycle.
  ///
  /// When moving to [GitMaintenanceStatus.paused] on a linked repo, returns a
  /// [GitCleanupPreview] so the UI can present the 1-confirmation cleanup
  /// modal (**Dọn ngay** / **Để sau**).
  Future<GitCleanupPreview?> updateMaintenanceStatus(
    GitRepoEntry repo,
    GitMaintenanceStatus next,
  ) async {
    final previous = repo.maintenanceStatus;
    entries = await _store.upsert(repo.copyWith(maintenanceStatus: next));

    if (previous == GitMaintenanceStatus.paused &&
        next == GitMaintenanceStatus.maintaining &&
        repo.hasLocalPath) {
      final cmds = repo.lastRestoreCommands.isNotEmpty
          ? repo.lastRestoreCommands
          : _cleanup.detectRestoreCommands(repo.localPath!);
      resumeRestoreCommands = cmds;
      statusBanner = cmds.isEmpty
          ? 'Đã chuyển ${repo.name} sang Còn maintain.'
          : 'Đã quay lại làm việc với ${repo.name}. Chạy ${cmds.join(' && ')} để khôi phục dependencies.';
    } else {
      resumeRestoreCommands = const [];
      statusBanner = 'Đã đổi bảo trì ${repo.name} → ${next.label}.';
    }
    notifyListeners();

    if (next == GitMaintenanceStatus.paused && repo.hasLocalPath) {
      return previewPauseCleanup(repo.copyWith(maintenanceStatus: next));
    }
    return null;
  }

  Future<void> updateDeploymentStatus(
    GitRepoEntry repo,
    GitDeploymentStatus next,
  ) async {
    entries = await _store.upsert(repo.copyWith(deploymentStatus: next));
    statusBanner = 'Đã cập nhật triển khai ${repo.name} → ${next.label}.';
    notifyListeners();
  }

  Future<void> updateNotes(GitRepoEntry repo, String notes) async {
    entries = await _store.upsert(repo.copyWith(notes: notes.trim()));
    notifyListeners();
  }

  Future<GitCleanupPreview> previewPauseCleanup(GitRepoEntry repo) async {
    isBusy = true;
    busyLabel = 'Đang quét dung lượng có thể dọn của ${repo.name}…';
    notifyListeners();
    try {
      return await _cleanup.preview(repo);
    } finally {
      isBusy = false;
      busyLabel = '';
      notifyListeners();
    }
  }

  Future<GitCleanupResult> executePauseCleanup(
    GitRepoEntry repo,
    GitCleanupPreview preview,
  ) async {
    isBusy = true;
    busyLabel = 'Đang dọn dung lượng cho ${repo.name}…';
    errorBanner = '';
    notifyListeners();
    try {
      final result = await _cleanup.execute(preview);
      entries = await _store.upsert(
        repo.copyWith(
          lastPausedCleanupAt: DateTime.now(),
          lastFreedBytes: result.freedBytes,
          lastRestoreCommands: result.restoreCommands,
        ),
      );
      statusBanner = result.completedAll
          ? 'Đã thu hồi ${formatBytes(result.freedBytes)} (${result.deletedCount} mục) cho ${repo.name}.'
          : 'Đã thu hồi ${formatBytes(result.freedBytes)}, còn ${result.errors.length} mục lỗi.';
      return result;
    } on GitOperationException catch (e) {
      errorBanner = e.message;
      return GitCleanupResult(
        freedBytes: 0,
        deletedCount: 0,
        errors: {repo.name: e.message},
        restoreCommands: preview.restoreCommands,
      );
    } finally {
      isBusy = false;
      busyLabel = '';
      notifyListeners();
      if (selectedKey == repo.key) {
        unawaited(refreshSelectedRepo());
      }
    }
  }

  // ------------------------- Coordinated Git Operations -------------------

  Future<GitOperationOutcome> _runCoordinated(
    String label,
    Future<({
      List<String> stepsCompleted,
      String? prUrl,
      bool prAlreadyExists,
    })> Function(GitRepoEntry repo, String repoPath, GitRepoStatus preflight)
    action, {
    bool pinHeadAndBranch = false,
  }) async {
    final repo = selectedRepo;
    if (repo == null || !repo.hasLocalPath) {
      return const GitOperationOutcome(
        succeeded: false,
        error: 'Repo chưa được liên kết thư mục local.',
      );
    }
    final currentStatus = statusByKey[repo.key];
    return _runBusy(label, () async {
      final outcome = await _coordinator.runCoordinatedWrite(
        backend: _backend,
        repo: repo,
        repoPath: repo.localPath!,
        expectedBranch: pinHeadAndBranch ? currentStatus?.branch : null,
        expectedHeadOid: pinHeadAndBranch ? currentStatus?.headOid : null,
        action: (preflight) => action(repo, repo.localPath!, preflight),
      );
      if (outcome.status != null) {
        statusByKey[repo.key] = outcome.status!;
      }
      if (outcome.succeeded) {
        errorBanner = '';
        statusBanner = outcome.stepsCompleted.isNotEmpty
            ? outcome.stepsCompleted.join(' → ')
            : 'Hoàn tất.';
      } else {
        final partial = outcome.stepsCompleted.isEmpty
            ? ''
            : ' (Đã xong: ${outcome.stepsCompleted.join(', ')})';
        errorBanner = '${outcome.error ?? 'Thao tác Git thất bại.'}$partial';
      }
      return outcome;
    });
  }

  Future<GitOperationOutcome> _runBusy(
    String label,
    Future<GitOperationOutcome> Function() fn,
  ) async {
    isBusy = true;
    busyLabel = label;
    errorBanner = '';
    needsBookmarkReselect = false;
    worktreeMetadataPath = null;
    notifyListeners();
    try {
      return await fn();
    } on GitOperationException catch (e) {
      errorBanner = e.message;
      needsBookmarkReselect = e.needsBookmarkReselect;
      worktreeMetadataPath = e.worktreeMetadataPath;
      return GitOperationOutcome(
        succeeded: false,
        error: e.message,
        hasMergeConflict: e.hasMergeConflict,
        pushRejected: e.pushRejected,
        branchNotMerged: e.branchNotMerged,
      );
    } catch (e) {
      errorBanner = '$e';
      return GitOperationOutcome(succeeded: false, error: '$e');
    } finally {
      isBusy = false;
      busyLabel = '';
      notifyListeners();
      if (selectedFilePath != null && selectedRepo?.hasLocalPath == true) {
        unawaited(loadDiff(selectedFilePath!, staged: diffStaged));
      }
    }
  }

  Future<GitOperationOutcome> stageFiles(List<String> paths) =>
      _runCoordinated('Đang stage…', (repo, path, _) async {
        await _backend.stageFiles(path, paths);
        return (
          stepsCompleted: ['Đã stage ${paths.length} file'],
          prUrl: null,
          prAlreadyExists: false,
        );
      });

  Future<GitOperationOutcome> unstageFiles(List<String> paths) =>
      _runCoordinated('Đang unstage…', (repo, path, _) async {
        await _backend.unstageFiles(path, paths);
        return (
          stepsCompleted: ['Đã unstage ${paths.length} file'],
          prUrl: null,
          prAlreadyExists: false,
        );
      });

  Future<GitOperationOutcome> stageAll() =>
      _runCoordinated('Đang stage tất cả…', (repo, path, _) async {
        await _backend.stageAll(path);
        return (
          stepsCompleted: ['Đã stage tất cả file'],
          prUrl: null,
          prAlreadyExists: false,
        );
      });

  Future<GitOperationOutcome> unstageAll() =>
      _runCoordinated('Đang unstage tất cả…', (repo, path, _) async {
        await _backend.unstageAll(path);
        return (
          stepsCompleted: ['Đã unstage tất cả file'],
          prUrl: null,
          prAlreadyExists: false,
        );
      });

  Future<GitOperationOutcome> commitStaged(String message) =>
      _runCoordinated(
        'Đang commit…',
        (repo, path, preflight) async {
          if (preflight.stagedCount == 0) {
            throw const GitOperationException(
              'Chưa có file nào được stage trong index để commit.',
            );
          }
          final sha = await _backend.commit(path, message);
          return (
            stepsCompleted: ['Đã commit ${sha.isEmpty ? '' : sha}'.trim()],
            prUrl: null,
            prAlreadyExists: false,
          );
        },
        pinHeadAndBranch: true,
      );

  Future<GitOperationOutcome> createBranch(
    String name, {
    String? startPoint,
    bool checkout = true,
  }) => _runCoordinated('Đang tạo nhánh $name…', (repo, path, _) async {
    await _backend.createBranch(
      path,
      name,
      startPoint: startPoint,
      checkout: checkout,
    );
    return (
      stepsCompleted: [
        checkout ? 'Đã tạo & chuyển sang nhánh $name' : 'Đã tạo nhánh $name',
      ],
      prUrl: null,
      prAlreadyExists: false,
    );
  });

  Future<GitOperationOutcome> checkoutBranch(String name) =>
      _runCoordinated('Đang chuyển sang $name…', (repo, path, _) async {
        await _backend.checkoutBranch(path, name);
        return (
          stepsCompleted: ['Đã chuyển sang nhánh $name'],
          prUrl: null,
          prAlreadyExists: false,
        );
      });

  Future<GitOperationOutcome> deleteBranch(
    String name, {
    bool force = false,
  }) => _runCoordinated(
    'Đang xoá nhánh $name…',
    (repo, path, preflight) async {
      final cleanName = name.trim();
      if (cleanName.isEmpty) {
        throw const GitOperationException('Tên nhánh không được để trống.');
      }
      if (!preflight.isDetachedHead && preflight.branch == cleanName) {
        throw GitOperationException(
          'Không thể xoá nhánh đang checkout hiện tại ("$cleanName"). Hãy chuyển sang nhánh khác trước.',
        );
      }
      await _backend.deleteBranch(path, cleanName, force: force);
      return (
        stepsCompleted: [
          force
              ? 'Đã xoá cưỡng bức nhánh local $cleanName'
              : 'Đã xoá nhánh local $cleanName',
        ],
        prUrl: null,
        prAlreadyExists: false,
      );
    },
    pinHeadAndBranch: true,
  );

  Future<GitOperationOutcome> fetch({String remote = 'origin'}) =>
      _runCoordinated('Đang fetch $remote…', (repo, path, _) async {
        final token = await _github.readToken();
        await _backend.fetch(path, remote: remote, token: token);
        return (
          stepsCompleted: ['Đã fetch $remote'],
          prUrl: null,
          prAlreadyExists: false,
        );
      });

  Future<GitOperationOutcome> pull({String remote = 'origin', String? branch}) =>
      _runCoordinated(
        'Đang pull $remote…',
        (repo, path, preflight) async {
          final token = await _github.readToken();
          final target = branch ?? preflight.branch;
          await _backend.pull(path, remote: remote, branch: target, token: token);
          return (
            stepsCompleted: ['Đã pull $remote/$target'],
            prUrl: null,
            prAlreadyExists: false,
          );
        },
        pinHeadAndBranch: true,
      );

  Future<GitOperationOutcome> push({
    String remote = 'origin',
    String? branch,
    bool setUpstream = true,
  }) => _runCoordinated(
    'Đang push lên $remote…',
    (repo, path, preflight) async {
      final token = await _github.readToken();
      final target = branch ?? preflight.branch;
      await _backend.push(
        path,
        remote: remote,
        branch: target,
        setUpstream: setUpstream,
        token: token,
      );
      return (
        stepsCompleted: ['Đã push $target → $remote/$target'],
        prUrl: null,
        prAlreadyExists: false,
      );
    },
    pinHeadAndBranch: true,
  );

  Future<GitOperationOutcome> stashPush({
    String? message,
    bool includeUntracked = false,
  }) => _runCoordinated('Đang stash…', (repo, path, _) async {
    await _backend.stashPush(
      path,
      message: message,
      includeUntracked: includeUntracked,
    );
    return (
      stepsCompleted: ['Đã tạo stash'],
      prUrl: null,
      prAlreadyExists: false,
    );
  });

  Future<GitOperationOutcome> stashPop(int index) =>
      _runCoordinated('Đang stash pop…', (repo, path, _) async {
        await _backend.stashPop(path, index: index);
        return (
          stepsCompleted: ['Đã pop stash@{$index}'],
          prUrl: null,
          prAlreadyExists: false,
        );
      });

  Future<GitOperationOutcome> stashApply(int index) =>
      _runCoordinated('Đang stash apply…', (repo, path, _) async {
        await _backend.stashApply(path, index: index);
        return (
          stepsCompleted: ['Đã apply stash@{$index}'],
          prUrl: null,
          prAlreadyExists: false,
        );
      });

  Future<GitOperationOutcome> stashDrop(int index) =>
      _runCoordinated('Đang xoá stash…', (repo, path, _) async {
        await _backend.stashDrop(path, index: index);
        return (
          stepsCompleted: ['Đã xoá stash@{$index}'],
          prUrl: null,
          prAlreadyExists: false,
        );
      });

  Future<GitOperationOutcome> mergeBranch(String sourceBranch) =>
      _runCoordinated(
        'Đang merge $sourceBranch…',
        (repo, path, preflight) async {
          await _backend.merge(path, sourceBranch);
          return (
            stepsCompleted: ['Đã merge $sourceBranch vào ${preflight.branch}'],
            prUrl: null,
            prAlreadyExists: false,
          );
        },
        pinHeadAndBranch: true,
      );

  Future<GitOperationOutcome> abortMerge() =>
      _runCoordinated('Đang huỷ merge…', (repo, path, _) async {
        await _backend.abortMerge(path);
        return (
          stepsCompleted: ['Đã huỷ merge'],
          prUrl: null,
          prAlreadyExists: false,
        );
      });

  /// Creates a GitHub Pull Request (optionally pushing the head branch first).
  /// When pushing succeeds and PR creation fails (or PR already exists),
  /// accurately reports which steps succeeded.
  Future<GitOperationOutcome> createPullRequest({
    required String title,
    required String baseBranch,
    String body = '',
    bool draft = false,
    bool pushBeforePr = true,
  }) => _runCoordinated(
    'Đang tạo Pull Request…',
    (repo, path, preflight) async {
      final identity = repo.identity;
      if (identity == null) {
        throw const GitOperationException(
          'Không xác định được owner/repo GitHub từ URL remote.',
        );
      }
      final token = await _github.readToken();
      final steps = <String>[];
      if (pushBeforePr) {
        await _backend.push(
          path,
          remote: preflight.remoteName,
          branch: preflight.branch,
          setUpstream: true,
          token: token,
        );
        steps.add('Đã push ${preflight.branch}');
      }
      final pr = await _github.createPullRequest(
        repo: identity,
        title: title,
        head: preflight.branch,
        base: baseBranch,
        body: body,
        draft: draft,
        token: token,
      );
      steps.add(
        pr.alreadyExisted
            ? 'PR #${pr.number} đã tồn tại'
            : 'Đã tạo PR #${pr.number}',
      );
      return (
        stepsCompleted: steps,
        prUrl: pr.htmlUrl,
        prAlreadyExists: pr.alreadyExisted,
      );
    },
    pinHeadAndBranch: true,
  );

  // ------------------------- GitHub Auth & Access Check -------------------

  Future<void> refreshGitHubAuth() async {
    githubAccount = await _github.verifyAuth();
    notifyListeners();
  }

  Future<GitHubAccountStatus> saveGitHubToken(String token) async {
    await _github.saveToken(token);
    githubAccount = await _github.verifyAuth(token: token);
    notifyListeners();
    return githubAccount;
  }

  Future<void> clearGitHubToken() async {
    await _github.clearToken();
    githubAccount = const GitHubAccountStatus(authenticated: false);
    repoAccessByKey.clear();
    notifyListeners();
  }

  Future<GitHubRepoAccessStatus> checkSelectedRepoGitHubAccess() async {
    final repo = selectedRepo;
    final id = repo?.identity;
    if (repo == null || id == null) {
      return const GitHubRepoAccessStatus(
        accessible: false,
        error: 'Repo không có URL GitHub hợp lệ.',
      );
    }
    final status = await _github.checkRepoAccess(id);
    repoAccessByKey[repo.key] = status;
    notifyListeners();
    return status;
  }
}
