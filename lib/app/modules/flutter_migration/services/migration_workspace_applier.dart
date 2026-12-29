import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/modules/release_healer/services/release_workspace_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/migration_models.dart';

class MigrationWorkspaceLockException implements Exception {
  const MigrationWorkspaceLockException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Persisted metadata for an undoable migration apply or build-incidental backup.
class MigrationBackupRunSummary {
  const MigrationBackupRunSummary({
    required this.runId,
    required this.projectPath,
    required this.createdAt,
    required this.fileCount,
    this.kind = 'apply',
  });

  final String runId;
  final String projectPath;
  final DateTime createdAt;
  final int fileCount;
  final String kind;
}

/// Snapshot of tracked files taken right before a command (e.g. `flutter build apk`)
/// to detect incidental mutations made by Flutter's internal migrators.
class PreCommandFileSnapshot {
  const PreCommandFileSnapshot({
    required this.projectPath,
    required this.capturedAt,
    required this.files,
  });

  final String projectPath;
  final DateTime capturedAt;

  /// Map of relative POSIX path -> (existed, sha256, rawContent)
  final Map<String, ({bool existed, String sha256, String content})> files;
}

/// Applies migration file changes with:
/// - Exclusive workspace locking (in-memory + lockfile)
/// - Pre-write SHA-256 staleness verification (aborts if modified externally)
/// - Per-file backup copies + persistent JSON journal
/// - Automatic partial-write rollback when an I/O failure occurs mid-batch
/// - Content-matched selective undo (restores ONLY files still matching AMC's hash)
class MigrationWorkspaceApplier {
  MigrationWorkspaceApplier({
    Directory? storageRoot,
    DateTime Function()? now,
    @visibleForTesting this.beforeWriteFileHook,
  }) : _storageRootOverride = storageRoot,
       _now = now ?? DateTime.now;

  final Directory? _storageRootOverride;
  final DateTime Function() _now;

  /// Optional test hook invoked immediately before writing each file so tests
  /// can deterministically simulate partial-write I/O failures.
  @visibleForTesting
  Future<void> Function(String relativePath, int index)? beforeWriteFileHook;

  Directory? _cachedRoot;
  static final Set<String> _inMemoryLocks = <String>{};

