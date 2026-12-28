import 'dart:io';

import 'package:app_management_center/app/models/app_store_project.dart';
import 'package:app_management_center/app/models/ch_play_project.dart';
import 'package:app_management_center/app/modules/git_manager/services/git_catalog_store.dart';
import 'package:app_management_center/app/services/local_git_repo_discovery_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('LocalGitRepoDiscoveryService', () {
    late Directory root;
    late GitCatalogStore catalogStore;
    const service = LocalGitRepoDiscoveryService();

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      root = await Directory.systemTemp.createTemp('amc_git_discovery_');
      catalogStore = GitCatalogStore(sourceRoot: root.path);
    });

    tearDown(() async {
      if (root.existsSync()) {
        await root.delete(recursive: true);
      }
    });

    Future<Directory> createGitRepo(
      String relativePath, {
      required String originUrl,
      bool pubspec = true,
      bool android = true,
      bool ios = true,
    }) async {
      final dir = await Directory(
        p.join(root.path, relativePath),
      ).create(recursive: true);
      final gitDir = await Directory(p.join(dir.path, '.git')).create();
      await File(p.join(gitDir.path, 'config')).writeAsString('''
[core]
\trepositoryformatversion = 0
[remote "origin"]
\turl = $originUrl
''');
      if (pubspec) {
        await File(
          p.join(dir.path, 'pubspec.yaml'),
        ).writeAsString('name: ${p.basename(dir.path)}\nversion: 1.0.0+1\n');
      }
      if (android) {
        await Directory(p.join(dir.path, 'android')).create();
      }
      if (ios) {
        await Directory(p.join(dir.path, 'ios')).create();
      }
      return dir;
    }

    test(
      'matches local numbala repo to Git catalog, discovers standalone Flutter repos, and prioritizes unconfigured locals',
      () async {
        final numbala = await createGitRepo(
          p.join('flutter', 'numbala'),
          originUrl: 'https://github.com/escovietnam-vn/numbala.git',
        );
        final configured = await createGitRepo(
          p.join('flutter', 'fizahub_app'),
          originUrl: 'https://github.com/escovietnam-vn/fizahub_app.git',
        );
        final standalone = await createGitRepo(
          p.join('flutter', 'custom_client_app'),
          originUrl: 'https://github.com/example/custom_client_app.git',
          ios: false,
        );
        // Non-mobile repo without pubspec/android/ios should not pollute list.
        await createGitRepo(
          p.join('backend', 'internal_docs'),
          originUrl: 'https://github.com/example/internal_docs.git',
          pubspec: false,
          android: false,
          ios: false,
        );

        final results = await service.discover(
          catalogStore: catalogStore,
          chPlayProjects: [
            ChPlayProject(
              id: 'play_fiza',
              path: configured.path,
              displayName: 'FizaHUB',
              applicationId: 'vn.fizahub.app',
            ),
          ],
          appStoreProjects: [
            AppStoreProject(
              id: 'ios_fiza',
              path: configured.path,
              displayName: 'FizaHUB',
              bundleId: 'vn.fizahub.app',
            ),
          ],
        );

        final numbalaCandidate = results.firstWhere(
          (c) => c.id == 'github.com/escovietnam-vn/numbala',
        );
        expect(numbalaCandidate.name, 'Numbala');
        expect(numbalaCandidate.localPath, p.normalize(numbala.path));
        expect(numbalaCandidate.hasAndroid, isTrue);
        expect(numbalaCandidate.hasIos, isTrue);
        expect(numbalaCandidate.hasChPlayConfigured, isFalse);
        expect(numbalaCandidate.hasAppStoreConfigured, isFalse);
        expect(numbalaCandidate.isFullyConfigured, isFalse);

        final configuredCandidate = results.firstWhere(
          (c) => c.id == 'github.com/escovietnam-vn/fizahub_app',
        );
        expect(configuredCandidate.isFullyConfigured, isTrue);

        final standaloneCandidate = results.firstWhere(
          (c) => c.localPath == p.normalize(standalone.path),
        );
        expect(standaloneCandidate.name, 'custom_client_app');
        expect(standaloneCandidate.hasAndroid, isTrue);
        expect(standaloneCandidate.hasIos, isFalse);

        // Non-mobile repo excluded.
        expect(
          results.any((c) => c.name == 'internal_docs'),
          isFalse,
        );

        // Unconfigured local repos appear before configured ones and remote-only ones.
        final numbalaIndex = results.indexOf(numbalaCandidate);
        final configuredIndex = results.indexOf(configuredCandidate);
        final remoteOnlyIndex = results.indexWhere((c) => !c.hasLocalPath);
        expect(numbalaIndex, lessThan(configuredIndex));
        expect(configuredIndex, lessThan(remoteOnlyIndex));
      },
    );
  });
}
