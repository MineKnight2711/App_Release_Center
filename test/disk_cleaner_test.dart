import 'dart:io';

import 'package:app_management_center/app/modules/disk_cleaner/controllers/disk_cleaner_controller.dart';
import 'package:app_management_center/app/modules/disk_cleaner/models/cleaner_item.dart';
import 'package:app_management_center/app/modules/disk_cleaner/services/cleaner_shell.dart';
import 'package:app_management_center/app/modules/disk_cleaner/services/disk_cleaner_executor.dart';
import 'package:app_management_center/app/modules/disk_cleaner/services/disk_cleaner_scanner.dart';
import 'package:app_management_center/app/modules/disk_cleaner/views/disk_cleaner_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// No `du`, `df`, `git` or `brew`: sizes are a fixed answer per path, and the
/// tools the scan would offer to run are reported missing.
class FakeShell extends CleanerShell {
  FakeShell({this.sizes = const {}});

  final Map<String, int> sizes;
  final commands = <List<String>>[];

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
  Future<DiskUsage> diskUsage(String path) async =>
      const DiskUsage(total: 1000, used: 400, free: 600);

  @override
  Future<void> reveal(String path) async {}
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
}
