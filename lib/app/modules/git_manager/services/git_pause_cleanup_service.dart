import 'dart:io';

import 'package:path/path.dart' as p;

import '../../disk_cleaner/models/cleaner_item.dart';
import '../../disk_cleaner/services/disk_cleaner_executor.dart';
import '../../disk_cleaner/services/disk_cleaner_scanner.dart';
import '../models/git_cleanup_models.dart';
import '../models/git_repo_entry.dart';
import 'git_backend.dart';
import 'git_workspace_coordinator.dart';

/// Scans and cleans rebuildable artifacts inside a single linked Git
/// repository when its maintenance status switches to **Tạm dừng**.
///
/// Reuses [DiskCleanerScanner] recognition rules (`build`, `.dart_tool`,
/// `Pods`, `node_modules`) and [DiskCleanerExecutor] deletion while enforcing
/// strict repo-scoped boundaries:
/// - Never leaves the linked repository's real canonical root.
/// - Never touches `~/.pub-cache` or shared caches outside the repo.
/// - Never deletes symlinks, nested separate Git repos, `.git`, tracked files,
///   lockfiles, config files, or source files.
/// - Uses pure Dart filesystem measurement so both Direct and Mac App Store
///   sandboxed builds behave identically.
class GitPauseCleanupService {
  GitPauseCleanupService({
    required this.backend,
    required this.coordinator,
    Map<String, String>? environment,
  }) : _environment = environment ?? Platform.environment;

  final GitBackend backend;
  final GitWorkspaceCoordinator coordinator;
  final Map<String, String> _environment;

  static const _protectedRootNames = {
    '.git',
    '.github',
    'lib',
    'src',
    'test',
    'assets',
    'pubspec.yaml',
    'pubspec.lock',
    'package.json',
    'package-lock.json',
    'yarn.lock',
    'pnpm-lock.yaml',
    'Podfile',
    'Podfile.lock',
  };