  Future<Directory> _resolveStorageRoot() async {
    if (_storageRootOverride != null) {
      await _storageRootOverride.create(recursive: true);
      return _storageRootOverride;
    }
    if (_cachedRoot != null) return _cachedRoot!;
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'flutter_migration'));
    await dir.create(recursive: true);
    _cachedRoot = dir;
    return dir;
  }

  String _projectKey(String projectPath) =>
      sha256Text(p.normalize(projectPath).toLowerCase()).substring(0, 16);

  /// Executes [action] while holding an exclusive workspace lock for [projectPath].
  Future<T> withWorkspaceLock<T>(
    String projectPath,
    Future<T> Function() action, {
    String owner = 'migration',
  }) async {
    final normalized = p.normalize(projectPath).toLowerCase();
    final root = await _resolveStorageRoot();
    final locksDir = Directory(p.join(root.path, 'locks'));
    await locksDir.create(recursive: true);
    final lockFile = File(p.join(locksDir.path, '${_projectKey(projectPath)}.lock'));

    if (!_inMemoryLocks.add(normalized)) {
      throw MigrationWorkspaceLockException(
        'Workspace đang được khoá bởi một thao tác migration khác: $projectPath',
      );
    }

    var createdLockFile = false;
    try {
      try {
        await lockFile.create(exclusive: true);
        createdLockFile = true;
        await lockFile.writeAsString(
          jsonEncode({
            'projectPath': p.normalize(projectPath),
            'owner': owner,
            'pid': pid,
            'lockedAt': _now().toUtc().toIso8601String(),
          }),
          flush: true,
        );
      } on PathExistsException {
        throw MigrationWorkspaceLockException(
          'Workspace đang có lockfile hoạt động (${lockFile.path}). '
          'Hãy đợi thao tác khác hoàn tất trước khi ghi.',
        );
      }

      return await action();
    } finally {
      if (createdLockFile && await lockFile.exists()) {
        try {
          await lockFile.delete();
        } catch (_) {}
      }
      _inMemoryLocks.remove(normalized);
    }
  }

  /// Applies [changes] to [projectPath] inside an exclusive workspace lock.
  Future<MigrationApplyReport> applyChanges({
    required String projectPath,
    required String projectName,
    required List<MigrationFileChange> changes,
    String? runId,
  }) async {
    final effectiveRunId =
        runId ?? 'mig_${_now().microsecondsSinceEpoch}';

    if (changes.isEmpty) {
      return MigrationApplyReport(
        runId: effectiveRunId,
        projectPath: p.normalize(projectPath),
        projectName: projectName,
        succeeded: true,
        appliedAt: _now(),
      );
    }

    try {
      return await withWorkspaceLock(projectPath, () async {
        // 1. Validate paths & perform pre-write SHA-256 staleness check on EVERY file.
        final staleFiles = <String>[];
        final validatedChanges = <({MigrationFileChange change, String rel, File target})>[];

        for (final change in changes) {
          final rel = ReleaseWorkspaceGuard.normalizeRelativePath(
            change.relativePath,
          );
          if (rel == null || ReleaseWorkspaceGuard.isForbiddenPath(rel)) {
            return MigrationApplyReport(
              runId: effectiveRunId,
              projectPath: p.normalize(projectPath),
              projectName: projectName,
              succeeded: false,
              errorMessage:
                  'Từ chối ghi file nhạy cảm hoặc nằm ngoài workspace: ${change.relativePath}',
            );
          }

          final target = File(p.joinAll([projectPath, ...rel.split('/')]));
          final existsNow = await target.exists();
          if (change.existedBefore) {
            if (!existsNow) {
              staleFiles.add(rel);
            } else {
              final currentHash = sha256Bytes(await target.readAsBytes());
              if (currentHash != change.originalSha256) {
                staleFiles.add(rel);
              }
            }
          } else if (existsNow) {
            staleFiles.add(rel);
          }

          validatedChanges.add((change: change, rel: rel, target: target));
        }

        if (staleFiles.isNotEmpty) {
          return MigrationApplyReport(
            runId: effectiveRunId,
            projectPath: p.normalize(projectPath),
            projectName: projectName,
            succeeded: false,
            staleFiles: staleFiles,
            errorMessage:
                'Phát hiện ${staleFiles.length} file đã thay đổi bên ngoài AMC sau khi xem diff '
                '(${staleFiles.join(', ')}). Hãy quét lại trước khi áp dụng.',
          );
        }

        // 2. Capture backups of all target files BEFORE mutating the workspace.
        final root = await _resolveStorageRoot();
        final backupDir = Directory(
          p.join(root.path, 'backups', effectiveRunId, _projectKey(projectPath)),
        );
        await backupDir.create(recursive: true);

        final backupNames = <String, String?>{};
        var backupIndex = 0;
        for (final item in validatedChanges) {
          if (item.change.existedBefore) {
            final bakName = 'file_${backupIndex++}.bak';
            await item.target.copy(p.join(backupDir.path, bakName));
            backupNames[item.rel] = bakName;
          } else {
            backupNames[item.rel] = null;
          }
        }

        final journalEntries = <AppliedFileJournalEntry>[];
        final appliedPaths = <String>[];
        final manifestFile = File(p.join(backupDir.path, 'manifest.json'));

        Future<void> flushManifest({required String status}) async {
          await manifestFile.writeAsString(
            const JsonEncoder.withIndent('  ').convert({
              'runId': effectiveRunId,
              'kind': 'apply',
              'status': status,
              'projectPath': p.normalize(projectPath),
              'projectName': projectName,
              'createdAt': _now().toUtc().toIso8601String(),
              'files': journalEntries.map((e) => e.toJson()).toList(),
            }),
            flush: true,
          );
        }

        await flushManifest(status: 'in_progress');

        // 3. Write files one by one, rolling back already-written files on any error!
        try {
          for (var i = 0; i < validatedChanges.length; i++) {
            final item = validatedChanges[i];
            if (beforeWriteFileHook != null) {
              await beforeWriteFileHook!(item.rel, i);
            }
            final diskContent = item.change.finalDiskContent;
            await item.target.parent.create(recursive: true);
            await item.target.writeAsString(diskContent, flush: true);
            final afterHash = sha256Bytes(await item.target.readAsBytes());

            journalEntries.add(
              AppliedFileJournalEntry(
                relativePath: item.rel,
                existedBefore: item.change.existedBefore,
                beforeSha256: item.change.originalSha256,
                afterSha256: afterHash,
                backupFileName: backupNames[item.rel],
                applied: true,
              ),
            );
            appliedPaths.add(item.rel);
            await flushManifest(status: 'in_progress');
          }

          await flushManifest(status: 'completed');
          return MigrationApplyReport(
            runId: effectiveRunId,
            projectPath: p.normalize(projectPath),
            projectName: projectName,
            succeeded: true,
            appliedFiles: appliedPaths,
            appliedAt: _now(),
          );
        } catch (writeError) {
          // Automatic partial-write recovery: restore every file written so far
          // whose content still matches what AMC just wrote!
          final rolledBack = <String>[];
          for (final entry in journalEntries.reversed) {
            final target = File(
              p.joinAll([projectPath, ...entry.relativePath.split('/')]),
            );
            final stillMatches =
                await target.exists() &&
                sha256Bytes(await target.readAsBytes()) == entry.afterSha256;
            if (!stillMatches) continue;
            if (entry.existedBefore && entry.backupFileName != null) {
              final bak = File(p.join(backupDir.path, entry.backupFileName!));
              if (await bak.exists()) {
                await bak.copy(target.path);
                rolledBack.add(entry.relativePath);
              }
            } else if (!entry.existedBefore && await target.exists()) {
              await target.delete();
              rolledBack.add(entry.relativePath);
            }
          }
          await flushManifest(status: 'rolled_back_on_error');
          return MigrationApplyReport(
            runId: effectiveRunId,
            projectPath: p.normalize(projectPath),
            projectName: projectName,
            succeeded: false,
            rolledBackFiles: rolledBack,
            errorMessage:
                'Lỗi khi ghi file ($writeError). Đã tự động khôi phục '
                '${rolledBack.length}/${appliedPaths.length} file đã ghi dở.',
          );
        }
      }, owner: 'apply:$effectiveRunId');
    } on MigrationWorkspaceLockException catch (error) {
      return MigrationApplyReport(
        runId: effectiveRunId,
        projectPath: p.normalize(projectPath),
        projectName: projectName,
        succeeded: false,
        errorMessage: error.message,
      );
    }
  }

  /// Content-matched selective undo: restores ONLY files whose current on-disk
  /// SHA-256 still matches the exact hash AMC wrote in [runId]. Any file edited
  /// manually by the user after apply is preserved and reported in
  /// [MigrationUndoReport.skippedModifiedFiles].
  Future<MigrationUndoReport> undoRun({
    required String runId,
    required String projectPath,
  }) async {
    try {
      return await withWorkspaceLock(projectPath, () async {
        final root = await _resolveStorageRoot();
        final backupDir = Directory(
          p.join(root.path, 'backups', runId, _projectKey(projectPath)),
        );
        final manifestFile = File(p.join(backupDir.path, 'manifest.json'));
        if (!await manifestFile.exists()) {
          return MigrationUndoReport(
            runId: runId,
            projectPath: p.normalize(projectPath),
            restoredFiles: const [],
            skippedModifiedFiles: const [],
            errorMessage: 'Không tìm thấy bản sao lưu hoàn tác cho đợt $runId.',
          );
        }

        final decoded =
            jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
        final rawFiles = (decoded['files'] as List? ?? const []).whereType<Map>();

        final restored = <String>[];
        final skipped = <String>[];

        for (final raw in rawFiles) {
          final entry = AppliedFileJournalEntry.fromJson(
            Map<String, Object?>.from(raw),
          );
          if (!entry.applied || entry.relativePath.isEmpty) continue;
          final rel = ReleaseWorkspaceGuard.normalizeRelativePath(
            entry.relativePath,
          );
          if (rel == null) continue;

          final target = File(p.joinAll([projectPath, ...rel.split('/')]));
          final existsNow = await target.exists();
          final currentHash = existsNow
              ? sha256Bytes(await target.readAsBytes())
              : '';

          // Strict content-match guard: NEVER clobber post-apply manual edits!
          if (!existsNow || currentHash != entry.afterSha256) {
            skipped.add(rel);
            continue;
          }

          if (entry.existedBefore && entry.backupFileName != null) {
            final bak = File(p.join(backupDir.path, entry.backupFileName!));
            if (await bak.exists()) {
              await target.parent.create(recursive: true);
              await bak.copy(target.path);
              restored.add(rel);
            } else {
              skipped.add(rel);
            }
          } else if (!entry.existedBefore) {
            await target.delete();
            restored.add(rel);
          }
        }

        return MigrationUndoReport(
          runId: runId,
          projectPath: p.normalize(projectPath),
          restoredFiles: restored,
          skippedModifiedFiles: skipped,
        );
      }, owner: 'undo:$runId');
    } on MigrationWorkspaceLockException catch (error) {
      return MigrationUndoReport(
        runId: runId,
        projectPath: p.normalize(projectPath),
        restoredFiles: const [],
        skippedModifiedFiles: const [],
        errorMessage: error.message,
      );
    }
  }

  /// Lists persisted undoable backup runs for [projectPath], newest first.
  Future<List<MigrationBackupRunSummary>> listBackupRuns(
    String projectPath,
  ) async {
    final root = await _resolveStorageRoot();
    final backupsDir = Directory(p.join(root.path, 'backups'));
    if (!await backupsDir.exists()) return const [];

    final key = _projectKey(projectPath);
    final results = <MigrationBackupRunSummary>[];

    for (final runEntity in backupsDir.listSync().whereType<Directory>()) {
      final manifest = File(p.join(runEntity.path, key, 'manifest.json'));
      if (!manifest.existsSync()) continue;
      try {
        final map =
            jsonDecode(manifest.readAsStringSync()) as Map<String, dynamic>;
        if (map['status'] != 'completed') continue;
        final files = (map['files'] as List? ?? const []);
        results.add(
          MigrationBackupRunSummary(
            runId: map['runId']?.toString() ?? p.basename(runEntity.path),
            projectPath: map['projectPath']?.toString() ?? projectPath,
            createdAt:
                DateTime.tryParse(map['createdAt']?.toString() ?? '') ??
                DateTime.fromMillisecondsSinceEpoch(0),
            fileCount: files.length,
            kind: map['kind']?.toString() ?? 'apply',
          ),
        );
      } catch (_) {
        // Ignore corrupt manifest.
      }
    }

    results.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return results;
  }

  /// Captures hashes & contents of build/config files before running commands
  /// that may trigger Flutter's built-in `ProjectMigrator`s (or `dart fix --apply`).
  Future<PreCommandFileSnapshot> captureFileSnapshot({
    required String projectPath,
    required Iterable<String> relativePaths,
  }) async {
    final files = <String, ({bool existed, String sha256, String content})>{};
    for (final raw in relativePaths) {
      final rel = ReleaseWorkspaceGuard.normalizeRelativePath(raw);
      if (rel == null || ReleaseWorkspaceGuard.isForbiddenPath(rel)) continue;
      final file = File(p.joinAll([projectPath, ...rel.split('/')]));
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        final content = utf8.decode(bytes, allowMalformed: true);
        files[rel] = (
          existed: true,
          sha256: sha256Bytes(bytes),
          content: content,
        );
      } else {
        files[rel] = (existed: false, sha256: '', content: '');
      }
    }
    return PreCommandFileSnapshot(
      projectPath: p.normalize(projectPath),
      capturedAt: _now(),
      files: files,
    );
  }

  /// Compares current files against [before] and persists an undoable backup
  /// run for any incidental modifications (e.g. from `flutter build apk` or `dart fix --apply`).
  Future<({List<IncidentalBuildFileChange> changes, String? backupRunId})>
  recordIncidentalChanges({
    required PreCommandFileSnapshot before,
    required String projectName,
    String kind = 'build_incidental',
  }) async {
    final incidental = <IncidentalBuildFileChange>[];
    final entries = <AppliedFileJournalEntry>[];

    for (final item in before.files.entries) {
      final rel = item.key;
      final prev = item.value;
      final file = File(p.joinAll([before.projectPath, ...rel.split('/')]));
      final existsNow = await file.exists();

      if (!prev.existed && !existsNow) continue;
      final bytesNow = existsNow ? await file.readAsBytes() : const <int>[];
      final shaNow = existsNow ? sha256Bytes(bytesNow) : '';
      if (prev.existed == existsNow && prev.sha256 == shaNow) continue;

      final afterContent = existsNow
          ? utf8.decode(bytesNow, allowMalformed: true)
          : '';
      incidental.add(
        IncidentalBuildFileChange(
          relativePath: rel,
          existedBefore: prev.existed,
          beforeContent: prev.content,
          afterContent: afterContent,
          afterSha256: shaNow,
          unifiedDiff: buildUnifiedDiff(
            relativePath: rel,
            before: prev.content,
            after: afterContent,
          ),
        ),
      );
    }

    if (incidental.isEmpty) {
      return (changes: const <IncidentalBuildFileChange>[], backupRunId: null);
    }

    final runId = '${kind}_${_now().microsecondsSinceEpoch}';
    final root = await _resolveStorageRoot();
    final backupDir = Directory(
      p.join(root.path, 'backups', runId, _projectKey(before.projectPath)),
    );
    await backupDir.create(recursive: true);

    var idx = 0;
    for (final change in incidental) {
      String? bakName;
      if (change.existedBefore) {
        bakName = 'file_${idx++}.bak';
        await File(
          p.join(backupDir.path, bakName),
        ).writeAsString(change.beforeContent, flush: true);
      }
      entries.add(
        AppliedFileJournalEntry(
          relativePath: change.relativePath,
          existedBefore: change.existedBefore,
          beforeSha256: before.files[change.relativePath]?.sha256 ?? '',
          afterSha256: change.afterSha256,
          backupFileName: bakName,
          applied: true,
        ),
      );
    }

    await File(p.join(backupDir.path, 'manifest.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'runId': runId,
        'kind': kind,
        'status': 'completed',
        'projectPath': before.projectPath,
        'projectName': projectName,
        'createdAt': _now().toUtc().toIso8601String(),
        'files': entries.map((e) => e.toJson()).toList(),
      }),
      flush: true,
    );

    return (changes: incidental, backupRunId: runId);
  }
}
