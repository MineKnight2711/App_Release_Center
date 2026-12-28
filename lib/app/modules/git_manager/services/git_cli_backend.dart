import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/git_repo_state.dart';
import 'git_backend.dart';

class _GitExecResult {
  const _GitExecResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;
  final String stdout;
  final String stderr;

  String get combinedOutput {
    final err = stderr.trim();
    final out = stdout.trim();
    if (err.isNotEmpty && out.isNotEmpty) return '$err\n$out';
    return err.isNotEmpty ? err : out;
  }
}

/// Direct desktop implementation of [GitBackend] backed by the native `git` CLI.
class GitCliBackend implements GitBackend {
  GitCliBackend({this.executable = 'git'});

  final String executable;

  @override
  bool get isSandboxedStoreBackend => false;

  Future<_GitExecResult> _run(
    List<String> args, {
    String? workingDirectory,
    String? token,
    String? remoteUrlHint,
  }) async {
    final fullArgs = <String>[];
    final cleanToken = token?.trim() ?? '';
    final useHttpsAuth =
        cleanToken.isNotEmpty &&
        (remoteUrlHint == null ||
            remoteUrlHint.startsWith('https://') ||
            remoteUrlHint.startsWith('http://'));
    if (useHttpsAuth) {
      final encoded = base64Encode(utf8.encode('x-access-token:$cleanToken'));
      fullArgs.addAll(['-c', 'http.extraHeader=AUTHORIZATION: basic $encoded']);
    }
    fullArgs.addAll(args);

    final env = <String, String>{
      ...Platform.environment,
      'GIT_TERMINAL_PROMPT': '0',
      'LC_ALL': 'C',
    };

    try {
      final res = await Process.run(
        executable,
        fullArgs,
        workingDirectory: workingDirectory,
        environment: env,
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
        stderrEncoding: const Utf8Codec(allowMalformed: true),
      );
      return _GitExecResult(
        exitCode: res.exitCode,
        stdout: _scrubToken('${res.stdout}', cleanToken),
        stderr: _scrubToken('${res.stderr}', cleanToken),
      );
    } on ProcessException catch (e) {
      throw GitOperationException(
        'Không chạy được Git CLI ($executable): ${e.message}',
        code: 'git_unavailable',
      );
    }
  }

  String _scrubToken(String input, String token) {
    if (token.isEmpty) return input;
    return input.replaceAll(token, '***');
  }

  Future<_GitExecResult> _runRepo(
    String repoPath,
    List<String> args, {
    String? token,
    String? remoteUrlHint,
  }) {
    return _run(
      ['-C', repoPath, ...args],
      token: token,
      remoteUrlHint: remoteUrlHint,
    );
  }

  @override
  Future<String?> readRemoteUrl(String repoPath) async {
    if (!Directory(repoPath).existsSync()) return null;
    final origin = await _runRepo(repoPath, ['remote', 'get-url', 'origin']);
    if (origin.exitCode == 0 && origin.stdout.trim().isNotEmpty) {
      return origin.stdout.trim();
    }
    final remotes = await _runRepo(repoPath, ['remote']);
    if (remotes.exitCode != 0) return null;
    final first = remotes.stdout
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .firstOrNull;
    if (first == null) return null;
    final url = await _runRepo(repoPath, ['remote', 'get-url', first]);
    return url.exitCode == 0 ? url.stdout.trim() : null;
  }

