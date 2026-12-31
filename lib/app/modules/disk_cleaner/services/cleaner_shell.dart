import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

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

/// One large file discovered by [CleanerShell.findBigFiles].
class BigFileEntry {
  const BigFileEntry({required this.path, this.size});

  final String path;
  final int? size;
}

/// Summary of items currently sitting in the Windows Recycle Bin.
class RecycleBinInfo {
  const RecycleBinInfo({required this.count, required this.bytes});

  final int count;
  final int bytes;
}

/// Everything the cleaner runs outside Dart: `du`, `find`, `git`, `xcrun`,
/// `brew`, and Windows PowerShell / isolate filesystem measurements.
/// One class so the tests can stand in for it.
class CleanerShell {
  const CleanerShell();

  /// An app opened from Finder inherits launchd's bare PATH, which has neither
  /// Homebrew nor anything the user added in their shell profile.
  static const _extraPosixPathDirs = [
    '/opt/homebrew/bin',
    '/opt/homebrew/sbin',
    '/usr/local/bin',
    '/usr/bin',
    '/bin',
    '/usr/sbin',
    '/sbin',
  ];

  static const _defaultWindowsPathExts = ['.exe', '.cmd', '.bat', '.com'];

  static String get _pathSeparator => Platform.isWindows ? ';' : ':';

  static List<String> get _searchPath {
    final raw =
        Platform.environment['PATH'] ?? Platform.environment['Path'] ?? '';
    final fromEnv = raw
        .split(_pathSeparator)
        .map((d) => d.trim())
        .where((d) => d.isNotEmpty);
    if (Platform.isWindows) {
      return {...fromEnv}.toList();
    }
    return {...fromEnv, ..._extraPosixPathDirs}.toList();
  }

