import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../models/cleaner_item.dart';
import 'cleaner_shell.dart';

const _mb = 1000 * 1000;

/// Where a scan reports what it finds, as it finds it.
abstract class DiskScanSink {
  void addItem(CleanerItem item);

  /// Takes back an item that measured too small to be worth listing.
  void dropItem(CleanerItem item);

  /// An item already listed changed (its size arrived).
  void itemChanged(CleanerItem item);

  void phase(String text);

  /// True once the page that asked for the scan is gone.
  bool get cancelled;
}

/// Finds what a developer's macOS or Windows computer can safely give back:
/// build output in code folders, stale worktrees, Windows temp / shader /
/// Recycle Bin / IDE & browser caches, Xcode and Android/Gradle/Dart caches.
///
/// [pathAllowed] is the single gate the cleaner goes through before deleting
/// anything it listed: paths must sit strictly inside Home (or an explicit,
/// non-system code root scanned in this session) and can never be one of the
/// [protected] folders themselves.
class DiskCleanerScanner {
  DiskCleanerScanner({
    required String home,
    this.shell = const CleanerShell(),
    bool? isWindows,
    Map<String, String>? env,
  }) : home = p.normalize(home),
       isWindows = isWindows ?? Platform.isWindows,
       _env = env ?? Platform.environment {
    _allowedRoots.add(_pathKey(this.home));
    for (final rel in const [
      '',
      // macOS protected folders
      'Library',
      'Library/Application Support',
      'Library/Caches',
      'Library/Developer',
      'Library/Developer/Xcode',
      'Library/Developer/CoreSimulator',
      // Windows protected folders
      'AppData',
      'AppData/Local',
      'AppData/LocalLow',
      'AppData/Roaming',
      'AppData/Local/Temp',
      'AppData/Local/Packages',
      'AppData/Local/Microsoft',
      'AppData/Local/Google',
      'AppData/Local/Programs',
      'AppData/Local/Pub',
      'AppData/Local/Android',
      'AppData/Local/JetBrains',
      'OneDrive',
      'Favorites',
      'Contacts',
      'Links',
      'Saved Games',
      'Searches',
      // Cross-platform user & tool roots
      'Documents',
      'Desktop',
      'Downloads',
      'Pictures',
      'Movies',
      'Music',
      'Videos',
      '.android',
      '.gradle',
      '.config',
      '.ssh',
      '.Trash',
      '.nuget',
      '.m2',
      '.cargo',
      '.vscode',
      'scoop',
    ]) {
      _protect(p.join(this.home, rel));
    }
  }

  /// Home with symlinks resolved, so a check against it means what it says.
  factory DiskCleanerScanner.forCurrentUser({
    CleanerShell shell = const CleanerShell(),
  }) {
    final raw =
        (Platform.isWindows
            ? Platform.environment['USERPROFILE'] ??
                  Platform.environment['HOME']
            : Platform.environment['HOME'] ??
                  Platform.environment['USERPROFILE']) ??
        Directory.current.path;
    String home;
    try {
      home = Directory(raw).resolveSymbolicLinksSync();
    } on FileSystemException {
      home = raw;
    }
    return DiskCleanerScanner(home: home, shell: shell);
  }

  final String home;
  final CleanerShell shell;
  final bool isWindows;
  final Map<String, String> _env;

  /// Folders that are never deleted themselves, only things inside them.
  /// Grows during a scan with the code roots and the Android SDK.
  final Set<String> protected = {};
  final Set<String> _protectedKeys = {};
  final Set<String> _allowedRoots = {};
  final Set<String> _allowedExactPaths = {};

  int _nextId = 0;

  String? get homeDriveLetter =>
      isWindows ? extractWindowsDriveLetter(home) : null;

  String _h(String relative) => p.normalize(p.join(home, relative));

  String get _localAppData {
    final fromEnv = _env['LOCALAPPDATA']?.trim();
    if (fromEnv != null &&
        fromEnv.isNotEmpty &&
        _isStrictlyWithin(_pathKey(home), _pathKey(fromEnv))) {
      return p.normalize(fromEnv);
    }
    return _h('AppData/Local');
  }

  String get _roamingAppData {
    final fromEnv = _env['APPDATA']?.trim();
    if (fromEnv != null &&
        fromEnv.isNotEmpty &&
        _isStrictlyWithin(_pathKey(home), _pathKey(fromEnv))) {
      return p.normalize(fromEnv);
    }
    return _h('AppData/Roaming');
  }

  String _pathKey(String path) {
    final normalized = p.normalize(p.absolute(path));
    final trimmed = _trimTrailingSep(normalized);
    return isWindows ? trimmed.toLowerCase() : trimmed;
  }

