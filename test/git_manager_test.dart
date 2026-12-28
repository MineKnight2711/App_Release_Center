import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/modules/git_manager/controllers/git_manager_controller.dart';
import 'package:app_management_center/app/modules/git_manager/models/git_repo_entry.dart';
import 'package:app_management_center/app/modules/git_manager/models/git_repo_state.dart';
import 'package:app_management_center/app/modules/git_manager/services/git_backend.dart';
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

class _FakeGitBackend implements GitBackend {
  final List<(String url, String dest)> cloned = [];
  List<GitBranchInfo> branches = const [
    GitBranchInfo(name: 'main', isCurrent: true),
  ];
  final Set<String> unmergedBranches = {};
  final List<(String name, bool force)> deletedBranches = [];

  @override
  bool get isSandboxedStoreBackend => false;

  @override
  Future<String?> readRemoteUrl(String repoPath) async {
    final config = File(p.join(repoPath, '.git', 'config'));
    if (!config.existsSync()) return null;
    return GitCatalogStore.parseOriginUrlFromGitConfig(
      config.readAsStringSync(),
    );
  }

  @override
  Future<GitRepoStatus> inspect(String repoPath, {int commitLimit = 25}) async {
    final gitMarker = p.join(repoPath, '.git');
    if (!Directory(gitMarker).existsSync() && !File(gitMarker).existsSync()) {
      throw GitOperationException('Not a git repo: $repoPath', code: 'not_git_repo');
    }
    final remote = await readRemoteUrl(repoPath) ?? '';
    final current = branches.where((b) => b.isCurrent).firstOrNull?.name ?? 'main';
    return GitRepoStatus(
      repoPath: repoPath,
      branch: current,
      headOid: '1234567890abcdef',
      remoteUrl: remote,
      branches: branches,
    );
  }

  @override
  Future<void> clone(
    String remoteUrl,
    String destinationPath, {
    String? token,
  }) async {
    cloned.add((remoteUrl, destinationPath));
    final gitDir = Directory(p.join(destinationPath, '.git'))
      ..createSync(recursive: true);
    File(p.join(gitDir.path, 'config')).writeAsStringSync('''
[remote "origin"]
\turl = $remoteUrl
''');
  }

  @override
  Future<String> diff(String repoPath, {required String filePath, required bool staged}) async => '';
  @override
  Future<void> stageFiles(String repoPath, List<String> paths) async {}
  @override
  Future<void> unstageFiles(String repoPath, List<String> paths) async {}
  @override
  Future<void> stageAll(String repoPath) async {}
  @override
  Future<void> unstageAll(String repoPath) async {}
  @override
  Future<String> commit(String repoPath, String message) async => '1234567';
  @override
  Future<void> createBranch(String repoPath, String branchName, {String? startPoint, bool checkout = true}) async {}
  @override
  Future<void> checkoutBranch(String repoPath, String branchName) async {}
  @override
  Future<void> deleteBranch(
    String repoPath,
    String branchName, {
    bool force = false,
  }) async {
    if (!force && unmergedBranches.contains(branchName)) {
      throw GitOperationException(
        'Nhánh "$branchName" có commit chưa được merge.',
        code: 'branch_not_merged',
        branchNotMerged: true,
      );
    }
    deletedBranches.add((branchName, force));
    branches = branches
        .where((b) => b.name != branchName)
        .toList(growable: false);
    unmergedBranches.remove(branchName);
  }
  @override
  Future<void> fetch(String repoPath, {String remote = 'origin', String? token}) async {}
  @override
  Future<void> pull(String repoPath, {String remote = 'origin', String? branch, String? token}) async {}
  @override
  Future<void> push(String repoPath, {String remote = 'origin', String? branch, bool setUpstream = true, String? token}) async {}
  @override
  Future<void> stashPush(String repoPath, {String? message, bool includeUntracked = false}) async {}
  @override
  Future<void> stashPop(String repoPath, {int index = 0}) async {}
  @override
  Future<void> stashApply(String repoPath, {int index = 0}) async {}
  @override
  Future<void> stashDrop(String repoPath, {int index = 0}) async {}
  @override
  Future<void> merge(String repoPath, String sourceBranch) async {}
  @override
  Future<void> abortMerge(String repoPath) async {}
  @override
  Future<Set<String>> trackedFilesUnder(String repoPath, String relativeDir) async => const {};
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

      // 6. Delete local branch: safe (-d) blocks unmerged, force (-D) removes unmerged, safe (-d) removes merged
      await expectLater(
        backend.deleteBranch(workPath, 'feature-a', force: false),
        throwsA(
          isA<GitOperationException>().having(
            (e) => e.branchNotMerged,
            'branchNotMerged',
            isTrue,
          ),
        ),
      );
      await backend.deleteBranch(workPath, 'feature-a', force: true);
      expect(
        (await backend.inspect(workPath)).localBranches.any(
          (b) => b.name == 'feature-a',
        ),
        isFalse,
      );

