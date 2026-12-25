import 'dart:io';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_workspace_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempRoot;
  late Directory projectDir;
  late Directory snapshotDir;
  late ReleaseWorkspaceGuard guard;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('amc_guard_test_');
    projectDir = await Directory(p.join(tempRoot.path, 'app')).create();
    snapshotDir = await Directory(p.join(tempRoot.path, 'snapshots')).create();
    guard = ReleaseWorkspaceGuard(snapshotRoot: snapshotDir);
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('blocks path traversal, absolute paths, and sensitive credential files', () {
    const forbidden = [
      '../outside.dart',
      '/etc/passwd',
      r'C:\Windows\System32\cmd.exe',
      '.git/config',
      '.env',
      '.env.production',
      'android/env.properties',
      'android/key.properties',
      'android/fastlane/keys/release.jks',
      'android/app/upload.keystore',
      'ios/AuthKey_ABC.p8',
      'ios/Runner/GoogleService-Info.plist',
      'android/app/google-services.json',
      'keys/google-play-service-account.json',
    ];
    for (final path in forbidden) {
      expect(
        ReleaseWorkspaceGuard.isForbiddenPath(path),
        isTrue,
        reason: 'Expected $path to be forbidden',
      );
    }

    const allowed = [
      'pubspec.yaml',
      'lib/main.dart',
      'android/app/build.gradle.kts',
      'android/gradle.properties',
      'ios/Podfile',
      'android/fastlane/metadata/android/vi/changelogs/10.txt',
    ];
    for (final path in allowed) {
      expect(
        ReleaseWorkspaceGuard.isForbiddenPath(path),
        isFalse,
        reason: 'Expected $path to be allowed',
      );
    }
  });

  test('enforces strict maintenance command allowlist', () {
    expect(
      ReleaseWorkspaceGuard.isAllowedMaintenanceCommand(
        const ReleaseMaintenanceCommand(
          executable: 'flutter',
          arguments: ['pub', 'get'],
        ),
      ),
      isTrue,
    );
    expect(
      ReleaseWorkspaceGuard.isAllowedMaintenanceCommand(
        const ReleaseMaintenanceCommand(
          executable: 'pod',
          arguments: ['install', '--repo-update'],
          workingSubdirectory: 'ios',
        ),
      ),
      isTrue,
    );
    expect(
      ReleaseWorkspaceGuard.isAllowedMaintenanceCommand(
        const ReleaseMaintenanceCommand(
          executable: 'bash',
          arguments: ['-c', 'rm -rf /'],
        ),
      ),
      isFalse,
    );
    expect(
      ReleaseWorkspaceGuard.isAllowedMaintenanceCommand(
        const ReleaseMaintenanceCommand(
          executable: 'flutter',
          arguments: ['clean', '&&', 'whoami'],
        ),
      ),
      isFalse,
    );
  });

  test('applies patches with per-file snapshot and rolls back without touching other user files', () async {
    final pubspec = File(p.join(projectDir.path, 'pubspec.yaml'));
    await pubspec.writeAsString('name: demo\nversion: 1.0.0+5\n');

    final userWorkInProgress = File(p.join(projectDir.path, 'lib', 'wip.dart'));
    await userWorkInProgress.parent.create(recursive: true);
    await userWorkInProgress.writeAsString('// user uncommitted work\n');

    final applyResult = await guard.applyPatches(
      projectPath: projectDir.path,
      patches: const [
        ReleaseFilePatch(
          relativePath: 'pubspec.yaml',
          searchBlock: 'version: 1.0.0+5',
          replaceBlock: 'version: 1.0.0+6',
          reason: 'Bump versionCode',
        ),
        ReleaseFilePatch(
          relativePath: 'android/fastlane/metadata/android/vi/changelogs/6.txt',
          searchBlock: '',
          replaceBlock: 'Bug fixes\n',
          reason: 'Create changelog',
          isNewFile: true,
        ),
      ],
    );

    expect(await pubspec.readAsString(), contains('version: 1.0.0+6'));
    final createdChangelog = File(
      p.join(
        projectDir.path,
        'android/fastlane/metadata/android/vi/changelogs/6.txt',
      ),
    );
    expect(await createdChangelog.exists(), isTrue);
    expect(await guard.snapshotExists(applyResult.snapshotId), isTrue);

    // Roll back ONLY healed files.
    final restored = await guard.rollbackSnapshot(applyResult.snapshotId);
    expect(restored.length, 2);
    expect(await pubspec.readAsString(), 'name: demo\nversion: 1.0.0+5\n');
    expect(await createdChangelog.exists(), isFalse);
    // User's unrelated dirty file MUST remain intact!
    expect(
      await userWorkInProgress.readAsString(),
      '// user uncommitted work\n',
    );
  });

  test('validates all patches atomically before writing any file', () async {
    final fileA = File(p.join(projectDir.path, 'lib', 'a.dart'));
    await fileA.parent.create(recursive: true);
    await fileA.writeAsString('final x = 1;\n');

    await expectLater(
      () => guard.applyPatches(
        projectPath: projectDir.path,
        patches: const [
          ReleaseFilePatch(
            relativePath: 'lib/a.dart',
            searchBlock: 'final x = 1;',
            replaceBlock: 'final x = 2;',
          ),
          ReleaseFilePatch(
            relativePath: 'android/env.properties',
            searchBlock: 'A=1',
            replaceBlock: 'A=2',
          ),
        ],
      ),
      throwsA(isA<ReleaseWorkspaceGuardException>()),
    );

    // File A must remain unmodified because second patch was rejected.
    expect(await fileA.readAsString(), 'final x = 1;\n');
  });
}