  @override
  Future<GitRepoStatus> inspect(String repoPath, {int commitLimit = 25}) async {
    if (!Directory(repoPath).existsSync()) {
      throw GitOperationException(
        'Thư mục repo không tồn tại: $repoPath',
        code: 'missing_directory',
      );
    }
    final inside = await _runRepo(repoPath, [
      'rev-parse',
      '--is-inside-work-tree',
    ]);
    if (inside.exitCode != 0 || inside.stdout.trim() != 'true') {
      throw GitOperationException(
        'Thư mục không phải Git repository hợp lệ: $repoPath',
        code: 'not_git_repo',
      );
    }

    final results = await Future.wait([
      _runRepo(repoPath, ['status', '--porcelain=v1', '-b', '-uall']),
      _runRepo(repoPath, ['rev-parse', 'HEAD']),
      _runRepo(repoPath, ['remote', 'get-url', 'origin']),
      _runRepo(repoPath, ['symbolic-ref', '--short', 'refs/remotes/origin/HEAD']),
      _runRepo(repoPath, [
        'for-each-ref',
        '--format=%(refname:short)\t%(HEAD)\t%(upstream:short)\t%(upstream:track)',
        'refs/heads',
        'refs/remotes',
      ]),
      _runRepo(repoPath, [
        'log',
        '-n',
        '$commitLimit',
        '--format=%H\x1f%h\x1f%s\x1f%an\x1f%ar\x1f%cI',
      ]),
      _runRepo(repoPath, ['stash', 'list', '--format=%gd\x1f%gs\x1f%cr']),
      _runRepo(repoPath, ['rev-parse', '--git-dir']),
      _runRepo(repoPath, ['rev-parse', '--git-common-dir']),
    ]);

    final statusRes = results[0];
    final headRes = results[1];
    final originRes = results[2];
    final defaultRefRes = results[3];
    final branchesRes = results[4];
    final logRes = results[5];
    final stashRes = results[6];
    final gitDirRes = results[7];
    final commonDirRes = results[8];

    final parsedStatus = parsePorcelainStatus(statusRes.stdout);
    final headOid = headRes.exitCode == 0 ? headRes.stdout.trim() : '';
    final remoteUrl = originRes.exitCode == 0 ? originRes.stdout.trim() : '';
    final branches = parseBranches(branchesRes.stdout);
    final commits = logRes.exitCode == 0
        ? parseCommits(logRes.stdout)
        : const <GitCommitSummary>[];
    final stashes = stashRes.exitCode == 0
        ? parseStashes(stashRes.stdout)
        : const <GitStashEntry>[];

    // Resolve default branch cleanly even when it is not `main` (e.g. master / develop).
    String defaultBranch = '';
    if (defaultRefRes.exitCode == 0) {
      final raw = defaultRefRes.stdout.trim();
      defaultBranch = raw.startsWith('origin/') ? raw.substring(7) : raw;
    }
    if (defaultBranch.isEmpty) {
      final localNames = branches
          .where((b) => !b.isRemote)
          .map((b) => b.name)
          .toSet();
      for (final candidate in const ['main', 'master', 'develop', 'dev']) {
        if (localNames.contains(candidate)) {
          defaultBranch = candidate;
          break;
        }
      }
      if (defaultBranch.isEmpty) {
        defaultBranch = parsedStatus.branch.isNotEmpty
            ? parsedStatus.branch
            : 'main';
      }
    }

    // Detect worktree with external metadata & active MERGE_HEAD.
    String? worktreeGitDir;
    var isMergeInProgress = false;
    if (gitDirRes.exitCode == 0) {
      final rawGitDir = gitDirRes.stdout.trim();
      final resolvedGitDir = p.isAbsolute(rawGitDir)
          ? p.normalize(rawGitDir)
          : p.normalize(p.join(repoPath, rawGitDir));
      isMergeInProgress = File(p.join(resolvedGitDir, 'MERGE_HEAD')).existsSync();
      if (commonDirRes.exitCode == 0) {
        final rawCommon = commonDirRes.stdout.trim();
        final resolvedCommon = p.isAbsolute(rawCommon)
            ? p.normalize(rawCommon)
            : p.normalize(p.join(repoPath, rawCommon));
        if (!p.isWithin(repoPath, resolvedGitDir) ||
            !p.isWithin(repoPath, resolvedCommon)) {
          worktreeGitDir = resolvedCommon;
        }
      }
    }

    final hasConflict = parsedStatus.files.any((f) => f.isConflicted);
    return GitRepoStatus(
      repoPath: repoPath,
      branch: parsedStatus.branch,
      headOid: headOid,
      isDetachedHead: parsedStatus.isDetached,
      defaultBranch: defaultBranch,
      remoteName: 'origin',
      remoteUrl: remoteUrl,
      upstream: parsedStatus.upstream,
      ahead: parsedStatus.ahead,
      behind: parsedStatus.behind,
      files: parsedStatus.files,
      recentCommits: commits,
      branches: branches,
      stashes: stashes,
      hasMergeConflict: hasConflict,
      isMergeInProgress: isMergeInProgress || hasConflict,
      worktreeGitDir: worktreeGitDir,
    );
  }

