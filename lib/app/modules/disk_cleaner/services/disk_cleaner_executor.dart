import 'dart:io';

import '../models/cleaner_item.dart';
import 'cleaner_shell.dart';
import 'disk_cleaner_scanner.dart';

class DiskCleanerException implements Exception {
  const DiskCleanerException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Carries out what an item's [CleanerAction] says, and nothing else.
///
/// Every path goes through [DiskCleanerScanner.pathAllowed] first, so even a
/// bad item can never reach outside Home or delete a protected folder itself.
class DiskCleanerExecutor {
  DiskCleanerExecutor({required this.scanner});

  final DiskCleanerScanner scanner;

  CleanerShell get shell => scanner.shell;

  /// Runs [item]'s action and returns how many entries could not be removed
  /// (usually for want of permission). Throws when the action failed outright.
  Future<int> clean(CleanerItem item) async {
    switch (item.action) {
      case NoCleanerAction():
        return 0;
      case RemovePathsAction(:final paths):
        var failures = 0;
        for (final path in paths) {
          failures += await removePath(path);
        }
        return failures;
      case RemoveContentsAction(:final paths):
        var failures = 0;
        for (final path in paths) {
          final List<FileSystemEntity> children;
          try {
            children = await Directory(path).list(followLinks: false).toList();
          } on FileSystemException catch (e) {
            throw DiskCleanerException(
              'Không đọc được ${scanner.tilde(path)}: ${e.message}',
            );
          }
          for (final child in children) {
            failures += await removePath(child.path);
          }
        }
        return failures;
      case RunCommandsAction(:final steps):
        for (final step in steps) {
          final result = await shell.run(
            step.argv,
            timeout: const Duration(hours: 1),
          );
          if (result.exitCode != 0 && !step.ignoreErrors) {
            throw DiskCleanerException(
              _tail(result.output, 'exit code ${result.exitCode}'),
            );
          }
        }
        return 0;
      case RemoveWorktreeAction(:final repo, :final path):
        if (!scanner.pathAllowed(path)) {
          throw DiskCleanerException('Từ chối xoá: $path');
        }
        final result = await shell.run([
          'git',
          '-C',
          repo,
          'worktree',
          'remove',
          '--force',
          path,
        ], timeout: const Duration(minutes: 10));
        if (result.exitCode != 0) {
          throw DiskCleanerException(
            _tail(result.output, 'exit code ${result.exitCode}'),
          );
        }
        return 0;
    }
  }

  /// Deletes [path] — a link itself, never what it points to. Returns the
  /// number of entries left behind.
  Future<int> removePath(String path) async {
    if (!scanner.pathAllowed(path)) {
      throw DiskCleanerException('Từ chối xoá: $path');
    }
    switch (FileSystemEntity.typeSync(path, followLinks: false)) {
      case FileSystemEntityType.notFound:
        return 0;
      case FileSystemEntityType.directory:
        return _deleteTree(path);
      case FileSystemEntityType.link:
        try {
          await Link(path).delete();
          return 0;
        } on FileSystemException {
          return 1;
        }
      default:
        try {
          await File(path).delete();
          return 0;
        } on FileSystemException {
          return 1;
        }
    }
  }

  /// The native recursive delete stops at the first entry it cannot remove;
  /// when it does, this goes on entry by entry so one locked file does not
  /// keep the other gigabytes.
  Future<int> _deleteTree(String path) async {
    try {
      await Directory(path).delete(recursive: true);
      return 0;
    } on FileSystemException {
      // Fall through to the tolerant walk over whatever is left.
    }

    final List<FileSystemEntity> children;
    try {
      children = await Directory(path).list(followLinks: false).toList();
    } on FileSystemException {
      return 1;
    }
    var failures = 0;
    for (final child in children) {
      if (child is Directory) {
        failures += await _deleteTree(child.path);
        continue;
      }
      try {
        await child.delete();
      } on FileSystemException {
        failures++;
      }
    }
    try {
      await Directory(path).delete();
    } on FileSystemException {
      if (failures == 0) failures = 1;
    }
    return failures;
  }

  static String _tail(String text, String fallback) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return fallback;
    return trimmed.length > 400
        ? trimmed.substring(trimmed.length - 400)
        : trimmed;
  }
}
