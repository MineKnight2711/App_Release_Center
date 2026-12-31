import 'dart:io';

import 'package:app_management_center/app/modules/disk_cleaner/controllers/disk_cleaner_controller.dart';
import 'package:app_management_center/app/modules/disk_cleaner/models/cleaner_item.dart';
import 'package:app_management_center/app/modules/disk_cleaner/services/cleaner_shell.dart';
import 'package:app_management_center/app/modules/disk_cleaner/services/disk_cleaner_executor.dart';
import 'package:app_management_center/app/modules/disk_cleaner/services/disk_cleaner_scanner.dart';
import 'package:app_management_center/app/modules/disk_cleaner/views/disk_cleaner_view.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// No `du`, `df`, `git` or `brew`: sizes are a fixed answer per path, and the
/// tools the scan would offer to run are reported missing.
class FakeShell extends CleanerShell {
  FakeShell({
    this.sizes = const {},
    this.recycleBin,
    this.recycleBinByDrive = const {},
    this.bigFiles = const [],
    this.bigFilesByRoot = const {},
    this.drives = const [],
    this.usage = const DiskUsage(total: 1000, used: 400, free: 600),
  });

  final Map<String, int> sizes;
  final RecycleBinInfo? recycleBin;
  final Map<String, RecycleBinInfo> recycleBinByDrive;
  final List<BigFileEntry> bigFiles;
  final Map<String, List<BigFileEntry>> bigFilesByRoot;
  final List<WindowsDriveInfo> drives;
  final DiskUsage usage;
  final commands = <List<String>>[];
  final revealed = <String>[];
  int storageSettingsOpened = 0;

  @override
  String? which(String name) => null;

  @override
  Future<CleanerProcessResult> run(
    List<String> argv, {
    Duration timeout = const Duration(minutes: 10),
  }) async {
    commands.add(argv);
    return const CleanerProcessResult(exitCode: 0);
  }

  @override
  Future<int> du(List<String> paths) async {
    var total = 0;
    for (final path in paths) {
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        total += sizes[path] ?? 5000;
      }
    }
    return total;
  }

  @override
  Future<DiskUsage> diskUsage(String path) async {
    for (final d in drives) {
      if (p.normalize(path).toLowerCase() ==
          p.normalize(d.rootPath).toLowerCase()) {
        return d.toDiskUsage();
      }
    }
    return usage;
  }

  @override
  Future<List<WindowsDriveInfo>> listWindowsDrives({String? homePath}) async =>
      drives;

  @override
  Future<List<BigFileEntry>> findBigFiles(
    String root, {
    int minBytes = 1000 * 1000 * 1000,
    bool skipSystemDirs = false,
  }) async {
    if (bigFilesByRoot.containsKey(root)) {
      return bigFilesByRoot[root]!;
    }
    return bigFiles;
  }

  @override
  Future<RecycleBinInfo?> windowsRecycleBinInfo({String? driveLetter}) async {
    if (driveLetter != null &&
        recycleBinByDrive.containsKey(driveLetter.toUpperCase())) {
      return recycleBinByDrive[driveLetter.toUpperCase()];
    }
    if (recycleBinByDrive.isNotEmpty) return null;
    return recycleBin;
  }

  @override
  Future<void> reveal(String path) async {
    revealed.add(path);
  }

  @override
  Future<void> openSystemStorageSettings() async {
    storageSettingsOpened++;
  }
}

void _touch(String path, [String content = 'x']) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(content);
}