  @override
  Future<String> diff(
    String repoPath, {
    required String filePath,
    required bool staged,
  }) async {
    final args = staged
        ? ['diff', '--cached', '--no-color', '--', filePath]
        : ['diff', '--no-color', '--', filePath];
    final res = await _runRepo(repoPath, args);
    if (res.exitCode != 0) {
      throw GitOperationException(
        'Không đọc được diff cho $filePath: ${res.combinedOutput}',
      );
    }
    if (res.stdout.trim().isNotEmpty) return res.stdout;

    // For untracked files when viewing unstaged diff, render a safe text preview.
    if (!staged) {
      final file = File(p.join(repoPath, filePath));
      if (file.existsSync()) {
        final len = await file.length();
        if (len > 128 * 1024) {
          return '--- /dev/null\n+++ b/$filePath\n@@ File mới ($len bytes, quá lớn để hiển thị toàn bộ) @@\n';
        }
        try {
          final bytes = await file.readAsBytes();
          if (bytes.contains(0)) {
            return '--- /dev/null\n+++ b/$filePath\n@@ Binary file ($len bytes) @@\n';
          }
          final lines = const Utf8Decoder(
            allowMalformed: true,
          ).convert(bytes).split('\n');
          final buffer = StringBuffer()
            ..writeln('--- /dev/null')
            ..writeln('+++ b/$filePath')
            ..writeln('@@ -0,0 +1,${lines.length} @@');
          for (final line in lines) {
            buffer.writeln('+$line');
          }
          return buffer.toString();
        } catch (_) {
          return '';
        }
      }
    }
    return '';
  }

  @override
  Future<void> stageFiles(String repoPath, List<String> paths) async {
    if (paths.isEmpty) return;
    final res = await _runRepo(repoPath, ['add', '--', ...paths]);
    if (res.exitCode != 0) {
      throw GitOperationException('Stage thất bại: ${res.combinedOutput}');
    }
  }

  @override
  Future<void> unstageFiles(String repoPath, List<String> paths) async {
    if (paths.isEmpty) return;
    // Use `git reset HEAD --` (falls back to `git rm --cached` on unborn HEAD).
    final res = await _runRepo(repoPath, ['reset', 'HEAD', '--', ...paths]);
    if (res.exitCode != 0) {
      final unborn = await _runRepo(repoPath, [
        'rm',
        '--cached',
        '-r',
        '--',
        ...paths,
      ]);
      if (unborn.exitCode != 0) {
        throw GitOperationException('Unstage thất bại: ${res.combinedOutput}');
      }
    }
  }

  @override
  Future<void> stageAll(String repoPath) async {
    final res = await _runRepo(repoPath, ['add', '-A']);
    if (res.exitCode != 0) {
      throw GitOperationException('Stage tất cả thất bại: ${res.combinedOutput}');
    }
  }

  @override
  Future<void> unstageAll(String repoPath) async {
    final res = await _runRepo(repoPath, ['reset', 'HEAD']);
    if (res.exitCode != 0) {
      final unborn = await _runRepo(repoPath, ['rm', '--cached', '-r', '.']);
      if (unborn.exitCode != 0) {
        throw GitOperationException(
          'Unstage tất cả thất bại: ${res.combinedOutput}',
        );
      }
    }
  }

  @override
  Future<String> commit(String repoPath, String message) async {
    final trimmed = message.trim();
    if (trimmed.isEmpty) {
      throw const GitOperationException('Nhập nội dung commit trước khi lưu.');
    }
    final res = await _runRepo(repoPath, ['commit', '-m', trimmed]);
    if (res.exitCode != 0) {
      throw GitOperationException('Commit thất bại: ${res.combinedOutput}');
    }
    final head = await _runRepo(repoPath, ['rev-parse', '--short', 'HEAD']);
    return head.exitCode == 0 ? head.stdout.trim() : '';
  }

