import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/models/release_fastlane_lane.dart';
import 'package:app_management_center/app/models/release_notification.dart';
import 'package:app_management_center/app/models/release_project.dart';
import 'package:app_management_center/app/models/release_script.dart';
import 'package:app_management_center/app/services/command_notification_service.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

/// What the runner is doing, independent of the words shown for it.
///
/// The UI must branch on this rather than on [ReleaseRunnerService.status],
/// which is display text and changes with the language.
enum ReleaseRunnerState { idle, running, completed, failed }

class ReleaseRunnerService extends GetxService {
  ReleaseRunnerService({CommandNotificationSender? notificationService})
    : _notificationService = notificationService;

  final isRunning = false.obs;
  final runState = ReleaseRunnerState.idle.obs;
  final status = 'Chờ'.obs;
  final activeScriptPath = ''.obs;
  final exitCode = RxnInt();
  final logLines = <String>[].obs;
  final yesNoPrompt = RxnString();
  final overallProgress = 0.0.obs;
  final overallProgressLabel = 'Sẵn sàng'.obs;
  final workflowStep = 0.obs;
  final workflowTotalSteps = 0.obs;
  final isWorkflowRunning = false.obs;

  Process? _process;
  StreamSubscription<String>? _stdoutSubscription;
  StreamSubscription<String>? _stderrSubscription;
  bool _hasOpenLogLine = false;
  String _openLogPrefix = '';
  int _completedWorkflowSteps = 0;
  bool _workflowStepActive = false;
  String _workflowTitle = '';
  final CommandNotificationSender? _notificationService;

  bool get isBusy => isRunning.value || isWorkflowRunning.value;

  Future<int> run({
    required ReleaseProject project,
    required ReleaseScript script,
    List<String> args = const [],
    Map<String, String> environment = const {},
    bool clearLog = false,
    bool allowDuringWorkflow = false,
  }) async {
    if (isRunning.value || (isWorkflowRunning.value && !allowDuringWorkflow)) {
      _append('Đang có script chạy rồi.');
      return -1;
    }

    if (clearLog) {
      this.clearLog();
    }

    final result = await _runPlan(
      plan: _commandPlan(script, args),
      workingDirectory: project.autoDirectory.path,
      statusLabel: script.fileName,
      activePath: script.path,
      projectName: project.name,
      environment: environment,
      useBashEnvironment: Platform.isMacOS && script.isShellScript,
      clearLog: clearLog,
      allowDuringWorkflow: allowDuringWorkflow,
    );
    return result.exitCode;
  }

  Future<CommandRunResult> runWithOutput({
    required ReleaseProject project,
    required ReleaseScript script,
    List<String> args = const [],
    Map<String, String> environment = const {},
    bool clearLog = false,
    bool allowDuringWorkflow = false,
    bool trackWorkflowStep = true,
  }) {
    return _runPlan(
      plan: _commandPlan(script, args),
      workingDirectory: project.autoDirectory.path,
      statusLabel: script.fileName,
      activePath: script.path,
      projectName: project.name,
      environment: environment,
      useBashEnvironment: Platform.isMacOS && script.isShellScript,
      clearLog: clearLog,
      captureOutput: true,
      allowDuringWorkflow: allowDuringWorkflow,
      trackWorkflowStep: trackWorkflowStep,
    );
  }

  Future<int> runFastlaneLane({
    required ReleaseProject project,
    required ReleaseFastlaneLane lane,
    List<String> args = const [],
    Map<String, String> environment = const {},
    bool clearLog = false,
    bool allowDuringWorkflow = false,
  }) async {
    final laneDirectory = Directory(
      lane.workingDirectory ?? project.androidDirectory.path,
    );
    if (!laneDirectory.existsSync()) {
      _append('Không có thư mục ${laneDirectory.path}.');
      return -1;
    }

    final gemfile = File(p.join(laneDirectory.path, 'fastlane', 'Gemfile'));
    final bundleExecutable = gemfile.existsSync() ? _bundleExecutable() : null;
    final fastlaneEnvironment = Map<String, String>.from(environment);
    if (bundleExecutable != null) {
      fastlaneEnvironment['BUNDLE_GEMFILE'] = gemfile.path;
    }

    final result = await _runPlan(
      plan: _fastlaneCommandPlan(
        lane,
        args,
        bundleExecutable: bundleExecutable,
      ),
      workingDirectory: laneDirectory.path,
      statusLabel: lane.name,
      activePath: lane.key,
      projectName: project.name,
      environment: fastlaneEnvironment,
      clearLog: clearLog,
      allowDuringWorkflow: allowDuringWorkflow,
    );
    return result.exitCode;
  }

