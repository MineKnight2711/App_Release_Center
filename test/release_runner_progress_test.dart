import 'dart:io';

import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('publishes completed progress for every standalone command', () async {
    final runner = ReleaseRunnerService();
    final tempDir = Directory.systemTemp.createTempSync('arc_progress_');
    addTearDown(() => tempDir.deleteSync(recursive: true));

    final code = await _runNoop(runner, tempDir, label: 'standalone');

    expect(code, 0);
    expect(runner.workflowStep.value, 1);
    expect(runner.workflowTotalSteps.value, 1);
    expect(runner.overallProgress.value, 1);
    expect(runner.overallProgressLabel.value, contains('xong'));
    expect(runner.isWorkflowRunning.value, isFalse);
  });

  test('keeps failed command status, exit code and output in AMC', () async {
    final runner = ReleaseRunnerService();
    final tempDir = Directory.systemTemp.createTempSync('arc_failed_command_');
    addTearDown(() => tempDir.deleteSync(recursive: true));

    final result = await runner.runCommandWithOutput(
      workingDirectory: tempDir.path,
      statusLabel: 'failing command',
      activePath: 'test:failure',
      executable: Platform.isWindows ? 'cmd' : 'sh',
      arguments: Platform.isWindows
          ? const ['/c', 'echo failure-output && exit /b 7']
          : const ['-c', 'printf "failure-output\n"; exit 7'],
    );

    expect(result.exitCode, 7);
    expect(result.output, contains('failure-output'));
    expect(runner.exitCode.value, 7);
    expect(runner.runState.value, ReleaseRunnerState.failed);
    expect(runner.logLines.join('\n'), contains('Kết thúc với exit code 7.'));
  });

  test('aggregates progress across a multi-command workflow', () async {
    final runner = ReleaseRunnerService();
    final tempDir = Directory.systemTemp.createTempSync('arc_progress_');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    runner.beginWorkflow(totalSteps: 2, label: 'Deploy Demo');

    expect(
      await _runNoop(
        runner,
        tempDir,
        label: 'deploy',
        allowDuringWorkflow: true,
      ),
      0,
    );
    expect(runner.workflowStep.value, 1);
    expect(runner.overallProgress.value, 0.5);
    expect(runner.isBusy, isTrue);

    expect(
      await _runNoop(
        runner,
        tempDir,
        label: 'build apk',
        allowDuringWorkflow: true,
      ),
      0,
    );
    runner.finishWorkflow(success: true);

    expect(runner.workflowStep.value, 2);
    expect(runner.workflowTotalSteps.value, 2);
    expect(runner.overallProgress.value, 1);
    expect(runner.overallProgressLabel.value, 'Deploy Demo — xong');
    expect(runner.isBusy, isFalse);
  });
}

Future<int> _runNoop(
  ReleaseRunnerService runner,
  Directory workingDirectory, {
  required String label,
  bool allowDuringWorkflow = false,
}) {
  return runner.runCommand(
    workingDirectory: workingDirectory.path,
    statusLabel: label,
    activePath: 'test:$label',
    executable: Platform.isWindows ? 'cmd' : 'sh',
    arguments: Platform.isWindows
        ? const ['/c', 'exit', '0']
        : const ['-c', 'exit 0'],
    allowDuringWorkflow: allowDuringWorkflow,
  );
}