  @override
  Future<void> createBranch(
    String repoPath,
    String branchName, {
    String? startPoint,
    bool checkout = true,
  }) async {
    final name = branchName.trim();
    if (name.isEmpty) {
      throw const GitOperationException('Tên nhánh không được để trống.');
    }
    final args = checkout
        ? ['checkout', '-b', name, if (startPoint != null && startPoint.isNotEmpty) startPoint]
        : ['branch', name, if (startPoint != null && startPoint.isNotEmpty) startPoint];
    final res = await _runRepo(repoPath, args);
    if (res.exitCode != 0) {
      throw GitOperationException(
        'Không tạo được nhánh "$name": ${res.combinedOutput}',
      );
    }
  }

  @override
  Future<void> checkoutBranch(String repoPath, String branchName) async {
    final name = branchName.trim();
    final res = await _runRepo(repoPath, ['checkout', name]);
    if (res.exitCode != 0) {
      throw GitOperationException(
        'Không chuyển sang nhánh "$name": ${res.combinedOutput}',
      );
    }
  }

  @override
  Future<void> deleteBranch(
    String repoPath,
    String branchName, {
    bool force = false,
  }) async {
    final name = branchName.trim();
    if (name.isEmpty) {
      throw const GitOperationException('Tên nhánh không được để trống.');
    }
    final res = await _runRepo(repoPath, [
      'branch',
      force ? '-D' : '-d',
      name,
    ]);
    if (res.exitCode != 0) {
      final out = res.combinedOutput;
      final notMerged =
          out.contains('not fully merged') || out.contains('not merged');
      throw GitOperationException(
        notMerged
            ? 'Nhánh "$name" có commit chưa được merge. Dùng tuỳ chọn xoá cưỡng bức (-D) nếu chắc chắn muốn xoá.'
            : 'Không xoá được nhánh "$name": $out',
        code: notMerged ? 'branch_not_merged' : 'git_error',
        branchNotMerged: notMerged,
      );
    }
  }

  @override
  Future<void> fetch(
    String repoPath, {
    String remote = 'origin',
    String? token,
  }) async {
    final url = await readRemoteUrl(repoPath);
    final res = await _runRepo(
      repoPath,
      ['fetch', '--prune', remote],
      token: token,
      remoteUrlHint: url,
    );
    if (res.exitCode != 0) {
      throw GitOperationException('Fetch thất bại: ${res.combinedOutput}');
    }
  }

  @override
  Future<void> pull(
    String repoPath, {
    String remote = 'origin',
    String? branch,
    String? token,
  }) async {
    final url = await readRemoteUrl(repoPath);
    final args = [
      'pull',
      remote,
      if (branch != null && branch.trim().isNotEmpty) branch.trim(),
    ];
    final res = await _runRepo(
      repoPath,
      args,
      token: token,
      remoteUrlHint: url,
    );
    if (res.exitCode != 0) {
      final out = res.combinedOutput;
      final conflict =
          out.contains('CONFLICT') || out.contains('Automatic merge failed');
      throw GitOperationException(
        'Pull thất bại: $out',
        hasMergeConflict: conflict,
      );
    }
  }

  @override
  Future<void> push(
    String repoPath, {
    String remote = 'origin',
    String? branch,
    bool setUpstream = true,
    String? token,
  }) async {
    final url = await readRemoteUrl(repoPath);
    final args = [
      'push',
      if (setUpstream) '-u',
      remote,
      if (branch != null && branch.trim().isNotEmpty) branch.trim(),
    ];
    final res = await _runRepo(
      repoPath,
      args,
      token: token,
      remoteUrlHint: url,
    );
    if (res.exitCode != 0) {
      final out = res.combinedOutput;
      final rejected =
          out.contains('[rejected]') ||
          out.contains('non-fast-forward') ||
          out.contains('fetch first');
      throw GitOperationException(
        rejected
            ? 'Push bị từ chối (remote có commit mới hơn — hãy Fetch/Pull trước).\n$out'
            : 'Push thất bại: $out',
        pushRejected: rejected,
      );
    }
  }

