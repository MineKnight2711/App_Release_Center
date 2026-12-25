import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/models/app_store_credentials.dart';
import 'package:app_management_center/app/models/app_store_project.dart';
import 'package:app_management_center/app/models/ios_release.dart';
import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_auto_healer_service.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_error_ledger_store.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_workspace_guard.dart';
import 'package:app_management_center/app/services/ios_release_workflow_service.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'iOS build auto-heals Podfile.lock out-of-sync, refreshes sourceHash, and completes IPA build',
    () async {
      final harness = await _IosHealHarness.create(
        failFirstIpaWithPodfile: true,
      );
      addTearDown(harness.dispose);

      final run = await harness.service.prepare(
        project: harness.project,
        settings: harness.settings,
      );
      await harness.service.build(run);

      expect(run.status, IosReleaseStatus.built);
      expect(harness.runner.ipaBuildCalls, 2);
      expect(
        harness.maintenanceCommands,
        containsAll(['flutter pub get', '[ios] pod install --repo-update']),
      );
      expect(run.steps.any((s) => s['action'] == 'auto_heal'), isTrue);
      expect(harness.ledger.records, hasLength(1));
      expect(
        harness.ledger.records.single.category,
        ReleaseErrorCategory.cocoapodsPodfile,
      );
      expect(
        harness.ledger.records.single.finalOutcome,
        ReleaseErrorFinalOutcome.autoFixed,
      );
    },
    skip: !Platform.isMacOS,
  );

  test(
    'iOS upload auto-heals duplicate build number by bumping buildNumber, rebuilding IPA, and re-uploading',
    () async {
      final harness = await _IosHealHarness.create(
        simulateDuplicateBuildOnUpload: true,
      );
      addTearDown(harness.dispose);

      final run = await harness.service.prepare(
        project: harness.project,
        settings: harness.settings,
      );
      expect(run.buildNumber, 21);
      await harness.service.build(run);
      expect(harness.runner.ipaBuildCalls, 1);

      await harness.service.upload(run);

      expect(run.buildNumber, 26); // Apple reported 25 -> bumped to 26!
      expect(harness.runner.ipaBuildCalls, 2); // rebuilt with build 26
      expect(run.status, IosReleaseStatus.processing);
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
    'iOS upload EXCLUDES App Store Connect permission errors without retrying',
    () async {
      final harness = await _IosHealHarness.create(
        failUploadWithPermissionDenied: true,
      );
      addTearDown(harness.dispose);

      final run = await harness.service.prepare(
        project: harness.project,
        settings: harness.settings,
      );
      await harness.service.build(run);

      await expectLater(
        () => harness.service.upload(run),
        throwsA(isA<StateError>()),
      );

      expect(harness.runner.uploadCalls, 1); // ZERO retries!
      expect(harness.ledger.records, hasLength(1));
      expect(
        harness.ledger.records.single.category,
        ReleaseErrorCategory.storePermissionExcluded,
      );
      expect(harness.ledger.records.single.isExcluded, isTrue);
      expect(
        harness.ledger.records.single.finalOutcome,
        ReleaseErrorFinalOutcome.excludedNoFix,
      );
    },
  );
}

class _IosHealHarness {
  _IosHealHarness({
    required this.tempRoot,
    required this.project,
    required this.settings,
    required this.runner,
    required this.ledger,
    required this.service,
    required this.maintenanceCommands,
  });

  final Directory tempRoot;
  final AppStoreProject project;
  final IosReleaseSettings settings;
  final _FakeIosHealRunner runner;
  final ReleaseErrorLedgerStore ledger;
  final IosReleaseWorkflowService service;
  final List<String> maintenanceCommands;

