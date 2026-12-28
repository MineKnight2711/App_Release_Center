import 'package:flutter/services.dart';

import '../../../services/mac_store_repository_access.dart';
import '../models/git_repo_state.dart';
import 'git_backend.dart';

/// Mac App Store implementation of [GitBackend] backed by the bundled native
/// `libgit2` bridge (`StoreGitRepository.swift` via `amc/repository_access`).
class MacStoreGitBackend implements GitBackend {
  MacStoreGitBackend({MethodChannel? channel})
    : _channel = channel ?? MacStoreRepositoryAccess.channel;

  final MethodChannel _channel;

  @override
  bool get isSandboxedStoreBackend => true;

  Future<T> _call<T>(String method, Map<String, Object?> args) async {
    try {
      final result = await _channel.invokeMethod<T>(method, args);
      return result as T;
    } on PlatformException catch (e) {
      final code = e.code;
      final needsReselect =
          code == 'repository_access' ||
          code == 'repository_access_readonly' ||
          code == 'repository_access_worktree';
      throw GitOperationException(
        e.message ?? 'Lỗi Git trong bản Store ($code).',
        code: code,
        hasMergeConflict: code == 'merge_conflict',
        pushRejected: code == 'push_rejected',
        branchNotMerged: code == 'branch_not_merged',
        needsBookmarkReselect: needsReselect,
        worktreeMetadataPath: code == 'repository_access_worktree'
            ? e.details?.toString()
            : null,
      );
    }
  }