  @override
  Future<void> stashPush(
    String repoPath, {
    String? message,
    bool includeUntracked = false,
  }) async {
    final args = [
      'stash',
      'push',
      if (includeUntracked) '--include-untracked',
      if (message != null && message.trim().isNotEmpty) ...[
        '-m',
        message.trim(),
      ],
    ];
    final res = await _runRepo(repoPath, args);
    if (res.exitCode != 0) {
      throw GitOperationException('Stash thất bại: ${res.combinedOutput}');
    }
  }

  @override
  Future<void> stashPop(String repoPath, {int index = 0}) async {
    final res = await _runRepo(repoPath, ['stash', 'pop', 'stash@{$index}']);
    if (res.exitCode != 0) {
      final out = res.combinedOutput;
      throw GitOperationException(
        'Stash pop thất bại: $out',
        hasMergeConflict: out.contains('CONFLICT'),
      );
    }
  }

  @override
  Future<void> stashApply(String repoPath, {int index = 0}) async {
    final res = await _runRepo(repoPath, ['stash', 'apply', 'stash@{$index}']);
    if (res.exitCode != 0) {
      final out = res.combinedOutput;
      throw GitOperationException(
        'Stash apply thất bại: $out',
        hasMergeConflict: out.contains('CONFLICT'),
      );
    }
  }

  @override
  Future<void> stashDrop(String repoPath, {int index = 0}) async {
    final res = await _runRepo(repoPath, ['stash', 'drop', 'stash@{$index}']);
    if (res.exitCode != 0) {
      throw GitOperationException('Xoá stash thất bại: ${res.combinedOutput}');
    }
  }

  @override
  Future<void> merge(String repoPath, String sourceBranch) async {
    final res = await _runRepo(repoPath, ['merge', sourceBranch.trim()]);
    if (res.exitCode != 0) {
      final out = res.combinedOutput;
      final conflict =
          out.contains('CONFLICT') || out.contains('Automatic merge failed');
      throw GitOperationException(
        conflict
            ? 'Merge có xung đột với "$sourceBranch". Hãy xử lý conflict hoặc bấm Huỷ merge.'
            : 'Merge thất bại: $out',
        hasMergeConflict: conflict,
      );
    }
  }

  @override
  Future<void> abortMerge(String repoPath) async {
    final res = await _runRepo(repoPath, ['merge', '--abort']);
    if (res.exitCode != 0) {
      throw GitOperationException(
        'Không huỷ được merge: ${res.combinedOutput}',
      );
    }
  }

  @override
  Future<void> clone(
    String remoteUrl,
    String destinationPath, {
    String? token,
  }) async {
    final res = await _run(
      ['clone', remoteUrl, destinationPath],
      token: token,
      remoteUrlHint: remoteUrl,
    );
    if (res.exitCode != 0) {
      throw GitOperationException('Clone thất bại: ${res.combinedOutput}');
    }
  }

  @override
  Future<Set<String>> trackedFilesUnder(
    String repoPath,
    String relativeDir,
  ) async {
    final res = await _runRepo(repoPath, ['ls-files', '--', relativeDir]);
    if (res.exitCode != 0) return const {};
    return res.stdout
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toSet();
  }

  // ------------------------- Static Parsers (tested directly) --------------