void main() {
  late Directory tmp;
  late String home;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('disk_cleaner_test');
    home = tmp.resolveSymbolicLinksSync();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('walkCodeRoot', () {
    test('finds rebuildable output and repos, skipping what it prunes', () {
      final work = p.join(home, 'Work');
      final app = p.join(work, 'app');
      _touch(p.join(app, 'pubspec.yaml'));
      _touch(p.join(app, 'build', 'out.bin'));
      _touch(p.join(app, '.dart_tool', 'x'));
      Directory(p.join(app, '.git')).createSync();
      _touch(p.join(app, 'ios', 'Podfile'));
      Directory(p.join(app, 'ios', 'Pods')).createSync();
      _touch(p.join(work, 'web', 'package.json'));
      Directory(p.join(work, 'web', 'node_modules')).createSync();
      // Inside pruned or hidden folders: never reported.
      _touch(p.join(work, 'web', 'node_modules', 'dep', 'package.json'));
      Directory(
        p.join(work, 'web', 'node_modules', 'dep', 'node_modules'),
      ).createSync(recursive: true);
      _touch(p.join(work, '.hidden', 'pubspec.yaml'));
      Directory(p.join(work, '.hidden', 'build')).createSync();
      // .claude is the one hidden folder walked, for its worktrees.
      final wt = p.join(work, '.claude', 'worktrees', 'feat');
      _touch(p.join(wt, 'pubspec.yaml'));
      Directory(p.join(wt, 'build')).createSync();

      final result = walkCodeRoot(work, home);
      final found = {
        for (final hit in result.hits) '${hit.kind.name}:${hit.dir}': hit.paths,
      };

      expect(found.keys, {
        'flutter:$app',
        'pods:${p.join(app, 'ios')}',
        'node:${p.join(work, 'web')}',
        'flutter:$wt',
      });
      expect(found['flutter:$app'], [
        p.join(app, 'build'),
        p.join(app, '.dart_tool'),
      ]);
      expect(result.repos, {app});
    });
  });

  group('pathAllowed', () {
    test('only strictly inside Home and never a protected folder', () {
      final scanner = DiskCleanerScanner(home: home, shell: FakeShell());
      expect(scanner.pathAllowed(home), isFalse);
      expect(scanner.pathAllowed(p.join(home, 'Library')), isFalse);
      expect(scanner.pathAllowed(p.join(home, 'Library', 'Caches')), isFalse);
      expect(scanner.pathAllowed(p.join(home, '.Trash')), isFalse);
      expect(scanner.pathAllowed(p.join(home, '.Trash', 'a')), isTrue);
      expect(scanner.pathAllowed(p.join(home, 'Work', 'app', 'build')), isTrue);
      expect(scanner.pathAllowed(p.join(home, '..', 'other')), isFalse);
      expect(scanner.pathAllowed(p.join(home, 'Work', '..')), isFalse);
      expect(scanner.pathAllowed('/etc'), isFalse);
    });
  });

  group('DiskCleanerExecutor', () {
    late DiskCleanerScanner scanner;
    late DiskCleanerExecutor executor;

    setUp(() {
      scanner = DiskCleanerScanner(home: home, shell: FakeShell());
      executor = DiskCleanerExecutor(scanner: scanner);
    });

    test('deletes a folder tree inside Home', () async {
      final build = p.join(home, 'Work', 'app', 'build');
      _touch(p.join(build, 'a', 'b.txt'));
      expect(await executor.removePath(build), 0);
      expect(Directory(build).existsSync(), isFalse);
      expect(Directory(p.join(home, 'Work', 'app')).existsSync(), isTrue);
    });

    test('refuses protected folders and anything outside Home', () async {
      final outside = Directory.systemTemp.createTempSync('outside');
      addTearDown(() => outside.deleteSync(recursive: true));
      await expectLater(
        executor.removePath(outside.path),
        throwsA(isA<DiskCleanerException>()),
      );
      await expectLater(
        executor.removePath(p.join(home, 'Documents')),
        throwsA(isA<DiskCleanerException>()),
      );
      expect(outside.existsSync(), isTrue);
    });

    test('removes a link, never what it points to', () async {
      final target = p.join(home, 'Documents', 'keep.txt');
      _touch(target);
      final link = p.join(home, 'Work', 'link');
      Directory(p.dirname(link)).createSync(recursive: true);
      Link(link).createSync(target);

      await executor.removePath(link);
      expect(Link(link).existsSync(), isFalse);
      expect(File(target).existsSync(), isTrue);
    });

    test('empties the Trash but keeps the folder', () async {
      final trash = p.join(home, '.Trash');
      _touch(p.join(trash, 'old.zip'));
      _touch(p.join(trash, 'dir', 'f'));
      final item = CleanerItem(
        id: 't',
        group: CleanerGroup.caches,
        title: 'Thùng rác',
        paths: [trash],
        action: RemoveContentsAction([trash]),
      );

      expect(await executor.clean(item), 0);
      expect(Directory(trash).existsSync(), isTrue);
      expect(Directory(trash).listSync(), isEmpty);
    });
  });

  group('DiskCleanerController', () {
    test('scans, then cleans only what was ticked', () async {
      final app = p.join(home, 'Work', 'app');
      _touch(p.join(app, 'pubspec.yaml'));
      _touch(p.join(app, 'build', 'out.bin'));
      final web = p.join(home, 'Work', 'web');
      _touch(p.join(web, 'package.json'));
      _touch(p.join(web, 'node_modules', 'dep.js'));
      final dd = p.join(home, 'Library', 'Developer', 'Xcode', 'DerivedData');
      _touch(p.join(dd, 'Runner-abc', 'x'));
      // An app cache under the 100 MB floor is measured, then dropped.
      _touch(p.join(home, 'Library', 'Caches', 'com.tiny.app', 'c'));

      final shell = FakeShell(sizes: {p.join(app, 'build'): 7000000});
      final controller = DiskCleanerController(
        scanner: DiskCleanerScanner(home: home, shell: shell),
      );
      addTearDown(controller.dispose);
      await controller.load();
      controller
        ..rootsText = '~/Work'
        ..deep = false;
      await controller.scan();

      final titles = controller.items.map((i) => i.title).toList();
      expect(titles, contains('~/Work/app'));
      expect(titles, contains('~/Work/web'));
      expect(titles, contains('Xcode DerivedData'));
      expect(titles.where((t) => t.contains('com.tiny.app')), isEmpty);
      expect(
        controller.items.every((i) => i.status == CleanerItemStatus.ready),
        isTrue,
      );

      final appItem = controller.items.firstWhere(
        (i) => i.title == '~/Work/app',
      );
      expect(appItem.size, 7000000);
      controller.toggle(appItem, true);
      expect(controller.selectedSize, 7000000);

      await controller.cleanSelected();

      expect(appItem.status, CleanerItemStatus.done);
      expect(appItem.freed, 7000000);
      expect(Directory(p.join(app, 'build')).existsSync(), isFalse);
      expect(File(p.join(app, 'pubspec.yaml')).existsSync(), isTrue);
      expect(Directory(p.join(web, 'node_modules')).existsSync(), isTrue);
      expect(Directory(dd).existsSync(), isTrue);
      expect(controller.selected, isEmpty);
    });

    test('"Chọn mục an toàn" leaves caution items unticked', () {
      final controller = DiskCleanerController(
        scanner: DiskCleanerScanner(home: home, shell: FakeShell()),
      );
      addTearDown(controller.dispose);
      final safe = CleanerItem(
        id: 'a',
        group: CleanerGroup.projects,
        title: 'a',
        action: const RemovePathsAction([]),
        size: 10,
      );
      final caution = CleanerItem(
        id: 'b',
        group: CleanerGroup.projects,
        title: 'b',
        safety: CleanerSafety.caution,
        action: const RemovePathsAction([]),
        size: 20,
      );
      controller
        ..addItem(safe)
        ..addItem(caution)
        ..selectSafe(CleanerGroup.projects);

      expect(controller.selected, {'a'});
    });
  });

  testWidgets('page lists groups and asks before deleting', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = DiskCleanerController(
      scanner: DiskCleanerScanner(home: home, shell: FakeShell()),
    );
    addTearDown(controller.dispose);
    controller
      ..addItem(
        CleanerItem(
          id: 'p',
          group: CleanerGroup.projects,
          title: '~/Work/app',
          sub: 'build',
          paths: [p.join(home, 'Work', 'app', 'build')],
          action: RemovePathsAction([p.join(home, 'Work', 'app', 'build')]),
          size: 2500000000,
        ),
      )
      ..addItem(
        CleanerItem(
          id: 'o',
          group: CleanerGroup.overview,
          title: '~/Movies',
          safety: CleanerSafety.info,
          size: 9000000000,
        ),
      );

    await tester.pumpWidget(
      MaterialApp(home: DiskCleanerView(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.text(CleanerGroup.projects.title), findsOneWidget);
    expect(
      find.textContaining('~/Work/app', findRichText: true),
      findsOneWidget,
      reason: 'expanded',
    );
    expect(find.text(CleanerGroup.overview.title), findsOneWidget);
    expect(
      find.textContaining('~/Movies', findRichText: true),
      findsNothing,
      reason: 'starts collapsed',
    );

    await tester.tap(find.text('Chọn mục an toàn'));
    await tester.pump();
    expect(find.textContaining('2.5 GB', findRichText: true), findsWidgets);

    await tester.tap(find.text('Dọn đã chọn'));
    await tester.pumpAndSettle();
    expect(find.text('Xác nhận dọn'), findsOneWidget);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(controller.selected, {'p'});
  });

  test('formatBytes uses decimal units', () {
    expect(formatBytes(null), '—');
    expect(formatBytes(999), '999 B');
    expect(formatBytes(1500), '1 KB');
    expect(formatBytes(2500000000), '2.5 GB');
  });

  group('Windows disk cleaner', () {
    test('computePathsSizeSync and findBigFilesSync walk files safely without following links', () {
      final dir = p.join(home, 'Data');
      _touch(p.join(dir, 'a.bin'), '12345'); // 5 bytes
      _touch(p.join(dir, 'sub', 'b.bin'), '1234567890'); // 10 bytes
      final outside = p.join(home, 'Documents', 'outside.bin');
      _touch(outside, 'x' * 50);
      Link(p.join(dir, 'link.bin')).createSync(outside);

      expect(computePathsSizeSync([dir]), 15);
      final big = findBigFilesSync(dir, minBytes: 8);
      expect(big, hasLength(1));
      expect(big.single.path, p.join(dir, 'sub', 'b.bin'));
      expect(big.single.size, 10);
    });

    test('walkCodeRoot detects .NET, Rust, and Next.js outputs without misclassifying Dart bin/', () {
      final work = p.join(home, 'Work');
      // .NET project -> bin & obj
      final api = p.join(work, 'dotnet_api');
      _touch(p.join(api, 'Api.csproj'));
      _touch(p.join(api, 'bin', 'Debug', 'api.dll'));
      _touch(p.join(api, 'obj', 'project.assets.json'));
      // Rust project -> target
      final rs = p.join(work, 'rust_cli');
      _touch(p.join(rs, 'Cargo.toml'));
      _touch(p.join(rs, 'target', 'debug', 'cli.exe'));
      // Next.js project -> node_modules + .next
      final next = p.join(work, 'web_next');
      _touch(p.join(next, 'package.json'));
      Directory(p.join(next, 'node_modules')).createSync(recursive: true);
      Directory(p.join(next, '.next')).createSync(recursive: true);
      // Dart CLI package with bin/ source folder -> NEVER report bin/
      final dartCli = p.join(work, 'dart_cli');
      _touch(p.join(dartCli, 'pubspec.yaml'));
      _touch(p.join(dartCli, 'bin', 'main.dart'));
      _touch(p.join(dartCli, '.dart_tool', 'package_config.json'));

      final result = walkCodeRoot(work, home);
      final byKey = {
        for (final h in result.hits) '${h.kind.name}:${h.dir}': h.paths,
      };
      expect(byKey['dotnet:$api'], [p.join(api, 'bin'), p.join(api, 'obj')]);
      expect(byKey['rust:$rs'], [p.join(rs, 'target')]);
      expect(byKey['node:$next'], [
        p.join(next, 'node_modules'),
        p.join(next, '.next'),
      ]);
      expect(byKey['flutter:$dartCli'], [p.join(dartCli, '.dart_tool')]);
    });

    test('scans Windows temp, Recycle Bin, GPU/IDE/browser/Dart/Android caches and cleans safely', () async {
      final local = p.join(home, 'AppData', 'Local');
      final roaming = p.join(home, 'AppData', 'Roaming');

      // Windows system / user temp & GPU caches
      final winTemp = p.join(local, 'Temp');
      _touch(p.join(winTemp, 'stale_installer.tmp'), 'abc');
      _touch(p.join(local, 'CrashDumps', 'app.dmp'), 'dmp');
      _touch(p.join(local, 'D3DSCache', 'shader.bin'), 's');
      _touch(p.join(local, 'NVIDIA', 'DXCache', 'nv.bin'), 'n');

      // Windows Android SDK & Dart Pub Cache
      _touch(
        p.join(local, 'Android', 'Sdk', 'system-images', 'android-35', 'google_apis', 'x86_64', 'sys.img'),
      );
      _touch(p.join(local, 'Pub', 'Cache', 'hosted', 'pub.dev', 'pkg'));
      _touch(p.join(local, '.dartServer', 'analysis.db'));

      // Windows IDE & browser & dev tool caches
      _touch(p.join(local, 'npm-cache', '_cacache', 'entry'));
      _touch(p.join(local, 'pip', 'cache', 'wheel.whl'));
      _touch(p.join(roaming, 'Code', 'Cache', 'f_0001'));
      _touch(
        p.join(local, 'Google', 'Chrome', 'User Data', 'Default', 'Cache', 'c1'),
      );
      _touch(
        p.join(local, 'Google', 'AndroidStudio2024.2', 'caches', 'idx'),
      );

      // External code folder (simulating D:\Projects outside %USERPROFILE%)
      final externalDrive = Directory.systemTemp.createTempSync('amc_ext_drive');
      addTearDown(() {
        if (externalDrive.existsSync()) externalDrive.deleteSync(recursive: true);
      });
      final extRoot = externalDrive.resolveSymbolicLinksSync();
      final extApp = p.join(extRoot, 'my_win_app');
      _touch(p.join(extApp, 'pubspec.yaml'));
      _touch(p.join(extApp, 'build', 'windows', 'runner.exe'));

      final shell = FakeShell(
        sizes: {
          winTemp: 120 * 1000 * 1000,
          p.join(extApp, 'build'): 450 * 1000 * 1000,
        },
        recycleBin: const RecycleBinInfo(count: 12, bytes: 320 * 1000 * 1000),
        bigFiles: [
          BigFileEntry(
            path: p.join(home, 'Downloads', 'win11.iso'),
            size: 5400 * 1000 * 1000,
          ),
        ],
        usage: const DiskUsage(
          total: 500 * 1000 * 1000 * 1000,
          used: 300 * 1000 * 1000 * 1000,
          free: 200 * 1000 * 1000 * 1000,
          volumeLabel: 'C:',
        ),
      );
      final scanner = DiskCleanerScanner(
        home: home,
        shell: shell,
        isWindows: true,
        env: {
          'USERPROFILE': home,
          'LOCALAPPDATA': local,
          'APPDATA': roaming,
        },
      );
      final controller = DiskCleanerController(scanner: scanner);
      addTearDown(controller.dispose);
      await controller.load();
      controller
        ..rootsText = extRoot
        ..deep = true;
      await controller.scan();

      final titles = controller.items.map((i) => i.title).toList();
      expect(titles, contains('Tệp tạm người dùng (Windows Temp)'));
      expect(titles, contains('Thùng rác Windows (Recycle Bin)'));
      expect(titles, contains('Windows Crash Dumps'));
      expect(titles, contains('DirectX Shader Cache'));
      expect(titles, contains('NVIDIA Shader Cache'));
      expect(titles, contains('Pub cache (package đã tải)'));
      expect(titles, contains('Dart analysis server cache'));
      expect(titles, contains('Cache npm (AppData\\Local)'));
      expect(titles, contains('Cache Python pip'));
      expect(titles, contains('Cache VS Code'));
      expect(titles, contains('Cache Google Chrome'));
      expect(titles, contains('Cache Android Studio — AndroidStudio2024.2'));
      expect(titles, contains('System image — android-35/google_apis/x86_64'));
      expect(titles, contains('win11.iso'));

      // Protected folder & case-insensitive path safety checks
      expect(scanner.pathAllowed(winTemp), isFalse);
      expect(scanner.pathAllowed(winTemp.toLowerCase()), isFalse);
      expect(scanner.pathAllowed(p.join(winTemp, 'stale_installer.tmp')), isTrue);
      expect(scanner.pathAllowed(extRoot), isFalse);
      expect(scanner.pathAllowed(p.join(extApp, 'build')), isTrue);
      expect(scanner.pathAllowed(r'C:\Windows\System32'), isFalse);
      expect(scanner.pathAllowed(r'C:\Program Files\App'), isFalse);

      // Clean Windows Temp + Recycle Bin + external project build
      final tempItem = controller.items.firstWhere(
        (i) => i.title == 'Tệp tạm người dùng (Windows Temp)',
      );
      final recycleItem = controller.items.firstWhere(
        (i) => i.title == 'Thùng rác Windows (Recycle Bin)',
      );
      final extItem = controller.items.firstWhere(
        (i) => i.group == CleanerGroup.projects,
      );
      controller
        ..toggle(tempItem, true)
        ..toggle(recycleItem, true)
        ..toggle(extItem, true);

      await controller.cleanSelected();

      // Temp contents deleted, Temp folder itself preserved
      expect(Directory(winTemp).existsSync(), isTrue);
      expect(Directory(winTemp).listSync(), isEmpty);
      // Recycle Bin PowerShell command executed
      expect(
        shell.commands.any(
          (cmd) => cmd.any((a) => a.contains('Clear-RecycleBin')),
        ),
        isTrue,
      );
      expect(recycleItem.status, CleanerItemStatus.done);
      // External code root build output deleted, source preserved
      expect(Directory(p.join(extApp, 'build')).existsSync(), isFalse);
      expect(File(p.join(extApp, 'pubspec.yaml')).existsSync(), isTrue);
    });

    testWidgets('DiskCleanerView renders Windows Computer tab with Explorer, volume label & Storage Sense', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final shell = FakeShell(
        usage: const DiskUsage(
          total: 512 * 1000 * 1000 * 1000,
          used: 312 * 1000 * 1000 * 1000,
          free: 200 * 1000 * 1000 * 1000,
          volumeLabel: 'C:',
        ),
      );
      final controller = DiskCleanerController(
        scanner: DiskCleanerScanner(
          home: home,
          shell: shell,
          isWindows: true,
        ),
      );
      addTearDown(controller.dispose);
      controller.addItem(
        CleanerItem(
          id: 'w1',
          group: CleanerGroup.windows,
          title: 'Tệp tạm người dùng (Windows Temp)',
          paths: [p.join(home, 'AppData', 'Local', 'Temp')],
          action: RemoveContentsAction([p.join(home, 'AppData', 'Local', 'Temp')]),
          size: 850 * 1000 * 1000,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppCyberTheme.themeData(AppThemeChoice.proBasicDark),
          home: DiskCleanerView(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Windows & Hệ thống'), findsOneWidget);
      expect(find.textContaining('Ổ C:'), findsOneWidget);
      expect(find.text('Explorer'), findsOneWidget);
      expect(find.text('Thêm thư mục'), findsOneWidget);
      expect(find.byKey(const Key('disk-cleaner-storage-sense-btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('disk-cleaner-storage-sense-btn')));
      await tester.pump();
      expect(shell.storageSettingsOpened, 1);

      await tester.tap(find.text('Explorer'));
      await tester.pump();
      expect(shell.revealed, [p.join(home, 'AppData', 'Local', 'Temp')]);
      expect(tester.takeException(), isNull);
    });

    if (Platform.isWindows) {
      test('real Windows CleanerShell reports host drives, disk usage and PATH tools', () async {
        const shell = CleanerShell();
        final usage = await shell.diskUsage(home);
        expect(usage.total, greaterThan(0));
        expect(usage.free, greaterThan(0));
        expect(usage.volumeLabel, endsWith(':'));
        expect(shell.which('powershell.exe'), isNotNull);
        expect(shell.which('cmd'), isNotNull);

        final drives = await shell.listWindowsDrives(homePath: home);
        expect(drives, isNotEmpty);
        expect(drives.first.isSystemDrive, isTrue);
        expect(drives.every((d) => d.total > 0), isTrue);
      });
    }

    test('parseWindowsDrivesOutput sorts system, fixed, then removable drives and drops CDRom', () {
      const sample =
          'F:\\\tFixed\t1000000000000\t300000000000\tFantasy\n'
          'G:\\\tRemovable\t64000000000\t20000000000\tUSB Backup\n'
          'D:\\\tCDRom\t700000000\t0\tISO\n'
          'C:\\\tFixed\t912000000000\t170000000000\t\n'
          'E:\\\tFixed\t107000000000\t9000000000\tExtra\n';
      final drives = parseWindowsDrivesOutput(sample, systemDriveLetter: 'C');
      expect(drives.map((d) => d.letter).toList(), ['C', 'E', 'F', 'G']);
      expect(drives[0].isSystemDrive, isTrue);
      expect(drives[0].displayName, 'Ổ C:');
      expect(drives[1].displayName, 'Extra (E:)');
      expect(drives[2].displayName, 'Fantasy (F:)');
      expect(drives[3].kind, WindowsDriveKind.removable);
    });

    test('splits scanning, cleaning, Recycle Bin and state isolation per Windows drive', () async {
      final local = p.join(home, 'AppData', 'Local');
      final winTempC = p.join(local, 'Temp');
      _touch(p.join(winTempC, 'c_temp.tmp'), 'c');

      // Simulated secondary drive E: Extra
      final driveEDir = Directory.systemTemp.createTempSync('amc_win_drive_e');
      addTearDown(() {
        if (driveEDir.existsSync()) driveEDir.deleteSync(recursive: true);
      });
      final rootE = driveEDir.resolveSymbolicLinksSync();
      final appE = p.join(rootE, 'MyFlutterApp');
      _touch(p.join(appE, 'pubspec.yaml'));
      _touch(p.join(appE, 'build', 'runner.exe'), 'exe');
      final personalE = p.join(rootE, 'PersonalPhotos');
      _touch(p.join(personalE, 'holiday.jpg'), 'img');
      final tempE = p.join(rootE, 'Temp');
      _touch(p.join(tempE, 'installer.tmp'), 'tmp');
      final steamCacheE = p.join(rootE, 'SteamLibrary', 'steamapps', 'shadercache');
      _touch(p.join(steamCacheE, 'shader.bin'), 'sh');
      final pubCacheE = p.join(rootE, 'PubCache');
      _touch(p.join(pubCacheE, 'hosted', 'pub.dev', 'pkg.tar.gz'), 'pkg');
      final gamesE = p.join(rootE, 'Games');
      _touch(p.join(gamesE, 'huge.pak'), 'pak');

      final driveC = WindowsDriveInfo(
        letter: 'C',
        rootPath: r'C:\',
        total: 900 * 1000 * 1000 * 1000,
        used: 700 * 1000 * 1000 * 1000,
        free: 200 * 1000 * 1000 * 1000,
        isSystemDrive: true,
      );
      final driveE = WindowsDriveInfo(
        letter: 'E',
        rootPath: rootE,
        label: 'Extra',
        total: 107 * 1000 * 1000 * 1000,
        used: 98 * 1000 * 1000 * 1000,
        free: 9 * 1000 * 1000 * 1000,
      );

      final shell = FakeShell(
        drives: [driveC, driveE],
        sizes: {
          winTempC: 150 * 1000 * 1000,
          p.join(appE, 'build'): 600 * 1000 * 1000,
          tempE: 90 * 1000 * 1000,
          steamCacheE: 250 * 1000 * 1000,
          p.join(pubCacheE, 'hosted'): 400 * 1000 * 1000,
          gamesE: 15 * 1000 * 1000 * 1000,
        },
        recycleBinByDrive: const {
          'C': RecycleBinInfo(count: 10, bytes: 200 * 1000 * 1000),
          'E': RecycleBinInfo(count: 4, bytes: 80 * 1000 * 1000),
        },
        bigFilesByRoot: {
          rootE: [
            BigFileEntry(
              path: p.join(rootE, 'Movies', 'clip.mkv'),
              size: 2400 * 1000 * 1000,
            ),
          ],
        },
      );

      final scanner = DiskCleanerScanner(
        home: home,
        shell: shell,
        isWindows: true,
        env: {
          'USERPROFILE': home,
          'LOCALAPPDATA': local,
          'PUB_CACHE': pubCacheE,
        },
      );
      final controller = DiskCleanerController(scanner: scanner);
      addTearDown(controller.dispose);
      await controller.load();

      // Starts on system drive C:
      expect(controller.selectedDrive?.letter, 'C');
      controller.deep = false;
      await controller.scan();
      expect(
        controller.items.map((i) => i.title),
        containsAll([
          'Tệp tạm người dùng (Windows Temp)',
          'Thùng rác ổ C: (Recycle Bin)',
        ]),
      );
      expect(
        controller.items.any((i) => i.title.contains('Steam Shader Cache')),
        isFalse,
      );

      // Switch to secondary drive E: Extra -> C: results preserved, E: fresh
      controller.selectDrive('E');
      expect(controller.selectedDrive?.letter, 'E');
      expect(controller.items, isEmpty);
      expect(controller.rootsText, rootE);

      controller.deep = true;
      await controller.scan();
      final eTitles = controller.items.map((i) => i.title).toList();
      expect(eTitles, contains('Thùng rác ổ E: (Recycle Bin)'));
      expect(eTitles, contains('Thư mục tạm (Temp trên ổ E:)'));
      expect(eTitles, contains('Steam Shader Cache (ổ E:)'));
      expect(eTitles, contains('Pub cache (ổ E:)'));
      expect(eTitles, contains('clip.mkv'));
      expect(eTitles, contains(gamesE));
      expect(
        controller.items.any((i) => i.group == CleanerGroup.projects),
        isTrue,
      );
      // C: Windows Temp must NOT appear on E:
      expect(
        eTitles.contains('Tệp tạm người dùng (Windows Temp)'),
        isFalse,
      );

      // Strict safety gate on E: whole-drive walk only whitelists discovered targets
      expect(scanner.pathAllowed(rootE), isFalse);
      expect(scanner.pathAllowed(personalE), isFalse);
      expect(scanner.pathAllowed(p.join(personalE, 'holiday.jpg')), isFalse);
      expect(scanner.pathAllowed(appE), isFalse);
      expect(scanner.pathAllowed(p.join(appE, 'build')), isTrue);
      expect(scanner.pathAllowed(tempE), isFalse);
      expect(scanner.pathAllowed(p.join(tempE, 'installer.tmp')), isTrue);

      // Clean discovered items on E:
      final eProj = controller.items.firstWhere(
        (i) => i.group == CleanerGroup.projects,
      );
      final eTemp = controller.items.firstWhere(
        (i) => i.title == 'Thư mục tạm (Temp trên ổ E:)',
      );
      final eRecycle = controller.items.firstWhere(
        (i) => i.title == 'Thùng rác ổ E: (Recycle Bin)',
      );
      controller
        ..toggle(eProj, true)
        ..toggle(eTemp, true)
        ..toggle(eRecycle, true);
      await controller.cleanSelected();

      expect(Directory(p.join(appE, 'build')).existsSync(), isFalse);
      expect(File(p.join(personalE, 'holiday.jpg')).existsSync(), isTrue);
      expect(Directory(tempE).existsSync(), isTrue);
      expect(Directory(tempE).listSync(), isEmpty);
      expect(
        shell.commands.any(
          (cmd) => cmd.any((a) => a.contains('-DriveLetter E')),
        ),
        isTrue,
      );

      // Switching back to C: restores C:'s previous scan intact!
      controller.selectDrive('C');
      expect(controller.selectedDrive?.letter, 'C');
      expect(
        controller.items.map((i) => i.title),
        contains('Tệp tạm người dùng (Windows Temp)'),
      );
    });

    testWidgets('DiskCleanerView displays per-drive cards and switches between C:, E: & F:', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final driveEDir = Directory.systemTemp.createTempSync('amc_ui_drive_e');
      addTearDown(() {
        if (driveEDir.existsSync()) driveEDir.deleteSync(recursive: true);
      });
      final rootE = driveEDir.resolveSymbolicLinksSync();
      _touch(p.join(rootE, 'SteamLibrary', 'steamapps', 'shadercache', 'a.bin'));

      final shell = FakeShell(
        drives: [
          const WindowsDriveInfo(
            letter: 'C',
            rootPath: r'C:\',
            total: 912 * 1000 * 1000 * 1000,
            used: 742 * 1000 * 1000 * 1000,
            free: 170 * 1000 * 1000 * 1000,
            isSystemDrive: true,
          ),
          WindowsDriveInfo(
            letter: 'E',
            rootPath: rootE,
            label: 'Extra',
            total: 107 * 1000 * 1000 * 1000,
            used: 98 * 1000 * 1000 * 1000,
            free: 9 * 1000 * 1000 * 1000,
          ),
          const WindowsDriveInfo(
            letter: 'F',
            rootPath: r'F:\',
            label: 'Fantasy',
            total: 1000 * 1000 * 1000 * 1000,
            used: 699 * 1000 * 1000 * 1000,
            free: 301 * 1000 * 1000 * 1000,
          ),
        ],
      );
      final controller = DiskCleanerController(
        scanner: DiskCleanerScanner(home: home, shell: shell, isWindows: true),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppCyberTheme.themeData(AppThemeChoice.proBasicLight),
          home: DiskCleanerView(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Chọn ổ đĩa Windows (3 ổ)'), findsOneWidget);
      expect(find.byKey(const Key('disk-cleaner-drive-C')), findsOneWidget);
      expect(find.byKey(const Key('disk-cleaner-drive-E')), findsOneWidget);
      expect(find.byKey(const Key('disk-cleaner-drive-F')), findsOneWidget);
      expect(find.text('Quét ổ C:'), findsOneWidget);

      // Tap drive E: (Extra)
      await tester.tap(find.byKey(const Key('disk-cleaner-drive-E')));
      await tester.pumpAndSettle();
      expect(find.text('Quét ổ E:'), findsOneWidget);
      expect(find.textContaining('Ổ E: · Extra'), findsOneWidget);

      // Scan drive E: (walkCodeRoot runs in a real Isolate, so interleave
      // real async waits with widget pumps so FakeAsync resumes cleanly)
      controller.deep = false;
      await tester.tap(find.byKey(const Key('disk-cleaner-scan-btn')));
      await tester.pump();
      for (var i = 0; i < 60 && controller.running; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('Steam Shader Cache (ổ E:)'), findsOneWidget);

      // Switch back to drive C:
      await tester.tap(find.byKey(const Key('disk-cleaner-drive-C')));
      await tester.pumpAndSettle();
      expect(find.text('Quét ổ C:'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