  static Future<_IosHealHarness> create({
    bool failFirstIpaWithPodfile = false,
    bool simulateDuplicateBuildOnUpload = false,
    bool failUploadWithPermissionDenied = false,
  }) async {
    final tempRoot = await Directory.systemTemp.createTemp('amc_ios_heal_');
    final projectDir = await Directory(p.join(tempRoot.path, 'ios_app')).create();
    final runsDir = await Directory(p.join(tempRoot.path, 'runs')).create();
    final ledgerDir = await Directory(p.join(tempRoot.path, 'ledger')).create();
    final snapDir = await Directory(p.join(tempRoot.path, 'snaps')).create();

    await File(
      p.join(projectDir.path, 'pubspec.yaml'),
    ).writeAsString('name: demo\nversion: 1.2.3+20\n');
    await File(
      p.join(projectDir.path, 'lib', 'main.dart'),
    ).create(recursive: true);
    await Directory(p.join(projectDir.path, 'ios')).create(recursive: true);
    await File(
      p.join(projectDir.path, 'ios', 'Podfile.lock'),
    ).writeAsString('PODS: v1\n');

    final project = AppStoreProject(
      id: 'ios-demo',
      path: projectDir.path,
      displayName: 'Demo iOS',
      bundleId: 'com.example.demo',
    );
    const settings = IosReleaseSettings(teamId: 'TEAM123456');

    final runner = _FakeIosHealRunner(
      projectDir: projectDir,
      failFirstIpaWithPodfile: failFirstIpaWithPodfile,
      simulateDuplicateBuildOnUpload: simulateDuplicateBuildOnUpload,
      failUploadWithPermissionDenied: failUploadWithPermissionDenied,
    );
    final ledger = ReleaseErrorLedgerStore(rootDirectory: ledgerDir);
    final guard = ReleaseWorkspaceGuard(snapshotRoot: snapDir);
    final maintenanceCommands = <String>[];

    final healer = ReleaseAutoHealerService(
      runner: runner,
      ledger: ledger,
      workspaceGuard: guard,
      maintenanceExecutor: (projectPath, cmd) async {
        maintenanceCommands.add(cmd.displayCommand);
        // Simulate pod install updating Podfile.lock (testing sourceHash refresh!).
        if (cmd.executable == 'pod') {
          await File(
            p.join(projectPath, 'ios', 'Podfile.lock'),
          ).writeAsString('PODS: v2-synced\n');
        }
        return const CommandRunResult(exitCode: 0, output: 'pod synced\n');
      },
    );
    healer.settings.value = const ReleaseHealerSettings(
      aiProvider: ReleaseAiFixProviderKind.disabled,
    );

    final service = IosReleaseWorkflowService(
      runner: runner,
      credentials: (_) async => const AppStoreCredentials(
        keyId: 'KEYID',
        issuerId: 'ISSUERID',
        p8PrivateKey: '-----BEGIN PRIVATE KEY-----\nTEST\n-----END PRIVATE KEY-----',
        teamId: 'TEAM123456',
      ),
      autoHealer: healer,
      root: runsDir,
      isMacOS: () => true,
    );

    return _IosHealHarness(
      tempRoot: tempRoot,
      project: project,
      settings: settings,
      runner: runner,
      ledger: ledger,
      service: service,
      maintenanceCommands: maintenanceCommands,
    );
  }

  void dispose() {
    if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
  }
}

class _FakeIosHealRunner extends ReleaseRunnerService {
  _FakeIosHealRunner({
    required this.projectDir,
    required this.failFirstIpaWithPodfile,
    required this.simulateDuplicateBuildOnUpload,
    required this.failUploadWithPermissionDenied,
  });

  final Directory projectDir;
  final bool failFirstIpaWithPodfile;
  final bool simulateDuplicateBuildOnUpload;
  final bool failUploadWithPermissionDenied;

  int ipaBuildCalls = 0;
  int uploadCalls = 0;
  int queryCalls = 0;
  int _lastBuiltNumber = 21;

  @override
  String resolveFlutterExecutable() => 'flutter';
  @override
  String resolveFastlaneExecutable() => 'fastlane';
  @override
  String? resolveBundleExecutable() => 'bundle';

