import 'dart:io';

import 'package:app_management_center/app/models/ch_play_credentials.dart';
import 'package:app_management_center/app/models/ch_play_project.dart';
import 'package:app_management_center/app/models/ch_play_version_snapshot.dart';
import 'package:app_management_center/app/models/release_fastlane_lane.dart';
import 'package:app_management_center/app/models/release_project.dart';
import 'package:app_management_center/app/models/release_script.dart';
import 'package:app_management_center/app/models/release_workflow.dart';
import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_auto_healer_service.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_error_ledger_store.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_workspace_guard.dart';
import 'package:app_management_center/app/services/ch_play_project_inspector_service.dart';
import 'package:app_management_center/app/services/ch_play_version_check_service.dart';
import 'package:app_management_center/app/services/release_note_generation_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/services/release_workflow_service.dart';
import 'package:app_management_center/app/services/script_catalog_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'Android ReleaseWorkflow auto-heals duplicate versionCode on CH Play by bumping, rebuilding AAB, and re-uploading',
    () async {
      final harness = await _AutoHealWorkflowHarness.create(
        deployBehavior: _DeployBehavior.duplicateBuildThenSuccess,
      );
      addTearDown(harness.dispose);

      await harness.prepare();
      final result = await harness.service.start();

      expect(result.isCompleted, isTrue);
      // Initial proposed was 1.2.4+12; duplicate error bumped to 1.2.4+15 (store returned 14).
      expect(result.proposedVersion, '1.2.4+15');
      expect(harness.runner.buildRuns, 2); // initial build + auto-heal rebuild
      expect(harness.runner.deployRuns, 2); // failed attempt + healed retry

      final deployStep = result.steps.firstWhere(
        (s) => s.kind == ReleaseWorkflowStepKind.deploy,
      );
      expect(deployStep.status, ReleaseStepStatus.succeeded);
      expect(deployStep.healAttempts, hasLength(1));
      expect(
        deployStep.healAttempts.single.outcome,
        ReleaseHealAttemptOutcome.fixed,
      );

      expect(harness.ledger.records, hasLength(1));
      expect(
        harness.ledger.records.single.category,
        ReleaseErrorCategory.storeDuplicateBuild,
      );
      expect(
        harness.ledger.records.single.finalOutcome,
        ReleaseErrorFinalOutcome.autoFixed,
      );
    },
  );

  test(
    'Android ReleaseWorkflow records and EXCLUDES store upload permission errors without retrying',
    () async {
      final harness = await _AutoHealWorkflowHarness.create(
        deployBehavior: _DeployBehavior.storePermission403,
      );
      addTearDown(harness.dispose);

      await harness.prepare();
      final result = await harness.service.start();

      expect(result.isCompleted, isFalse);
      expect(harness.runner.buildRuns, 1);
      expect(harness.runner.deployRuns, 1); // ZERO retries!

      final deployStep = result.steps.firstWhere(
        (s) => s.kind == ReleaseWorkflowStepKind.deploy,
      );
      expect(deployStep.status, ReleaseStepStatus.failed);
      expect(deployStep.errorExcluded, isTrue);
      expect(
        deployStep.errorCategory,
        ReleaseErrorCategory.storePermissionExcluded.name,
      );

      expect(harness.ledger.records, hasLength(1));
      expect(harness.ledger.records.single.isExcluded, isTrue);
      expect(
        harness.ledger.records.single.finalOutcome,
        ReleaseErrorFinalOutcome.excludedNoFix,
      );
    },
  );

  test(
    'Android ReleaseWorkflow auto-heals failed control_ver_code.sh parse error by syncing pubspec.yaml directly and continuing',
    () async {
      final harness = await _AutoHealWorkflowHarness.create(
        deployBehavior: _DeployBehavior.succeed,
        failVersionCodeWithParseError: true,
      );
      addTearDown(harness.dispose);

      await harness.prepare();
      final result = await harness.service.start();

      expect(result.isCompleted, isTrue);
      expect(result.proposedVersion, '1.2.4+12');
      final pubspecText = await File(
        p.join(harness.project.path, 'pubspec.yaml'),
      ).readAsString();
      expect(pubspecText, contains('version: 1.2.4+12'));

      final versionStep = result.steps.firstWhere(
        (s) => s.kind == ReleaseWorkflowStepKind.versionCode,
      );
      expect(versionStep.status, ReleaseStepStatus.succeeded);
      expect(versionStep.healAttempts, hasLength(1));
      expect(
        versionStep.healAttempts.single.ruleId,
        'pb_direct_pubspec_version_sync',
      );
      expect(
        versionStep.healAttempts.single.outcome,
        ReleaseHealAttemptOutcome.fixed,
      );

      expect(harness.ledger.records, hasLength(1));
      expect(
        harness.ledger.records.single.category,
        ReleaseErrorCategory.fastlaneEnvironment,
      );
      expect(
        harness.ledger.records.single.ruleId,
        'fastlane_version_script_parse',
      );
      expect(
        harness.ledger.records.single.finalOutcome,
        ReleaseErrorFinalOutcome.autoFixed,
      );
    },
  );
}

