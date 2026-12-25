import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class ReleaseWorkspaceGuardException implements Exception {
  const ReleaseWorkspaceGuardException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ReleasePatchApplyResult {
  const ReleasePatchApplyResult({
    required this.snapshotId,
    required this.modifiedFiles,
    required this.diffPreview,
  });

  final String snapshotId;
  final List<String> modifiedFiles;
  final String diffPreview;
}

/// Hard security & safety boundary for all file mutations and maintenance
/// commands performed by the Release Self-Healing Engine.
///
/// Never runs `git reset --hard` or `git checkout .`; instead, captures
/// per-file snapshots before any mutation so rollback restores only the exact
/// files touched by the healer.
class ReleaseWorkspaceGuard {
  ReleaseWorkspaceGuard({Directory? snapshotRoot})
    : _snapshotRoot = snapshotRoot;

  Directory? _snapshotRoot;

  Future<Directory> _resolveSnapshotRoot() async {
    final existing = _snapshotRoot;
    if (existing != null) {
      await existing.create(recursive: true);
      return existing;
    }
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'release_healer', 'snapshots'));
    await dir.create(recursive: true);
    _snapshotRoot = dir;
    return dir;
  }

  /// Normalizes a project-relative path using forward slashes. Returns null if
  /// the path is absolute, empty, escapes the project via `..`, or targets `.git`.
  static String? normalizeRelativePath(String rawPath) {
    final slashed = rawPath.trim().replaceAll(r'\', '/');
    if (slashed.isEmpty ||
        slashed.startsWith('/') ||
        RegExp(r'^[A-Za-z]:').hasMatch(slashed)) {
      return null;
    }
    final rawSegments = slashed.split('/');
    if (rawSegments.contains('..')) return null;
    final normalized = p.posix.normalize(slashed);
    if (normalized.isEmpty ||
        normalized == '.' ||
        normalized.startsWith('../') ||
        normalized == '..' ||
        normalized.endsWith('/')) {
      return null;
    }
    final first = normalized.split('/').first.toLowerCase();
    if (first == '.git') return null;
    return normalized;
  }

  /// Returns true if [rawRelativePath] points to a sensitive/secret/signing
  /// file that MUST NEVER be sent to AI or edited by auto-healing.
  static bool isForbiddenPath(String rawRelativePath) {
    final normalized = normalizeRelativePath(rawRelativePath);
    if (normalized == null) return true;
    final lower = normalized.toLowerCase();
    final base = p.posix.basename(lower);

    if (lower.startsWith('.git/') || lower == '.git') return true;
    if (base == '.env' || base.startsWith('.env.') || base.endsWith('.env')) {
      return true;
    }
    if (base == 'env.properties' ||
        base == 'key.properties' ||
        lower.endsWith('/env.properties') ||
        lower.endsWith('/key.properties')) {
      return true;
    }
    if (lower.contains('fastlane/keys/') || lower.startsWith('keys/')) {
      return true;
    }
    if (base == 'google-services.json' ||
        base == 'googleservice-info.plist') {
      return true;
    }
    if (base.contains('service-account') && base.endsWith('.json')) {
      return true;
    }
    if (base.contains('google-play') && base.endsWith('.json')) {
      return true;
    }

    const forbiddenExtensions = {
      '.jks',
      '.keystore',
      '.p8',
      '.p12',
      '.mobileprovision',
      '.cer',
      '.pem',
      '.key',
    };
    final ext = p.posix.extension(lower);
    if (forbiddenExtensions.contains(ext)) return true;

    return false;
  }

  /// Only well-known regenerable build/cache directories may be removed.
  static bool isAllowedCacheDirectory(String rawRelativePath) {
    final normalized = normalizeRelativePath(rawRelativePath);
    if (normalized == null) return false;
    const allowed = {
      'android/.gradle',
      'android/build',
      'build',
      'ios/Pods',
      'ios/Podfile.lock',
      'ios/.symlinks',
      '.dart_tool',
    };
    return allowed.contains(normalized);
  }

  /// Strict allowlist for maintenance commands proposed by playbooks or AI.
  static bool isAllowedMaintenanceCommand(ReleaseMaintenanceCommand cmd) {
    final exe = p.basename(cmd.executable.trim()).toLowerCase();
    final args = cmd.arguments;
    final sub = cmd.workingSubdirectory.trim().replaceAll(r'\', '/');

    if (sub.isNotEmpty && sub != 'android' && sub != 'ios') {
      return false;
    }

    final shellMeta = RegExp(r'[;&|`$<>]');
    if (shellMeta.hasMatch(cmd.executable) ||
        args.any((arg) => shellMeta.hasMatch(arg) || arg.contains('\n'))) {
      return false;
    }

    switch (exe) {
      case 'flutter' || 'flutter.bat' || 'flutter.cmd':
        if (args.length == 1 && args[0] == 'clean') return true;
        if (args.length == 2 && args[0] == 'pub' && args[1] == 'get') {
          return true;
        }
        return false;
      case 'dart' || 'dart.exe' || 'dart.bat':
        if (args.length >= 3 &&
            args[0] == 'run' &&
            args[1] == 'build_runner' &&
            args[2] == 'build') {
          return true;
        }
        if (args.length == 2 && args[0] == 'pub' && args[1] == 'get') {
          return true;
        }
        return false;
      case 'pod':
        if (args.isNotEmpty && args[0] == 'install') {
          return args.skip(1).every(
            (flag) => flag == '--repo-update' || flag == '--clean-install',
          );
        }
        if (args.length == 2 && args[0] == 'repo' && args[1] == 'update') {
          return true;
        }
        return false;
      case 'bundle' || 'bundle.bat' || 'bundle.cmd':
        if (args.length == 1 && args[0] == 'install') return true;
        if (args.length >= 3 && args[0] == 'exec' && args[1] == 'pod') {
          return isAllowedMaintenanceCommand(
            ReleaseMaintenanceCommand(
              executable: 'pod',
              arguments: args.sublist(2),
              workingSubdirectory: sub,
            ),
          );
        }
        return false;
      case 'gradlew' || 'gradlew.bat':
        return args.length == 1 &&
            (args[0] == '--stop' || args[0] == 'clean');
      case 'chmod':
        return args.length == 2 &&
            args[0] == '+x' &&
            (args[1] == 'android/gradlew' || args[1] == 'gradlew');
      default:
        return false;
    }
  }

  /// Creates an on-disk snapshot of [relativePaths] inside [projectPath]
  /// before any edit occurs.
  Future<String> createSnapshot({
    required String projectPath,
    required Iterable<String> relativePaths,
  }) async {
    final normalizedPaths = <String>{};
    for (final raw in relativePaths) {
      final normalized = normalizeRelativePath(raw);
      if (normalized == null || isForbiddenPath(normalized)) {
        throw ReleaseWorkspaceGuardException(
          'Đường dẫn không được phép chỉnh sửa hoặc sao lưu: $raw',
        );
      }
      normalizedPaths.add(normalized);
    }

    final snapshotId = 'snap_${DateTime.now().microsecondsSinceEpoch}';
    final root = await _resolveSnapshotRoot();
    final dir = Directory(p.join(root.path, snapshotId));
    await dir.create(recursive: true);

    final filesMeta = <Map<String, Object?>>[];
    var index = 0;
    for (final rel in normalizedPaths) {
      final source = File(p.joinAll([projectPath, ...rel.split('/')]));
      final existed = await source.exists();
      String? backupName;
      if (existed) {
        backupName = 'file_${index++}.bak';
        await source.copy(p.join(dir.path, backupName));
      }
      filesMeta.add({
        'relativePath': rel,
        'existed': existed,
        'backupName': backupName,
      });
    }

    final manifest = File(p.join(dir.path, 'manifest.json'));
    await manifest.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'snapshotId': snapshotId,
        'projectPath': p.normalize(projectPath),
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'files': filesMeta,
      }),
      flush: true,
    );
    return snapshotId;
  }

  /// Validates every patch atomically, captures a snapshot, and applies edits.
  Future<ReleasePatchApplyResult> applyPatches({
    required String projectPath,
    required List<ReleaseFilePatch> patches,
  }) async {
    if (patches.isEmpty) {
      throw const ReleaseWorkspaceGuardException(
        'Không có bản vá nào để áp dụng.',
      );
    }

    // Step 1: Validate ALL patches and stage resulting file contents in memory.
    final stagedContents = <String, String>{};
    final diffParts = <String>[];

    for (final patch in patches) {
      final rel = normalizeRelativePath(patch.relativePath);
      if (rel == null || isForbiddenPath(rel)) {
        throw ReleaseWorkspaceGuardException(
          'Từ chối sửa file nhạy cảm hoặc ngoài dự án: ${patch.relativePath}',
        );
      }
      final file = File(p.joinAll([projectPath, ...rel.split('/')]));
      if (patch.isNewFile) {
        if (await file.exists() && !stagedContents.containsKey(rel)) {
          throw ReleaseWorkspaceGuardException(
            'File mới đã tồn tại: $rel',
          );
        }
        stagedContents[rel] = patch.replaceBlock;
        diffParts.add(patch.toUnifiedDiff());
        continue;
      }

      final current = stagedContents.containsKey(rel)
          ? stagedContents[rel]!
          : await file.exists()
          ? await file.readAsString()
          : throw ReleaseWorkspaceGuardException(
              'File cần sửa không tồn tại: $rel',
            );

      final normalizedCurrent = current.replaceAll('\r\n', '\n');
      final normalizedSearch = patch.searchBlock.replaceAll('\r\n', '\n');
      final normalizedReplace = patch.replaceBlock.replaceAll('\r\n', '\n');

      if (normalizedSearch.isEmpty) {
        throw ReleaseWorkspaceGuardException(
          'Patch cho $rel thiếu đoạn tìm kiếm (searchBlock).',
        );
      }
      final firstIndex = normalizedCurrent.indexOf(normalizedSearch);
      if (firstIndex < 0) {
        throw ReleaseWorkspaceGuardException(
          'Không tìm thấy đoạn mã cần thay thế trong $rel.',
        );
      }
      final secondIndex = normalizedCurrent.indexOf(
        normalizedSearch,
        firstIndex + normalizedSearch.length,
      );
      if (secondIndex >= 0) {
        throw ReleaseWorkspaceGuardException(
          'Đoạn mã cần thay thế xuất hiện nhiều hơn 1 lần trong $rel; từ chối vá mơ hồ.',
        );
      }

      final usesCrlf = current.contains('\r\n');
      final updated = normalizedCurrent.replaceFirst(
        normalizedSearch,
        normalizedReplace,
      );
      stagedContents[rel] = usesCrlf
          ? updated.replaceAll('\n', '\r\n')
          : updated;
      diffParts.add(patch.toUnifiedDiff());
    }

    // Step 2: Capture snapshot before writing anything to disk.
    final snapshotId = await createSnapshot(
      projectPath: projectPath,
      relativePaths: stagedContents.keys,
    );

    // Step 3: Write staged files.
    for (final entry in stagedContents.entries) {
      final target = File(p.joinAll([projectPath, ...entry.key.split('/')]));
      await target.parent.create(recursive: true);
      await target.writeAsString(entry.value, flush: true);
    }

    return ReleasePatchApplyResult(
      snapshotId: snapshotId,
      modifiedFiles: stagedContents.keys.toList(),
      diffPreview: diffParts.join('\n\n'),
    );
  }

  /// Restores ONLY the files captured in [snapshotId], leaving all other user
  /// modifications untouched.
  Future<List<String>> rollbackSnapshot(String snapshotId) async {
    final root = await _resolveSnapshotRoot();
    final dir = Directory(p.join(root.path, snapshotId));
    final manifestFile = File(p.join(dir.path, 'manifest.json'));
    if (!await manifestFile.exists()) {
      throw ReleaseWorkspaceGuardException(
        'Không tìm thấy snapshot hoàn tác: $snapshotId',
      );
    }

    final decoded =
        jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
    final projectPath = decoded['projectPath']?.toString() ?? '';
    final files = (decoded['files'] as List? ?? const []).whereType<Map>();
    final restored = <String>[];

    for (final entry in files) {
      final rel = normalizeRelativePath(entry['relativePath']?.toString() ?? '');
      if (rel == null) continue;
      final target = File(p.joinAll([projectPath, ...rel.split('/')]));
      final existed = entry['existed'] == true;
      final backupName = entry['backupName']?.toString();
      if (existed && backupName != null) {
        final backupFile = File(p.join(dir.path, backupName));
        if (await backupFile.exists()) {
          await target.parent.create(recursive: true);
          await backupFile.copy(target.path);
          restored.add(rel);
        }
      } else if (!existed && await target.exists()) {
        await target.delete();
        restored.add(rel);
      }
    }
    return restored;
  }

  Future<bool> snapshotExists(String snapshotId) async {
    if (snapshotId.trim().isEmpty) return false;
    final root = await _resolveSnapshotRoot();
    return File(p.join(root.path, snapshotId, 'manifest.json')).exists();
  }

  /// Deletes only allowlisted regenerable cache folders inside [projectPath].
  Future<List<String>> deleteAllowedCacheDirectories({
    required String projectPath,
    required List<String> relativePaths,
  }) async {
    final deleted = <String>[];
    for (final raw in relativePaths) {
      final rel = normalizeRelativePath(raw);
      if (rel == null || !isAllowedCacheDirectory(rel)) {
        throw ReleaseWorkspaceGuardException(
          'Từ chối xoá thư mục không nằm trong danh sách cache cho phép: $raw',
        );
      }
      final fullPath = p.joinAll([projectPath, ...rel.split('/')]);
      final type = await FileSystemEntity.type(fullPath, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        await Directory(fullPath).delete(recursive: true);
        deleted.add(rel);
      } else if (type == FileSystemEntityType.file) {
        await File(fullPath).delete();
        deleted.add(rel);
      }
    }
    return deleted;
  }
}
