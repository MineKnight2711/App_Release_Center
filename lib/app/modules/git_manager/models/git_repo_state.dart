/// One modified, staged, untracked, or conflicted file in a Git repository.
class GitFileChange {
  const GitFileChange({
    required this.path,
    required this.indexStatus,
    required this.workTreeStatus,
    this.originalPath,
  });

  final String path;
  final String indexStatus;
  final String workTreeStatus;
  final String? originalPath;

  bool get isUntracked => indexStatus == '?' && workTreeStatus == '?';

  bool get isConflicted =>
      indexStatus == 'U' ||
      workTreeStatus == 'U' ||
      (indexStatus == 'A' && workTreeStatus == 'A') ||
      (indexStatus == 'D' && workTreeStatus == 'D');

  bool get isStaged =>
      !isUntracked && indexStatus.trim().isNotEmpty && indexStatus != ' ';

  bool get isUnstaged =>
      isUntracked ||
      (workTreeStatus.trim().isNotEmpty && workTreeStatus != ' ');

  /// True when the same file has changes in BOTH the Git index (staged) and
  /// the working tree (unstaged). Committing must commit only the index part
  /// and preserve the unstaged working-tree edits.
  bool get hasBothStagedAndUnstaged => isStaged && isUnstaged && !isUntracked;

  String get shortBadge {
    if (isConflicted) return 'CONFLICT';
    if (isUntracked) return 'U';
    if (hasBothStagedAndUnstaged) return '$indexStatus/$workTreeStatus';
    return isStaged ? indexStatus : workTreeStatus;
  }
}

class GitCommitSummary {
  const GitCommitSummary({
    required this.hash,
    required this.shortHash,
    required this.subject,
    required this.author,
    required this.relativeDate,
    this.dateIso = '',
  });

  final String hash;
  final String shortHash;
  final String subject;
  final String author;
  final String relativeDate;
  final String dateIso;
}

class GitBranchInfo {
  const GitBranchInfo({
    required this.name,
    this.isCurrent = false,
    this.isRemote = false,
    this.upstream,
    this.ahead = 0,
    this.behind = 0,
  });

  final String name;
  final bool isCurrent;
  final bool isRemote;
  final String? upstream;
  final int ahead;
  final int behind;
}

class GitStashEntry {
  const GitStashEntry({
    required this.index,
    required this.ref,
    required this.message,
    this.date = '',
  });

  final int index;
  final String ref;
  final String message;
  final String date;
}

/// Complete live snapshot of a linked Git working tree.
class GitRepoStatus {
  const GitRepoStatus({
    required this.repoPath,
    required this.branch,
    required this.headOid,
    this.isDetachedHead = false,
    this.defaultBranch = 'main',
    this.remoteName = 'origin',
    this.remoteUrl = '',
    this.upstream,
    this.ahead = 0,
    this.behind = 0,
    this.files = const [],
    this.recentCommits = const [],
    this.branches = const [],
    this.stashes = const [],
    this.hasMergeConflict = false,
    this.isMergeInProgress = false,
    this.worktreeGitDir,
  });

  final String repoPath;
  final String branch;
  final String headOid;
  final bool isDetachedHead;
  final String defaultBranch;
  final String remoteName;
  final String remoteUrl;
  final String? upstream;
  final int ahead;
  final int behind;
  final List<GitFileChange> files;
  final List<GitCommitSummary> recentCommits;
  final List<GitBranchInfo> branches;
  final List<GitStashEntry> stashes;
  final bool hasMergeConflict;
  final bool isMergeInProgress;

  /// Non-null when this directory is a Git worktree whose metadata `.git`
  /// directory lives outside [repoPath].
  final String? worktreeGitDir;

  bool get isClean => files.isEmpty;
  int get stagedCount => files.where((f) => f.isStaged).length;
  int get unstagedCount => files.where((f) => f.isUnstaged).length;
  int get conflictCount => files.where((f) => f.isConflicted).length;
  String get shortHead => headOid.length >= 7 ? headOid.substring(0, 7) : headOid;

  List<GitBranchInfo> get localBranches =>
      branches.where((b) => !b.isRemote).toList(growable: false);

  List<GitBranchInfo> get remoteBranches =>
      branches.where((b) => b.isRemote).toList(growable: false);
}

/// Structured result of a Git write or multi-step workflow, always carrying
/// which steps finished and refreshed repo state on failure.
class GitOperationOutcome {
  const GitOperationOutcome({
    required this.succeeded,
    this.stepsCompleted = const [],
    this.error,
    this.status,
    this.prUrl,
    this.prAlreadyExists = false,
    this.hasMergeConflict = false,
    this.pushRejected = false,
    this.branchNotMerged = false,
  });

  final bool succeeded;
  final List<String> stepsCompleted;
  final String? error;
  final GitRepoStatus? status;
  final String? prUrl;
  final bool prAlreadyExists;
  final bool hasMergeConflict;
  final bool pushRejected;
  final bool branchNotMerged;
}

class GitOperationException implements Exception {
  const GitOperationException(
    this.message, {
    this.code = 'git_error',
    this.hasMergeConflict = false,
    this.pushRejected = false,
    this.branchNotMerged = false,
    this.needsBookmarkReselect = false,
    this.worktreeMetadataPath,
  });

  final String message;
  final String code;
  final bool hasMergeConflict;
  final bool pushRejected;
  final bool branchNotMerged;
  final bool needsBookmarkReselect;
  final String? worktreeMetadataPath;

  @override
  String toString() => message;
}