  static String _trimTrailingSep(String path) {
    if (path.length <= 1) return path;
    // Preserve Windows drive roots like `C:\`.
    if (path.length == 3 && path[1] == ':' && (path[2] == '\\' || path[2] == '/')) {
      return path;
    }
    var out = path;
    while (out.length > 1 && (out.endsWith('/') || out.endsWith('\\'))) {
      if (out.length == 3 && out[1] == ':') break;
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  static bool _isStrictlyWithin(String rootKey, String candidateKey) {
    if (candidateKey == rootKey) return false;
    final prefix = (rootKey.endsWith('/') || rootKey.endsWith('\\'))
        ? rootKey
        : '$rootKey${Platform.pathSeparator}';
    if (candidateKey.startsWith(prefix)) return true;
    // Also tolerate mixed slash style in tests.
    final altPrefix = prefix.endsWith('\\')
        ? '$rootKey/'
        : '$rootKey\\';
    return candidateKey.startsWith(altPrefix);
  }

  void _protect(String path) {
    final normalized = p.normalize(path);
    protected.add(normalized);
    _protectedKeys.add(_pathKey(normalized));
  }

  /// Registers a user-specified code root (e.g. `D:\Projects`) as an allowed
  /// deletion boundary while protecting the root folder itself and rejecting
  /// drive roots or OS system directories.
  bool _allowCodeRoot(String resolvedRoot) {
    final normalized = p.normalize(resolvedRoot);
    final key = _pathKey(normalized);
    if (_isUnsafeSystemRoot(normalized)) return false;
    _protect(normalized);
    _allowedRoots.add(key);
    return true;
  }

  /// Whitelists one specific discovered cleanable target (e.g. an Android SDK
  /// system-image or relocated Pub cache subdir on a secondary drive) without
  /// opening the rest of that drive for deletion.
  bool _allowExactTarget(String targetPath) {
    final normalized = p.normalize(targetPath);
    final key = _pathKey(normalized);
    if (_isUnsafeSystemRoot(normalized) || _protectedKeys.contains(key)) {
      return false;
    }
    _allowedExactPaths.add(key);
    return true;
  }

  static bool _isDriveRoot(String path) {
    final trimmed = _trimTrailingSep(p.normalize(path));
    return trimmed == '/' ||
        trimmed == '\\' ||
        RegExp(r'^[A-Za-z]:[\\/]?$').hasMatch(trimmed);
  }

  bool _isPathOnDrive(String path, WindowsDriveInfo drive) {
    final key = _pathKey(path);
    final rootKey = _pathKey(drive.rootPath);
    if (key == rootKey || _isStrictlyWithin(rootKey, key)) return true;
    if (_isDriveRoot(drive.rootPath)) {
      final pathLetter = extractWindowsDriveLetter(path);
      final rootLetter = extractWindowsDriveLetter(drive.rootPath);
      if (pathLetter != null && rootLetter != null && pathLetter == rootLetter) {
        return true;
      }
    }
    return false;
  }

  bool _isUnsafeSystemRoot(String normalized) {
    final trimmed = _trimTrailingSep(normalized);
    // Reject filesystem root `/` or Windows drive root `C:\` / `D:\`.
    if (trimmed == '/' ||
        trimmed == '\\' ||
        RegExp(r'^[A-Za-z]:[\\/]?$').hasMatch(trimmed)) {
      return true;
    }
    if (!isWindows) {
      const blockedPosix = {
        '/bin',
        '/sbin',
        '/usr',
        '/etc',
        '/var',
        '/System',
        '/Library',
        '/Applications',
        '/Users',
      };
      if (blockedPosix.contains(trimmed)) return true;
      return false;
    }
    final lower = trimmed.toLowerCase().replaceAll('/', '\\');
    // Reject top-level Windows OS directories.
    final driveStripped = lower.replaceFirst(RegExp(r'^[a-z]:\\'), '');
    const blockedWin = {
      'windows',
      'program files',
      'program files (x86)',
      'programdata',
      'users',
      r'$recycle.bin',
      'system volume information',
      'recovery',
      'perflogs',
    };
    if (blockedWin.contains(driveStripped)) return true;
    for (final sys in const ['windows\\', 'program files\\', 'program files (x86)\\']) {
      if (driveStripped.startsWith(sys)) return true;
    }
    return false;
  }

  String tilde(String path) {
    final normalized = p.normalize(path);
    final key = _pathKey(normalized);
    final homeKey = _pathKey(home);
    if (key == homeKey) return '~';
    if (_isStrictlyWithin(homeKey, key)) {
      final rawHome = _trimTrailingSep(home);
      final suffix = normalized.substring(rawHome.length);
      final clean = suffix.replaceAll('\\', '/');
      return clean.startsWith('/') ? '~$clean' : '~/$clean';
    }
    return normalized;
  }

  /// Whether the cleaner may delete [path]: strictly inside Home (or an
  /// explicit non-system code root / discovered cleanable target) and never
  /// one of the [protected] or OS system folders.
  bool pathAllowed(String path) {
    final normalized = p.normalize(p.absolute(path));
    final key = _pathKey(normalized);
    if (_protectedKeys.contains(key)) return false;
    if (_isUnsafeSystemRoot(normalized)) return false;
    if (_allowedExactPaths.contains(key)) return true;
    for (final rootKey in _allowedRoots) {
      if (_isStrictlyWithin(rootKey, key)) return true;
    }
    return false;
  }

  /// The folders to look for code in when the user has not chosen any.
  List<String> defaultRoots() {
    const candidates = [
      '~/Work',
      '~/Projects',
      '~/projects',
      '~/Developer',
      '~/dev',
      '~/code',
      '~/src',
      '~/source/repos',
      '~/Desktop/Work',
      '~/Desktop/Projects',
      '~/Documents/GitHub',
      '~/StudioProjects',
      '~/AndroidStudioProjects',
      '~/FlutterProjects',
      '~/IdeaProjects',
    ];
    final found = candidates
        .where((c) => Directory(expand(c)).existsSync())
        .toList();
    return found.isEmpty ? const ['~/Documents'] : found;
  }

  /// Suggested code roots for a specific Windows [drive].
  List<String> defaultRootsForDrive(WindowsDriveInfo drive) {
    if (drive.isSystemDrive) return defaultRoots();
    const subCandidates = [
      'Work',
      'Projects',
      'projects',
      'Code',
      'code',
      'Dev',
      'dev',
      'Repos',
      'repos',
      'GitHub',
      'FlutterProjects',
      'AndroidStudioProjects',
      'StudioProjects',
      'src',
    ];
    final found = <String>[];
    final seen = <String>{};
    for (final sub in subCandidates) {
      final candidate = p.normalize(p.join(drive.rootPath, sub));
      if (_isDir(candidate) && seen.add(_pathKey(candidate))) {
        found.add(candidate);
      }
    }
    return found.isEmpty ? [drive.rootPath] : found;
  }

  String expand(String path) {
    var trimmed = path.trim();
    if (isWindows && trimmed.contains('%')) {
      trimmed = trimmed.replaceAllMapped(RegExp(r'%([^%]+)%'), (match) {
        final key = match.group(1)!;
        final upper = key.toUpperCase();
        if (upper == 'USERPROFILE') return home;
        if (upper == 'LOCALAPPDATA') return _localAppData;
        if (upper == 'APPDATA') return _roamingAppData;
        return _env[key] ?? _env[upper] ?? match.group(0)!;
      });
    }
    if (trimmed == '~') return home;
    if (trimmed.startsWith('~/') || trimmed.startsWith('~\\')) {
      return p.normalize(p.join(home, trimmed.substring(2)));
    }
    return p.normalize(trimmed);
  }

  // ------------------------------------------------------------------ scan

  Future<void> scan({
    required List<String> roots,
    required bool deep,
    required DiskScanSink sink,
    WindowsDriveInfo? drive,
  }) async {
    final isSecondaryDrive = isWindows && drive != null && !drive.isSystemDrive;

    final repos = await _walkCode(
      roots,
      sink,
      drive: drive,
    );
    if (sink.cancelled) return;
    sink.phase('Kiểm tra git worktree …');
    await _collectWorktrees(repos, sink);
    if (sink.cancelled) return;

    if (isSecondaryDrive) {
      sink.phase('Quét ổ ${drive.letter}: (Thùng rác, tạm & cache) …');
      await _collectSecondaryDrive(drive, sink);
      if (sink.cancelled) return;
    } else {
      sink.phase(
        isWindows
            ? (drive != null
                  ? 'Quét ổ ${drive.letter}: (Windows, Android, Dart & cache) …'
                  : 'Quét Windows, Android, Dart & cache …')
            : 'Quét Xcode, Android, cache …',
      );
      _collectXcode(sink);
      await _collectWindows(sink, drive: drive);
      if (sink.cancelled) return;
      _collectAndroid(sink);
      _collectDart(sink);
      _collectCaches(sink);
    }

    sink.phase('Đo dung lượng …');
    await _measurePending(sink);
    if (!deep || sink.cancelled) return;
    await _collectBigFiles(sink, drive: drive);
    if (sink.cancelled) return;
    await _collectOverview(sink, drive: drive);
  }

  CleanerItem _add(
    DiskScanSink sink,
    CleanerGroup group,
    String title, {
    List<String> paths = const [],
    CleanerSafety safety = CleanerSafety.safe,
    String note = '',
    CleanerAction action = const NoCleanerAction(),
    int? size,
    bool measure = true,
    int minSize = 0,
    String sub = '',
  }) {
    final normalized = paths.map(p.normalize).toList(growable: false);
    final needsMeasure = measure && size == null && normalized.isNotEmpty;
    final item = CleanerItem(
      id: 'i${_nextId++}',
      group: group,
      title: title,
      sub: sub,
      paths: normalized,
      safety: safety,
      note: note,
      action: action,
      size: size,
      minSize: minSize,
      status: needsMeasure
          ? CleanerItemStatus.measuring
          : CleanerItemStatus.ready,
    );
    sink.addItem(item);
    _pending.add(item);
    return item;
  }

  final List<CleanerItem> _pending = [];

  Future<void> _measurePending(DiskScanSink sink) async {
    final pending = _pending
        .where((it) => it.status == CleanerItemStatus.measuring)
        .toList();
    _pending.clear();
    await _pool(pending, sink, (item) async {
      final size = await shell.du(item.paths);
      if (item.minSize > 0 && size < item.minSize) {
        sink.dropItem(item);
        return;
      }
      item
        ..size = size
        ..status = CleanerItemStatus.ready;
      sink.itemChanged(item);
    });
  }

  Future<void> _pool<T>(
    List<T> work,
    DiskScanSink sink,
    Future<void> Function(T) task, {
    int workers = 6,
  }) async {
    var next = 0;
    Future<void> worker() async {
      while (next < work.length && !sink.cancelled) {
        await task(work[next++]);
      }
    }

    await Future.wait(List.generate(workers, (_) => worker()));
  }

  List<String> _subdirs(String path) {
    final out = <String>[];
    for (final entry in _list(path)) {
      if (entry is Directory) out.add(entry.path);
    }
    return out;
  }

  /// Files and folders in [path], sorted, links left out.
  List<String> _entries(String path) => [
    for (final entry in _list(path))
      if (entry is! Link) entry.path,
  ];

  List<FileSystemEntity> _list(String path) {
    try {
      return Directory(path).listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException {
      return const [];
    }
  }

  bool _isDir(String path) => FileSystemEntity.isDirectorySync(path);

  List<String> _existingSubdirs(String parent, List<String> names) => [
    for (final name in names)
      if (_isDir(p.join(parent, name))) p.join(parent, name),
  ];

  // ------------------------------------------------------------ collectors

  Future<Set<String>> _walkCode(
    List<String> roots,
    DiskScanSink sink, {
    WindowsDriveInfo? drive,
  }) async {
    final repos = <String>{};
    final seen = <String>{};
    final driveRootKey = drive != null ? _pathKey(drive.rootPath) : null;

    for (final raw in roots) {
      if (sink.cancelled) break;
      var root = expand(raw);
      if (root.isEmpty || !_isDir(root)) continue;
      try {
        root = Directory(root).resolveSymbolicLinksSync();
      } on FileSystemException {
        continue;
      }
      final key = _pathKey(root);
      if (!seen.add(key)) continue;

      final walkingEntireDriveRoot =
          _isDriveRoot(root) ||
          (drive != null && !drive.isSystemDrive && key == driveRootKey);

      if (walkingEntireDriveRoot) {
        // Never allow deleting arbitrary subfolders of a whole drive root;
        // only specific discovered project outputs will be whitelisted below.
        _protect(root);
      } else if (!_isStrictlyWithin(_pathKey(home), key) &&
          key != _pathKey(home)) {
        // External drive / non-home code folder (common on Windows, e.g. D:\Work).
        if (!_allowCodeRoot(root)) continue;
      } else {
        _protect(root);
      }
      sink.phase('Tìm project trong ${tilde(root)} …');

      final result = await _walkInIsolate(
        root,
        home,
        maxDepth: walkingEntireDriveRoot ? 6 : 8,
        skipSystemDirs: walkingEntireDriveRoot,
      );
      repos.addAll(result.repos);

      for (final hit in result.hits) {
        if (walkingEntireDriveRoot) {
          // Protect the project folder itself and allow only deleting its build output.
          if (!_allowCodeRoot(hit.dir)) continue;
        }
        switch (hit.kind) {
          case ProjectHitKind.flutter:
            _add(
              sink,
              CleanerGroup.projects,
              tilde(hit.dir),
              paths: hit.paths,
              note: 'Flutter/Dart — tạo lại khi build / flutter pub get.',
              action: RemovePathsAction(hit.paths),
              sub: hit.paths.map(p.basename).join(' + '),
            );
          case ProjectHitKind.pods:
            _add(
              sink,
              CleanerGroup.projects,
              tilde(hit.dir),
              paths: hit.paths,
              safety: CleanerSafety.caution,
              note:
                  'CocoaPods — chạy pod install để tạo lại (mất mạng thì '
                  'không build iOS được).',
              action: RemovePathsAction(hit.paths),
              sub: 'Pods',
            );
          case ProjectHitKind.node:
            _add(
              sink,
              CleanerGroup.projects,
              tilde(hit.dir),
              paths: hit.paths,
              note: 'Node — chạy npm/yarn/pnpm install để tạo lại.',
              action: RemovePathsAction(hit.paths),
              sub: hit.paths.map(p.basename).join(' + '),
            );
          case ProjectHitKind.dotnet:
            _add(
              sink,
              CleanerGroup.projects,
              tilde(hit.dir),
              paths: hit.paths,
              note: '.NET / C# — tự tạo lại khi dotnet build / Visual Studio.',
              action: RemovePathsAction(hit.paths),
              sub: hit.paths.map(p.basename).join(' + '),
            );
          case ProjectHitKind.rust:
            _add(
              sink,
              CleanerGroup.projects,
              tilde(hit.dir),
              paths: hit.paths,
              note: 'Rust Cargo — tự tạo lại khi cargo build.',
              action: RemovePathsAction(hit.paths),
              sub: 'target',
            );
        }
      }
    }
    return repos;
  }

  Future<(int, String)> _git(
    List<String> args,
    String cwd, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final r = await shell.run(['git', '-C', cwd, ...args], timeout: timeout);
    return (r.exitCode, r.stdout);
  }

  Future<void> _collectWorktrees(Set<String> repos, DiskScanSink sink) async {
    if (shell.which('git') == null) return;
    for (final repo in repos.toList()..sort()) {
      if (sink.cancelled) return;
      final (rc, out) = await _git(['worktree', 'list', '--porcelain'], repo);
      if (rc != 0) continue;
      final blocks = out
          .trim()
          .split(RegExp(r'\r?\n\r?\n'))
          .where((b) => b.trim().isNotEmpty)
          .toList();
      if (blocks.length < 2) continue;

      String? base;
      for (final candidate in const ['main', 'master', 'develop']) {
        final (code, _) = await _git([
          'rev-parse',
          '--verify',
          '--quiet',
          'refs/heads/$candidate',
        ], repo);
        if (code == 0) {
          base = candidate;
          break;
        }
      }

      for (final block in blocks.skip(1)) {
        final info = <String, String>{};
        for (final line in block.split(RegExp(r'\r?\n'))) {
          final space = line.indexOf(' ');
          if (space < 0) {
            info[line] = '';
          } else {
            info[line.substring(0, space)] = line.substring(space + 1);
          }
        }
        final rawPath = info['worktree']?.trim() ?? '';
        if (rawPath.isEmpty) continue;
        final path = p.normalize(rawPath);
        final branch = (info['branch'] ?? '').replaceFirst('refs/heads/', '');
        final branchLabel = branch.isEmpty ? '(detached HEAD)' : branch;

        if (info.containsKey('prunable') || !_isDir(path)) {
          _add(
            sink,
            CleanerGroup.worktrees,
            'Worktree đã mất: ${tilde(path)}',
            note:
                'Thư mục không còn — dọn thông tin thừa (git worktree prune).',
            action: RunCommandsAction([
              CleanerCommandStep(['git', '-C', repo, 'worktree', 'prune']),
            ]),
            sub: 'repo ${tilde(repo)}',
          );
          continue;
        }

        final (_, status) = await _git(['status', '--porcelain'], path);
        final dirty = status
            .split(RegExp(r'\r?\n'))
            .where(
              (l) =>
                  l.trim().isNotEmpty && !l.trimRight().endsWith('.DS_Store'),
            )
            .length;
        int? unmerged;
        if (base != null) {
          final (code, count) = await _git([
            'rev-list',
            '--count',
            '$base..HEAD',
          ], path);
          if (code == 0) unmerged = int.tryParse(count.trim());
        }

        var safety = CleanerSafety.safe;
        final notes = ['Nhánh $branchLabel'];
        if (dirty > 0) {
          safety = CleanerSafety.review;
          notes.add('⚠ $dirty file chưa commit — sẽ MẤT khi xoá');
        }
        if (unmerged != null && unmerged > 0) {
          if (safety == CleanerSafety.safe) safety = CleanerSafety.caution;
          notes.add(
            '$unmerged commit chưa vào $base (vẫn còn trên nhánh — nên push '
            'lên remote)',
          );
        } else if (unmerged == 0) {
          notes.add('đã merge hết vào $base');
        }
        notes.add('xoá worktree không xoá nhánh');

        _allowExactTarget(path);
        _add(
          sink,
          CleanerGroup.worktrees,
          tilde(path),
          paths: [path],
          safety: safety,
          note: notes.join(' · '),
          action: RemoveWorktreeAction(repo: repo, path: path),
          sub: 'repo ${tilde(repo)}',
        );
      }
    }
  }

  void _collectXcode(DiskScanSink sink) {
    final xc = _h('Library/Developer/Xcode');
    final dd = p.join(xc, 'DerivedData');
    if (_isDir(dd)) {
      _add(
        sink,
        CleanerGroup.xcode,
        'Xcode DerivedData',
        paths: [dd],
        note: 'Cache build của Xcode, tự tạo lại khi build.',
        action: RemovePathsAction([dd]),
      );
    }
    for (final kind in const ['iOS', 'watchOS', 'tvOS', 'visionOS', 'macOS']) {
      for (final d in _subdirs(p.join(xc, '$kind DeviceSupport'))) {
        _add(
          sink,
          CleanerGroup.xcode,
          '$kind DeviceSupport — ${p.basename(d)}',
          paths: [d],
          note:
              'Xcode tải lại (vài phút) khi cắm thiết bị chạy bản này. Giữ '
              'bản của máy đang test.',
          action: RemovePathsAction([d]),
        );
      }
    }
    for (final d in _subdirs(p.join(xc, 'Archives'))) {
      _add(
        sink,
        CleanerGroup.xcode,
        'Archives — ${p.basename(d)}',
        paths: [d],
        safety: CleanerSafety.caution,
        note:
            'Chứa dSYM để đọc crash report. Giữ archive của bản đang chạy '
            'production.',
        action: RemovePathsAction([d]),
      );
    }
    final cs = _h('Library/Developer/CoreSimulator');
    if (shell.which('xcrun') != null && Platform.isMacOS) {
      _add(
        sink,
        CleanerGroup.xcode,
        'Xoá simulator không còn runtime',
        note: 'xcrun simctl delete unavailable',
        action: const RunCommandsAction([
          CleanerCommandStep(['xcrun', 'simctl', 'delete', 'unavailable']),
        ]),
      );
      final devices = p.join(cs, 'Devices');
      if (_isDir(devices)) {
        _add(
          sink,
          CleanerGroup.xcode,
          'Xoá app & dữ liệu trong mọi simulator',
          paths: [devices],
          safety: CleanerSafety.caution,
          note:
              'xcrun simctl erase all — giữ lại danh sách simulator, chỉ '
              'reset về như mới.',
          action: const RunCommandsAction([
            CleanerCommandStep([
              'xcrun',
              'simctl',
              'shutdown',
              'all',
            ], ignoreErrors: true),
            CleanerCommandStep(['xcrun', 'simctl', 'erase', 'all']),
          ]),
        );
      }
    }
    final simCaches = p.join(cs, 'Caches');
    if (_isDir(simCaches)) {
      _add(
        sink,
        CleanerGroup.xcode,
        'CoreSimulator Caches',
        paths: [simCaches],
        note: 'Cache của simulator, tự tạo lại.',
        action: RemovePathsAction([simCaches]),
      );
    }
    for (final d in _subdirs(_h('Library/Developer/CoreDevice'))) {
      _add(
        sink,
        CleanerGroup.xcode,
        'CoreDevice — ${p.basename(d)}',
        paths: [d],
        safety: CleanerSafety.info,
        note: 'Dữ liệu thiết bị của Xcode — mở Finder xem trước khi tự xử lý.',
      );
    }
  }

  Future<void> _collectWindows(
    DiskScanSink sink, {
    WindowsDriveInfo? drive,
  }) async {
    if (!isWindows) return;

    final localAppData = _localAppData;

    // 1. User Temp (%LOCALAPPDATA%\Temp)
    final tempDir = p.join(localAppData, 'Temp');
    if (_isDir(tempDir)) {
      _protect(tempDir);
      _add(
        sink,
        CleanerGroup.windows,
        'Tệp tạm người dùng (Windows Temp)',
        paths: [tempDir],
        note:
            'Tệp tạm của ứng dụng và bộ cài. File đang được sử dụng sẽ tự '
            'động bỏ qua an toàn.',
        action: RemoveContentsAction([tempDir]),
      );
    }

    // 2. Windows Recycle Bin (scoped to drive when a specific drive is active)
    final targetLetter = drive?.letter;
    final recycle = await shell.windowsRecycleBinInfo(driveLetter: targetLetter);
    if (recycle != null && (recycle.count > 0 || recycle.bytes > 0)) {
      final clearCmd = targetLetter != null
          ? 'Clear-RecycleBin -DriveLetter $targetLetter -Force -ErrorAction SilentlyContinue'
          : 'Clear-RecycleBin -Force -ErrorAction SilentlyContinue';
      _add(
        sink,
        CleanerGroup.windows,
        targetLetter != null
            ? 'Thùng rác ổ $targetLetter: (Recycle Bin)'
            : 'Thùng rác Windows (Recycle Bin)',
        sub: '${recycle.count} mục',
        size: recycle.bytes,
        measure: false,
        note: targetLetter != null
            ? 'Xoá vĩnh viễn mọi mục trong Thùng rác trên ổ $targetLetter:.'
            : 'Xoá vĩnh viễn mọi mục trong Thùng rác Windows.',
        action: RunCommandsAction([
          CleanerCommandStep([
            'powershell.exe',
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            clearCmd,
          ]),
        ]),
      );
    }

    // 3. Windows Crash Dumps
    final crashDumps = p.join(localAppData, 'CrashDumps');
    if (_isDir(crashDumps)) {
      _add(
        sink,
        CleanerGroup.windows,
        'Windows Crash Dumps',
        paths: [crashDumps],
        note: 'File ghi lại sự cố ứng dụng (.dmp), an toàn để xoá.',
        action: RemoveContentsAction([crashDumps]),
      );
    }

    // 4. DirectX & GPU Shader Caches
    final d3dCache = p.join(localAppData, 'D3DSCache');
    if (_isDir(d3dCache)) {
      _add(
        sink,
        CleanerGroup.windows,
        'DirectX Shader Cache',
        paths: [d3dCache],
        note: 'Bộ nhớ đệm shader đồ hoạ DirectX, tự tạo lại khi chạy app.',
        action: RemoveContentsAction([d3dCache]),
      );
    }

    final nvidiaCaches = _existingSubdirs(
      p.join(localAppData, 'NVIDIA'),
      const ['DXCache', 'GLCache'],
    );
    if (nvidiaCaches.isNotEmpty) {
      _add(
        sink,
        CleanerGroup.windows,
        'NVIDIA Shader Cache',
        paths: nvidiaCaches,
        note: 'Cache shader GPU NVIDIA, tự biên dịch lại khi cần.',
        action: RemoveContentsAction(nvidiaCaches),
      );
    }

    final amdCache = p.join(localAppData, 'AMD', 'DxCache');
    if (_isDir(amdCache)) {
      _add(
        sink,
        CleanerGroup.windows,
        'AMD Shader Cache',
        paths: [amdCache],
        note: 'Cache shader GPU AMD, tự tạo lại khi cần.',
        action: RemoveContentsAction([amdCache]),
      );
    }

    final intelCache = p.join(localAppData, 'Intel', 'ShaderCache');
    if (_isDir(intelCache)) {
      _add(
        sink,
        CleanerGroup.windows,
        'Intel Shader Cache',
        paths: [intelCache],
        note: 'Cache shader GPU Intel, tự tạo lại khi cần.',
        action: RemoveContentsAction([intelCache]),
      );
    }

    // 5. Windows Error Reporting (WER)
    final werDirs = _existingSubdirs(
      p.join(localAppData, 'Microsoft', 'Windows', 'WER'),
      const ['ReportArchive', 'ReportQueue'],
    );
    if (werDirs.isNotEmpty) {
      _add(
        sink,
        CleanerGroup.windows,
        'Báo cáo lỗi Windows (WER)',
        paths: werDirs,
        note: 'Nhật ký gửi báo cáo lỗi Windows cũ.',
        action: RemoveContentsAction(werDirs),
      );
    }

    // 6. Squirrel installer temp
    final squirrel = p.join(localAppData, 'SquirrelTemp');
    if (_isDir(squirrel)) {
      _add(
        sink,
        CleanerGroup.windows,
        'SquirrelTemp (bộ cài app)',
        paths: [squirrel],
        note: 'File tạm khi cập nhật ứng dụng Electron/Desktop.',
        action: RemoveContentsAction([squirrel]),
      );
    }

    // 7. OneDrive diagnostic logs
    final oneDriveLogs = p.join(localAppData, 'Microsoft', 'OneDrive', 'logs');
    if (_isDir(oneDriveLogs)) {
      _add(
        sink,
        CleanerGroup.windows,
        'Nhật ký OneDrive',
        paths: [oneDriveLogs],
        note: 'File log đồng bộ OneDrive.',
        action: RemoveContentsAction([oneDriveLogs]),
        minSize: 50 * _mb,
      );
    }
  }

  /// Collects cleanable items residing on a secondary Windows drive (e.g. `D:`,
  /// `E:`, `F:`): per-drive Recycle Bin, drive Temp folders, Steam shader
  /// caches, and relocated dev SDK/package caches (`ANDROID_HOME`, `PUB_CACHE`,
  /// `GRADLE_USER_HOME`, `NPM_CONFIG_CACHE`, `TEMP`).
  Future<void> _collectSecondaryDrive(
    WindowsDriveInfo drive,
    DiskScanSink sink,
  ) async {
    final letter = drive.letter;

    // 1. Per-drive Recycle Bin
    final recycle = await shell.windowsRecycleBinInfo(driveLetter: letter);
    if (recycle != null && (recycle.count > 0 || recycle.bytes > 0)) {
      _add(
        sink,
        CleanerGroup.windows,
        'Thùng rác ổ $letter: (Recycle Bin)',
        sub: '${recycle.count} mục',
        size: recycle.bytes,
        measure: false,
        note: 'Xoá vĩnh viễn mọi mục trong Thùng rác trên ổ $letter:.',
        action: RunCommandsAction([
          CleanerCommandStep([
            'powershell.exe',
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            'Clear-RecycleBin -DriveLetter $letter -Force -ErrorAction SilentlyContinue',
          ]),
        ]),
      );
    }

    // 2. Relocated TEMP/TMP env folders or top-level Temp folder on this drive
    final seenTemp = <String>{};
    for (final envKey in const ['TEMP', 'TMP']) {
      final raw = _env[envKey]?.trim();
      if (raw == null || raw.isEmpty || !_isDir(raw)) continue;
      if (!_isPathOnDrive(raw, drive)) continue;
      final norm = p.normalize(raw);
      if (!seenTemp.add(_pathKey(norm))) continue;
      if (_allowCodeRoot(norm)) {
        _add(
          sink,
          CleanerGroup.windows,
          'Tệp tạm Windows ($envKey trên ổ $letter:)',
          paths: [norm],
          note: 'Biến môi trường $envKey trỏ vào ổ $letter:. File đang dùng sẽ tự bỏ qua.',
          action: RemoveContentsAction([norm]),
        );
      }
    }
    for (final name in const ['Temp', 'tmp']) {
      final dir = p.normalize(p.join(drive.rootPath, name));
      if (!_isDir(dir) || !seenTemp.add(_pathKey(dir))) continue;
      if (_allowCodeRoot(dir)) {
        _add(
          sink,
          CleanerGroup.windows,
          'Thư mục tạm ($name trên ổ $letter:)',
          paths: [dir],
          safety: CleanerSafety.caution,
          note: 'Kiểm tra nhanh trong Explorer trước khi xoá nội dung thư mục này.',
          action: RemoveContentsAction([dir]),
        );
      }
    }

    // 3. Steam Shader Cache on secondary / game drives
    final seenSteam = <String>{};
    for (final rel in const [
      'SteamLibrary/steamapps/shadercache',
      'Steam/steamapps/shadercache',
      'Games/SteamLibrary/steamapps/shadercache',
      'Games/Steam/steamapps/shadercache',
    ]) {
      final dir = p.normalize(p.join(drive.rootPath, rel));
      if (!_isDir(dir) || !seenSteam.add(_pathKey(dir))) continue;
      if (_allowCodeRoot(dir)) {
        _add(
          sink,
          CleanerGroup.windows,
          'Steam Shader Cache (ổ $letter:)',
          paths: [dir],
          note: 'Cache shader game Steam — tự tạo/tải lại khi chạy game.',
          action: RemoveContentsAction([dir]),
        );
      }
    }

    // 4. Relocated Android SDK on this drive
    final envSdk = (_env['ANDROID_HOME'] ?? _env['ANDROID_SDK_ROOT'])?.trim();
    if (envSdk != null &&
        envSdk.isNotEmpty &&
        _isDir(envSdk) &&
        _isPathOnDrive(envSdk, drive)) {
      var sdk = p.normalize(envSdk);
      try {
        sdk = Directory(sdk).resolveSymbolicLinksSync();
      } on FileSystemException {
        // Keep normalized path
      }
      _protect(sdk);
      for (final tempName in const ['.temp', 'temp']) {
        final sdkTemp = p.join(sdk, tempName);
        if (_isDir(sdkTemp) && _allowExactTarget(sdkTemp)) {
          _add(
            sink,
            CleanerGroup.android,
            'Android SDK temp ($tempName · ổ $letter:)',
            paths: [sdkTemp],
            note: 'Tệp tải dở của Android SDK Manager.',
            action: RemovePathsAction([sdkTemp]),
          );
        }
      }
      for (final api in _subdirs(p.join(sdk, 'system-images'))) {
        for (final tag in _subdirs(api)) {
          for (final abi in _subdirs(tag)) {
            if (_allowExactTarget(abi)) {
              _add(
                sink,
                CleanerGroup.android,
                'System image — ${p.basename(api)}/${p.basename(tag)}/'
                '${p.basename(abi)}',
                paths: [abi],
                safety: CleanerSafety.caution,
                note:
                    'AVD dùng image này sẽ không chạy được. Có thể tải lại trong '
                    'SDK Manager.',
                action: RemovePathsAction([abi]),
              );
            }
          }
        }
      }
    }

    // 5. Relocated Gradle Home on this drive
    final envGradle = _env['GRADLE_USER_HOME']?.trim();
    if (envGradle != null &&
        envGradle.isNotEmpty &&
        _isDir(envGradle) &&
        _isPathOnDrive(envGradle, drive)) {
      _protect(envGradle);
      for (final (sub, title, note) in const [
        (
          'caches',
          'Gradle caches',
          'Build Android lần tới sẽ tải lại dependency.',
        ),
        ('daemon', 'Gradle daemon logs', 'Log của Gradle daemon.'),
      ]) {
        final target = p.join(envGradle, sub);
        if (_isDir(target) && _allowExactTarget(target)) {
          _add(
            sink,
            CleanerGroup.android,
            '$title (ổ $letter:)',
            paths: [target],
            note: note,
            action: RemovePathsAction([target]),
          );
        }
      }
      for (final d in _subdirs(p.join(envGradle, 'wrapper', 'dists'))) {
        if (_allowExactTarget(d)) {
          _add(
            sink,
            CleanerGroup.android,
            'Gradle wrapper — ${p.basename(d)}',
            paths: [d],
            safety: CleanerSafety.caution,
            note: 'Bản Gradle đã tải. Project dùng sẽ tự tải lại khi cần.',
            action: RemovePathsAction([d]),
          );
        }
      }
    }

    // 6. Relocated Pub cache on this drive
    final envPub = _env['PUB_CACHE']?.trim();
    if (envPub != null &&
        envPub.isNotEmpty &&
        _isDir(envPub) &&
        _isPathOnDrive(envPub, drive)) {
      _protect(envPub);
      final pubDirs = [
        for (final d in const ['hosted', 'git', 'hosted-hashes'])
          if (_isDir(p.join(envPub, d)) &&
              _allowExactTarget(p.join(envPub, d)))
            p.join(envPub, d),
      ];
      if (pubDirs.isNotEmpty) {
        _add(
          sink,
          CleanerGroup.dart,
          'Pub cache (ổ $letter:)',
          paths: pubDirs,
          safety: CleanerSafety.caution,
          note: 'Mọi project sẽ tải lại package khi pub get. Giữ nguyên global packages.',
          action: RemovePathsAction(pubDirs),
        );
      }
    }

    // 7. Relocated npm cache on this drive
    final envNpm = _env['NPM_CONFIG_CACHE']?.trim();
    if (envNpm != null &&
        envNpm.isNotEmpty &&
        _isDir(envNpm) &&
        _isPathOnDrive(envNpm, drive) &&
        _allowCodeRoot(envNpm)) {
      _add(
        sink,
        CleanerGroup.caches,
        'Cache npm (ổ $letter:)',
        paths: [p.normalize(envNpm)],
        note: 'Tự tải lại khi npm install.',
        action: RemoveContentsAction([p.normalize(envNpm)]),
      );
    }
  }

  void _collectAndroid(DiskScanSink sink) {
    final avd = _h('.android/avd');
    for (final d in _subdirs(avd)) {
      if (!d.endsWith('.avd')) continue;
      final name = p.basename(d).substring(0, p.basename(d).length - 4);
      final snapshots = p.join(d, 'snapshots');
      if (_isDir(snapshots)) {
        _add(
          sink,
          CleanerGroup.android,
          'Snapshot Quick Boot — $name',
          paths: [snapshots],
          note: 'Emulator sẽ cold boot lần sau. Tắt emulator trước khi xoá.',
          action: RemovePathsAction([snapshots]),
        );
      }
      _add(
        sink,
        CleanerGroup.android,
        'Toàn bộ emulator — $name',
        paths: [d],
        safety: CleanerSafety.caution,
        note: 'Xoá hẳn AVD (giống Delete trong Device Manager).',
        action: RemovePathsAction([d, p.join(avd, '$name.ini')]),
      );
    }

    final gradle = _h('.gradle');
    for (final (sub, title, note) in const [
      (
        'caches',
        'Gradle caches',
        'Build Android lần tới sẽ tải lại dependency.',
      ),
      ('daemon', 'Gradle daemon logs', 'Log của Gradle daemon.'),
    ]) {
      final path = p.join(gradle, sub);
      if (_isDir(path)) {
        _add(
          sink,
          CleanerGroup.android,
          title,
          paths: [path],
          note: note,
          action: RemovePathsAction([path]),
        );
      }
    }
    for (final d in _subdirs(p.join(gradle, 'wrapper', 'dists'))) {
      _add(
        sink,
        CleanerGroup.android,
        'Gradle wrapper — ${p.basename(d)}',
        paths: [d],
        safety: CleanerSafety.caution,
        note:
            'Bản Gradle đã tải. Xoá bản không project nào dùng (project dùng '
            'sẽ tự tải lại).',
        action: RemovePathsAction([d]),
      );
    }
    for (final (sub, title) in const [
      ('cache', 'Android cache'),
      ('build-cache', 'Android build-cache'),
    ]) {
      final path = _h('.android/$sub');
      if (_isDir(path)) {
        _add(
          sink,
          CleanerGroup.android,
          title,
          paths: [path],
          note: 'Cache của Android tools.',
          action: RemovePathsAction([path]),
        );
      }
    }

    final defaultSdk = isWindows
        ? p.join(_localAppData, 'Android', 'Sdk')
        : _h('Library/Android/sdk');
    var sdk = _env['ANDROID_HOME'] ?? _env['ANDROID_SDK_ROOT'] ?? defaultSdk;
    try {
      sdk = Directory(sdk).resolveSymbolicLinksSync();
    } on FileSystemException {
      return;
    }
    if (!_isStrictlyWithin(_pathKey(home), _pathKey(sdk))) return;
    _protect(sdk);
    for (final tempName in const ['.temp', 'temp']) {
      final sdkTemp = p.join(sdk, tempName);
      if (_isDir(sdkTemp)) {
        _add(
          sink,
          CleanerGroup.android,
          'Android SDK temp ($tempName)',
          paths: [sdkTemp],
          note: 'Tệp tải dở của Android SDK Manager.',
          action: RemovePathsAction([sdkTemp]),
        );
      }
    }
    for (final api in _subdirs(p.join(sdk, 'system-images'))) {
      for (final tag in _subdirs(api)) {
        for (final abi in _subdirs(tag)) {
          _add(
            sink,
            CleanerGroup.android,
            'System image — ${p.basename(api)}/${p.basename(tag)}/'
            '${p.basename(abi)}',
            paths: [abi],
            safety: CleanerSafety.caution,
            note:
                'AVD dùng image này sẽ không chạy được. Có thể tải lại trong '
                'SDK Manager.',
            action: RemovePathsAction([abi]),
          );
        }
      }
    }
  }

  void _collectDart(DiskScanSink sink) {
    final seenDartServer = <String>{};
    final dartServerCandidates = [
      if (isWindows) p.join(_localAppData, '.dartServer'),
      _h('.dartServer'),
    ];
    for (final ds in dartServerCandidates) {
      if (!_isDir(ds)) continue;
      if (!seenDartServer.add(_pathKey(ds))) continue;
      _add(
        sink,
        CleanerGroup.dart,
        'Dart analysis server cache',
        paths: [ds],
        note: 'Tự tạo lại. Đóng VS Code / Android Studio trước khi xoá.',
        action: RemovePathsAction([ds]),
      );
    }

    final seenPub = <String>{};
    final envPub = _env['PUB_CACHE']?.trim();
    final pubCandidates = [
      if (envPub != null &&
          envPub.isNotEmpty &&
          _isStrictlyWithin(_pathKey(home), _pathKey(envPub)))
        p.normalize(envPub),
      if (isWindows) p.join(_localAppData, 'Pub', 'Cache'),
      _h('.pub-cache'),
    ];
    for (final pubCache in pubCandidates) {
      if (!seenPub.add(_pathKey(pubCache))) continue;
      final pubDirs = [
        for (final d in const ['hosted', 'git', 'hosted-hashes'])
          if (_isDir(p.join(pubCache, d))) p.join(pubCache, d),
      ];
      if (pubDirs.isNotEmpty) {
        _add(
          sink,
          CleanerGroup.dart,
          'Pub cache (package đã tải)',
          paths: pubDirs,
          safety: CleanerSafety.caution,
          note:
              'Mọi project sẽ phải tải lại package khi pub get. Giữ lại global '
              'packages.',
          action: RemovePathsAction(pubDirs),
        );
      }
    }

    final seenFvm = <String>{};
    final fvmBases = [
      _h('fvm/versions'),
      _h('.fvm/versions'),
      if (isWindows) p.join(_localAppData, 'fvm', 'versions'),
    ];
    for (final base in fvmBases) {
      if (!seenFvm.add(_pathKey(base))) continue;
      for (final d in _subdirs(base)) {
        _add(
          sink,
          CleanerGroup.dart,
          'FVM Flutter ${p.basename(d)}',
          paths: [d],
          safety: CleanerSafety.caution,
          note: 'SDK Flutter do FVM cài. Giữ bản các project đang dùng.',
          action: RemovePathsAction([d]),
        );
      }
    }
  }

  void _collectCaches(DiskScanSink sink) {
    final lc = _h('Library/Caches');
    const known = {
      'CocoaPods': ('Cache CocoaPods', 'pod install sẽ tải lại.'),
      'org.swift.swiftpm': (
        'Cache Swift Package Manager',
        'Tự tải lại khi build.',
      ),
      'Yarn': ('Cache Yarn', 'Tự tải lại.'),
    };
    for (final MapEntry(key: name, value: (title, note)) in known.entries) {
      final path = p.join(lc, name);
      if (_isDir(path)) {
        _add(
          sink,
          CleanerGroup.caches,
          title,
          paths: [path],
          note: note,
          action: RemovePathsAction([path]),
        );
      }
    }
    final homebrewCache = p.join(lc, 'Homebrew');
    if (shell.which('brew') != null) {
      _add(
        sink,
        CleanerGroup.caches,
        'Homebrew cleanup',
        paths: _isDir(homebrewCache) ? [homebrewCache] : const [],
        note: 'brew cleanup --prune=all — xoá bản cũ và file tải về.',
        action: const RunCommandsAction([
          CleanerCommandStep(['brew', 'cleanup', '--prune=all']),
        ]),
      );
    }
    final npm = _h('.npm/_cacache');
    if (_isDir(npm)) {
      _add(
        sink,
        CleanerGroup.caches,
        'Cache npm',
        paths: [npm],
        note: 'Tự tải lại khi cần.',
        action: RemovePathsAction([npm]),
      );
    }
    final skip = {...known.keys, 'Homebrew'};
    for (final d in _subdirs(lc)) {
      final name = p.basename(d);
      if (skip.contains(name) || name.startsWith('com.apple.')) continue;
      _add(
        sink,
        CleanerGroup.caches,
        'Cache app — $name',
        paths: [d],
        note: 'Đóng app này trước khi xoá.',
        action: RemovePathsAction([d]),
        minSize: 100 * _mb,
      );
    }
    if (isWindows) {
      _collectWindowsAppAndToolCaches(sink);
    }
    for (final d in _subdirs(_h('.cache'))) {
      _add(
        sink,
        CleanerGroup.caches,
        '~/.cache — ${p.basename(d)}',
        paths: [d],
        safety: CleanerSafety.caution,
        note:
            'Cache của công cụ dòng lệnh. Chỉ xoá nếu bạn biết nó của tool nào.',
        action: RemovePathsAction([d]),
        minSize: 100 * _mb,
      );
    }
    final trash = _h('.Trash');
    if (_isDir(trash)) {
      _add(
        sink,
        CleanerGroup.caches,
        'Thùng rác',
        paths: [trash],
        note: 'Xoá vĩnh viễn mọi thứ trong Thùng rác.',
        action: RemoveContentsAction([trash]),
      );
    }
  }

  void _collectWindowsAppAndToolCaches(DiskScanSink sink) {
    final local = _localAppData;
    final roaming = _roamingAppData;

    // 1. Dev & package manager caches
    final devCaches = <(String, String, CleanerSafety, String)>[
      (
        p.join(local, 'npm-cache'),
        'Cache npm (AppData\\Local)',
        CleanerSafety.safe,
        'Tự tải lại khi npm install.',
      ),
      (
        p.join(roaming, 'npm-cache'),
        'Cache npm (AppData\\Roaming)',
        CleanerSafety.safe,
        'Tự tải lại khi npm install.',
      ),
      (
        p.join(local, 'Yarn', 'Cache'),
        'Cache Yarn',
        CleanerSafety.safe,
        'Tự tải lại khi yarn install.',
      ),
      (
        p.join(local, 'pnpm', 'store'),
        'pnpm store',
        CleanerSafety.caution,
        'Kho package dùng chung của pnpm — sẽ tải lại khi cài gói.',
      ),
      (
        _h('.bun/install/cache'),
        'Cache Bun',
        CleanerSafety.safe,
        'Tự tải lại khi bun install.',
      ),
      (
        p.join(local, 'pip', 'cache'),
        'Cache Python pip',
        CleanerSafety.safe,
        'Tự tải lại khi pip install.',
      ),
      (
        p.join(local, 'uv', 'cache'),
        'Cache Python uv',
        CleanerSafety.safe,
        'Tự tải lại khi uv sync/install.',
      ),
      (
        p.join(local, 'NuGet', 'v3-cache'),
        'NuGet HTTP cache',
        CleanerSafety.safe,
        'Cache tải gói NuGet, tự tạo lại.',
      ),
      (
        _h('.nuget/packages'),
        'NuGet packages (~/.nuget/packages)',
        CleanerSafety.caution,
        'Project .NET sẽ tải lại gói khi dotnet restore.',
      ),
      (
        _h('.m2/repository'),
        'Maven repository (~/.m2/repository)',
        CleanerSafety.caution,
        'Project Java/Maven sẽ tải lại dependency khi build.',
      ),
      (
        p.join(local, 'go-build'),
        'Go build cache',
        CleanerSafety.safe,
        'Tự tạo lại khi go build.',
      ),
      (
        _h('.cargo/registry/cache'),
        'Rust Cargo registry cache',
        CleanerSafety.safe,
        'Tự tải lại khi cargo build.',
      ),
      (
        _h('scoop/cache'),
        'Scoop download cache',
        CleanerSafety.safe,
        'File cài đặt đã tải của Scoop.',
      ),
    ];
    for (final (path, title, safety, note) in devCaches) {
      if (_isDir(path)) {
        _add(
          sink,
          CleanerGroup.caches,
          title,
          paths: [path],
          safety: safety,
          note: note,
          action: RemovePathsAction([path]),
        );
      }
    }

    // 2. IDE caches (strictly cache/log subdirs, never settings/extensions)
    final vsCodeCaches = _existingSubdirs(
      p.join(roaming, 'Code'),
      const ['Cache', 'CachedData', 'CachedExtensionVSIXs', 'Code Cache', 'GPUCache'],
    );
    if (vsCodeCaches.isNotEmpty) {
      _add(
        sink,
        CleanerGroup.caches,
        'Cache VS Code',
        paths: vsCodeCaches,
        note: 'Chỉ xoá cache tạm, giữ nguyên cài đặt & extension. Đóng VS Code trước khi xoá.',
        action: RemovePathsAction(vsCodeCaches),
      );
    }

    for (final (vendorDir, labelPrefix) in [
      (p.join(local, 'Google'), 'Android Studio'),
      (p.join(local, 'JetBrains'), 'JetBrains'),
    ]) {
      for (final ideDir in _subdirs(vendorDir)) {
        final name = p.basename(ideDir);
        if (labelPrefix == 'Android Studio' &&
            !name.toLowerCase().startsWith('androidstudio')) {
          continue;
        }
        final targets = _existingSubdirs(ideDir, const ['caches', 'log']);
        if (targets.isNotEmpty) {
          _add(
            sink,
            CleanerGroup.caches,
            'Cache $labelPrefix — $name',
            paths: targets,
            note: 'Chỉ xoá caches & log (giữ cài đặt IDE). Đóng IDE trước khi xoá.',
            action: RemovePathsAction(targets),
          );
        }
      }
    }

    // 3. Browser caches (strictly Cache / Code Cache / GPUCache — never cookies/passwords)
    final browserSpecs = <(String, String, List<String>)>[
      (
        'Cache Google Chrome',
        p.join(local, 'Google', 'Chrome', 'User Data', 'Default'),
        const ['Cache', 'Code Cache', 'GPUCache'],
      ),
      (
        'Cache Microsoft Edge',
        p.join(local, 'Microsoft', 'Edge', 'User Data', 'Default'),
        const ['Cache', 'Code Cache', 'GPUCache'],
      ),
      (
        'Cache Brave Browser',
        p.join(local, 'BraveSoftware', 'Brave-Browser', 'User Data', 'Default'),
        const ['Cache', 'Code Cache', 'GPUCache'],
      ),
    ];
    for (final (title, profileDir, subNames) in browserSpecs) {
      final targets = _existingSubdirs(profileDir, subNames);
      if (targets.isNotEmpty) {
        _add(
          sink,
          CleanerGroup.caches,
          title,
          paths: targets,
          note:
              'Chỉ xoá bộ nhớ đệm web (KHÔNG ảnh hưởng lịch sử, mật khẩu hay '
              'cookie). Đóng trình duyệt trước khi xoá.',
          action: RemovePathsAction(targets),
        );
      }
    }

    final ffProfiles = p.join(local, 'Mozilla', 'Firefox', 'Profiles');
    final ffCaches = [
      for (final profile in _subdirs(ffProfiles))
        if (_isDir(p.join(profile, 'cache2'))) p.join(profile, 'cache2'),
    ];
    if (ffCaches.isNotEmpty) {
      _add(
        sink,
        CleanerGroup.caches,
        'Cache Mozilla Firefox',
        paths: ffCaches,
        note: 'Chỉ xoá cache2 (giữ nguyên bookmark & mật khẩu). Đóng Firefox trước khi xoá.',
        action: RemovePathsAction(ffCaches),
      );
    }

    // 4. Electron chat / workspace app caches (strictly Cache subdirs)
    for (final (title, baseDir) in [
      ('Cache Discord', p.join(roaming, 'discord')),
      ('Cache Slack', p.join(roaming, 'Slack')),
    ]) {
      final targets = _existingSubdirs(
        baseDir,
        const ['Cache', 'Code Cache', 'GPUCache'],
      );
      if (targets.isNotEmpty) {
        _add(
          sink,
          CleanerGroup.caches,
          title,
          paths: targets,
          note: 'Chỉ xoá cache hiển thị. Đóng app trước khi xoá.',
          action: RemovePathsAction(targets),
        );
      }
    }
  }

  Future<void> _collectBigFiles(
    DiskScanSink sink, {
    WindowsDriveInfo? drive,
  }) async {
    final isSecondary = isWindows && drive != null && !drive.isSystemDrive;
    sink.phase(
      isSecondary
          ? 'Tìm file lớn hơn 1 GB trên ổ ${drive.letter}: …'
          : 'Tìm file lớn hơn 1 GB …',
    );
    final entries = await shell.findBigFiles(
      isSecondary ? drive.rootPath : home,
      skipSystemDirs: isSecondary,
    );
    for (final entry in entries) {
      if (sink.cancelled) return;
      _add(
        sink,
        CleanerGroup.bigFiles,
        p.basename(entry.path),
        paths: [entry.path],
        safety: CleanerSafety.info,
        note: tilde(p.dirname(entry.path)),
        size: entry.size,
        measure: entry.size == null,
      );
    }
    await _measurePending(sink);
  }

  Future<void> _collectOverview(
    DiskScanSink sink, {
    WindowsDriveInfo? drive,
  }) async {
    final isSecondary = isWindows && drive != null && !drive.isSystemDrive;
    sink.phase(
      isSecondary
          ? 'Phân tích thư mục trên ổ ${drive.letter}: …'
          : (isWindows
                ? 'Phân tích thư mục người dùng …'
                : 'Phân tích thư mục Home …'),
    );
    final List<String> candidates;
    final String appDataLocal = _localAppData;
    final String appDataRoaming = _roamingAppData;
    final String appSupport = _h('Library/Application Support');

    if (isSecondary) {
      const skipRootFiles = {
        'pagefile.sys',
        'hiberfil.sys',
        'swapfile.sys',
        'dumpstack.log.tmp',
        'bootmgr',
      };
      candidates = _entries(drive.rootPath).where((e) {
        final lower = p.basename(e).toLowerCase();
        return !windowsSystemTopLevelDirs.contains(lower) &&
            !skipRootFiles.contains(lower);
      }).toList();
    } else if (isWindows) {
      candidates = [
        ..._entries(home).where((e) => p.basename(e).toLowerCase() != 'appdata'),
        ..._entries(appDataLocal).where(
          (e) => p.basename(e).toLowerCase() != 'temp',
        ),
        ..._entries(appDataRoaming),
      ];
    } else {
      candidates = [
        ..._entries(home).where((e) => p.basename(e) != 'Library'),
        ..._entries(
          _h('Library'),
        ).where((e) => p.basename(e) != 'Application Support'),
        ..._entries(appSupport),
      ];
    }

    await _pool(candidates, sink, (path) async {
      final size = await shell.du([path]);
      if (size < 300 * _mb || sink.cancelled) return;
      final String note;
      if (isSecondary) {
        note = '';
      } else if (isWindows) {
        final key = _pathKey(path);
        note = (_isStrictlyWithin(_pathKey(appDataLocal), key) ||
                _isStrictlyWithin(_pathKey(appDataRoaming), key))
            ? 'Dữ liệu của ứng dụng — gỡ app nếu không dùng nữa.'
            : '';
      } else {
        note = p.isWithin(appSupport, path)
            ? 'Dữ liệu của app — gỡ app nếu không dùng nữa.'
            : '';
      }
      _add(
        sink,
        CleanerGroup.overview,
        tilde(path),
        paths: [path],
        safety: CleanerSafety.info,
        note: note,
        size: size,
        measure: false,
      );
    });
    _pending.clear();
  }
}

enum ProjectHitKind { flutter, pods, node, dotnet, rust }

/// A project folder with something rebuildable in it.
class ProjectHit {
  const ProjectHit(this.kind, this.dir, this.paths);

  final ProjectHitKind kind;
  final String dir;
  final List<String> paths;
}

class CodeWalkResult {
  const CodeWalkResult(this.hits, this.repos);

  final List<ProjectHit> hits;
  final Set<String> repos;
}

/// Never descended into: either output the walk already reports, or folders
/// too big and too deep to be worth reading.
const _prune = {
  'build',
  '.dart_tool',
  'node_modules',
  '.next',
  '.nuxt',
  '.turbo',
  '.angular',
  'Pods',
  '.gradle',
  'DerivedData',
  'ephemeral',
  '.symlinks',
  '.git',
  '.idea',
  '.vs',
  '.fvm',
  '.pub-cache',
  '.venv',
  'venv',
  '__pycache__',
  '.pytest_cache',
  'obj',
};

/// Walking a big code folder is thousands of synchronous directory reads; on
/// the UI isolate they would freeze the window for the whole walk. Top-level so
/// the closure sent across captures primitive values only.
Future<CodeWalkResult> _walkInIsolate(
  String root,
  String home, {
  int maxDepth = 8,
  bool skipSystemDirs = false,
}) => Isolate.run(
  () => walkCodeRoot(
    root,
    home,
    maxDepth: maxDepth,
    skipSystemDirs: skipSystemDirs,
  ),
);

/// Walks one code folder for projects and git repos. Synchronous and
/// self-contained so it can run in its own isolate.
CodeWalkResult walkCodeRoot(
  String root,
  String home, {
  int maxDepth = 8,
  bool skipSystemDirs = false,
}) {
  final hits = <ProjectHit>[];
  final repos = <String>{};
  final normRoot = p.normalize(root).toLowerCase();

  void visit(String dir, int depth) {
    final List<FileSystemEntity> entries;
    try {
      entries = Directory(dir).listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    final dirs = <String>[];
    final files = <String>{};
    for (final entry in entries) {
      final name = p.basename(entry.path);
      if (entry is Directory) {
        dirs.add(name);
      } else if (entry is File) {
        files.add(name);
      }
    }
    dirs.sort();

    final skipForThisDir = <String>{};

    if (dirs.contains('.git')) repos.add(dir);
    if (files.contains('pubspec.yaml')) {
      final paths = [
        for (final d in const ['build', '.dart_tool'])
          if (dirs.contains(d)) p.join(dir, d),
      ];
      if (paths.isNotEmpty) {
        hits.add(ProjectHit(ProjectHitKind.flutter, dir, paths));
      }
    }
    if (files.contains('Podfile') && dirs.contains('Pods')) {
      hits.add(ProjectHit(ProjectHitKind.pods, dir, [p.join(dir, 'Pods')]));
    }
    if (files.contains('package.json')) {
      final paths = [
        for (final d in const ['node_modules', '.next', '.nuxt', '.turbo'])
          if (dirs.contains(d)) p.join(dir, d),
      ];
      if (paths.isNotEmpty) {
        hits.add(ProjectHit(ProjectHitKind.node, dir, paths));
      }
    }
    final hasDotnetProj = files.any((f) {
      final lower = f.toLowerCase();
      return lower.endsWith('.csproj') ||
          lower.endsWith('.vbproj') ||
          lower.endsWith('.fsproj');
    });
    if (hasDotnetProj) {
      final paths = [
        for (final d in const ['bin', 'obj'])
          if (dirs.contains(d)) p.join(dir, d),
      ];
      if (paths.isNotEmpty) {
        hits.add(ProjectHit(ProjectHitKind.dotnet, dir, paths));
        skipForThisDir.addAll(const ['bin', 'obj']);
      }
    }
    if (files.contains('Cargo.toml') && dirs.contains('target')) {
      hits.add(ProjectHit(ProjectHitKind.rust, dir, [p.join(dir, 'target')]));
      skipForThisDir.add('target');
    }

    if (depth >= maxDepth) return;
    final atWalkRoot = p.normalize(dir).toLowerCase() == normRoot;
    for (final d in dirs) {
      if (_prune.contains(d) || skipForThisDir.contains(d)) continue;
      if (d.startsWith('.') && d != '.claude') continue;
      final lower = d.toLowerCase();
      if (dir == home && (d == 'Library' || lower == 'appdata')) {
        continue;
      }
      if (skipSystemDirs &&
          atWalkRoot &&
          (windowsSystemTopLevelDirs.contains(lower) ||
              lower == 'steamlibrary' ||
              lower == 'steam' ||
              lower == 'epic games')) {
        continue;
      }
      visit(p.join(dir, d), depth + 1);
    }
  }

  visit(root, 0);
  return CodeWalkResult(hits, repos);
}