enum _DeployBehavior {
  succeed,
  duplicateBuildThenSuccess,
  storePermission403,
}

class _AutoHealWorkflowHarness {
  _AutoHealWorkflowHarness({
    required this.root,
    required this.project,
    required this.runner,
    required this.ledger,
    required this.service,
    required this.releaseProject,
  });

  final Directory root;
  final Directory project;
  final _FakeAutoHealRunner runner;
  final ReleaseErrorLedgerStore ledger;
  final ReleaseWorkflowService service;
  final ReleaseProject releaseProject;

  static Future<_AutoHealWorkflowHarness> create({
    required _DeployBehavior deployBehavior,
    bool failVersionCodeWithParseError = false,
  }) async {
    final root = await Directory.systemTemp.createTemp('amc_wf_heal_test_');
    final project = await Directory(p.join(root.path, 'demo_app')).create();
    final ledgerDir = await Directory(p.join(root.path, 'ledger')).create();
    final snapDir = await Directory(p.join(root.path, 'snaps')).create();

    await File(
      p.join(project.path, 'pubspec.yaml'),
    ).writeAsString('name: demo_app\nversion: 1.2.3+11\n');
    final autoDir = await Directory(p.join(project.path, 'auto')).create();
    for (final name in [
      'control_ver_code.sh',
      'control_ver_name.sh',
      'commit.sh',
      'deploy.sh',
    ]) {
      await File(p.join(autoDir.path, name)).writeAsString('#!/bin/bash\n');
    }
    final fastlaneDir = await Directory(
      p.join(project.path, 'android', 'fastlane'),
    ).create(recursive: true);
    await File(p.join(fastlaneDir.path, 'Fastfile')).writeAsString('''
platform :android do
  lane :build_aab do
  end
  lane :upload_to_chplay do |options|
    skip_build = options[:skip_build]
  end
end
''');

    await _git(project.path, ['init', '-b', 'main']);
    await _git(project.path, ['config', 'user.email', 'test@example.com']);
    await _git(project.path, ['config', 'user.name', 'Test User']);
    await _git(project.path, [
      'remote',
      'add',
      'origin',
      'https://example.com/demo.git',
    ]);
    await _git(project.path, ['add', '.']);
    await _git(project.path, ['commit', '-m', 'init']);

    final catalog = ScriptCatalogService();
    final releaseProject = await catalog.inspect(project.path);
    final runner = _FakeAutoHealRunner(
      deployBehavior: deployBehavior,
      failVersionCodeWithParseError: failVersionCodeWithParseError,
    );
    final ledger = ReleaseErrorLedgerStore(rootDirectory: ledgerDir);
    final guard = ReleaseWorkspaceGuard(snapshotRoot: snapDir);
    final healer = ReleaseAutoHealerService(
      runner: runner,
      ledger: ledger,
      workspaceGuard: guard,
    );
    healer.settings.value = const ReleaseHealerSettings(
      autoCommitHealedAndroidChanges: false,
      aiProvider: ReleaseAiFixProviderKind.disabled,
    );

    var versionCheckCalls = 0;
    final checker = _StubPlayVersionChecker(
      onRefresh: () {
        versionCheckCalls++;
        if (versionCheckCalls == 1) return 11; // initial preflight
        if (deployBehavior == _DeployBehavior.duplicateBuildThenSuccess &&
            versionCheckCalls == 2) {
          return 14; // concurrent release bumped store to 14!
        }
        return 15; // verification succeeds after bump to 15
      },
    );

    final service = ReleaseWorkflowService(
      runner: runner,
      catalog: catalog,
      chPlayInspector: ChPlayProjectInspectorService(),
      chPlayVersionChecker: checker,
      releaseNotesGenerator: ReleaseNoteGenerationService(),
      autoHealer: healer,
      verificationInterval: Duration.zero,
      verificationTimeout: Duration.zero,
    );

    return _AutoHealWorkflowHarness(
      root: root,
      project: project,
      runner: runner,
      ledger: ledger,
      service: service,
      releaseProject: releaseProject,
    );
  }

