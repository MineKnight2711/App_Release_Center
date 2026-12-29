import 'dart:async';
import 'dart:io';

import 'package:app_management_center/app/modules/flutter_migration/models/migration_models.dart';
import 'package:app_management_center/app/modules/flutter_migration/models/migration_profile.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/migration_workspace_applier.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempRoot;
  late Directory projectDir;
  late Directory storageDir;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('amc_mig_applier_test_');
    projectDir = Directory(p.join(tempRoot.path, 'proj'))..createSync();
    storageDir = Directory(p.join(tempRoot.path, 'storage'))..createSync();
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  MigrationFileChange makeChange(
    String rel,
    String original,
    String proposed,
  ) {
    final f = File(p.joinAll([projectDir.path, ...rel.split('/')]));
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(original);
    return MigrationFileChange(
      relativePath: rel,
      ruleGroup: MigrationRuleGroupId.gradleAndroid,
      packageRoot: '.',
      existedBefore: true,
      originalContent: original,
      proposedContent: proposed,
      summaryReasons: const ['test update'],
    );
  }

  test('refuses to apply when any file was modified externally after scan', () async {
    final c1 = makeChange('lib/a.dart', 'old a\n', 'new a\n');
    final c2 = makeChange('lib/b.dart', 'old b\n', 'new b\n');

    // External modification outside AMC after previewing diff
    File(p.join(projectDir.path, 'lib/b.dart')).writeAsStringSync('edited externally!\n');

    final applier = MigrationWorkspaceApplier(storageRoot: storageDir);
    final report = await applier.applyChanges(
      projectPath: projectDir.path,
      projectName: 'proj',
      changes: [c1, c2],
    );

    expect(report.succeeded, isFalse);
    expect(report.failedDueToExternalChange, isTrue);
    expect(report.staleFiles, ['lib/b.dart']);
    // Must not touch lib/a.dart either!
    expect(File(p.join(projectDir.path, 'lib/a.dart')).readAsStringSync(), 'old a\n');
    expect(
      File(p.join(projectDir.path, 'lib/b.dart')).readAsStringSync(),
      'edited externally!\n',
    );
  });

  test('rolls back already-written files when a mid-batch partial write fails', () async {
    final c1 = makeChange('lib/first.dart', 'orig 1\r\n', 'patched 1\r\n');
    final c2 = makeChange('lib/second.dart', 'orig 2\n', 'patched 2\n');

    final applier = MigrationWorkspaceApplier(
      storageRoot: storageDir,
      beforeWriteFileHook: (rel, index) async {
        if (index == 1) {
          throw const FileSystemException('Simulated disk full on second file');
        }
      },
    );

    final report = await applier.applyChanges(
      projectPath: projectDir.path,
      projectName: 'proj',
      changes: [c1, c2],
    );

    expect(report.succeeded, isFalse);
    expect(report.rolledBackFiles, ['lib/first.dart']);
    expect(
      File(p.join(projectDir.path, 'lib/first.dart')).readAsStringSync(),
      'orig 1\r\n',
    );
    expect(
      File(p.join(projectDir.path, 'lib/second.dart')).readAsStringSync(),
      'orig 2\n',
    );
  });

  test('content-matched undo restores unmodified files and preserves post-apply manual edits', () async {
    final c1 = makeChange('lib/unchanged_after_apply.dart', 'v1\r\n', 'v2\r\n');
    final c2 = makeChange('lib/user_edited_later.dart', 'v1\n', 'v2\n');

    final applier = MigrationWorkspaceApplier(storageRoot: storageDir);
    final applyReport = await applier.applyChanges(
      projectPath: projectDir.path,
      projectName: 'proj',
      changes: [c1, c2],
    );
    expect(applyReport.succeeded, isTrue);
    expect(
      File(p.join(projectDir.path, 'lib/unchanged_after_apply.dart')).readAsStringSync(),
      'v2\r\n',
    );

    // User manually edits one file after AMC applied patches
    File(p.join(projectDir.path, 'lib/user_edited_later.dart'))
        .writeAsStringSync('v2 + manual user fix\n');

    // Instantiate fresh applier (simulating AMC restart)
    final freshApplier = MigrationWorkspaceApplier(storageRoot: storageDir);
    final runs = await freshApplier.listBackupRuns(projectDir.path);
    expect(runs, hasLength(1));
    expect(runs.first.runId, applyReport.runId);

    final undo = await freshApplier.undoRun(
      runId: applyReport.runId,
      projectPath: projectDir.path,
    );
    expect(undo.succeeded, isTrue);
    expect(undo.restoredFiles, ['lib/unchanged_after_apply.dart']);
    expect(undo.skippedModifiedFiles, ['lib/user_edited_later.dart']);

    // Unmodified file reverted cleanly (including CRLF); manually edited file preserved!
    expect(
      File(p.join(projectDir.path, 'lib/unchanged_after_apply.dart')).readAsStringSync(),
      'v1\r\n',
    );
    expect(
      File(p.join(projectDir.path, 'lib/user_edited_later.dart')).readAsStringSync(),
      'v2 + manual user fix\n',
    );
  });

  test('enforces exclusive workspace lock against concurrent writers', () async {
    final applier = MigrationWorkspaceApplier(storageRoot: storageDir);
    final gate = Completer<void>();

    final first = applier.withWorkspaceLock(projectDir.path, () async {
      await gate.future;
      return 'done';
    });

    // Give event loop a tick so lock is acquired
    await Future<void>.delayed(const Duration(milliseconds: 20));

    await expectLater(
      applier.withWorkspaceLock(projectDir.path, () async => 'second'),
      throwsA(isA<MigrationWorkspaceLockException>()),
    );

    gate.complete();
    expect(await first, 'done');

    // Lock is released afterwards
    expect(
      await applier.withWorkspaceLock(projectDir.path, () async => 'third'),
      'third',
    );
  });
}
