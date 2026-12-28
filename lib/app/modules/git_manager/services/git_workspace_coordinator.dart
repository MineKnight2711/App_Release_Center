import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../services/release_runner_service.dart';
import '../models/git_repo_entry.dart';
import '../models/git_repo_state.dart';
import 'git_backend.dart';

typedef WorkspaceBusyChecker = String? Function(String normalizedRepoPath);

/// Coordinates Git write operations and paused-repo disk cleanup against
/// concurrent builds, Fastlane workflows, ARF jobs, and parallel Git writes on
/// the same working directory.
class GitWorkspaceCoordinator {
  GitWorkspaceCoordinator({
    ReleaseRunnerService? runner,
    String? Function()? activeProjectPath,
    WorkspaceBusyChecker? extraBusyChecker,
  }) : _runner = runner,
       _activeProjectPath = activeProjectPath,
       _extraBusyChecker = extraBusyChecker;

  final ReleaseRunnerService? _runner;
  final String? Function()? _activeProjectPath;
  final WorkspaceBusyChecker? _extraBusyChecker;

  final Set<String> _activeWrites = <String>{};

  static String normalizePath(String path) {
    final abs = p.normalize(p.absolute(path));
    try {
      if (Directory(abs).existsSync()) {
        return p.normalize(Directory(abs).resolveSymbolicLinksSync());
      }
    } on FileSystemException {
      // Keep normalized path when symlink resolution fails.
    }
    return abs;
  }

  static bool pathsOverlap(String a, String b) {
    final na = normalizePath(a);
    final nb = normalizePath(b);
    return p.equals(na, nb) || p.isWithin(na, nb) || p.isWithin(nb, na);
  }

  /// Returns a human-readable reason why [repoPath] cannot be written right
  /// now, or `null` when it is safe to proceed.
  String? busyReasonFor(String repoPath) {
    final normalized = normalizePath(repoPath);
    if (_activeWrites.any((active) => pathsOverlap(active, normalized))) {
      return 'Đang có thao tác Git hoặc dọn dung lượng chạy trên cùng thư mục này.';
    }

    final runner = _runner;
    if (runner != null && runner.isBusy) {
      final activeScript = runner.activeScriptPath.value.trim();
      final activeProject = _activeProjectPath?.call()?.trim() ?? '';
      if ((activeScript.isNotEmpty &&
              p.isAbsolute(activeScript) &&
              pathsOverlap(activeScript, normalized)) ||
          (activeProject.isNotEmpty &&
              pathsOverlap(activeProject, normalized))) {
        return 'Đang có tiến trình build/release (${runner.status.value}) chạy trên cùng thư mục làm việc. Hãy chờ xong rồi thử lại.';
      }
    }

    final extra = _extraBusyChecker?.call(normalized);
    if (extra != null && extra.trim().isNotEmpty) return extra.trim();
    return null;
  }

  /// Executes a coordinated write operation on [repoPath]:
  /// 1. Checks no build / ARF / Git write overlaps [repoPath].
  /// 2. Re-inspects repo identity, branch & HEAD before writing.
  /// 3. Runs [action] while holding the per-workspace lock.
  /// 4. On any error, re-reads repo status and returns a structured
  ///    [GitOperationOutcome] naming which steps already finished.
  Future<GitOperationOutcome> runCoordinatedWrite({
    required GitBackend backend,
    required GitRepoEntry repo,
    required String repoPath,
    String? expectedBranch,
    String? expectedHeadOid,
    required Future<({
      List<String> stepsCompleted,
      String? prUrl,
      bool prAlreadyExists,
    })> Function(GitRepoStatus preflightStatus) action,
  }) async {
    final busy = busyReasonFor(repoPath);
    if (busy != null) {
      return GitOperationOutcome(
        succeeded: false,
        error: busy,
      );
    }

    final lockKey = normalizePath(repoPath);
    _activeWrites.add(lockKey);
    final completedSteps = <String>[];
    try {
      final preflight = await backend.inspect(repoPath);
      if (preflight.remoteUrl.isNotEmpty &&
          repo.remoteUrl.isNotEmpty &&
          !GitRepoIdentity.sameRepository(preflight.remoteUrl, repo.remoteUrl)) {
        return GitOperationOutcome(
          succeeded: false,
          error:
              'Remote hiện tại (${preflight.remoteUrl}) không khớp repo "${repo.name}" (${repo.remoteUrl}).',
          status: preflight,
        );
      }
      if (expectedBranch != null &&
          expectedBranch.isNotEmpty &&
          preflight.branch != expectedBranch) {
        return GitOperationOutcome(
          succeeded: false,
          error:
              'Nhánh hiện tại đã đổi thành "${preflight.branch}" (trước đó là "$expectedBranch"). Đã làm mới trạng thái — hãy kiểm tra lại trước khi thao tác.',
          status: preflight,
        );
      }
      if (expectedHeadOid != null &&
          expectedHeadOid.isNotEmpty &&
          preflight.headOid.isNotEmpty &&
          preflight.headOid != expectedHeadOid) {
        return GitOperationOutcome(
          succeeded: false,
          error:
              'HEAD đã thay đổi từ ${expectedHeadOid.substring(0, expectedHeadOid.length >= 7 ? 7 : expectedHeadOid.length)} sang ${preflight.shortHead}. Đã làm mới trạng thái — hãy kiểm tra lại.',
          status: preflight,
        );
      }

      final result = await action(preflight);
      completedSteps.addAll(result.stepsCompleted);
      final refreshed = await _safeInspect(backend, repoPath);
      return GitOperationOutcome(
        succeeded: true,
        stepsCompleted: completedSteps,
        status: refreshed,
        prUrl: result.prUrl,
        prAlreadyExists: result.prAlreadyExists,
      );
    } on GitOperationException catch (e) {
      final refreshed = await _safeInspect(backend, repoPath);
      return GitOperationOutcome(
        succeeded: false,
        stepsCompleted: completedSteps,
        error: e.message,
        status: refreshed,
        hasMergeConflict: e.hasMergeConflict || (refreshed?.hasMergeConflict ?? false),
        pushRejected: e.pushRejected,
        branchNotMerged: e.branchNotMerged,
      );
    } catch (e) {
      final refreshed = await _safeInspect(backend, repoPath);
      return GitOperationOutcome(
        succeeded: false,
        stepsCompleted: completedSteps,
        error: '$e',
        status: refreshed,
      );
    } finally {
      _activeWrites.remove(lockKey);
    }
  }

  /// Acquires the workspace lock around a non-Git mutation (such as paused-repo
  /// disk cleanup) so it cannot run while a build or Git write is active.
  Future<T> runExclusive<T>(
    String repoPath,
    Future<T> Function() action,
  ) async {
    final busy = busyReasonFor(repoPath);
    if (busy != null) {
      throw GitOperationException(busy, code: 'workspace_busy');
    }
    final lockKey = normalizePath(repoPath);
    _activeWrites.add(lockKey);
    try {
      return await action();
    } finally {
      _activeWrites.remove(lockKey);
    }
  }

  Future<GitRepoStatus?> _safeInspect(GitBackend backend, String repoPath) async {
    try {
      return await backend.inspect(repoPath);
    } catch (_) {
      return null;
    }
  }
}