  Future<CommandRunResult> runFastlaneLaneWithOutput({
    required ReleaseProject project,
    required ReleaseFastlaneLane lane,
    List<String> args = const [],
    Map<String, String> environment = const {},
    bool clearLog = false,
    bool allowDuringWorkflow = false,
    bool trackWorkflowStep = true,
  }) {
    final laneDirectory = Directory(
      lane.workingDirectory ?? project.androidDirectory.path,
    );
    if (!laneDirectory.existsSync()) {
      _append('Không có thư mục ${laneDirectory.path}.');
      return Future.value(const CommandRunResult(exitCode: -1));
    }

    final gemfile = File(p.join(laneDirectory.path, 'fastlane', 'Gemfile'));
    final bundleExecutable = gemfile.existsSync() ? _bundleExecutable() : null;
    final fastlaneEnvironment = Map<String, String>.from(environment);
    if (bundleExecutable != null) {
      fastlaneEnvironment['BUNDLE_GEMFILE'] = gemfile.path;
    }

    return _runPlan(
      plan: _fastlaneCommandPlan(
        lane,
        args,
        bundleExecutable: bundleExecutable,
      ),
      workingDirectory: laneDirectory.path,
      statusLabel: lane.name,
      activePath: lane.key,
      projectName: project.name,
      environment: fastlaneEnvironment,
      clearLog: clearLog,
      captureOutput: true,
      allowDuringWorkflow: allowDuringWorkflow,
      trackWorkflowStep: trackWorkflowStep,
    );
  }

