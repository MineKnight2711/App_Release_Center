import '../models/git_repo_state.dart';

/// Unified Git operations contract implemented by both:
/// - [GitCliBackend] (Direct macOS & Windows builds using the `git` CLI)
/// - [MacStoreGitBackend] (Mac App Store sandboxed build using bundled `libgit2`)
abstract interface class GitBackend {
  bool get isSandboxedStoreBackend;

  /// Reads the `origin` (or first remote) URL of [repoPath], or `null` when
  /// [repoPath] is not a Git repository.
  Future<String?> readRemoteUrl(String repoPath);

  /// Reads full branch, HEAD, status, recent commits, branches, stashes, and
  /// worktree metadata for [repoPath].
  Future<GitRepoStatus> inspect(String repoPath, {int commitLimit = 25});

  /// Returns unified diff text for [filePath] (staged index vs HEAD when
  /// [staged] is true; working tree vs index when [staged] is false).
  Future<String> diff(
    String repoPath, {
    required String filePath,
    required bool staged,
  });

  Future<void> stageFiles(String repoPath, List<String> paths);
  Future<void> unstageFiles(String repoPath, List<String> paths);
  Future<void> stageAll(String repoPath);
  Future<void> unstageAll(String repoPath);

  /// Commits ONLY what is currently staged in the Git index (preserving any
  /// unstaged working-tree edits).
  Future<String> commit(String repoPath, String message);

  Future<void> createBranch(
    String repoPath,
    String branchName, {
    String? startPoint,
    bool checkout = true,
  });

  Future<void> checkoutBranch(String repoPath, String branchName);

  /// Deletes a local branch (`git branch -d` when [force] is false, or
  /// `git branch -D` when [force] is true).
  Future<void> deleteBranch(
    String repoPath,
    String branchName, {
    bool force = false,
  });

  Future<void> fetch(
    String repoPath, {
    String remote = 'origin',
    String? token,
  });

  Future<void> pull(
    String repoPath, {
    String remote = 'origin',
    String? branch,
    String? token,
  });

  Future<void> push(
    String repoPath, {
    String remote = 'origin',
    String? branch,
    bool setUpstream = true,
    String? token,
  });

  Future<void> stashPush(
    String repoPath, {
    String? message,
    bool includeUntracked = false,
  });

  Future<void> stashPop(String repoPath, {int index = 0});
  Future<void> stashApply(String repoPath, {int index = 0});
  Future<void> stashDrop(String repoPath, {int index = 0});

  Future<void> merge(String repoPath, String sourceBranch);
  Future<void> abortMerge(String repoPath);

  Future<void> clone(
    String remoteUrl,
    String destinationPath, {
    String? token,
  });

  /// Lists paths currently tracked by Git inside [repoPath] (used by pause
  /// cleanup to guarantee tracked files are never deleted).
  Future<Set<String>> trackedFilesUnder(String repoPath, String relativeDir);
}
