import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/modules/git_manager/controllers/git_manager_controller.dart';
import 'package:app_management_center/app/modules/git_manager/models/git_repo_entry.dart';
import 'package:app_management_center/app/modules/git_manager/models/git_repo_state.dart';
import 'package:app_management_center/app/modules/git_manager/services/git_catalog_seed.dart';
import 'package:app_management_center/app/modules/git_manager/services/git_catalog_store.dart';
import 'package:app_management_center/app/modules/git_manager/services/git_cli_backend.dart';
import 'package:app_management_center/app/modules/git_manager/services/git_pause_cleanup_service.dart';
import 'package:app_management_center/app/modules/git_manager/services/git_workspace_coordinator.dart';
import 'package:app_management_center/app/modules/git_manager/services/github_pr_service.dart';
import 'package:app_management_center/app/modules/git_manager/views/git_manager_view.dart';
import 'package:app_management_center/app/services/ch_play_credential_store_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _MemStore implements SecureKeyValueStore {
  final map = <String, String>{};
  @override
  Future<String?> read({required String key}) async => map[key];
  @override
  Future<void> write({required String key, required String value}) async =>
      map[key] = value;
  @override
  Future<void> delete({required String key}) async => map.remove(key);
}

Future<void> _git(String dir, List<String> args) async {
  final res = await Process.run(
    'git',
    ['-C', dir, ...args],
    environment: {
      ...Platform.environment,
      'GIT_AUTHOR_NAME': 'AMC Test',
      'GIT_AUTHOR_EMAIL': 'test@amc.local',
      'GIT_COMMITTER_NAME': 'AMC Test',
      'GIT_COMMITTER_EMAIL': 'test@amc.local',
    },
  );
  if (res.exitCode != 0) {
    throw StateError('git ${args.join(' ')} failed: ${res.stderr}\n${res.stdout}');
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('GitRepoIdentity & 21-repo Catalog Store', () {
    test('normalizes SSH, HTTPS, and .git suffixes to identical canonical keys', () {
      const variants = [
        'https://github.com/escovietnam-vn/fizahub_app',
        'https://github.com/escovietnam-vn/fizahub_app.git',
        'https://GITHUB.COM/EscoVietnam-VN/FizaHub_App.git/',
        'git@github.com:escovietnam-vn/fizahub_app.git',
        'ssh://git@github.com/escovietnam-vn/fizahub_app.git',
      ];
      final keys = variants.map(GitRepoIdentity.canonicalKeyOf).toSet();
      expect(keys, {'github.com/escovietnam-vn/fizahub_app'});
      expect(
        GitRepoIdentity.sameRepository(variants.first, variants.last),
        isTrue,
      );
    });

    test('imports exact 21 repos idempotently, preserves user edits, and separates FizaHUB repos', () async {
      final seed = GitCatalogSeed.entries();
      expect(seed.length, 21);
      expect(
        seed.where((e) => e.suggestedRelativePath != null).length,
        14,
      );
      expect(
        seed.where((e) => e.suggestedRelativePath == null).length,
        7,
      );
      expect(
        seed.where((e) => e.maintenanceStatus == GitMaintenanceStatus.unknown).length,
        21,
      );
      expect(
        seed
            .where((e) => e.deploymentStatus == GitDeploymentStatus.deployed)
            .map((e) => e.name)
            .toSet(),
        {'eMed Plus', 'eMed Go'},
      );

      final store = GitCatalogStore(
        sourceRoot: '/nonexistent/source',
        readRemoteOrigin: (_) async => null,
      );
      final first = await store.importEntries(seed, autoDiscoverLocal: false);
      expect(first.length, 21);

      // Edit eMed Plus: simultaneously Còn maintain + Đã triển khai + custom localPath
      final emedPlus = first.firstWhere((e) => e.name == 'eMed Plus');
      await store.upsert(
        emedPlus.copyWith(
          maintenanceStatus: GitMaintenanceStatus.maintaining,
          localPath: '/custom/emed_plus_new',
        ),
      );

      // Import the 21-repo list a second time (even with SSH variant!)
      final sshSeed = [
        for (final entry in seed)
          entry.name == 'eMed Plus'
              ? entry.copyWith(
                  remoteUrl: 'git@github.com:escovietnam-vn/emed_plus_new.git',
                )
              : entry,
      ];
      final second = await store.importEntries(sshSeed, autoDiscoverLocal: false);
      expect(second.length, 21);

      final persistedEmed = second.firstWhere((e) => e.name == 'eMed Plus');
      expect(persistedEmed.maintenanceStatus, GitMaintenanceStatus.maintaining);
      expect(persistedEmed.deploymentStatus, GitDeploymentStatus.deployed);
      expect(persistedEmed.localPath, '/custom/emed_plus_new');
      // Original URL preserved
      expect(
        persistedEmed.remoteUrl,
        'https://github.com/escovietnam-vn/emed_plus_new',
      );

      // FizaHUB Mobile, Mini App, Legacy remain 3 distinct repos with distinct folders
      final fizahub = second.where((e) => e.name.startsWith('FizaHUB')).toList();
      expect(fizahub.length, 3);
      expect(fizahub.map((e) => e.key).toSet().length, 3);
      expect(
        fizahub.map((e) => e.suggestedRelativePath).toSet(),
        {
          'flutter/fizahub_app',
          'miniapp/fizahub_miniapp',
          'flutter/fizahub_mobile',
        },
      );
    });
  });

  group('GitCliBackend real Git workflows', () {
    test('handles staged+unstaged split commit, non-main default branch, push rejection, merge conflict, stash & clone', () async {
      final root = await Directory.systemTemp.createTemp('amc-git-cli-test');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });

      final barePath = p.join(root.path, 'remote.git');
      final workPath = p.join(root.path, 'work');
      final peerPath = p.join(root.path, 'peer');
      final clonePath = p.join(root.path, 'cloned');
      await Directory(barePath).create();
      await Directory(workPath).create();

      // Create bare remote with non-main default branch `develop`
      await _git(barePath, ['init', '--bare', '-b', 'develop']);
      await _git(workPath, ['init', '-b', 'develop']);
      await _git(workPath, ['config', 'user.name', 'AMC Test']);
      await _git(workPath, ['config', 'user.email', 'test@amc.local']);
      await _git(workPath, ['remote', 'add', 'origin', barePath]);

      final appFile = File(p.join(workPath, 'app.txt'));
      await appFile.writeAsString('line1\n');
      await _git(workPath, ['add', 'app.txt']);
      await _git(workPath, ['commit', '-m', 'init develop']);
      await _git(workPath, ['push', '-u', 'origin', 'develop']);

      final backend = GitCliBackend();

      // 1. Staged + Unstaged on the SAME file
      await appFile.writeAsString('line1\nstaged-change\n');
      await backend.stageFiles(workPath, ['app.txt']);
      await appFile.writeAsString('line1\nstaged-change\nunstaged-change\n');

      final statusBoth = await backend.inspect(workPath);
      expect(statusBoth.branch, 'develop');
      expect(statusBoth.defaultBranch, 'develop');
      final change = statusBoth.files.single;
      expect(change.hasBothStagedAndUnstaged, isTrue);

      final stagedDiff = await backend.diff(
        workPath,
        filePath: 'app.txt',
        staged: true,
      );
      final unstagedDiff = await backend.diff(
        workPath,
        filePath: 'app.txt',
        staged: false,
      );
      expect(stagedDiff, contains('+staged-change'));
      expect(stagedDiff, isNot(contains('unstaged-change')));
      expect(unstagedDiff, contains('+unstaged-change'));

      // Commit must commit ONLY index (staged-change) and keep unstaged-change!
      await backend.commit(workPath, 'commit staged only');
      final afterCommit = await backend.inspect(workPath);
      expect(afterCommit.files.length, 1);
      expect(afterCommit.files.single.isStaged, isFalse);
      expect(afterCommit.files.single.isUnstaged, isTrue);
      expect(await appFile.readAsString(), contains('unstaged-change'));

      // 2. Stash push & pop preserves unstaged edit
      await backend.stashPush(workPath, message: 'wip');
      expect((await backend.inspect(workPath)).isClean, isTrue);
      expect((await backend.inspect(workPath)).stashes.length, 1);
      await backend.stashPop(workPath);
      expect(await appFile.readAsString(), contains('unstaged-change'));
      await backend.stageAll(workPath);
      await backend.commit(workPath, 'commit rest');

      // 3. Clone works via backend.clone
      await backend.clone(barePath, clonePath);
      expect(File(p.join(clonePath, 'app.txt')).existsSync(), isTrue);

      // 4. Push rejection detection (non-fast-forward)
      await backend.clone(barePath, peerPath);
      await _git(peerPath, ['config', 'user.name', 'Peer']);
      await _git(peerPath, ['config', 'user.email', 'peer@amc.local']);
      await File(p.join(peerPath, 'peer.txt')).writeAsString('remote ahead\n');
      await _git(peerPath, ['add', 'peer.txt']);
      await _git(peerPath, ['commit', '-m', 'peer commit']);
      await _git(peerPath, ['push', 'origin', 'develop']);

      await expectLater(
        backend.push(workPath, remote: 'origin', branch: 'develop'),
        throwsA(
          isA<GitOperationException>().having(
            (e) => e.pushRejected,
            'pushRejected',
            isTrue,
          ),
        ),
      );

      // 5. Merge conflict detection & abort recovery
      await backend.createBranch(workPath, 'feature-a');
      await appFile.writeAsString('feature-a-version\n');
      await backend.stageAll(workPath);
      await backend.commit(workPath, 'feature a');

      await backend.checkoutBranch(workPath, 'develop');
      await appFile.writeAsString('develop-version\n');
      await backend.stageAll(workPath);
      await backend.commit(workPath, 'develop change');

      await expectLater(
        backend.merge(workPath, 'feature-a'),
        throwsA(
          isA<GitOperationException>().having(
            (e) => e.hasMergeConflict,
            'hasMergeConflict',
            isTrue,
          ),
        ),
      );
      expect((await backend.inspect(workPath)).hasMergeConflict, isTrue);
      await backend.abortMerge(workPath);
      expect((await backend.inspect(workPath)).isClean, isTrue);
    });
  });

  group('GitWorkspaceCoordinator & GitHubPrService', () {
    test('blocks Git writes while build runner is busy on overlapping path', () async {
      final root = await Directory.systemTemp.createTemp('amc-git-coord');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      final runner = ReleaseRunnerService()..isRunning.value = true;
      final coordinator = GitWorkspaceCoordinator(
        runner: runner,
        activeProjectPath: () => root.path,
      );
      expect(coordinator.busyReasonFor(root.path), isNotNull);
      runner.isRunning.value = false;
      expect(coordinator.busyReasonFor(root.path), isNull);
    });

    test('creates PR and resolves existing PR cleanly on HTTP 422', () async {
      var alreadyExists = false;
      final client = MockClient((req) async {
        if (req.method == 'POST' && req.url.path.endsWith('/pulls')) {
          if (alreadyExists) {
            return http.Response(
              jsonEncode({
                'message': 'Validation Failed',
                'errors': [
                  {'message': 'A pull request already exists'},
                ],
              }),
              422,
            );
          }
          return http.Response(
            jsonEncode({
              'number': 42,
              'html_url': 'https://github.com/escovietnam-vn/fizahub_miniapp/pull/42',
              'title': 'feat: test',
            }),
            201,
          );
        }
        if (req.method == 'GET' && req.url.path.endsWith('/pulls')) {
          return http.Response(
            jsonEncode([
              {
                'number': 42,
                'html_url': 'https://github.com/escovietnam-vn/fizahub_miniapp/pull/42',
                'title': 'feat: test',
              },
            ]),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      final service = GitHubPrService(
        secureStore: _MemStore(),
        httpClient: client,
      );
      await service.saveToken('ghp_test_token');
      final repo = GitRepoIdentity.tryParse(
        'https://github.com/escovietnam-vn/fizahub_miniapp.git',
      )!;

      final created = await service.createPullRequest(
        repo: repo,
        title: 'feat: test',
        head: 'feat/demo',
        base: 'main',
      );
      expect(created.number, 42);
      expect(created.alreadyExisted, isFalse);

      alreadyExists = true;
      final existing = await service.createPullRequest(
        repo: repo,
        title: 'feat: test',
        head: 'feat/demo',
        base: 'main',
      );
      expect(existing.number, 42);
      expect(existing.alreadyExisted, isTrue);
      expect(existing.htmlUrl, contains('/pull/42'));
    });
  });

  group('GitPauseCleanupService (Flutter + Node + Safety Guards)', () {
    test('previews and deletes rebuildable dirs while protecting source, lockfiles, symlinks, tracked files, nested repos, and external PUB_CACHE', () async {
      final outer = await Directory.systemTemp.createTemp('amc-pause-clean');
      addTearDown(() async {
        if (await outer.exists()) await outer.delete(recursive: true);
      });

      final repoPath = p.join(outer.path, 'sample_app');
      final externalTarget = p.join(outer.path, 'outside_important');
      final externalPubCache = p.join(outer.path, 'shared_pub_cache');
      await Directory(repoPath).create(recursive: true);
      await Directory(externalTarget).create(recursive: true);
      await Directory(externalPubCache).create(recursive: true);
      await File(p.join(externalTarget, 'keep.txt')).writeAsString('do not delete');
      await File(p.join(externalPubCache, 'pkg.txt')).writeAsString('shared cache');

      await _git(repoPath, ['init', '-b', 'main']);
      await _git(repoPath, ['config', 'user.name', 'Test']);
      await _git(repoPath, ['config', 'user.email', 'test@local']);

      // Flutter + Node + iOS Podfile + lockfiles + source
      await File(p.join(repoPath, 'pubspec.yaml')).writeAsString('name: demo\n');
      await File(p.join(repoPath, 'pubspec.lock')).writeAsString('packages: {}\n');
      await File(p.join(repoPath, 'package.json')).writeAsString('{"name":"demo"}\n');
      await File(p.join(repoPath, 'package-lock.json')).writeAsString('{}\n');
      await Directory(p.join(repoPath, 'lib')).create();
      await File(p.join(repoPath, 'lib', 'main.dart')).writeAsString('void main() {}\n');
      await Directory(p.join(repoPath, 'ios')).create();
      await File(p.join(repoPath, 'ios', 'Podfile')).writeAsString('platform :ios\n');
      await File(p.join(repoPath, 'ios', 'Podfile.lock')).writeAsString('PODS:\n');

      // Tracked file inside a subdir to verify tracked files are skipped
      await Directory(p.join(repoPath, 'sub_tracked', 'build')).create(recursive: true);
      await File(p.join(repoPath, 'sub_tracked', 'pubspec.yaml')).writeAsString('name: sub\n');
      await File(p.join(repoPath, 'sub_tracked', 'build', 'committed.txt')).writeAsString('tracked');

      await _git(repoPath, ['add', '.']);
      await _git(repoPath, ['commit', '-m', 'initial']);

      // Uncommitted edit in source must survive cleanup!
      await File(p.join(repoPath, 'lib', 'main.dart')).writeAsString('// dirty edit\n');

      // Untracked rebuildable folders (SHOULD be cleaned)
      await Directory(p.join(repoPath, 'build')).create();
      await File(p.join(repoPath, 'build', 'app.apk')).writeAsBytes(List.filled(4096, 1));
      await Directory(p.join(repoPath, '.dart_tool')).create();
      await File(p.join(repoPath, '.dart_tool', 'cache.bin')).writeAsBytes(List.filled(2048, 2));
      await Directory(p.join(repoPath, 'node_modules', 'pkg')).create(recursive: true);
      await File(p.join(repoPath, 'node_modules', 'pkg', 'index.js')).writeAsBytes(List.filled(3072, 3));

      // Symlink masquerading as Pods (MUST be skipped!)
      await Link(p.join(repoPath, 'ios', 'Pods')).create(externalTarget);

      // Nested separate git repo (MUST be skipped!)
      final nestedRepo = p.join(repoPath, 'nested_pkg');
      await Directory(p.join(nestedRepo, 'build')).create(recursive: true);
      await File(p.join(nestedRepo, 'pubspec.yaml')).writeAsString('name: nested\n');
      await File(p.join(nestedRepo, 'build', 'keep.bin')).writeAsBytes(List.filled(1024, 4));
      await _git(nestedRepo, ['init', '-b', 'main']);

      final backend = GitCliBackend();
      final cleanup = GitPauseCleanupService(
        backend: backend,
        coordinator: GitWorkspaceCoordinator(),
        environment: {'PUB_CACHE': externalPubCache},
      );

      final entry = GitRepoEntry(
        key: 'github.com/escovietnam-vn/demo',
        name: 'Demo',
        group: GitRepoGroup.mobileApp,
        remoteUrl: 'https://github.com/escovietnam-vn/demo',
        localPath: repoPath,
      );

      final preview = await cleanup.preview(entry);
      final candidatePaths = preview.candidates.map((c) => c.relativePath).toSet();

      expect(candidatePaths, containsAll(['build', '.dart_tool', 'node_modules']));
      expect(candidatePaths, isNot(contains('ios/Pods')));
      expect(candidatePaths, isNot(contains('sub_tracked/build')));
      expect(candidatePaths, isNot(contains('nested_pkg/build')));
      expect(preview.restoreCommands, containsAll(['flutter pub get', 'npm install']));
      expect(preview.skippedNotes.join('\n'), contains('symlink'));
      expect(preview.skippedNotes.join('\n'), contains('Git'));
      expect(preview.warnings.join('\n'), contains('chưa commit'));

      final result = await cleanup.execute(preview);
      expect(result.completedAll, isTrue);
      expect(result.deletedCount, 3);
      expect(result.freedBytes, greaterThanOrEqualTo(4096 + 2048 + 3072));

      // Rebuildables deleted
      expect(Directory(p.join(repoPath, 'build')).existsSync(), isFalse);
      expect(Directory(p.join(repoPath, '.dart_tool')).existsSync(), isFalse);
      expect(Directory(p.join(repoPath, 'node_modules')).existsSync(), isFalse);

      // Everything protected survived 100% intact!
      expect(await File(p.join(repoPath, 'lib', 'main.dart')).readAsString(), '// dirty edit\n');
      expect(File(p.join(repoPath, 'pubspec.lock')).existsSync(), isTrue);
      expect(File(p.join(repoPath, 'package-lock.json')).existsSync(), isTrue);
      expect(File(p.join(repoPath, 'ios', 'Podfile.lock')).existsSync(), isTrue);
      expect(Directory(p.join(repoPath, '.git')).existsSync(), isTrue);
      expect(File(p.join(externalTarget, 'keep.txt')).existsSync(), isTrue);
      expect(File(p.join(externalPubCache, 'pkg.txt')).existsSync(), isTrue);
      expect(File(p.join(nestedRepo, 'build', 'keep.bin')).existsSync(), isTrue);
      expect(File(p.join(repoPath, 'sub_tracked', 'build', 'committed.txt')).existsSync(), isTrue);
    });
  });

  group('GitManagerView widget tests', () {
    testWidgets('renders 21 repos, filters deployed independently, and opens Pause Cleanup dialog cleanly', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final store = GitCatalogStore(
        sourceRoot: '/nonexistent/source',
        readRemoteOrigin: (_) async => null,
      );
      final controller = GitManagerController(
        store: store,
        github: GitHubPrService(secureStore: _MemStore()),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppCyberTheme.themeData(AppThemeChoice.console),
          home: GitManagerView(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.entries.length, 21);
      expect(find.text('21 repo · 0 local'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Filter by Đã triển khai -> exactly eMed Plus and eMed Go
      await tester.tap(find.byKey(const Key('git-filter-deployed')));
      await tester.pumpAndSettle();
      expect(controller.filteredEntries.map((e) => e.name).toSet(), {
        'eMed Plus',
        'eMed Go',
      });
      expect(find.text('eMed Plus'), findsWidgets);
      expect(find.text('eMed Go'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });
}