  /// Scans [repo] and returns a confirmation preview without deleting anything.
  Future<GitCleanupPreview> preview(GitRepoEntry repo) async {
    final rawPath = repo.localPath?.trim() ?? '';
    if (rawPath.isEmpty || !Directory(rawPath).existsSync()) {
      return GitCleanupPreview(
        repoKey: repo.key,
        repoName: repo.name,
        repoPath: rawPath,
        candidates: const [],
        warnings: const ['Repo chưa có thư mục local để quét dọn dung lượng.'],
      );
    }

    final realRoot = _resolveRealDir(rawPath);
    if (realRoot == null) {
      return GitCleanupPreview(
        repoKey: repo.key,
        repoName: repo.name,
        repoPath: rawPath,
        candidates: const [],
        warnings: const ['Không xác minh được đường dẫn thật của thư mục repo.'],
      );
    }

    final candidates = <GitCleanupCandidate>[];
    final skippedNotes = <String>[];
    final warnings = <String>[];
    final restoreSet = <String>{};
    final seenPaths = <String>{};

    // Warn if working tree currently has uncommitted changes (source is never
    // deleted, but surfacing this helps the developer decide cleanly).
    try {
      final status = await backend.inspect(realRoot, commitLimit: 1);
      if (!status.isClean) {
        warnings.add(
          'Repo đang có ${status.files.length} file thay đổi chưa commit — AMC giữ nguyên toàn bộ source và chỉ dọn thư mục build/cache có thể tạo lại.',
        );
      }
    } catch (_) {
      // Non-fatal if inspection fails; cleanup still checks real paths.
    }

    // Check write permission upfront (especially relevant for Mac Store).
    if (!_canWriteDirectory(realRoot)) {
      warnings.add(
        'Thư mục repo hiện không có quyền ghi — hãy kiểm tra quyền thư mục hoặc chọn lại thư mục để cấp quyền đọc/ghi.',
      );
    }

    var idCounter = 0;

    Future<void> considerCandidate({
      required GitCleanupKind kind,
      required String targetPath,
      required String title,
      required CleanerSafety safety,
      required String note,
      String? restoreCommand,
    }) async {
      final normalized = p.normalize(targetPath);
      if (!seenPaths.add(normalized)) return;

      final type = FileSystemEntity.typeSync(normalized, followLinks: false);
      if (type == FileSystemEntityType.notFound) return;

      final rel = p.relative(normalized, from: realRoot);
      if (type == FileSystemEntityType.link) {
        skippedNotes.add('Giữ lại "$rel" vì là symlink (tránh xoá ngoài phạm vi).');
        return;
      }
      if (type != FileSystemEntityType.directory) return;

      // Verify real canonical path is strictly inside realRoot.
      final realTarget = _resolveRealDir(normalized);
      if (realTarget == null || !_isStrictlyInside(realTarget, realRoot)) {
        skippedNotes.add(
          'Giữ lại "$rel" vì đường dẫn thật nằm ngoài thư mục repo.',
        );
        return;
      }

      // Skip if this directory itself is or contains a nested separate Git repo.
      if (_containsNestedGitRepo(realTarget)) {
        skippedNotes.add(
          'Giữ lại "$rel" vì chứa Git repository lồng riêng.',
        );
        return;
      }

      // Skip if Git tracks any files inside this directory.
      final posixRel = rel.replaceAll(r'\', '/');
      final tracked = await backend.trackedFilesUnder(realRoot, posixRel);
      if (tracked.isNotEmpty) {
        skippedNotes.add(
          'Giữ lại "$rel" vì có ${tracked.length} file đang được Git theo dõi.',
        );
        return;
      }

      final bytes = await _measureDirectoryBytes(realTarget);
      if (bytes <= 0) return;

      candidates.add(
        GitCleanupCandidate(
          id: 'gc_${idCounter++}',
          kind: kind,
          title: title,
          relativePath: posixRel,
          absolutePath: realTarget,
          sizeBytes: bytes,
          safety: safety,
          note: note,
        ),
      );
      if (restoreCommand != null && restoreCommand.isNotEmpty) {
        restoreSet.add(restoreCommand);
      }
    }

    // Walk strictly inside realRoot, reusing DiskCleanerScanner's project rules
    // (pubspec.yaml -> build/.dart_tool, Podfile -> Pods, package.json -> node_modules)
    // while stopping at nested Git repositories and symlinks.
    Future<void> walk(String dir, int depth) async {
      if (depth > 6) return;
      final List<FileSystemEntity> entries;
      try {
        entries = Directory(dir).listSync(followLinks: false)
          ..sort((a, b) => a.path.compareTo(b.path));
      } on FileSystemException {
        return;
      }

      final subdirs = <String>[];
      final files = <String>{};
      final links = <String>{};
      for (final entry in entries) {
        final name = p.basename(entry.path);
        if (entry is Link) {
          links.add(name);
        } else if (entry is Directory) {
          subdirs.add(name);
        } else if (entry is File) {
          files.add(name);
        }
      }

      // Never descend into nested separate Git repositories!
      if (depth > 0 && (subdirs.contains('.git') || files.contains('.git'))) {
        final relNested = p.relative(dir, from: realRoot).replaceAll(r'\', '/');
        skippedNotes.add('Giữ nguyên repo lồng riêng "$relNested".');
        return;
      }

      final relDir = depth == 0
          ? ''
          : p.relative(dir, from: realRoot).replaceAll(r'\', '/');
      final prefix = relDir.isEmpty ? '' : '$relDir/';

      // Flutter / Dart project artifacts
      if (files.contains('pubspec.yaml')) {
        restoreSet.add('flutter pub get');
        if (subdirs.contains('build') || links.contains('build')) {
          await considerCandidate(
            kind: GitCleanupKind.flutterBuild,
            targetPath: p.join(dir, 'build'),
            title: '${prefix}build',
            safety: CleanerSafety.safe,
            note: 'Output build Flutter — tạo lại khi build.',
            restoreCommand: 'flutter pub get',
          );
        }
        if (subdirs.contains('.dart_tool') || links.contains('.dart_tool')) {
          await considerCandidate(
            kind: GitCleanupKind.dartTool,
            targetPath: p.join(dir, '.dart_tool'),
            title: '$prefix.dart_tool',
            safety: CleanerSafety.safe,
            note: 'Cache Dart tool — tạo lại bằng flutter pub get.',
            restoreCommand: 'flutter pub get',
          );
        }
        // Local Android Gradle cache inside Flutter repo (never ~/.gradle).
        final localGradle = p.join(dir, 'android', '.gradle');
        if (Directory(localGradle).existsSync() || Link(localGradle).existsSync()) {
          await considerCandidate(
            kind: GitCleanupKind.gradleLocal,
            targetPath: localGradle,
            title: '${prefix}android/.gradle',
            safety: CleanerSafety.safe,
            note: 'Cache Gradle cục bộ trong repo — tự tạo lại khi build Android.',
          );
        }
      }

      // CocoaPods (same rule as DiskCleanerScanner)
      if (files.contains('Podfile') &&
          (subdirs.contains('Pods') || links.contains('Pods'))) {
        final podRestore = relDir.isEmpty
            ? 'pod install'
            : 'cd $relDir && pod install';
        await considerCandidate(
          kind: GitCleanupKind.pods,
          targetPath: p.join(dir, 'Pods'),
          title: '${prefix}Pods',
          safety: CleanerSafety.caution,
          note: 'CocoaPods — chạy `$podRestore` để tạo lại (giữ Podfile.lock).',
          restoreCommand: podRestore,
        );
      }

      // Node / Mini App modules (same rule as DiskCleanerScanner)
      if (files.contains('package.json') &&
          (subdirs.contains('node_modules') || links.contains('node_modules'))) {
        final nodeCmd = files.contains('pnpm-lock.yaml')
            ? 'pnpm install'
            : files.contains('yarn.lock')
            ? 'yarn install'
            : 'npm install';
        final fullCmd = relDir.isEmpty ? nodeCmd : 'cd $relDir && $nodeCmd';
        await considerCandidate(
          kind: GitCleanupKind.nodeModules,
          targetPath: p.join(dir, 'node_modules'),
          title: '${prefix}node_modules',
          safety: CleanerSafety.safe,
          note: 'Thư viện Node — tạo lại bằng `$fullCmd` (giữ lockfile).',
          restoreCommand: fullCmd,
        );
      }

      // Project-local PUB_CACHE strictly inside the repo (never ~/.pub-cache).
      if (subdirs.contains('.pub-cache') || links.contains('.pub-cache')) {
        await considerCandidate(
          kind: GitCleanupKind.localPubCache,
          targetPath: p.join(dir, '.pub-cache'),
          title: '$prefix.pub-cache',
          safety: CleanerSafety.caution,
          note: 'PUB_CACHE riêng trong repo — tạo lại bằng flutter pub get.',
          restoreCommand: 'flutter pub get',
        );
      }

      const skipDescent = {
        '.git',
        'build',
        '.dart_tool',
        'node_modules',
        'Pods',
        '.gradle',
        '.pub-cache',
        '.idea',
        '.vscode',
        '.fvm',
        '.symlinks',
        'DerivedData',
      };
      for (final d in subdirs) {
        if (skipDescent.contains(d) || d.startsWith('.')) continue;
        await walk(p.join(dir, d), depth + 1);
      }
    }

    await walk(realRoot, 0);

    // Also inspect PUB_CACHE environment variable ONLY if it points strictly
    // inside this repo (explicitly rejecting shared caches like ~/.pub-cache).
    final envPubCache = _environment['PUB_CACHE']?.trim() ?? '';
    if (envPubCache.isNotEmpty) {
      final realEnvPub = _resolveRealDir(envPubCache);
      if (realEnvPub != null && _isStrictlyInside(realEnvPub, realRoot)) {
        await considerCandidate(
          kind: GitCleanupKind.localPubCache,
          targetPath: realEnvPub,
          title: p.relative(realEnvPub, from: realRoot).replaceAll(r'\', '/'),
          safety: CleanerSafety.caution,
          note: 'PUB_CACHE cục bộ trong repo (từ biến môi trường PUB_CACHE).',
          restoreCommand: 'flutter pub get',
        );
      }
    }

    candidates.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
    return GitCleanupPreview(
      repoKey: repo.key,
      repoName: repo.name,
      repoPath: realRoot,
      candidates: candidates,
      skippedNotes: skippedNotes,
      warnings: warnings,
      restoreCommands: restoreSet.toList(growable: false),
    );
  }

  /// Executes deletion of the user-confirmed [preview] items using
  /// [DiskCleanerExecutor] scoped strictly to `preview.repoPath`.
  ///
  /// Re-verifies workspace lock, canonical real paths, symlink safety, nested
  /// Git repo absence, and tracked-file absence right before removing each item.
  Future<GitCleanupResult> execute(GitCleanupPreview preview) async {
    final realRoot = _resolveRealDir(preview.repoPath);
    if (realRoot == null) {
      return GitCleanupResult(
        freedBytes: 0,
        deletedCount: 0,
        errors: {
          preview.repoPath: 'Thư mục repo không còn tồn tại hoặc không truy cập được.',
        },
        restoreCommands: preview.restoreCommands,
      );
    }

    return coordinator.runExclusive(realRoot, () async {
      // Scope DiskCleanerScanner strictly to realRoot so pathAllowed rejects
      // EVERYTHING outside this repository!
      final scopedScanner = DiskCleanerScanner(home: realRoot);
      scopedScanner.protected.add(realRoot);
      for (final protectedName in _protectedRootNames) {
        scopedScanner.protected.add(p.normalize(p.join(realRoot, protectedName)));
      }
      final executor = DiskCleanerExecutor(scanner: scopedScanner);

      var freedBytes = 0;
      var deletedCount = 0;
      final errors = <String, String>{};

      for (final candidate in preview.selectedCandidates) {
        final target = candidate.absolutePath;
        final type = FileSystemEntity.typeSync(target, followLinks: false);
        if (type == FileSystemEntityType.notFound) continue;
        if (type == FileSystemEntityType.link) {
          errors[candidate.relativePath] =
              'Từ chối xoá vì đối tượng đã chuyển thành symlink.';
          continue;
        }
        final realTarget = _resolveRealDir(target);
        if (realTarget == null ||
            !_isStrictlyInside(realTarget, realRoot) ||
            !scopedScanner.pathAllowed(realTarget)) {
          errors[candidate.relativePath] =
              'Từ chối xoá vì đường dẫn nằm ngoài phạm vi repo đã liên kết.';
          continue;
        }
        if (_containsNestedGitRepo(realTarget)) {
          errors[candidate.relativePath] =
              'Từ chối xoá vì phát hiện Git repository lồng riêng.';
          continue;
        }
        final tracked = await backend.trackedFilesUnder(
          realRoot,
          candidate.relativePath,
        );
        if (tracked.isNotEmpty) {
          errors[candidate.relativePath] =
              'Từ chối xoá vì có file đang được Git theo dõi.';
          continue;
        }

        final beforeBytes = await _measureDirectoryBytes(realTarget);
        try {
          final leftover = await executor.removePath(realTarget);
          final afterBytes = Directory(realTarget).existsSync()
              ? await _measureDirectoryBytes(realTarget)
              : 0;
          final reclaimed = (beforeBytes - afterBytes).clamp(0, beforeBytes);
          freedBytes += reclaimed;
          if (leftover == 0 && !Directory(realTarget).existsSync()) {
            deletedCount++;
          } else {
            errors[candidate.relativePath] =
                'Còn $leftover mục chưa xoá được (có thể đang bị khóa hoặc thiếu quyền ghi).';
          }
        } catch (e) {
          errors[candidate.relativePath] = '$e';
        }
      }

      return GitCleanupResult(
        freedBytes: freedBytes,
        deletedCount: deletedCount,
        errors: errors,
        restoreCommands: preview.restoreCommands,
      );
    });
  }

  /// Computes dependency restore commands for a repository when resuming work
  /// from **Tạm dừng** even if cleanup happened in an earlier session.
  List<String> detectRestoreCommands(String repoPath) {
    final realRoot = _resolveRealDir(repoPath);
    if (realRoot == null) return const [];
    final commands = <String>{};
    if (File(p.join(realRoot, 'pubspec.yaml')).existsSync()) {
      commands.add('flutter pub get');
    }
    if (File(p.join(realRoot, 'ios', 'Podfile')).existsSync()) {
      commands.add('cd ios && pod install');
    } else if (File(p.join(realRoot, 'macos', 'Podfile')).existsSync()) {
      commands.add('cd macos && pod install');
    } else if (File(p.join(realRoot, 'Podfile')).existsSync()) {
      commands.add('pod install');
    }
    if (File(p.join(realRoot, 'package.json')).existsSync()) {
      if (File(p.join(realRoot, 'pnpm-lock.yaml')).existsSync()) {
        commands.add('pnpm install');
      } else if (File(p.join(realRoot, 'yarn.lock')).existsSync()) {
        commands.add('yarn install');
      } else {
        commands.add('npm install');
      }
    }
    return commands.toList(growable: false);
  }

  static String? _resolveRealDir(String path) {
    try {
      final dir = Directory(path);
      if (!dir.existsSync()) return null;
      return p.normalize(dir.resolveSymbolicLinksSync());
    } on FileSystemException {
      return null;
    }
  }

  static bool _isStrictlyInside(String child, String parent) {
    final normChild = p.normalize(child);
    final normParent = p.normalize(parent);
    return !p.equals(normChild, normParent) && p.isWithin(normParent, normChild);
  }

  static bool _containsNestedGitRepo(String dirPath) {
    if (Directory(p.join(dirPath, '.git')).existsSync() ||
        File(p.join(dirPath, '.git')).existsSync()) {
      return true;
    }
    try {
      for (final entity in Directory(dirPath).listSync(followLinks: false)) {
        if (entity is Directory) {
          if (Directory(p.join(entity.path, '.git')).existsSync() ||
              File(p.join(entity.path, '.git')).existsSync()) {
            return true;
          }
        }
      }
    } on FileSystemException {
      return false;
    }
    return false;
  }

  static bool _canWriteDirectory(String dirPath) {
    final probe = File(
      p.join(dirPath, '.amc_write_probe_${DateTime.now().microsecondsSinceEpoch}'),
    );
    try {
      probe.createSync(exclusive: true);
      probe.deleteSync();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  static Future<int> _measureDirectoryBytes(String dirPath) async {
    var total = 0;
    try {
      await for (final entity in Directory(
        dirPath,
      ).list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } on FileSystemException {
            // Skip unreadable file rather than aborting scan.
          }
        }
      }
    } on FileSystemException {
      // Return whatever was measured so far.
    }
    return total;
  }
}