  Future<ReleaseWorkflowRun> prepare() {
    return service.prepare(
      ReleaseWorkflowConfig(
        project: releaseProject,
        playProject: ChPlayProject(
          id: 'play-demo',
          path: project.path,
          displayName: 'Demo App',
          applicationId: 'com.example.demo',
          track: 'internal',
        ),
        credentials: const ChPlayCredentials(googlePlayJson: '{}'),
        track: 'internal',
        geminiApiKey: '',
        releaseNotePrompt: '',
        uploadListingImages: false,
        validateListingImages: false,
      ),
    );
  }

  void dispose() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  }
}

class _FakeAutoHealRunner extends ReleaseRunnerService {
  _FakeAutoHealRunner({
    required this.deployBehavior,
    this.failVersionCodeWithParseError = false,
  });

  final _DeployBehavior deployBehavior;
  final bool failVersionCodeWithParseError;
  int buildRuns = 0;
  int deployRuns = 0;

  @override
  Future<CommandRunResult> runWithOutput({
    required ReleaseProject project,
    required ReleaseScript script,
    List<String> args = const [],
    Map<String, String> environment = const {},
    bool clearLog = false,
    bool allowDuringWorkflow = false,
    bool trackWorkflowStep = true,
  }) async {
    if (script.kind == ReleaseScriptKind.versionCode) {
      if (failVersionCodeWithParseError) {
        return const CommandRunResult(
          exitCode: 1,
          output:
              "Fetching version codes...\nCould not parse version codes. store='' local=''\nWARNING: fastlane requires your locale to be set to UTF-8.\n",
        );
      }
      await _rewritePubspec(project.path, code: int.parse(args[1]));
    } else if (script.kind == ReleaseScriptKind.versionName) {
      await _rewritePubspec(project.path, name: args[1]);
    }
    return const CommandRunResult(exitCode: 0, output: 'ok\n');
  }

  @override
  Future<CommandRunResult> runFastlaneLaneWithOutput({
    required ReleaseProject project,
    required ReleaseFastlaneLane lane,
    List<String> args = const [],
    Map<String, String> environment = const {},
    bool clearLog = false,
    bool allowDuringWorkflow = false,
    bool trackWorkflowStep = true,
  }) async {
    if (lane.name == 'build_aab') {
      buildRuns++;
      final aab = File(
        p.join(
          project.path,
          'build/app/outputs/bundle/release/app-release.aab',
        ),
      );
      await aab.parent.create(recursive: true);
      await aab.writeAsString('aab-$buildRuns');
      return CommandRunResult(exitCode: 0, output: 'ARC_AAB_PATH:${aab.path}\n');
    }

    if (lane.name == 'upload_to_chplay') {
      deployRuns++;
      if (deployBehavior == _DeployBehavior.storePermission403) {
        return const CommandRunResult(
          exitCode: 1,
          output:
              '[!] Google::Apis::ClientError: forbidden: The caller does not have permission',
        );
      }
      if (deployBehavior == _DeployBehavior.duplicateBuildThenSuccess &&
          deployRuns == 1) {
        return const CommandRunResult(
          exitCode: 1,
          output:
              '[!] Google Api Error: Version code 12 has already been used.',
        );
      }
      return const CommandRunResult(exitCode: 0, output: 'uploaded\n');
    }
    return const CommandRunResult(exitCode: 0, output: 'ok\n');
  }
}

class _StubPlayVersionChecker extends ChPlayVersionCheckService {
  _StubPlayVersionChecker({required this.onRefresh})
    : super(
        inspector: ChPlayProjectInspectorService(),
        runner: ReleaseRunnerService(),
      );

  final int Function() onRefresh;

  @override
  Future<ChPlayVersionSnapshot> refreshProject({
    required ChPlayProject project,
    required ChPlayCredentials credentials,
    bool clearLog = true,
    bool allowDuringWorkflow = false,
    bool trackWorkflowStep = true,
  }) async {
    final code = onRefresh();
    return ChPlayVersionSnapshot(
      lastCheckedAt: DateTime.now(),
      status: ChPlayComparisonStatus.upToDate,
      storeVersionCode: code,
      message: 'ok',
    );
  }
}

Future<void> _rewritePubspec(String projectPath, {String? name, int? code}) async {
  final file = File(p.join(projectPath, 'pubspec.yaml'));
  final raw = await file.readAsString();
  final match = RegExp(r'^version:\s*([^+\s]+)\+(\d+)', multiLine: true)
      .firstMatch(raw)!;
  final nextName = name ?? match.group(1)!;
  final nextCode = code ?? int.parse(match.group(2)!);
  await file.writeAsString(
    raw.replaceRange(match.start, match.end, 'version: $nextName+$nextCode'),
  );
}

Future<void> _git(String dir, List<String> args) async {
  final result = await Process.run('git', args, workingDirectory: dir);
  if (result.exitCode != 0) {
    throw StateError('git ${args.join(' ')} failed: ${result.stderr}');
  }
}
