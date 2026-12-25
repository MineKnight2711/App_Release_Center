import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/cli_agent_release_fix_provider.dart';
import 'package:app_management_center/app/modules/release_healer/services/gemini_release_fix_provider.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_ai_fix_provider.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_auto_healer_service.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_error_ledger_store.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_workspace_guard.dart';
import 'package:app_management_center/app/services/gemini_env_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _FakeAiProvider implements ReleaseAiFixProvider {
  _FakeAiProvider(this.proposal);

  final ReleaseFixProposal? proposal;
  int calls = 0;

  @override
  ReleaseAiFixProviderKind get kind => ReleaseAiFixProviderKind.geminiApi;

  @override
  Future<ReleaseFixProposal?> diagnoseAndPropose({
    required ReleaseHealContext context,
    required ReleaseErrorDiagnosis diagnosis,
    required String rawOutput,
    required ReleaseHealerSettings settings,
  }) async {
    calls++;
    return proposal;
  }
}

void main() {
  late Directory tempRoot;
  late Directory projectDir;
  late Directory ledgerDir;
  late Directory snapshotDir;
  late ReleaseRunnerService runner;
  late ReleaseErrorLedgerStore ledger;
  late ReleaseWorkspaceGuard guard;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('amc_healer_svc_test_');
    projectDir = await Directory(p.join(tempRoot.path, 'project')).create();
    ledgerDir = await Directory(p.join(tempRoot.path, 'ledger')).create();
    snapshotDir = await Directory(p.join(tempRoot.path, 'snapshots')).create();
    runner = ReleaseRunnerService();
    ledger = ReleaseErrorLedgerStore(rootDirectory: ledgerDir);
    guard = ReleaseWorkspaceGuard(snapshotRoot: snapshotDir);
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test(
    'EXCLUDED store permission error is recorded, never retried, and never sent to AI',
    () async {
      final fakeAi = _FakeAiProvider(
        const ReleaseFixProposal(
          strategy: ReleaseHealStrategy.geminiApi,
          ruleId: 'should_not_run',
          diagnosisSummary: 'Should never run',
          category: ReleaseErrorCategory.gradleBuild,
        ),
      );
      final healer = ReleaseAutoHealerService(
        runner: runner,
        ledger: ledger,
        workspaceGuard: guard,
        aiProviders: [fakeAi],
      );

      var attempts = 0;
      final result = await healer.runWithHealing<String>(
        context: ReleaseHealContext(
          projectPath: projectDir.path,
          projectName: 'DemoApp',
          platform: ReleaseHealPlatform.android,
          flowSource: ReleaseHealFlowSource.androidWorkflow,
          stepLabel: 'Deploy CH Play',
          commandLabel: 'fastlane android upload_to_chplay',
          isUploadStep: true,
        ),
        execute: (attempt, state) async {
          attempts++;
          return const HealedAttemptOutput<String>(
            succeeded: false,
            output:
                'Google::Apis::ClientError: forbidden: The caller does not have permission',
            exitCode: 1,
            errorMessage: 'Deploy CH Play lỗi',
          );
        },
      );

      expect(result.succeeded, isFalse);
      expect(attempts, 1); // ZERO retries!
      expect(fakeAi.calls, 0); // AI NEVER invoked!
      expect(
        result.diagnosis?.category,
        ReleaseErrorCategory.storePermissionExcluded,
      );
      expect(result.errorRecord?.isExcluded, isTrue);
      expect(
        result.errorRecord?.finalOutcome,
        ReleaseErrorFinalOutcome.excludedNoFix,
      );
      expect(ledger.records.length, 1);
    },
  );

  test(
    'Tier 1 playbook automatically bumps duplicate Android versionCode, triggers rebuild hook, and retries',
    () async {
      final pubspec = File(p.join(projectDir.path, 'pubspec.yaml'));
      await pubspec.writeAsString('name: demo\nversion: 1.2.0+10\n');
      final changelogDir = await Directory(
        p.join(
          projectDir.path,
          'android/fastlane/metadata/android/vi/changelogs',
        ),
      ).create(recursive: true);
      await File(
        p.join(changelogDir.path, 'default.txt'),
      ).writeAsString('Cải thiện hiệu năng.\n');

      final healer = ReleaseAutoHealerService(
        runner: runner,
        ledger: ledger,
        workspaceGuard: guard,
      );

      int? rebuiltForCode;
      final result = await healer.runWithHealing<String>(
        context: ReleaseHealContext(
          projectPath: projectDir.path,
          projectName: 'DemoApp',
          platform: ReleaseHealPlatform.android,
          flowSource: ReleaseHealFlowSource.androidWorkflow,
          stepLabel: 'Deploy CH Play',
          commandLabel: 'fastlane android upload_to_chplay',
          isUploadStep: true,
          currentVersionCode: 10,
          queryLatestAndroidVersionCode: () async => 12,
        ),
        onMutationApplied: (mutation) async {
          rebuiltForCode = mutation.proposal.newVersionCode;
        },
        execute: (attempt, state) async {
          if (attempt == 1) {
            return const HealedAttemptOutput<String>(
              succeeded: false,
              output:
                  'Google Api Error: Version code 10 has already been used.',
              exitCode: 1,
            );
          }
          return const HealedAttemptOutput<String>(
            succeeded: true,
            value: 'uploaded',
            output: 'Upload succeeded!',
            exitCode: 0,
          );
        },
      );

      expect(result.succeeded, isTrue);
      expect(result.attemptsRun, 2);
      expect(rebuiltForCode, 13);
      expect(await pubspec.readAsString(), contains('version: 1.2.0+13'));
      expect(
        await File(p.join(changelogDir.path, '13.txt')).exists(),
        isTrue,
      );
      expect(
        result.errorRecord?.finalOutcome,
        ReleaseErrorFinalOutcome.autoFixed,
      );
      expect(
        result.errorRecord?.category,
        ReleaseErrorCategory.storeDuplicateBuild,
      );
    },
  );

  test(
    'Tier 1 transient network error NEVER blindly retries an upload step',
    () async {
      final healer = ReleaseAutoHealerService(
        runner: runner,
        ledger: ledger,
        workspaceGuard: guard,
        transientBackoff: Duration.zero,
      );
      healer.settings.value = const ReleaseHealerSettings(
        aiProvider: ReleaseAiFixProviderKind.disabled,
      );

      var attempts = 0;
      final result = await healer.runWithHealing<void>(
        context: ReleaseHealContext(
          projectPath: projectDir.path,
          projectName: 'DemoApp',
          platform: ReleaseHealPlatform.android,
          flowSource: ReleaseHealFlowSource.androidWorkflow,
          stepLabel: 'Deploy CH Play',
          commandLabel: 'fastlane android upload_to_chplay',
          isUploadStep: true,
        ),
        execute: (attempt, state) async {
          attempts++;
          return const HealedAttemptOutput<void>(
            succeeded: false,
            output: 'Net::ReadTimeout while uploading bundle',
            exitCode: 1,
          );
        },
      );

      expect(result.succeeded, isFalse);
      expect(attempts, 1);
    },
  );

  test(
    'Tier 2 Gemini API proposes Dart patch, asks approval in tieredConfirm mode, applies & succeeds',
    () async {
      final dartFile = File(p.join(projectDir.path, 'lib', 'main.dart'));
      await dartFile.parent.create(recursive: true);
      await dartFile.writeAsString('void main() {\n  print(unknownVar);\n}\n');
      await File(
        p.join(projectDir.path, 'pubspec.yaml'),
      ).writeAsString('name: demo\nversion: 1.0.0+1\n');

      // Spin up a local mock HTTP server imitating Gemini Interactions API.
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((request) async {
        final bodyText = await utf8.decoder.bind(request).join();
        expect(bodyText, contains('unknownVar'));
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'output_text': jsonEncode({
                'cannotAutoFixReason': null,
                'diagnosisSummary': 'Sửa tên biến chưa khai báo trong lib/main.dart.',
                'category': 'flutterPubOrCodegen',
                'confidence': 0.92,
                'filePatches': [
                  {
                    'relativePath': 'lib/main.dart',
                    'searchBlock': 'print(unknownVar);',
                    'replaceBlock': "print('fixed');",
                    'reason': 'Thay biến lỗi bằng chuỗi hợp lệ.',
                    'isNewFile': false,
                  },
                ],
                'preRetryCommands': [],
              }),
            }),
          );
        await request.response.close();
      });

      final geminiProvider = GeminiReleaseFixProvider(
        geminiEnv: GeminiEnvService(rootDirectory: tempRoot),
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/interactions'),
      );
      final healer = ReleaseAutoHealerService(
        runner: runner,
        ledger: ledger,
        workspaceGuard: guard,
        aiProviders: [geminiProvider],
      );

      var approvalAsked = false;
      final result = await healer.runWithHealing<String>(
        context: ReleaseHealContext(
          projectPath: projectDir.path,
          projectName: 'DemoApp',
          platform: ReleaseHealPlatform.android,
          flowSource: ReleaseHealFlowSource.androidWorkflow,
          stepLabel: 'Build AAB',
          commandLabel: 'fastlane android build_aab',
          geminiApiKeyOverride: 'test-gemini-key',
        ),
        requestApproval: (diagnosis, proposal) async {
          approvalAsked = true;
          expect(proposal.filePatches.length, 1);
          return ReleaseFixApprovalDecision.applyAndRetry;
        },
        execute: (attempt, state) async {
          final current = await dartFile.readAsString();
          if (current.contains('unknownVar')) {
            return const HealedAttemptOutput<String>(
              succeeded: false,
              output:
                  "lib/main.dart:2:9: Error: Undefined name 'unknownVar'.",
              exitCode: 1,
            );
          }
          return const HealedAttemptOutput<String>(
            succeeded: true,
            value: 'built.aab',
            output: 'Built successfully',
            exitCode: 0,
          );
        },
      );

      expect(approvalAsked, isTrue);
      expect(result.succeeded, isTrue);
      expect(await dartFile.readAsString(), contains("print('fixed');"));
      expect(
        result.errorRecord?.finalOutcome,
        ReleaseErrorFinalOutcome.fixedWithApproval,
      );
    },
  );

  test(
    'Tier 2 fullAuto automatically rolls back AI source patch when retry still fails',
    () async {
      final dartFile = File(p.join(projectDir.path, 'lib', 'main.dart'));
      await dartFile.parent.create(recursive: true);
      const original = 'void main() {\n  print(broken);\n}\n';
      await dartFile.writeAsString(original);

      final fakeAi = _FakeAiProvider(
        const ReleaseFixProposal(
          strategy: ReleaseHealStrategy.geminiApi,
          ruleId: 'gemini_ai_dart',
          diagnosisSummary: 'Thử vá biến broken',
          category: ReleaseErrorCategory.flutterPubOrCodegen,
          confidence: 0.9,
          filePatches: [
            ReleaseFilePatch(
              relativePath: 'lib/main.dart',
              searchBlock: 'print(broken);',
              replaceBlock: 'print(stillBroken);',
            ),
          ],
        ),
      );
      final healer = ReleaseAutoHealerService(
        runner: runner,
        ledger: ledger,
        workspaceGuard: guard,
        aiProviders: [fakeAi],
      );
      healer.settings.value = const ReleaseHealerSettings(
        autonomyMode: ReleaseHealAutonomyMode.fullAuto,
        maxRetriesPerStep: 1,
        rollbackOnFailedAiRetry: true,
      );

      final result = await healer.runWithHealing<void>(
        context: ReleaseHealContext(
          projectPath: projectDir.path,
          projectName: 'DemoApp',
          platform: ReleaseHealPlatform.android,
          flowSource: ReleaseHealFlowSource.fastlaneLane,
          stepLabel: 'build_aab',
          commandLabel: 'fastlane android build_aab',
        ),
        execute: (attempt, state) async {
          return const HealedAttemptOutput<void>(
            succeeded: false,
            output: "lib/main.dart:2:9: Error: Undefined name 'broken'.",
            exitCode: 1,
          );
        },
      );

      expect(result.succeeded, isFalse);
      // File MUST be restored to exact original content!
      expect(await dartFile.readAsString(), original);
      expect(
        result.healAttempts.last.outcome,
        ReleaseHealAttemptOutcome.rolledBack,
      );
    },
  );

  test(
    'CLI Agent provider immediately reverts & blocks when CLI edits a forbidden secret file',
    () async {
      final envProps = File(
        p.join(projectDir.path, 'android', 'env.properties'),
      );
      await envProps.parent.create(recursive: true);
      await envProps.writeAsString('STORE_PASSWORD=original\n');

      var statusCall = 0;
      final cliProvider = CliAgentReleaseFixProvider(
        kind: ReleaseAiFixProviderKind.claudeCli,
        workspaceGuard: guard,
        processRunner: (exe, args, cwd, timeout) async {
          if (exe == 'git' && args.first == 'status') {
            statusCall++;
            return CliAgentProcessResult(
              exitCode: 0,
              stdout: statusCall == 1 ? '' : ' M android/env.properties\n',
              stderr: '',
            );
          }
          if (exe == 'git' && args.first == 'ls-files') {
            return const CliAgentProcessResult(
              exitCode: 1,
              stdout: '',
              stderr: '',
            );
          }
          // Simulate rogue CLI modifying forbidden env.properties.
          await envProps.writeAsString('STORE_PASSWORD=hacked\n');
          return const CliAgentProcessResult(
            exitCode: 0,
            stdout: 'Edited env.properties',
            stderr: '',
          );
        },
      );

      await expectLater(
        () => cliProvider.diagnoseAndPropose(
          context: ReleaseHealContext(
            projectPath: projectDir.path,
            projectName: 'DemoApp',
            platform: ReleaseHealPlatform.android,
            flowSource: ReleaseHealFlowSource.androidWorkflow,
            stepLabel: 'Build AAB',
            commandLabel: 'fastlane android build_aab',
          ),
          diagnosis: const ReleaseErrorDiagnosis(
            category: ReleaseErrorCategory.gradleBuild,
            ruleId: 'gradle_config_or_dependency_error',
            fingerprint: 'abc',
            title: 'Gradle error',
            summary: 'Error',
            isExcluded: false,
          ),
          rawOutput: 'Execution failed for task :app:bundleRelease',
          settings: const ReleaseHealerSettings(
            aiProvider: ReleaseAiFixProviderKind.claudeCli,
            customCliPath: '/fake/claude',
          ),
        ),
        throwsA(isA<StateError>()),
      );
    },
  );
}
