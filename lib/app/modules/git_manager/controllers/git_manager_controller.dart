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

/// Owns the Git Manager catalog, repository inspection, Git write workflows,
/// GitHub PR creation, and paused-repo disk cleanup.
class GitManagerController extends ChangeNotifier {
  GitManagerController({
    GitCatalogStore? store,
    GitBackend? backend,
    GitHubPrService? github,
    GitWorkspaceCoordinator? coordinator,
    GitPauseCleanupService? cleanup,
  }) : _backend =
           backend ?? (isMacStoreBuild ? MacStoreGitBackend() : GitCliBackend()),
       _github = github ?? GitHubPrService(),
       _coordinator = coordinator ?? GitWorkspaceCoordinator() {
    _store = store ?? GitCatalogStore(readRemoteOrigin: _backend.readRemoteUrl);
    _cleanup =
        cleanup ??
        GitPauseCleanupService(backend: _backend, coordinator: _coordinator);
  }

  late final GitCatalogStore _store;
  final GitBackend _backend;
  final GitHubPrService _github;
  final GitWorkspaceCoordinator _coordinator;
  late final GitPauseCleanupService _cleanup;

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