  static ({
    String branch,
    bool isDetached,
    String? upstream,
    int ahead,
    int behind,
    List<GitFileChange> files,
  })
  parsePorcelainStatus(String output) {
    var branch = '';
    var isDetached = false;
    String? upstream;
    var ahead = 0;
    var behind = 0;
    final files = <GitFileChange>[];

    for (final rawLine in output.split('\n')) {
      final line = rawLine.endsWith('\r')
          ? rawLine.substring(0, rawLine.length - 1)
          : rawLine;
      if (line.isEmpty) continue;
      if (line.startsWith('## ')) {
        final header = line.substring(3).trim();
        if (header.startsWith('HEAD (no branch)') ||
            header.startsWith('HEAD (detached')) {
          branch = 'HEAD';
          isDetached = true;
        } else if (header.startsWith('No commits yet on ')) {
          branch = header.substring('No commits yet on '.length).trim();
        } else {
          final trackMatch = RegExp(r'\[(.+)\]$').firstMatch(header);
          final refPart = trackMatch != null
              ? header.substring(0, trackMatch.start).trim()
              : header;
          if (refPart.contains('...')) {
            final parts = refPart.split('...');
            branch = parts.first.trim();
            upstream = parts.last.trim();
          } else {
            branch = refPart;
          }
          if (trackMatch != null) {
            final track = trackMatch.group(1)!;
            final aheadMatch = RegExp(r'ahead (\d+)').firstMatch(track);
            final behindMatch = RegExp(r'behind (\d+)').firstMatch(track);
            if (aheadMatch != null) {
              ahead = int.tryParse(aheadMatch.group(1)!) ?? 0;
            }
            if (behindMatch != null) {
              behind = int.tryParse(behindMatch.group(1)!) ?? 0;
            }
          }
        }
        continue;
      }

      if (line.length < 4) continue;
      final x = line[0];
      final y = line[1];
      var pathPart = line.substring(3);
      String? originalPath;
      if (pathPart.contains(' -> ')) {
        final arrow = pathPart.split(' -> ');
        originalPath = _unquoteGitPath(arrow.first);
        pathPart = _unquoteGitPath(arrow.last);
      } else {
        pathPart = _unquoteGitPath(pathPart);
      }
      files.add(
        GitFileChange(
          path: pathPart,
          indexStatus: x,
          workTreeStatus: y,
          originalPath: originalPath,
        ),
      );
    }

    return (
      branch: branch,
      isDetached: isDetached,
      upstream: upstream,
      ahead: ahead,
      behind: behind,
      files: files,
    );
  }

  static String _unquoteGitPath(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length >= 2 &&
        trimmed.startsWith('"') &&
        trimmed.endsWith('"')) {
      return trimmed
          .substring(1, trimmed.length - 1)
          .replaceAll(r'\"', '"')
          .replaceAll(r'\\', r'\');
    }
    return trimmed;
  }

  static List<GitBranchInfo> parseBranches(String output) {
    final out = <GitBranchInfo>[];
    for (final rawLine in output.split('\n')) {
      final line = rawLine.trimRight();
      if (line.isEmpty) continue;
      final parts = line.split('\t');
      if (parts.isEmpty) continue;
      final name = parts[0].trim();
      if (name.isEmpty || name.endsWith('/HEAD') || name == 'origin') continue;
      final isCurrent = parts.length > 1 && parts[1].trim() == '*';
      final upstream = parts.length > 2 && parts[2].trim().isNotEmpty
          ? parts[2].trim()
          : null;
      final track = parts.length > 3 ? parts[3] : '';
      final ahead =
          int.tryParse(RegExp(r'ahead (\d+)').firstMatch(track)?.group(1) ?? '') ??
          0;
      final behind =
          int.tryParse(
            RegExp(r'behind (\d+)').firstMatch(track)?.group(1) ?? '',
          ) ??
          0;
      final isRemote = name.startsWith('origin/') || name.startsWith('upstream/');
      out.add(
        GitBranchInfo(
          name: name,
          isCurrent: isCurrent,
          isRemote: isRemote,
          upstream: upstream,
          ahead: ahead,
          behind: behind,
        ),
      );
    }
    return out;
  }

  static List<GitCommitSummary> parseCommits(String output) {
    final out = <GitCommitSummary>[];
    for (final rawLine in output.split('\n')) {
      if (rawLine.trim().isEmpty) continue;
      final parts = rawLine.split('\x1f');
      if (parts.length < 5) continue;
      out.add(
        GitCommitSummary(
          hash: parts[0],
          shortHash: parts[1],
          subject: parts[2],
          author: parts[3],
          relativeDate: parts[4],
          dateIso: parts.length > 5 ? parts[5] : '',
        ),
      );
    }
    return out;
  }

  static List<GitStashEntry> parseStashes(String output) {
    final out = <GitStashEntry>[];
    var index = 0;
    for (final rawLine in output.split('\n')) {
      if (rawLine.trim().isEmpty) continue;
      final parts = rawLine.split('\x1f');
      if (parts.length < 2) continue;
      out.add(
        GitStashEntry(
          index: index++,
          ref: parts[0],
          message: parts[1],
          date: parts.length > 2 ? parts[2] : '',
        ),
      );
    }
    return out;
  }
}