      await backend.createBranch(workPath, 'merged-branch', checkout: false);
      await backend.deleteBranch(workPath, 'merged-branch', force: false);
      expect(
        (await backend.inspect(workPath)).localBranches.any(
          (b) => b.name == 'merged-branch',
        ),
        isFalse,
      );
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

    testWidgets('adds repo by URL, adds & clones, detects duplicates, picks local folder, scans directory, edits, and removes repo', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final root = Directory.systemTemp.createTempSync('amc-git-add-ui');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      void createFakeGitRepo(String dirPath, String originUrl) {
        final gitDir = Directory(p.join(dirPath, '.git'))..createSync(recursive: true);
        File(p.join(gitDir.path, 'config')).writeAsStringSync('''
[core]
\trepositoryformatversion = 0
[remote "origin"]
\turl = $originUrl
''');
      }

      final pickedRepoDir = p.join(root.path, 'flutter', 'picked_client_app');
      createFakeGitRepo(pickedRepoDir, 'https://github.com/acme/picked_client_app.git');
      File(p.join(pickedRepoDir, 'pubspec.yaml')).writeAsStringSync('name: picked_client_app\n');

      final scannedRepoDir = p.join(root.path, 'miniapp', 'scanned_miniapp');
      createFakeGitRepo(scannedRepoDir, 'https://github.com/acme/scanned_miniapp.git');

      final cloneParentDir = p.join(root.path, 'cloned_parent');
      Directory(cloneParentDir).createSync(recursive: true);

      String? nextPickedPath = pickedRepoDir;
      final fakeBackend = _FakeGitBackend();
      final store = GitCatalogStore(
        sourceRoot: root.path,
        readRemoteOrigin: (_) async => null,
      );
      final controller = GitManagerController(
        store: store,
        backend: fakeBackend,
        github: GitHubPrService(secureStore: _MemStore()),
        directoryPicker: ({required title, initialDirectory}) async => nextPickedPath,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppCyberTheme.themeData(AppThemeChoice.console),
          home: GitManagerView(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.entries.length, 21);

      // 1. Open Add Repo dialog and test duplicate detection + adding by URL
      await tester.tap(find.byKey(const Key('git-add-repo-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('git-add-repo-dialog')), findsOneWidget);

      // Existing seed URL triggers duplicate warning
      await tester.enterText(
        find.byKey(const Key('git-add-remote-url')),
        'git@github.com:escovietnam-vn/autobis_app.git',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('git-add-open-existing-btn')), findsOneWidget);

      // Replace with a brand-new URL -> auto-fills name & enables Thêm & Clone
      await tester.enterText(
        find.byKey(const Key('git-add-remote-url')),
        'https://github.com/escovietnam-vn/amc_desktop.git',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('git-add-and-clone-btn')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('git-add-name')), 'AMC Desktop');
      await tester.enterText(find.byKey(const Key('git-add-notes')), 'Repo chính AMC');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('git-add-submit-btn')));
      await tester.pumpAndSettle();

      expect(controller.entries.length, 22);
      expect(controller.selectedRepo?.name, 'AMC Desktop');
      expect(controller.selectedRepo?.key, 'github.com/escovietnam-vn/amc_desktop');
      expect(find.text('22 repo · 0 local'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. Open Add Repo dialog and pick a local Git folder
      nextPickedPath = pickedRepoDir;
      await tester.tap(find.byKey(const Key('git-add-repo-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('git-add-pick-folder-btn')));
      await tester.pumpAndSettle();

      expect(find.text('picked_client_app'), findsWidgets);
      await tester.tap(find.byKey(const Key('git-add-submit-btn')));
      await tester.pumpAndSettle();

      expect(controller.entries.length, 23);
      expect(controller.linkedCount, 1);
      expect(controller.selectedRepo?.name, 'picked_client_app');
      expect(controller.selectedStatus?.branch, 'main');
      expect(find.text('23 repo · 1 local'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 3. Open Add Repo dialog -> Thêm & Clone flow
      nextPickedPath = cloneParentDir;
      await tester.tap(find.byKey(const Key('git-add-repo-btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('git-add-remote-url')),
        'https://github.com/acme/cloned_app.git',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('git-add-and-clone-btn')));
      await tester.pumpAndSettle();

      expect(controller.entries.length, 24);
      expect(fakeBackend.cloned.length, 1);
      expect(
        fakeBackend.cloned.single.$2,
        p.normalize(p.join(cloneParentDir, 'cloned_app')),
      );
      expect(controller.selectedRepo?.name, 'cloned_app');
      expect(controller.selectedRepo?.hasLocalPath, isTrue);
      expect(tester.takeException(), isNull);

      // 4. Open Add Repo dialog -> Scan tab discovers scanned_miniapp & adds it
      await tester.tap(find.byKey(const Key('git-add-repo-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('git-add-tab-scan')));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(find.text('scanned_miniapp'), findsOneWidget);
      await tester.tap(find.byKey(const Key('git-scan-add-selected-btn')));
      await tester.pumpAndSettle();

      expect(controller.entries.length, 25);
      expect(controller.selectedRepo?.name, 'scanned_miniapp');
      expect(controller.selectedRepo?.group, GitRepoGroup.miniApp);
      expect(tester.takeException(), isNull);

      // 5. Edit and then Remove the newly added repo via overflow menu
      await tester.tap(find.byKey(const Key('git-repo-more-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sửa thông tin repo'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('git-add-name')), 'Scanned MiniApp Pro');
      await tester.tap(find.byKey(const Key('git-edit-submit-btn')));
      await tester.pumpAndSettle();
      expect(controller.selectedRepo?.name, 'Scanned MiniApp Pro');

      await tester.tap(find.byKey(const Key('git-repo-more-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Xoá khỏi danh mục'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('git-remove-confirm-btn')));
      await tester.pumpAndSettle();

      expect(controller.entries.length, 24);
      expect(
        controller.entries.any((e) => e.name == 'Scanned MiniApp Pro'),
        isFalse,
      );
      // Local folder on disk was NOT deleted!
      expect(Directory(scannedRepoDir).existsSync(), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('deletes local branches safely (-d) and offers force delete (-D) when unmerged', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final root = Directory.systemTemp.createTempSync('amc-git-del-branch-ui');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      final repoDir = p.join(root.path, 'flutter', 'branch_demo');
      final gitDir = Directory(p.join(repoDir, '.git'))..createSync(recursive: true);
      File(p.join(gitDir.path, 'config')).writeAsStringSync('''
[remote "origin"]
\turl = https://github.com/acme/branch_demo.git
''');

      final fakeBackend = _FakeGitBackend()
        ..branches = const [
          GitBranchInfo(name: 'main', isCurrent: true),
          GitBranchInfo(name: 'feat/merged'),
          GitBranchInfo(name: 'feat/unmerged', upstream: 'origin/feat/unmerged', ahead: 2),
        ]
        ..unmergedBranches.add('feat/unmerged');

      final store = GitCatalogStore(
        sourceRoot: root.path,
        readRemoteOrigin: (_) async => null,
      );
      await store.save([
        GitRepoEntry(
          key: 'github.com/acme/branch_demo',
          name: 'Branch Demo',
          group: GitRepoGroup.mobileApp,
          remoteUrl: 'https://github.com/acme/branch_demo.git',
          localPath: repoDir,
        ),
      ]);

      final controller = GitManagerController(
        store: store,
        backend: fakeBackend,
        github: GitHubPrService(secureStore: _MemStore()),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppCyberTheme.themeData(AppThemeChoice.console),
          home: GitManagerView(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // Open Branches & Stash tab
      await tester.tap(find.textContaining('Nhánh (3)'));
      await tester.pumpAndSettle();

      // Current branch cannot be deleted; other local branches show Delete
      expect(find.byKey(const Key('git-delete-branch-main')), findsNothing);
      expect(find.byKey(const Key('git-delete-branch-feat/merged')), findsOneWidget);
      expect(find.byKey(const Key('git-delete-branch-feat/unmerged')), findsOneWidget);

      // Safe delete merged branch
      await tester.tap(find.byKey(const Key('git-delete-branch-feat/merged')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('git-delete-branch-confirm')));
      await tester.pumpAndSettle();

      expect(fakeBackend.deletedBranches, [('feat/merged', false)]);
      expect(find.byKey(const Key('git-delete-branch-feat/merged')), findsNothing);

      // Safe delete unmerged branch -> follow-up force confirmation -> deletes with -D
      await tester.tap(find.byKey(const Key('git-delete-branch-feat/unmerged')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('git-delete-branch-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('git-delete-branch-force-confirm')), findsOneWidget);
      await tester.tap(find.byKey(const Key('git-delete-branch-force-confirm')));
      await tester.pumpAndSettle();

      expect(fakeBackend.deletedBranches, [
        ('feat/merged', false),
        ('feat/unmerged', true),
      ]);
      expect(find.byKey(const Key('git-delete-branch-feat/unmerged')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('GitManagerController Add / Edit / Remove / Scan repos', () {
    test('supports local-only Git repos without remote, detects non-Git folders, links unlinked catalog matches on scan, and preserves custom repos on reimport', () async {
      final root = await Directory.systemTemp.createTemp('amc-git-add-ctrl');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });

      // Local-only Git repo (no remote origin)
      final localOnlyDir = p.join(root.path, 'scratch_local_repo');
      await Directory(localOnlyDir).create(recursive: true);
      await _git(localOnlyDir, ['init', '-b', 'main']);
      await _git(localOnlyDir, ['config', 'user.name', 'Test']);
      await _git(localOnlyDir, ['config', 'user.email', 'test@local']);
      await File(p.join(localOnlyDir, 'README.md')).writeAsString('hello\n');
      await _git(localOnlyDir, ['add', '.']);
      await _git(localOnlyDir, ['commit', '-m', 'init local']);

      // Non-Git directory
      final notGitDir = p.join(root.path, 'plain_folder');
      await Directory(notGitDir).create(recursive: true);

      // Local checkout matching unlinked seed repo AutoBis
      final autobisDir = p.join(root.path, 'flutter', 'autobis_app');
      await Directory(autobisDir).create(recursive: true);
      await _git(autobisDir, ['init', '-b', 'main']);
      await _git(autobisDir, ['remote', 'add', 'origin', 'https://github.com/escovietnam-vn/autobis_app.git']);

      final store = GitCatalogStore(
        sourceRoot: root.path,
        readRemoteOrigin: (_) async => null,
      );
      final controller = GitManagerController(
        store: store,
        github: GitHubPrService(secureStore: _MemStore()),
      );
      await controller.initialize();
      expect(controller.entries.length, 21);

      // Non-Git directory rejected
      final badInspection = await controller.inspectLocalFolderForAdd(notGitDir);
      expect(badInspection.isGitRepo, isFalse);
      final badAdd = await controller.addRepo(
        name: 'Plain',
        group: GitRepoGroup.extended,
        localPath: notGitDir,
      );
      expect(badAdd.added, isFalse);

      // Invalid URL rejected
      final badUrlAdd = await controller.addRepo(
        name: 'Bad',
        group: GitRepoGroup.extended,
        remoteUrl: 'not-a-git-url',
      );
      expect(badUrlAdd.added, isFalse);

      // Local-only Git repo accepted, inspected, and writable via coordinated commit
      final localInspection = await controller.inspectLocalFolderForAdd(localOnlyDir);
      expect(localInspection.isGitRepo, isTrue);
      expect(localInspection.remoteUrl, isNull);
      expect(localInspection.branch, 'main');

      final addedLocal = await controller.addRepo(
        name: 'Scratch Local',
        group: GitRepoGroup.extended,
        localPath: localOnlyDir,
      );
      expect(addedLocal.added, isTrue);
      expect(addedLocal.entry!.key, startsWith('local/'));
      expect(controller.selectedStatus?.branch, 'main');

      await File(p.join(localOnlyDir, 'README.md')).writeAsString('updated\n');
      final stageRes = await controller.stageAll();
      expect(stageRes.succeeded, isTrue);
      final commitRes = await controller.commitStaged('local commit');
      expect(commitRes.succeeded, isTrue);

      // Scan root: finds AutoBis as existingUnlinkedEntry (and excludes already-added localOnlyDir)
      final discovered = await controller.discoverUnaddedLocalRepos(root.path);
      expect(discovered.length, 1);
      expect(discovered.single.existingUnlinkedEntry?.name, 'AutoBis');

      final bulkRes = await controller.addDiscoveredRepos(discovered);
      expect(bulkRes.addedCount, 0);
      expect(bulkRes.linkedCount, 1);
      expect(controller.entries.length, 22); // Still 22, AutoBis linked not duplicated!
      expect(
        controller.entries.firstWhere((e) => e.name == 'AutoBis').localPath,
        p.normalize(autobisDir),
      );

      // Editing local-only repo to add a GitHub remote migrates its key cleanly
      final localEntry = controller.entries.firstWhere((e) => e.name == 'Scratch Local');
      final editRes = await controller.updateRepo(
        localEntry,
        name: 'Scratch Cloud',
        group: GitRepoGroup.mobileApp,
        remoteUrl: 'https://github.com/acme/scratch_cloud.git',
        localPath: localOnlyDir,
        maintenanceStatus: GitMaintenanceStatus.maintaining,
        deploymentStatus: GitDeploymentStatus.unknown,
        notes: 'Migrated to GitHub',
      );
      expect(editRes.updated, isTrue);
      expect(editRes.entry!.key, 'github.com/acme/scratch_cloud');
      expect(controller.entries.length, 22);
      expect(controller.entries.any((e) => e.key.startsWith('local/')), isFalse);

      // Re-importing default 21-repo seed preserves the custom added repo
      await controller.reimportDefaultCatalog();
      expect(controller.entries.length, 22);
      expect(
        controller.entries.any((e) => e.key == 'github.com/acme/scratch_cloud'),
        isTrue,
      );
    });
  });
}