  Future<int> runCommand({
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
    final result = await _runPlan(
      plan: CommandPlan(
        executable: executable,
        arguments: arguments,
        displayArguments: displayArguments,
      ),
      workingDirectory: workingDirectory,
      statusLabel: statusLabel,
      activePath: activePath,
      projectName: projectName ?? p.basename(workingDirectory),
      environment: environment,
      clearLog: clearLog,
      allowDuringWorkflow: allowDuringWorkflow,
      trackWorkflowStep: trackWorkflowStep,
    );
    return result.exitCode;
  }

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
  }) {
    return _runPlan(
      plan: CommandPlan(
        executable: executable,
        arguments: arguments,
        displayArguments: displayArguments,
      ),
      workingDirectory: workingDirectory,
      statusLabel: statusLabel,
      activePath: activePath,
      projectName: projectName ?? p.basename(workingDirectory),
      environment: environment,
      clearLog: clearLog,
      captureOutput: true,
      allowDuringWorkflow: allowDuringWorkflow,
      trackWorkflowStep: trackWorkflowStep,
    );
  }

  String resolveFastlaneExecutable() {
    return _fastlaneExecutable();
  }

  String resolveGemExecutable() {
    return _gemExecutable();
  }

  String resolveFlutterExecutable() {
    return _flutterExecutable();
  }

  String? resolveBundleExecutable() {
    return _bundleExecutable();
  }

  /// Resolves the local `arf` (App Release Flow) binary on macOS, or returns
  /// null when the machine does not have ARF installed (or cannot run local
  /// iOS builds, e.g. Windows/Linux/Mac App Store sandbox).
  Future<String?> resolveArfExecutable() async {
    if (!Platform.isMacOS || isMacStoreBuild) return null;

    bool isUsableBinary(String candidate) {
      final file = File(candidate);
      if (!file.existsSync()) return false;
      try {
        // Require at least one execute bit on POSIX so stray non-executable
        // files are not treated as an installed ARF script.
        return (file.statSync().mode & 0x49) != 0;
      } on FileSystemException {
        return false;
      }
    }

    final arfHome = Platform.environment['ARF_HOME']?.trim();
    if (arfHome != null && arfHome.isNotEmpty) {
      final fromHome = p.join(arfHome, 'arf');
      if (isUsableBinary(fromHome)) return fromHome;
    }

    final fromAppPath = _resolveUnixPath('arf');
    if (fromAppPath != null && isUsableBinary(fromAppPath)) {
      return fromAppPath;
    }

    final home = Platform.environment['HOME']?.trim();
    final knownLocations = [
      '/opt/homebrew/bin/arf',
      '/usr/local/bin/arf',
      if (home != null && home.isNotEmpty) p.join(home, '.local', 'bin', 'arf'),
    ];
    for (final candidate in knownLocations) {
      if (isUsableBinary(candidate)) return candidate;
    }

    const zsh = '/bin/zsh';
    if (!File(zsh).existsSync()) return null;

    try {
      final result = await Process.run(
        zsh,
        ['-lic', 'command -v arf'],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 5));
      if (result.exitCode != 0 || result.stdout is! String) return null;

      final candidates = (result.stdout as String)
          .split(RegExp(r'\r?\n'))
          .map((line) => line.trim())
          .where((line) => line.startsWith('/'))
          .toList()
          .reversed;
      for (final candidate in candidates) {
        if (isUsableBinary(candidate)) return candidate;
      }
    } on Object {
      return null;
    }

    return null;
  }

  void appendSystemLog(String message) {
    _append(message);
  }

  /// Tells linked phones that a release finished or failed.
  ///
  /// Fire and forget: a phone that cannot be reached must not turn a finished
  /// release into a failed one, nor hold up whatever runs next.
  void notifyRelease(ReleasePushEvent event) {
    final sender = _notificationService;
    if (sender == null) return;
    unawaited(
      sender.sendReleaseEvent(event).catchError((Object error) {
        _append('Gửi thông báo release tới điện thoại lỗi: $error');
      }),
    );
  }

  void beginWorkflow({required int totalSteps, required String label}) {
    final normalizedTotal = totalSteps < 1 ? 1 : totalSteps;
    _workflowTitle = label.trim().isEmpty ? 'Chuỗi lệnh' : label.trim();
    _completedWorkflowSteps = 0;
    _workflowStepActive = false;
    workflowStep.value = 0;
    workflowTotalSteps.value = normalizedTotal;
    overallProgress.value = 0;
    overallProgressLabel.value = _workflowTitle;
    isWorkflowRunning.value = true;
  }

  void beginWorkflowStep(String label) {
    if (!isWorkflowRunning.value) {
      beginWorkflow(totalSteps: 1, label: label);
    }
    if (_workflowStepActive) return;

    _workflowStepActive = true;
    final total = workflowTotalSteps.value;
    workflowStep.value = (_completedWorkflowSteps + 1).clamp(1, total);
    overallProgress.value = total == 0 ? 0 : _completedWorkflowSteps / total;
    final stepLabel = label.trim().isEmpty ? 'Đang chạy lệnh' : label.trim();
    overallProgressLabel.value = '$_workflowTitle — $stepLabel';
    runState.value = ReleaseRunnerState.running;
    status.value = 'Đang chạy $stepLabel';
  }

  void completeWorkflowStep({required bool success}) {
    if (!_workflowStepActive) return;
    _workflowStepActive = false;
    final total = workflowTotalSteps.value;
    _completedWorkflowSteps = (_completedWorkflowSteps + 1).clamp(0, total);
    overallProgress.value = total == 0 ? 0 : _completedWorkflowSteps / total;
    if (!success) {
      overallProgressLabel.value = '$_workflowTitle — lỗi';
      runState.value = ReleaseRunnerState.failed;
      status.value = 'Lỗi';
    }
  }

  void finishWorkflow({required bool success}) {
    if (!isWorkflowRunning.value) return;
    if (_workflowStepActive) {
      completeWorkflowStep(success: success);
    }
    if (success) {
      _completedWorkflowSteps = workflowTotalSteps.value;
      workflowStep.value = workflowTotalSteps.value;
      overallProgress.value = 1;
      overallProgressLabel.value = '$_workflowTitle — xong';
      runState.value = ReleaseRunnerState.completed;
      status.value = 'Xong';
    } else {
      overallProgressLabel.value = '$_workflowTitle — lỗi';
      runState.value = ReleaseRunnerState.failed;
      status.value = 'Lỗi';
    }
    isWorkflowRunning.value = false;
  }

  Future<CommandRunResult> _runPlan({
    required CommandPlan plan,
    required String workingDirectory,
    required String statusLabel,
    required String activePath,
    required String? projectName,
    required Map<String, String> environment,
    required bool clearLog,
    bool useBashEnvironment = false,
    bool captureOutput = false,
    bool allowDuringWorkflow = false,
    bool trackWorkflowStep = true,
  }) async {
    if (isMacStoreBuild) {
      _append('Bản Mac App Store chạy build và script qua Mac build host.');
      return const CommandRunResult(exitCode: -1);
    }

    if (isRunning.value || (isWorkflowRunning.value && !allowDuringWorkflow)) {
      _append('A script is already running.');
      return const CommandRunResult(exitCode: -1);
    }

    if (clearLog) {
      this.clearLog();
    }

    final mergedEnvironment = Map<String, String>.from(Platform.environment)
      ..addAll(_plainLogEnvironment)
      ..addAll(environment);

    final ownsWorkflow = trackWorkflowStep && !isWorkflowRunning.value;
    if (ownsWorkflow) {
      beginWorkflow(totalSteps: 1, label: statusLabel);
    }
    if (trackWorkflowStep) {
      beginWorkflowStep(statusLabel);
    }
    var commandSucceeded = false;
    isRunning.value = true;
    runState.value = ReleaseRunnerState.running;
    status.value = 'Đang chạy $statusLabel';
    activeScriptPath.value = activePath;
    exitCode.value = null;
    _append('\$ ${plan.display}');
    final notificationLogTail = _NotificationLogTailBuffer();
    notificationLogTail.addLine('\$ ${plan.display}');
    final capturedOutput = StringBuffer();
    final startedAt = DateTime.now();
    final baseEvent = CommandNotificationEvent(
      runId: 'run_${startedAt.microsecondsSinceEpoch}',
      event: CommandNotificationEventType.started,
      command: plan.display,
      statusLabel: statusLabel,
      activePath: activePath,
      projectName: projectName,
      startedAt: startedAt,
    );
    unawaited(_notifyCommandEvent(baseEvent));

    Directory? bashEnvironmentDirectory;
    try {
      // A Finder launch has a limited PATH, even when a command starts by
      // absolute path. Flutter still needs to find tools such as CocoaPods.
      if (Platform.isMacOS && !environment.containsKey('PATH')) {
        final loginPath = await _macOSLoginShellPath();
        if (loginPath != null) mergedEnvironment['PATH'] = loginPath;
      }
      if (!Platform.isWindows) {
        final lang = mergedEnvironment['LANG'] ?? '';
        final lcAll = mergedEnvironment['LC_ALL'] ?? '';
        final lcCtype = mergedEnvironment['LC_CTYPE'] ?? '';
        if (!lang.toUpperCase().contains('UTF-8') &&
            !lang.toUpperCase().contains('UTF8')) {
          mergedEnvironment['LANG'] = 'en_US.UTF-8';
        }
        if (!lcAll.toUpperCase().contains('UTF-8') &&
            !lcAll.toUpperCase().contains('UTF8')) {
          mergedEnvironment['LC_ALL'] = 'en_US.UTF-8';
        }
        if (!lcCtype.toUpperCase().contains('UTF-8') &&
            !lcCtype.toUpperCase().contains('UTF8')) {
          mergedEnvironment['LC_CTYPE'] = 'en_US.UTF-8';
        }
      }
      if (useBashEnvironment) {
        bashEnvironmentDirectory = await Directory.systemTemp.createTemp(
          'amc_bash_env_',
        );
        final startup = File(
          p.join(bashEnvironmentDirectory.path, 'prompt.sh'),
        );
        await startup.writeAsString(_macOSBashEnvironment);
        mergedEnvironment['AMC_ORIGINAL_BASH_ENV'] =
            mergedEnvironment['BASH_ENV'] ?? '';
        mergedEnvironment['BASH_ENV'] = startup.path;
      }
      final process = await Process.start(
        plan.executable,
        plan.arguments,
        workingDirectory: workingDirectory,
        environment: mergedEnvironment,
        runInShell: false,
      );
      _process = process;

      _stdoutSubscription = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen((chunk) {
            final sanitizedChunk = _sanitizeTerminalOutput(chunk);
            if (captureOutput) {
              capturedOutput.write(sanitizedChunk);
            }
            notificationLogTail.addChunk(sanitizedChunk);
            _appendOutput(chunk);
          });
      _stderrSubscription = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen((chunk) {
            final sanitizedChunk = _sanitizeTerminalOutput(chunk);
            if (captureOutput) {
              capturedOutput.write(sanitizedChunk);
            }
            notificationLogTail.addChunk(sanitizedChunk, prefix: '[stderr] ');
            _appendOutput(chunk, prefix: '[stderr] ');
          });

      final code = await process.exitCode;
      await _stdoutSubscription?.cancel();
      await _stderrSubscription?.cancel();

      exitCode.value = code;
      commandSucceeded = code == 0;
      runState.value = code == 0
          ? ReleaseRunnerState.completed
          : ReleaseRunnerState.failed;
      status.value = code == 0 ? 'Xong' : 'Lỗi';
      _append('Kết thúc với exit code $code.');
      notificationLogTail.addLine('Kết thúc với exit code $code.');
      final finishedAt = DateTime.now();
      unawaited(
        _notifyCommandEvent(
          baseEvent.copyWith(
            event: code == 0
                ? CommandNotificationEventType.completed
                : CommandNotificationEventType.failed,
            finishedAt: finishedAt,
            durationMs: finishedAt.difference(startedAt).inMilliseconds,
            exitCode: code,
            logTail: notificationLogTail.lines,
          ),
        ),
      );
      return CommandRunResult(
        exitCode: code,
        output: capturedOutput.toString(),
      );
    } catch (error) {
      if (error is! ProcessException && error is! FileSystemException) rethrow;
      final message = error is ProcessException
          ? error.message
          : (error as FileSystemException).message;
      exitCode.value = -1;
      runState.value = ReleaseRunnerState.failed;
      status.value = 'Không khởi động được';
      _append('Không khởi động được $statusLabel: $message');
      notificationLogTail.addLine(
        'Không khởi động được $statusLabel: $message',
      );
      final finishedAt = DateTime.now();
      unawaited(
        _notifyCommandEvent(
          baseEvent.copyWith(
            event: CommandNotificationEventType.failed,
            finishedAt: finishedAt,
            durationMs: finishedAt.difference(startedAt).inMilliseconds,
            exitCode: -1,
            logTail: notificationLogTail.lines,
          ),
        ),
      );
      return CommandRunResult(exitCode: -1, output: capturedOutput.toString());
    } finally {
      if (trackWorkflowStep) {
        completeWorkflowStep(success: commandSucceeded);
      }
      if (ownsWorkflow) {
        finishWorkflow(success: commandSucceeded);
      }
      _process = null;
      _stdoutSubscription = null;
      _stderrSubscription = null;
      yesNoPrompt.value = null;
      isRunning.value = false;
      activeScriptPath.value = '';
      if (bashEnvironmentDirectory != null) {
        try {
          await bashEnvironmentDirectory.delete(recursive: true);
        } on FileSystemException catch (error) {
          _append('Không xoá được file hỗ trợ Bash: ${error.message}');
        }
      }
    }
  }

  Future<void> _notifyCommandEvent(CommandNotificationEvent event) async {
    final notificationService = _notificationService;
    if (notificationService == null) return;

    try {
      await notificationService.sendCommandEvent(event);
    } catch (error) {
      _append('Gửi thông báo lỗi: $error');
    }
  }

  void sendInput(String value) {
    final process = _process;
    if (process == null) {
      _append('Không có tiến trình nào đang chạy.');
      return;
    }

    final cleanValue = _sanitizeTerminalOutput(value);

    process.stdin.writeln(value);
    yesNoPrompt.value = null;
    if (_hasOpenLogLine && logLines.isNotEmpty) {
      logLines[logLines.length - 1] = '${logLines.last}$cleanValue';
      _hasOpenLogLine = false;
      _openLogPrefix = '';
      _trimLog();
    } else {
      _append('> $cleanValue');
    }
  }

  Future<void> stop() async {
    final process = _process;
    if (process == null) return;

    _append('Đang dừng tiến trình...');
    process.kill();
  }

  void clearLog() {
    logLines.clear();
    _hasOpenLogLine = false;
    _openLogPrefix = '';
    yesNoPrompt.value = null;
  }

  CommandPlan _commandPlan(ReleaseScript script, List<String> args) {
    if (script.isShellScript) {
      final executable = _bashExecutable();
      if (Platform.isMacOS) {
        return CommandPlan(
          executable: executable,
          arguments: [script.fileName, ...args],
        );
      }
      return CommandPlan(
        executable: executable,
        arguments: [
          '-c',
          _promptShim,
          'app-management-center',
          script.fileName,
          ...args,
        ],
        displayArguments: [script.fileName, ...args],
      );
    }

    if (script.isDartTool) {
      final executable = _dartExecutable();
      return CommandPlan(
        executable: executable,
        arguments: [script.fileName, ...args],
      );
    }

    if (Platform.isWindows) {
      return CommandPlan(
        executable: 'cmd',
        arguments: ['/c', script.fileName, ...args],
      );
    }

    return CommandPlan(executable: './${script.fileName}', arguments: args);
  }

  CommandPlan _fastlaneCommandPlan(
    ReleaseFastlaneLane lane,
    List<String> args, {
    String? bundleExecutable,
  }) {
    final target = [
      if (lane.platform != null) lane.platform!,
      lane.name,
      ...args,
    ];

    if (bundleExecutable != null) {
      return CommandPlan(
        executable: bundleExecutable,
        arguments: ['exec', 'fastlane', ...target],
      );
    }

    return CommandPlan(executable: _fastlaneExecutable(), arguments: target);
  }

  String _bashExecutable() {
    if (!Platform.isWindows) return 'bash';

    const candidates = [
      r'C:\Program Files\Git\bin\bash.exe',
      r'C:\Program Files\Git\usr\bin\bash.exe',
      r'C:\Program Files (x86)\Git\bin\bash.exe',
    ];

    for (final candidate in candidates) {
      if (File(candidate).existsSync()) return candidate;
    }

    return 'bash';
  }

  String _dartExecutable() {
    if (Platform.isMacOS) return _macOSExecutable('dart');
    if (!Platform.isWindows) return 'dart';

    final fromPath = _resolveFromPath('dart');
    if (fromPath != null) return fromPath;

    final candidates = [
      _candidateFromEnv('DART_SDK', ['bin', 'dart.exe']),
      _candidateFromEnv('DART_SDK', ['bin', 'dart.bat']),
      _candidateFromEnv('FLUTTER_ROOT', [
        'bin',
        'cache',
        'dart-sdk',
        'bin',
        'dart.exe',
      ]),
      _candidateFromEnv('FLUTTER_ROOT', ['bin', 'dart.bat']),
      r'C:\flutter\bin\cache\dart-sdk\bin\dart.exe',
      r'C:\flutter\bin\dart.bat',
      r'C:\src\flutter\bin\cache\dart-sdk\bin\dart.exe',
      r'C:\src\flutter\bin\dart.bat',
    ];

    for (final candidate in candidates) {
      if (candidate.isEmpty) continue;
      if (File(candidate).existsSync()) return candidate;
    }

    // Keep as final fallback for environments where PATH resolution works.
    return 'dart';
  }

  String _fastlaneExecutable() {
    if (Platform.isMacOS) return _macOSExecutable('fastlane');
    if (!Platform.isWindows) return 'fastlane';

    final fromPath = _resolveFromPath('fastlane');
    if (fromPath != null) return fromPath;

    final candidates = [
      _candidateFromEnv('GEM_HOME', ['bin', 'fastlane.bat']),
      _candidateFromEnv('GEM_HOME', ['bin', 'fastlane.cmd']),
    ];

    for (final candidate in candidates) {
      if (candidate.isEmpty) continue;
      if (File(candidate).existsSync()) return candidate;
    }

    return 'fastlane';
  }

  String _gemExecutable() {
    if (Platform.isMacOS) return _macOSExecutable('gem');
    if (!Platform.isWindows) return 'gem';

    final fromPath = _resolveFromPath('gem');
    if (fromPath != null) return fromPath;

    final candidates = [
      _candidateFromEnv('GEM_HOME', ['bin', 'gem.bat']),
      _candidateFromEnv('GEM_HOME', ['bin', 'gem.cmd']),
    ];

    for (final candidate in candidates) {
      if (candidate.isEmpty) continue;
      if (File(candidate).existsSync()) return candidate;
    }

    return 'gem';
  }

  String _flutterExecutable() {
    if (Platform.isMacOS) return _macOSExecutable('flutter');
    if (!Platform.isWindows) return 'flutter';

    final fromPath = _resolveFromPath('flutter');
    if (fromPath != null) return fromPath;

    final candidates = [
      _candidateFromEnv('FLUTTER_ROOT', ['bin', 'flutter.bat']),
      _candidateFromEnv('FLUTTER_ROOT', ['bin', 'flutter.cmd']),
      r'C:\flutter\bin\flutter.bat',
      r'C:\flutter\bin\flutter.cmd',
      r'C:\src\flutter\bin\flutter.bat',
      r'C:\src\flutter\bin\flutter.cmd',
    ];

    for (final candidate in candidates) {
      if (candidate.isEmpty) continue;
      if (File(candidate).existsSync()) return candidate;
    }

    return 'flutter';
  }

  String? _bundleExecutable() {
    if (Platform.isMacOS) return _macOSExecutable('bundle');
    if (!Platform.isWindows) return 'bundle';

    final fromPath = _resolveFromPath('bundle');
    if (fromPath != null) return fromPath;

    return null;
  }

  Future<String?> _macOSLoginShellPath() async {
    try {
      final result = await Process.run('/bin/zsh', [
        '-lic',
        r'''printf '\0%s\0' "$PATH"''',
      ]);
      if (result.exitCode != 0) return null;

      // Shell startup files can write banners before or after the command.
      final fields = (result.stdout as String).split('\x00');
      return fields.length >= 3 && fields[1].isNotEmpty ? fields[1] : null;
    } on ProcessException {
      return null;
    }
  }

  /// Apps launched from Finder do not inherit the user's shell PATH. Resolve
  /// development tools through zsh so Flutter, Ruby and Fastlane installations
  /// configured in .zprofile or .zshrc are available to the macOS app too.
  String _macOSExecutable(String executable) {
    if (isMacStoreBuild) return executable;
    final fromAppPath = _resolveUnixPath(executable);
    if (fromAppPath != null) return fromAppPath;

    const zsh = '/bin/zsh';
    if (!File(zsh).existsSync()) return executable;

    try {
      final result = Process.runSync(
        zsh,
        ['-lic', 'command -v $executable'],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      if (result.exitCode != 0 || result.stdout is! String) return executable;

      final candidates = (result.stdout as String)
          .split(RegExp(r'\r?\n'))
          .map((line) => line.trim())
          .where((line) => line.startsWith('/'))
          .toList()
          .reversed;
      for (final candidate in candidates) {
        if (File(candidate).existsSync()) return candidate;
      }
    } on ProcessException {
      // Keep the command name as a fallback so the command log remains useful.
    }

    return executable;
  }

  String? _resolveUnixPath(String executable) {
    final rawPath = Platform.environment['PATH'];
    if (rawPath == null || rawPath.trim().isEmpty) return null;

    for (final directory in rawPath.split(':')) {
      final candidate = p.join(directory.trim(), executable);
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  String _candidateFromEnv(String key, List<String> childSegments) {
    final rawRoot = Platform.environment[key]?.trim();
    if (rawRoot == null || rawRoot.isEmpty) return '';
    final root = rawRoot.replaceAll('"', '');
    return p.joinAll([root, ...childSegments]);
  }

  String? _resolveFromPath(String executable) {
    final rawPath = Platform.environment['PATH'];
    if (rawPath == null || rawPath.trim().isEmpty) return null;

    final pathDirs = rawPath
        .split(';')
        .map((entry) => entry.trim())
        .where((entry) => entry.isNotEmpty)
        .map((entry) => entry.replaceAll('"', ''));

    final rawPathExt = Platform.environment['PATHEXT'] ?? '.COM;.EXE;.BAT;.CMD';
    final extensions = rawPathExt
        .split(';')
        .map((ext) => ext.trim())
        .where((ext) => ext.isNotEmpty)
        .toList();

    final executableLower = executable.toLowerCase();
    final hasExtension = extensions.any(
      (ext) => executableLower.endsWith(ext.toLowerCase()),
    );
    final namesToTry = hasExtension
        ? <String>[executable]
        : extensions.map((ext) => '$executable$ext').toList();

    for (final dir in pathDirs) {
      for (final name in namesToTry) {
        final fullPath = p.join(dir, name);
        if (File(fullPath).existsSync()) {
          return fullPath;
        }
      }
    }

    return null;
  }

  void _append(String line) {
    if (_hasOpenLogLine) {
      _hasOpenLogLine = false;
      _openLogPrefix = '';
    }
    logLines.add(_sanitizeTerminalOutput(line));
    _trimLog();
    _refreshYesNoPrompt();
  }

  void _appendOutput(String chunk, {String prefix = ''}) {
    if (chunk.isEmpty) return;

    final sanitized = _sanitizeTerminalOutput(chunk);
    if (sanitized.isEmpty) return;

    final normalized = sanitized
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final endsWithNewLine = normalized.endsWith('\n');
    final parts = normalized.split('\n');

    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      final isLast = i == parts.length - 1;

      if (isLast && part.isEmpty && endsWithNewLine) {
        _hasOpenLogLine = false;
        _openLogPrefix = '';
        continue;
      }

      if (_hasOpenLogLine && _openLogPrefix == prefix && logLines.isNotEmpty) {
        logLines[logLines.length - 1] = '${logLines.last}$part';
      } else {
        logLines.add('$prefix$part');
      }

      _hasOpenLogLine = isLast && !endsWithNewLine;
      _openLogPrefix = _hasOpenLogLine ? prefix : '';
    }

    _trimLog();
    _refreshYesNoPrompt();
  }

  void _trimLog() {
    if (logLines.length > 1500) {
      logLines.removeRange(0, logLines.length - 1500);
    }
  }

  void _refreshYesNoPrompt() {
    if (!isRunning.value || !_hasOpenLogLine || logLines.isEmpty) {
      yesNoPrompt.value = null;
      return;
    }

    final line = logLines.last.trimRight();
    yesNoPrompt.value = _yesNoPromptPattern.hasMatch(line) ? line : null;
  }

  String _sanitizeTerminalOutput(String value) {
    return value
        .replaceAll(_ansiEscapePattern, '')
        .replaceAll(_ansiOscPattern, '')
        .replaceAll(_remainingEscapePattern, '')
        .replaceAll('\u0007', '')
        .replaceAll('\u0008', '');
  }
}

class CommandRunResult {
  const CommandRunResult({required this.exitCode, this.output = ''});

  final int exitCode;
  final String output;
}

class CommandPlan {
  const CommandPlan({
    required this.executable,
    required this.arguments,
    List<String>? displayArguments,
  }) : displayArguments = displayArguments ?? arguments;

  final String executable;
  final List<String> arguments;
  final List<String> displayArguments;

  String get display {
    return [executable, ...displayArguments].map(_quote).join(' ');
  }

  static String _quote(String value) {
    if (!value.contains(RegExp(r'\s'))) return value;
    return '"${value.replaceAll('"', r'\"')}"';
  }
}

class _NotificationLogTailBuffer {
  static const _maxLines = 20;
  static const _maxChars = 4096;
  static const _maxLineChars = 700;

  final _lines = <String>[];

  void addChunk(String chunk, {String prefix = ''}) {
    final normalized = chunk.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    for (final line in normalized.split('\n')) {
      if (line.trim().isEmpty) continue;
      addLine('$prefix$line');
    }
  }

  void addLine(String line) {
    final redacted = _redactNotificationLogLine(line.trimRight());
    if (redacted.trim().isEmpty) return;
    _lines.add(_truncateLine(redacted));
    _trim();
  }

  List<String> get lines => List.unmodifiable(_lines);

  String _truncateLine(String line) {
    if (line.length <= _maxLineChars) return line;
    return '...${line.substring(line.length - _maxLineChars)}';
  }

  void _trim() {
    while (_lines.length > _maxLines) {
      _lines.removeAt(0);
    }

    while (_lines.length > 1 && _totalChars() > _maxChars) {
      _lines.removeAt(0);
    }

    if (_lines.length == 1 && _totalChars() > _maxChars) {
      _lines[0] = '...${_lines[0].substring(_lines[0].length - _maxChars)}';
    }
  }

  int _totalChars() => _lines.fold(0, (total, line) => total + line.length + 1);
}

String _redactNotificationLogLine(String value) {
  var result = value;
  for (final pattern in _notificationSecretPatterns) {
    result = result.replaceAllMapped(
      pattern,
      (match) => '${match.group(1)}[redacted]',
    );
  }
  return result;
}

// Define read in each shell's startup file on macOS. Importing an exported read
// function in Apple's Bash 3.2 clears BASH_SOURCE after the first call.
const _macOSBashEnvironment =
    r'''
if [[ -n "${AMC_ORIGINAL_BASH_ENV:-}" ]]; then
  source "$AMC_ORIGINAL_BASH_ENV"
fi
''' +
    _readPromptFunction;

const _readPromptFunction = r'''
exec 9<&0

read() {
  local prompt=""
  local args=()

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -p)
        shift
        prompt="${1-}"
        ;;
      *)
        args+=("$1")
        ;;
    esac
    shift || break
  done

  if [[ -n "$prompt" ]]; then
    printf "%s" "$prompt" >&2
    builtin read ${args[@]+"${args[@]}"} <&9
  else
    builtin read ${args[@]+"${args[@]}"}
  fi
}
''';

const _promptShim =
    _readPromptFunction +
    r'''
export -f read
exec "$BASH" "$@"
''';

const _plainLogEnvironment = {
  'NO_COLOR': '1',
  'CLICOLOR': '0',
  'FASTLANE_DISABLE_COLORS': '1',
};

final _yesNoPromptPattern = RegExp(
  r'(?:^|[\s\[(])(?:y\s*/\s*n|n\s*/\s*y)(?:\]|\))?\s*[:?]?\s*$',
  caseSensitive: false,
);

final _notificationSecretPatterns = [
  RegExp(r'(authorization\s*[:=]\s*bearer\s+)([^\s]+)', caseSensitive: false),
  RegExp(r'(bearer\s+)([A-Za-z0-9._~+/=-]+)', caseSensitive: false),
  RegExp(
    r'((?:token|password|secret|api[_-]?key)\s*[:=]\s*)([^\s,;]+)',
    caseSensitive: false,
  ),
  RegExp(
    r'(--(?:token|password|secret|api-key|api_key)\s+)([^\s]+)',
    caseSensitive: false,
  ),
];

final _ansiEscapePattern = RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]');
final _ansiOscPattern = RegExp(r'\x1B\][^\x07]*(?:\x07|\x1B\\)');
final _remainingEscapePattern = RegExp(r'\x1B[@-Z\\-_]');
