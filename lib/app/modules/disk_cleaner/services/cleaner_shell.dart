import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/cleaner_item.dart';

class CleanerProcessResult {
  const CleanerProcessResult({
    required this.exitCode,
    this.stdout = '',
    this.stderr = '',
    this.timedOut = false,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
  final bool timedOut;

  String get output => (stderr.trim().isNotEmpty ? stderr : stdout).trim();
}

/// Everything the cleaner runs outside Dart: `du`, `find`, `git`, `xcrun`,
/// `brew`. One class so the tests can stand in for it.
class CleanerShell {
  const CleanerShell();

  /// An app opened from Finder inherits launchd's bare PATH, which has neither
  /// Homebrew nor anything the user added in their shell profile.
  static const _extraPathDirs = [
    '/opt/homebrew/bin',
    '/opt/homebrew/sbin',
    '/usr/local/bin',
    '/usr/bin',
    '/bin',
    '/usr/sbin',
    '/sbin',
  ];

  static List<String> get _searchPath {
    final fromEnv = (Platform.environment['PATH'] ?? '')
        .split(':')
        .where((d) => d.trim().isNotEmpty);
    return {...fromEnv, ..._extraPathDirs}.toList();
  }

  /// Full path of [name] on the search path, or null when it is not installed.
  String? which(String name) {
    if (p.isAbsolute(name)) return File(name).existsSync() ? name : null;
    for (final dir in _searchPath) {
      final candidate = p.join(dir, name);
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  Future<CleanerProcessResult> run(
    List<String> argv, {
    Duration timeout = const Duration(minutes: 10),
  }) async {
    final executable = which(argv.first);
    if (executable == null) {
      return CleanerProcessResult(
        exitCode: 127,
        stderr: 'Không tìm thấy lệnh ${argv.first}',
      );
    }

    final Process process;
    try {
      process = await Process.start(
        executable,
        argv.sublist(1),
        environment: {'PATH': _searchPath.join(':')},
      );
    } on ProcessException catch (e) {
      return CleanerProcessResult(exitCode: 127, stderr: e.message);
    }

    final out = StringBuffer();
    final err = StringBuffer();
    const decoder = Utf8Decoder(allowMalformed: true);
    final outDone = process.stdout.transform(decoder).forEach(out.write);
    final errDone = process.stderr.transform(decoder).forEach(err.write);

    var timedOut = false;
    final timer = Timer(timeout, () {
      timedOut = true;
      process.kill();
    });
    final code = await process.exitCode;
    timer.cancel();
    await Future.wait([outDone, errDone]);

    return CleanerProcessResult(
      exitCode: code,
      stdout: out.toString(),
      stderr: err.toString(),
      timedOut: timedOut,
    );
  }

  /// Bytes on disk under [paths], counted the way `du` does (allocated
  /// blocks, hard links once). Missing paths count as zero.
  Future<int> du(List<String> paths) async {
    var total = 0;
    for (final path in paths) {
      if (FileSystemEntity.typeSync(path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        continue;
      }
      // `du` still prints a total when some folders are unreadable, and exits
      // non-zero for it; the partial total is still the best number there is.
      final result = await run([
        'du',
        '-sk',
        path,
      ], timeout: const Duration(minutes: 20));
      final lines = const LineSplitter().convert(result.stdout.trim());
      if (lines.isEmpty) continue;
      final kb = int.tryParse(lines.last.split(RegExp(r'\s+')).first);
      if (kb != null) total += kb * 1024;
    }
    return total;
  }

  Future<DiskUsage> diskUsage(String path) async {
    final result = await run(['df', '-kP', path]);
    final lines = const LineSplitter().convert(result.stdout.trim());
    if (result.exitCode != 0 || lines.length < 2) return DiskUsage.empty;
    final cols = lines.last.split(RegExp(r'\s+'));
    if (cols.length < 4) return DiskUsage.empty;
    int kb(String v) => (int.tryParse(v) ?? 0) * 1024;
    return DiskUsage(total: kb(cols[1]), used: kb(cols[2]), free: kb(cols[3]));
  }

  /// Shows [path] selected in Finder.
  Future<void> reveal(String path) async {
    if (Platform.isMacOS) {
      await Process.start('open', ['-R', path]);
    } else if (Platform.isWindows) {
      await Process.start('explorer', ['/select,', path]);
    } else {
      final dir = FileSystemEntity.isDirectorySync(path)
          ? path
          : p.dirname(path);
      await Process.start('xdg-open', [dir]);
    }
  }
}
