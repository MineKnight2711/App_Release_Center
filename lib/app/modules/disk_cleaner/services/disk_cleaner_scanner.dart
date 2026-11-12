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

/// Finds what a Flutter / iOS / Android developer's Mac can safely give back:
/// build output in code folders, stale worktrees, Xcode and Gradle caches.
///
/// It only ever lists things inside Home, and [pathAllowed] is the single gate
/// the cleaner goes through before deleting anything it listed.
class DiskCleanerScanner {
  DiskCleanerScanner({required String home, this.shell = const CleanerShell()})
    : home = p.normalize(home),
      protected = {
        for (final path in [
          '',
          'Library',
          'Library/Application Support',
          'Library/Caches',
          'Library/Developer',
          'Library/Developer/Xcode',
          'Library/Developer/CoreSimulator',
          'Documents',
          'Desktop',
          'Downloads',
          'Pictures',
          'Movies',
          'Music',
          '.android',
          '.gradle',
          '.config',
          '.ssh',
          '.Trash',
        ])
          p.normalize(p.join(home, path)),
      };

  /// Home with symlinks resolved, so a check against it means what it says.
  factory DiskCleanerScanner.forCurrentUser({
    CleanerShell shell = const CleanerShell(),
  }) {
    final raw =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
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

  /// Folders that are never deleted themselves, only things inside them.
  /// Grows during a scan with the code roots and the Android SDK.
  final Set<String> protected;

  int _nextId = 0;

  String _h(String relative) => p.join(home, relative);

  String tilde(String path) =>
      path.startsWith(home) ? '~${path.substring(home.length)}' : path;

  /// Whether the cleaner may delete [path]: strictly inside Home and not one
  /// of the [protected] folders.
  bool pathAllowed(String path) {
    final normalized = p.normalize(p.absolute(path));
    return p.isWithin(home, normalized) && !protected.contains(normalized);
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
      '~/StudioProjects',
      '~/AndroidStudioProjects',
      '~/FlutterProjects',
    ];
    final found = candidates
        .where((c) => Directory(expand(c)).existsSync())
        .toList();
    return found.isEmpty ? const ['~/Documents'] : found;
  }

  String expand(String path) {
    final trimmed = path.trim();
    if (trimmed == '~') return home;
    if (trimmed.startsWith('~/')) return p.join(home, trimmed.substring(2));
    return trimmed;
  }

  // ------------------------------------------------------------------ scan