  @override
  Future<CommandRunResult> runCommandWithOutput({
    required String workingDirectory,
    required String statusLabel,
    required String activePath,
    required String executable,
    List<String> arguments = const [],
    List<String>? displayArguments,
    Map<String, String> environment = const {},
    bool clearLog = false,
    String? projectName,
    bool allowDuringWorkflow = false,
    bool trackWorkflowStep = true,
  }) async {
    if (executable == 'git') {
      if (arguments.first == 'rev-parse') {
        return const CommandRunResult(exitCode: 0, output: 'abc123\n');
      }
      if (arguments.first == 'status') {
        return const CommandRunResult(exitCode: 0, output: '');
      }
      if (arguments.first == 'ls-files') {
        return const CommandRunResult(
          exitCode: 0,
          output: 'pubspec.yaml\u0000lib/main.dart\u0000ios/Podfile.lock\u0000',
        );
      }
    }

    if (executable == '/usr/bin/xcodebuild') {
      if (arguments.contains('-version')) {
        return const CommandRunResult(exitCode: 0, output: 'Xcode 16.0\n');
      }
      return CommandRunResult(
        exitCode: 0,
        output: jsonEncode([
          {
            'buildSettings': {
              'PRODUCT_TYPE': 'com.apple.product-type.application',
              'PRODUCT_BUNDLE_IDENTIFIER': 'com.example.demo',
              'DEVELOPMENT_TEAM': 'TEAM123456',
            },
          },
        ]),
      );
    }

    if (executable == '/usr/bin/security') {
      return const CommandRunResult(
        exitCode: 0,
        output: '1) ABC "Apple Distribution: Demo (TEAM123456)"\n',
      );
    }

    if (executable == 'flutter' &&
        arguments.length >= 2 &&
        arguments[0] == 'build' &&
        arguments[1] == 'ipa') {
      ipaBuildCalls++;
      for (final arg in arguments) {
        if (arg.startsWith('--build-number=')) {
          _lastBuiltNumber = int.parse(arg.split('=').last);
        }
      }
      if (failFirstIpaWithPodfile && ipaBuildCalls == 1) {
        return const CommandRunResult(
          exitCode: 1,
          output:
              'error: The sandbox is not in sync with the Podfile.lock. Run pod install.',
        );
      }
      final ipa = File(p.join(projectDir.path, 'build/ios/ipa/demo.ipa'));
      await ipa.parent.create(recursive: true);
      await ipa.writeAsString('ipa-$_lastBuiltNumber');
      return const CommandRunResult(exitCode: 0, output: 'Built IPA\n');
    }

    if (executable == '/usr/bin/unzip') {
      if (arguments.contains('-Z1')) {
        return const CommandRunResult(
          exitCode: 0,
          output: 'Payload/Runner.app/Info.plist\n',
        );
      }
      return const CommandRunResult(exitCode: 0, output: '');
    }

    if (executable == '/usr/bin/plutil') {
      return CommandRunResult(
        exitCode: 0,
        output: jsonEncode({
          'CFBundleIdentifier': 'com.example.demo',
          'CFBundleShortVersionString': '1.2.3',
          'CFBundleVersion': '$_lastBuiltNumber',
        }),
      );
    }

    if (executable == 'fastlane') {
      final inputArg = arguments.firstWhere((a) => a.startsWith('input:'));
      final inputMap =
          jsonDecode(File(inputArg.substring(6)).readAsStringSync()) as Map;
      final action = inputMap['action'] as String;
      if (action == 'query') {
        queryCalls++;
        final builds = <Map<String, Object?>>[
          {
            'id': 'b-20',
            'version': '1.2.3',
            'number': 20,
            'state': 'VALID',
            'expired': false,
          },
          // On upload's query check, another release has already taken build 21..25!
          if (simulateDuplicateBuildOnUpload && queryCalls >= 2) ...[
            {
              'id': 'b-21',
              'version': '1.2.3',
              'number': 21,
              'state': 'VALID',
              'expired': false,
            },
            {
              'id': 'b-25',
              'version': '1.2.3',
              'number': 25,
              'state': 'VALID',
              'expired': false,
            },
          ],
        ];
        return CommandRunResult(
          exitCode: 0,
          output: 'AMC_IOS_RESULT:${jsonEncode({'builds': builds, 'versions': []})}\n',
        );
      }
      if (action == 'upload') {
        uploadCalls++;
        if (failUploadWithPermissionDenied) {
          return const CommandRunResult(
            exitCode: 1,
            output:
                '[!] Bundle ID not accessible with this API key (HTTP 403 NOT_AUTHORIZED)',
          );
        }
        return CommandRunResult(
          exitCode: 0,
          output:
              'AMC_IOS_RESULT:${jsonEncode({'builds': [], 'versions': []})}\n',
        );
      }
    }

    return const CommandRunResult(exitCode: 0, output: 'ok\n');
  }
}