  @override
  Future<String?> readRemoteUrl(String repoPath) async {
    try {
      return await _channel.invokeMethod<String>('readRemoteUrl', {
        'path': repoPath,
      });
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<GitRepoStatus> inspect(String repoPath, {int commitLimit = 25}) async {
    final raw = await _call<Map<Object?, Object?>>('gitStatus', {
      'path': repoPath,
      'commitLimit': commitLimit,
    });
    final map = Map<String, Object?>.from(raw);
    final files = (map['files'] as List? ?? const [])
        .whereType<Map>()
        .map((m) {
          final item = Map<String, Object?>.from(m);
          return GitFileChange(
            path: (item['path'] as String?) ?? '',
            indexStatus: (item['indexStatus'] as String?) ?? ' ',
            workTreeStatus: (item['workTreeStatus'] as String?) ?? ' ',
          );
        })
        .toList(growable: false);
    final commits = (map['recentCommits'] as List? ?? const [])
        .whereType<Map>()
        .map((m) {
          final item = Map<String, Object?>.from(m);
          return GitCommitSummary(
            hash: (item['hash'] as String?) ?? '',
            shortHash: (item['shortHash'] as String?) ?? '',
            subject: (item['subject'] as String?) ?? '',
            author: (item['author'] as String?) ?? '',
            relativeDate: (item['relativeDate'] as String?) ?? '',
            dateIso: (item['dateIso'] as String?) ?? '',
          );
        })
        .toList(growable: false);
    final branches = (map['branches'] as List? ?? const [])
        .whereType<Map>()
        .map((m) {
          final item = Map<String, Object?>.from(m);
          return GitBranchInfo(
            name: (item['name'] as String?) ?? '',
            isCurrent: item['isCurrent'] == true,
            isRemote: item['isRemote'] == true,
            upstream: item['upstream'] as String?,
            ahead: (item['ahead'] as num?)?.toInt() ?? 0,
            behind: (item['behind'] as num?)?.toInt() ?? 0,
          );
        })
        .toList(growable: false);
    final stashes = (map['stashes'] as List? ?? const [])
        .whereType<Map>()
        .map((m) {
          final item = Map<String, Object?>.from(m);
          return GitStashEntry(
            index: (item['index'] as num?)?.toInt() ?? 0,
            ref: (item['ref'] as String?) ?? '',
            message: (item['message'] as String?) ?? '',
            date: (item['date'] as String?) ?? '',
          );
        })
        .toList(growable: false);

    return GitRepoStatus(
      repoPath: (map['repoPath'] as String?) ?? repoPath,
      branch: (map['branch'] as String?) ?? '',
      headOid: (map['headOid'] as String?) ?? '',
      isDetachedHead: map['isDetachedHead'] == true,
      defaultBranch: (map['defaultBranch'] as String?) ?? 'main',
      remoteName: (map['remoteName'] as String?) ?? 'origin',
      remoteUrl: (map['remoteUrl'] as String?) ?? '',
      upstream: map['upstream'] as String?,
      ahead: (map['ahead'] as num?)?.toInt() ?? 0,
      behind: (map['behind'] as num?)?.toInt() ?? 0,
      files: files,
      recentCommits: commits,
      branches: branches,
      stashes: stashes,
      hasMergeConflict: map['hasMergeConflict'] == true,
      isMergeInProgress: map['isMergeInProgress'] == true,
      worktreeGitDir: map['worktreeGitDir'] as String?,
    );
  }

  @override
  Future<String> diff(
    String repoPath, {
    required String filePath,
    required bool staged,
  }) async {
    return await _call<String?>('gitDiff', {
          'path': repoPath,
          'filePath': filePath,
          'staged': staged,
        }) ??
        '';
  }

  @override
  Future<void> stageFiles(String repoPath, List<String> paths) => _call<Object?>(
    'gitStage',
    {'path': repoPath, 'paths': paths, 'all': false},
  );

  @override
  Future<void> unstageFiles(String repoPath, List<String> paths) =>
      _call<Object?>('gitUnstage', {
        'path': repoPath,
        'paths': paths,
        'all': false,
      });

  @override
  Future<void> stageAll(String repoPath) =>
      _call<Object?>('gitStage', {'path': repoPath, 'paths': const <String>[], 'all': true});

  @override
  Future<void> unstageAll(String repoPath) =>
      _call<Object?>('gitUnstage', {'path': repoPath, 'paths': const <String>[], 'all': true});

  @override
  Future<String> commit(String repoPath, String message) async {
    return await _call<String?>('gitCommit', {
          'path': repoPath,
          'message': message,
        }) ??
        '';
  }

  @override
  Future<void> createBranch(
    String repoPath,
    String branchName, {
    String? startPoint,
    bool checkout = true,
  }) => _call<Object?>('gitCreateBranch', {
    'path': repoPath,
    'branchName': branchName,
    'startPoint': ?startPoint,
    'checkout': checkout,
  });

  @override
  Future<void> checkoutBranch(String repoPath, String branchName) =>
      _call<Object?>('gitCheckout', {
        'path': repoPath,
        'branchName': branchName,
      });

  @override
  Future<void> deleteBranch(
    String repoPath,
    String branchName, {
    bool force = false,
  }) => _call<Object?>('gitDeleteBranch', {
    'path': repoPath,
    'branchName': branchName,
    'force': force,
  });

  @override
  Future<void> fetch(
    String repoPath, {
    String remote = 'origin',
    String? token,
  }) => _call<Object?>('gitFetch', {
    'path': repoPath,
    'remote': remote,
    'token': ?token,
  });

  @override
  Future<void> pull(
    String repoPath, {
    String remote = 'origin',
    String? branch,
    String? token,
  }) => _call<Object?>('gitPull', {
    'path': repoPath,
    'remote': remote,
    'branch': ?branch,
    'token': ?token,
  });

  @override
  Future<void> push(
    String repoPath, {
    String remote = 'origin',
    String? branch,
    bool setUpstream = true,
    String? token,
  }) => _call<Object?>('gitPush', {
    'path': repoPath,
    'remote': remote,
    'branch': ?branch,
    'setUpstream': setUpstream,
    'token': ?token,
  });

  @override
  Future<void> stashPush(
    String repoPath, {
    String? message,
    bool includeUntracked = false,
  }) => _call<Object?>('gitStash', {
    'path': repoPath,
    'action': 'push',
    'message': ?message,
    'includeUntracked': includeUntracked,
  });

  @override
  Future<void> stashPop(String repoPath, {int index = 0}) => _call<Object?>(
    'gitStash',
    {'path': repoPath, 'action': 'pop', 'index': index},
  );

  @override
  Future<void> stashApply(String repoPath, {int index = 0}) => _call<Object?>(
    'gitStash',
    {'path': repoPath, 'action': 'apply', 'index': index},
  );

  @override
  Future<void> stashDrop(String repoPath, {int index = 0}) => _call<Object?>(
    'gitStash',
    {'path': repoPath, 'action': 'drop', 'index': index},
  );

  @override
  Future<void> merge(String repoPath, String sourceBranch) => _call<Object?>(
    'gitMerge',
    {'path': repoPath, 'sourceBranch': sourceBranch},
  );

  @override
  Future<void> abortMerge(String repoPath) =>
      _call<Object?>('gitAbortMerge', {'path': repoPath});

  @override
  Future<void> clone(
    String remoteUrl,
    String destinationPath, {
    String? token,
  }) => _call<Object?>('gitClone', {
    'remoteUrl': remoteUrl,
    'destinationPath': destinationPath,
    'token': ?token,
  });

  @override
  Future<Set<String>> trackedFilesUnder(
    String repoPath,
    String relativeDir,
  ) async {
    final raw = await _call<List<Object?>?>('gitTrackedFiles', {
      'path': repoPath,
      'relativeDir': relativeDir,
    });
    return (raw ?? const []).whereType<String>().toSet();
  }
}