  Future<void> scan({
    required List<String> roots,
    required bool deep,
    required DiskScanSink sink,
  }) async {
    final repos = await _walkCode(roots, sink);
    if (sink.cancelled) return;
    sink.phase('Kiểm tra git worktree …');
    await _collectWorktrees(repos, sink);
    if (sink.cancelled) return;
    sink.phase('Quét Xcode, Android, cache …');
    _collectXcode(sink);
    _collectAndroid(sink);
    _collectDart(sink);
    _collectCaches(sink);
    sink.phase('Đo dung lượng …');
    await _measurePending(sink);
    if (!deep || sink.cancelled) return;
    await _collectBigFiles(sink);
    if (sink.cancelled) return;
    await _collectOverview(sink);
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

  // ------------------------------------------------------------ collectors

  Future<Set<String>> _walkCode(List<String> roots, DiskScanSink sink) async {
    final repos = <String>{};
    final seen = <String>{};
    for (final raw in roots) {
      if (sink.cancelled) break;
      var root = expand(raw);
      if (root.isEmpty || !_isDir(root)) continue;
      try {
        root = Directory(root).resolveSymbolicLinksSync();
      } on FileSystemException {
        continue;
      }
      if (!seen.add(root)) continue;
      protected.add(p.normalize(root));
      sink.phase('Tìm project trong ${tilde(root)} …');

      final result = await _walkInIsolate(root, home);
      repos.addAll(result.repos);

      for (final hit in result.hits) {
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
              note: 'Node — chạy npm/yarn install để tạo lại.',
              action: RemovePathsAction(hit.paths),
              sub: 'node_modules',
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
          .split('\n\n')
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
        for (final line in block.split('\n')) {
          final space = line.indexOf(' ');
          if (space < 0) {
            info[line] = '';
          } else {
            info[line.substring(0, space)] = line.substring(space + 1);
          }
        }
        final path = info['worktree'] ?? '';
        if (path.isEmpty) continue;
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
            .split('\n')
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

        _add(
          sink,
          CleanerGroup.worktrees,
          tilde(path),
          paths: [path],
          safety: safety,
          note: notes.join(' · '),
          action: RemoveWorktreeAction(repo: repo, path: p.normalize(path)),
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
    final androidCache = _h('.android/cache');
    if (_isDir(androidCache)) {
      _add(
        sink,
        CleanerGroup.android,
        'Android cache',
        paths: [androidCache],
        note: 'Cache của Android tools.',
        action: RemovePathsAction([androidCache]),
      );
    }

    var sdk =
        Platform.environment['ANDROID_HOME'] ??
        Platform.environment['ANDROID_SDK_ROOT'] ??
        _h('Library/Android/sdk');
    try {
      sdk = Directory(sdk).resolveSymbolicLinksSync();
    } on FileSystemException {
      return;
    }
    if (!p.isWithin(home, sdk)) return;
    protected.add(p.normalize(sdk));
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
    final ds = _h('.dartServer');
    if (_isDir(ds)) {
      _add(
        sink,
        CleanerGroup.dart,
        'Dart analysis server cache',
        paths: [ds],
        note: 'Tự tạo lại. Đóng VS Code / Android Studio trước khi xoá.',
        action: RemovePathsAction([ds]),
      );
    }
    final pubCache = _h('.pub-cache');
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
    for (final base in [_h('fvm/versions'), _h('.fvm/versions')]) {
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

  Future<void> _collectBigFiles(DiskScanSink sink) async {
    sink.phase('Tìm file lớn hơn 1 GB …');
    final result = await shell.run([
      'find',
      home,
      '-xdev',
      '-type',
      'f',
      '-size',
      '+1G',
    ], timeout: const Duration(minutes: 15));
    for (final line in result.stdout.split('\n')) {
      if (line.trim().isEmpty) continue;
      _add(
        sink,
        CleanerGroup.bigFiles,
        p.basename(line),
        paths: [line],
        safety: CleanerSafety.info,
        note: tilde(p.dirname(line)),
      );
    }
    await _measurePending(sink);
  }

  Future<void> _collectOverview(DiskScanSink sink) async {
    sink.phase('Phân tích thư mục Home …');
    final appSupport = _h('Library/Application Support');
    final candidates = [
      ..._entries(home).where((e) => p.basename(e) != 'Library'),
      ..._entries(
        _h('Library'),
      ).where((e) => p.basename(e) != 'Application Support'),
      ..._entries(appSupport),
    ];
    await _pool(candidates, sink, (path) async {
      final size = await shell.du([path]);
      if (size < 300 * _mb || sink.cancelled) return;
      _add(
        sink,
        CleanerGroup.overview,
        tilde(path),
        paths: [path],
        safety: CleanerSafety.info,
        note: p.isWithin(appSupport, path)
            ? 'Dữ liệu của app — gỡ app nếu không dùng nữa.'
            : '',
        size: size,
        measure: false,
      );
    });
    _pending.clear();
  }
}

enum ProjectHitKind { flutter, pods, node }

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
  'Pods',
  '.gradle',
  'DerivedData',
  'ephemeral',
  '.symlinks',
  '.git',
  '.idea',
  '.fvm',
  '.pub-cache',
  '.venv',
  'venv',
};

/// Walking a big code folder is thousands of synchronous directory reads; on
/// the UI isolate they would freeze the window for the whole walk. Top-level so
/// the closure sent across captures two strings and nothing else.
Future<CodeWalkResult> _walkInIsolate(String root, String home) =>
    Isolate.run(() => walkCodeRoot(root, home));

/// Walks one code folder for projects and git repos. Synchronous and
/// self-contained so it can run in its own isolate.
CodeWalkResult walkCodeRoot(String root, String home, {int maxDepth = 8}) {
  final hits = <ProjectHit>[];
  final repos = <String>{};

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
    if (files.contains('package.json') && dirs.contains('node_modules')) {
      hits.add(
        ProjectHit(ProjectHitKind.node, dir, [p.join(dir, 'node_modules')]),
      );
    }

    if (depth >= maxDepth) return;
    for (final d in dirs) {
      if (_prune.contains(d)) continue;
      if (d.startsWith('.') && d != '.claude') continue;
      if (dir == home && d == 'Library') continue;
      visit(p.join(dir, d), depth + 1);
    }
  }

  visit(root, 0);
  return CodeWalkResult(hits, repos);
}