  static List<String> get _windowsPathExts {
    final raw = Platform.environment['PATHEXT'] ?? '';
    final parsed = raw
        .split(';')
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.startsWith('.'))
        .toList();
    return parsed.isEmpty ? _defaultWindowsPathExts : parsed;
  }

  /// Full path of [name] on the search path, or null when it is not installed.
  String? which(String name) {
    if (name.trim().isEmpty) return null;
    if (p.isAbsolute(name)) {
      if (File(name).existsSync()) return name;
      if (Platform.isWindows && p.extension(name).isEmpty) {
        for (final ext in _windowsPathExts) {
          final withExt = '$name$ext';
          if (File(withExt).existsSync()) return withExt;
        }
      }
      return null;
    }

    final hasExt = Platform.isWindows && p.extension(name).isNotEmpty;
    for (final dir in _searchPath) {
      final candidate = p.join(dir, name);
      if (File(candidate).existsSync()) return candidate;
      if (Platform.isWindows && !hasExt) {
        for (final ext in _windowsPathExts) {
          final withExt = '$candidate$ext';
          if (File(withExt).existsSync()) return withExt;
        }
      }
    }
    return null;
  }

  Future<CleanerProcessResult> run(
    List<String> argv, {
    Duration timeout = const Duration(minutes: 10),
  }) async {
    if (argv.isEmpty) {
      return const CleanerProcessResult(exitCode: 127, stderr: 'Lệnh rỗng');
    }
    final executable = which(argv.first);
    if (executable == null) {
      return CleanerProcessResult(
        exitCode: 127,
        stderr: 'Không tìm thấy lệnh ${argv.first}',
      );
    }

    final String launchExe;
    final List<String> launchArgs;
    final lowerExe = executable.toLowerCase();
    if (Platform.isWindows &&
        (lowerExe.endsWith('.cmd') || lowerExe.endsWith('.bat'))) {
      launchExe = which('cmd.exe') ?? 'cmd.exe';
      launchArgs = ['/d', '/c', executable, ...argv.sublist(1)];
    } else {
      launchExe = executable;
      launchArgs = argv.sublist(1);
    }

    final Process process;
    try {
      process = await Process.start(
        launchExe,
        launchArgs,
        // On Windows, inherit the parent environment directly so `Path` /
        // `PATHEXT` / `SystemRoot` stay intact without duplicate casing keys.
        environment: Platform.isWindows
            ? null
            : {'PATH': _searchPath.join(':')},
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

  /// Bytes on disk under [paths]. Uses `du -sk` on macOS/Linux and a fast
  /// background isolate walk on Windows (ignoring links/junctions and locked
  /// entries). Missing paths count as zero.
  Future<int> du(List<String> paths) async {
    if (paths.isEmpty) return 0;
    if (Platform.isWindows) {
      final copy = List<String>.from(paths);
      return Isolate.run(() => computePathsSizeSync(copy));
    }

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
    if (Platform.isWindows) {
      return _windowsDiskUsage(path);
    }
    final result = await run(['df', '-kP', path]);
    final lines = const LineSplitter().convert(result.stdout.trim());
    if (result.exitCode != 0 || lines.length < 2) return DiskUsage.empty;
    final cols = lines.last.split(RegExp(r'\s+'));
    if (cols.length < 4) return DiskUsage.empty;
    int kb(String v) => (int.tryParse(v) ?? 0) * 1024;
    return DiskUsage(total: kb(cols[1]), used: kb(cols[2]), free: kb(cols[3]));
  }

  Future<DiskUsage> _windowsDiskUsage(String path) async {
    final driveMatch = RegExp(r'^([A-Za-z]):').firstMatch(path.trim());
    final envDrive = Platform.environment['SystemDrive'] ?? 'C:';
    final driveLetter =
        (driveMatch?.group(1) ??
                RegExp(r'^([A-Za-z])').firstMatch(envDrive)?.group(1) ??
                'C')
            .toUpperCase();
    final script =
        "\$d=[System.IO.DriveInfo]::new('$driveLetter'); "
        "Write-Output (\$d.TotalSize.ToString() + ' ' + \$d.AvailableFreeSpace.ToString())";
    final result = await run(
      ['powershell.exe', '-NoProfile', '-NonInteractive', '-Command', script],
      timeout: const Duration(seconds: 20),
    );
    if (result.exitCode != 0) return DiskUsage.empty;
    final lines = const LineSplitter()
        .convert(result.stdout.trim())
        .where((l) => l.trim().isNotEmpty)
        .toList();
    if (lines.isEmpty) return DiskUsage.empty;
    final parts = lines.last.trim().split(RegExp(r'\s+'));
    if (parts.length < 2) return DiskUsage.empty;
    final total = int.tryParse(parts[0]) ?? 0;
    final free = int.tryParse(parts[1]) ?? 0;
    if (total <= 0) return DiskUsage.empty;
    final used = (total - free).clamp(0, total);
    return DiskUsage(
      total: total,
      used: used,
      free: free,
      volumeLabel: '$driveLetter:',
    );
  }

  /// Lists all ready Windows drive volumes (e.g. `C:\`, `E:\`, `F:\`), sorted
  /// with the system/user-profile drive first, then fixed drives, then
  /// removable/network drives. Returns empty on non-Windows.
  Future<List<WindowsDriveInfo>> listWindowsDrives({String? homePath}) async {
    if (!Platform.isWindows) return const [];
    final homeDrive = extractWindowsDriveLetter(
      homePath ?? Platform.environment['USERPROFILE'] ?? Platform.environment['SystemDrive'] ?? 'C:',
    );
    const script =
        r'[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; '
        r'[System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.TotalSize -gt 0 } | '
        r'ForEach-Object { '
        r'$lbl = ($_.VolumeLabel -replace "[\t\r\n]", " ").Trim(); '
        r'Write-Output ($_.Name + "`t" + $_.DriveType + "`t" + $_.TotalSize + "`t" + $_.AvailableFreeSpace + "`t" + $lbl) '
        r'}';
    final result = await run(
      ['powershell.exe', '-NoProfile', '-NonInteractive', '-Command', script],
      timeout: const Duration(seconds: 20),
    );
    if (result.exitCode != 0) return const [];
    return parseWindowsDrivesOutput(result.stdout, systemDriveLetter: homeDrive);
  }

  /// Finds files >= [minBytes] inside [root]. When [skipSystemDirs] is true
  /// (e.g. scanning an entire Windows drive root), OS/system directories are
  /// skipped.
  Future<List<BigFileEntry>> findBigFiles(
    String root, {
    int minBytes = 1000 * 1000 * 1000,
    bool skipSystemDirs = false,
  }) async {
    if (Platform.isWindows) {
      return Isolate.run(
        () => findBigFilesSync(
          root,
          minBytes: minBytes,
          skipSystemDirs: skipSystemDirs,
        ),
      );
    }
    final result = await run([
      'find',
      root,
      '-xdev',
      '-type',
      'f',
      '-size',
      '+1G',
    ], timeout: const Duration(minutes: 15));
    final out = <BigFileEntry>[];
    for (final line in result.stdout.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      out.add(BigFileEntry(path: trimmed));
    }
    return out;
  }

  /// Queries the current user's Windows Recycle Bin count and total bytes via
  /// Shell.Application COM (no admin privileges needed). When [driveLetter] is
  /// supplied (e.g. `'E'`), counts only items belonging to that drive.
  /// Returns null on non-Windows or if PowerShell is unavailable.
  Future<RecycleBinInfo?> windowsRecycleBinInfo({String? driveLetter}) async {
    if (!Platform.isWindows) return null;
    final letter = driveLetter?.trim().toUpperCase();
    final filterClause = (letter != null && RegExp(r'^[A-Z]$').hasMatch(letter))
        ? "if ([string]\$it.Path -match '^$letter:') { \$cnt++; \$sum += [int64]\$it.Size }"
        : r'$cnt++; $sum += [int64]$it.Size';
    final script =
        r'$shell=New-Object -ComObject Shell.Application; '
        r'$rb=$shell.NameSpace(10); '
        r'$sum=[int64]0; $cnt=0; '
        'foreach(\$it in \$rb.Items()){ $filterClause }; '
        r'Write-Output ($cnt.ToString() + " " + $sum.ToString())';
    final result = await run(
      ['powershell.exe', '-NoProfile', '-NonInteractive', '-Command', script],
      timeout: const Duration(seconds: 30),
    );
    if (result.exitCode != 0) return null;
    final lines = const LineSplitter()
        .convert(result.stdout.trim())
        .where((l) => l.trim().isNotEmpty)
        .toList();
    if (lines.isEmpty) return null;
    final parts = lines.last.trim().split(RegExp(r'\s+'));
    if (parts.length < 2) return null;
    final count = int.tryParse(parts[0]);
    final bytes = int.tryParse(parts[1]);
    if (count == null || bytes == null) return null;
    return RecycleBinInfo(count: count, bytes: bytes);
  }

  /// Shows [path] selected in Finder / File Explorer.
  Future<void> reveal(String path) async {
    if (Platform.isMacOS) {
      await Process.start('open', ['-R', path]);
    } else if (Platform.isWindows) {
      final winPath = p.normalize(path).replaceAll('/', '\\');
      await Process.start('explorer.exe', ['/select,$winPath']);
    } else {
      final dir = FileSystemEntity.isDirectorySync(path)
          ? path
          : p.dirname(path);
      await Process.start('xdg-open', [dir]);
    }
  }

  /// Opens the operating system's built-in storage settings page.
  Future<void> openSystemStorageSettings() async {
    if (Platform.isWindows) {
      final cmd = which('cmd.exe') ?? 'cmd.exe';
      await Process.start(cmd, ['/d', '/c', 'start', '', 'ms-settings:storagesense']);
    } else if (Platform.isMacOS) {
      await Process.start('open', [
        'x-apple.systempreferences:com.apple.settings.Storage',
      ]);
    }
  }
}

/// Extracts an uppercase Windows drive letter (e.g. `'C'`) from [path], or
/// null if [path] does not begin with a drive prefix.
String? extractWindowsDriveLetter(String path) {
  final match = RegExp(r'^([A-Za-z]):').firstMatch(path.trim());
  return match?.group(1)?.toUpperCase();
}

/// Parses tab-separated output produced by [CleanerShell.listWindowsDrives].
List<WindowsDriveInfo> parseWindowsDrivesOutput(
  String stdout, {
  String? systemDriveLetter,
}) {
  final sys = systemDriveLetter?.trim().toUpperCase();
  final drives = <WindowsDriveInfo>[];
  for (final rawLine in const LineSplitter().convert(stdout)) {
    final line = rawLine.trimRight();
    if (line.isEmpty) continue;
    final cols = line.split('\t');
    if (cols.length < 4) continue;
    final root = cols[0].trim();
    final letter = extractWindowsDriveLetter(root);
    if (letter == null) continue;
    final rawType = cols[1].trim().toLowerCase();
    if (rawType == 'cdrom' || rawType == 'unknown') continue;
    final total = int.tryParse(cols[2].trim()) ?? 0;
    final free = int.tryParse(cols[3].trim()) ?? 0;
    if (total <= 0) continue;
    final label = cols.length >= 5 ? cols[4].trim() : '';
    final kind = switch (rawType) {
      'fixed' => WindowsDriveKind.fixed,
      'removable' => WindowsDriveKind.removable,
      'network' => WindowsDriveKind.network,
      _ => WindowsDriveKind.other,
    };
    final used = (total - free).clamp(0, total);
    drives.add(
      WindowsDriveInfo(
        letter: letter,
        rootPath: '$letter:\\',
        total: total,
        used: used,
        free: free,
        label: label,
        kind: kind,
        isSystemDrive: sys != null && letter == sys,
      ),
    );
  }
  int kindOrder(WindowsDriveKind kind) => switch (kind) {
    WindowsDriveKind.fixed => 0,
    WindowsDriveKind.removable => 1,
    WindowsDriveKind.network => 2,
    WindowsDriveKind.other => 3,
  };
  drives.sort((a, b) {
    if (a.isSystemDrive != b.isSystemDrive) return a.isSystemDrive ? -1 : 1;
    final ko = kindOrder(a.kind).compareTo(kindOrder(b.kind));
    if (ko != 0) return ko;
    return a.letter.compareTo(b.letter);
  });
  return drives;
}

/// Top-level Windows OS / system directory names skipped when scanning an
/// entire drive root for big files or folder overviews.
const windowsSystemTopLevelDirs = {
  r'$recycle.bin',
  'system volume information',
  'windows',
  'program files',
  'program files (x86)',
  'programdata',
  'recovery',
  'perflogs',
  'msocache',
  'config.msi',
  'windowsapps',
  'wpsystem',
  'documents and settings',
  'boot',
  'efi',
};

/// Legacy Windows junction names inside user profiles that either redirect
/// circularly or point to system paths and are always skipped during walks.
const _windowsSkipDirNames = {
  'application data',
  'local settings',
  'my documents',
  'nethood',
  'printhood',
  'recent',
  'sendto',
  'start menu',
  'templates',
  'cookies',
};

/// Computes total file bytes under [paths] synchronously without following
/// symbolic links or Windows directory junctions. Safe to run in an isolate.
int computePathsSizeSync(List<String> paths) {
  var total = 0;
  for (final root in paths) {
    final type = FileSystemEntity.typeSync(root, followLinks: false);
    if (type == FileSystemEntityType.notFound ||
        type == FileSystemEntityType.link) {
      continue;
    }
    if (type == FileSystemEntityType.file) {
      try {
        total += File(root).lengthSync();
      } on FileSystemException {
        // Ignore unreadable/locked file.
      }
      continue;
    }
    if (type != FileSystemEntityType.directory) continue;

    final stack = <String>[root];
    while (stack.isNotEmpty) {
      final dirPath = stack.removeLast();
      List<FileSystemEntity> entries;
      try {
        entries = Directory(dirPath).listSync(followLinks: false);
      } on FileSystemException {
        continue;
      }
      for (final entry in entries) {
        if (entry is Link) continue;
        if (entry is File) {
          try {
            total += entry.lengthSync();
          } on FileSystemException {
            // Skip locked/deleted file.
          }
        } else if (entry is Directory) {
          final lower = p.basename(entry.path).toLowerCase();
          if (_windowsSkipDirNames.contains(lower)) continue;
          stack.add(entry.path);
        }
      }
    }
  }
  return total;
}

/// Iteratively walks [root] and returns every regular file whose size is at
/// least [minBytes]. Skips symlinks, Windows legacy junctions, and unreadable
/// folders. When [skipSystemDirs] is true, also skips OS/system folders at the
/// root level of a Windows drive. Safe to run in an isolate.
List<BigFileEntry> findBigFilesSync(
  String root, {
  int minBytes = 1000 * 1000 * 1000,
  bool skipSystemDirs = false,
}) {
  final results = <BigFileEntry>[];
  if (FileSystemEntity.typeSync(root, followLinks: false) !=
      FileSystemEntityType.directory) {
    return results;
  }

  final normRoot = p.normalize(root).toLowerCase();
  final stack = <String>[root];
  while (stack.isNotEmpty) {
    final dirPath = stack.removeLast();
    final isAtRoot = p.normalize(dirPath).toLowerCase() == normRoot;
    List<FileSystemEntity> entries;
    try {
      entries = Directory(dirPath).listSync(followLinks: false);
    } on FileSystemException {
      continue;
    }
    for (final entry in entries) {
      if (entry is Link) continue;
      if (entry is File) {
        try {
          final size = entry.lengthSync();
          if (size >= minBytes) {
            results.add(BigFileEntry(path: entry.path, size: size));
          }
        } on FileSystemException {
          // Skip locked/inaccessible file.
        }
      } else if (entry is Directory) {
        final lower = p.basename(entry.path).toLowerCase();
        if (_windowsSkipDirNames.contains(lower)) continue;
        if (skipSystemDirs &&
            isAtRoot &&
            windowsSystemTopLevelDirs.contains(lower)) {
          continue;
        }
        stack.add(entry.path);
      }
    }
  }
  results.sort((a, b) => (b.size ?? 0).compareTo(a.size ?? 0));
  return results;
}
