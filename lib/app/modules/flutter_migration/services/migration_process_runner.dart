import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/services/mac_store_repository_access.dart';

/// Cooperative cancellation token shared across downloads and child processes.
class MigrationCancellationToken {
  bool _isCancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _isCancelled;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final copy = List<void Function()>.from(_listeners);
    _listeners.clear();
    for (final listener in copy) {
      try {
        listener();
      } catch (_) {
        // Ignore cleanup callback failures.
      }
    }
  }

  void Function() onCancel(void Function() listener) {
    if (_isCancelled) {
      listener();
      return () {};
    }
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }
}

/// Output of one child process executed by the migration module.
class MigrationProcessResult {
  const MigrationProcessResult({
    required this.exitCode,
    required this.commandDisplay,
    this.stdout = '',
    this.stderr = '',
    this.missingExecutable = false,
    this.timedOut = false,
    this.cancelled = false,
    this.duration = Duration.zero,
  });

  final int exitCode;
  final String commandDisplay;
  final String stdout;
  final String stderr;
  final bool missingExecutable;
  final bool timedOut;
  final bool cancelled;
  final Duration duration;

  String get combinedOutput => [
    stdout,
    stderr,
  ].where((s) => s.trim().isNotEmpty).join('\n').trim();
}

/// Abstract process runner so toolchain probes, installers, and verifiers can
/// run deterministically in unit tests without spawning real SDK binaries.
abstract class MigrationProcessRunner {
  Future<MigrationProcessResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    String? stdinInput,
    Duration timeout = const Duration(minutes: 15),
    MigrationCancellationToken? cancellationToken,
    void Function(String line)? onOutputLine,
  });
}

/// Real OS process runner for AMC Desktop (direct macOS / Windows builds).
class IoMigrationProcessRunner implements MigrationProcessRunner {
  const IoMigrationProcessRunner({this.allowInMacStoreForTesting = false});

  final bool allowInMacStoreForTesting;

  static String formatCommand(String executable, List<String> arguments) {
    String quote(String part) =>
        part.contains(' ') || part.contains('\t') ? '"$part"' : part;
    return [quote(executable), ...arguments.map(quote)].join(' ');
  }

  @override
  Future<MigrationProcessResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    String? stdinInput,
    Duration timeout = const Duration(minutes: 15),
    MigrationCancellationToken? cancellationToken,
    void Function(String line)? onOutputLine,
  }) async {
    final display = formatCommand(executable, arguments);
    if (isMacStoreBuild && !allowInMacStoreForTesting) {
      return MigrationProcessResult(
        exitCode: -1,
        commandDisplay: display,
        stderr:
            'Bản Mac App Store không có quyền chạy tiến trình cục bộ. '
            'Hãy dùng AMC Desktop (bản cài trực tiếp) hoặc Mac build host.',
      );
    }

    if (cancellationToken?.isCancelled == true) {
      return MigrationProcessResult(
        exitCode: -1,
        commandDisplay: display,
        stderr: 'Đã huỷ trước khi chạy.',
        cancelled: true,
      );
    }

    final stopwatch = Stopwatch()..start();
    final lowerExe = executable.toLowerCase();
    final needsWindowsBatchShell =
        Platform.isWindows &&
        (lowerExe.endsWith('.bat') || lowerExe.endsWith('.cmd'));

    final mergedEnv = <String, String>{
      if (includeParentEnvironment) ...Platform.environment,
      ...?environment,
    };

    if (!Platform.isWindows) {
      final lang = mergedEnv['LANG'] ?? '';
      if (!lang.toUpperCase().contains('UTF-8') &&
          !lang.toUpperCase().contains('UTF8')) {
        mergedEnv['LANG'] = 'en_US.UTF-8';
      }
    }

    final Process process;
    try {
      process = await Process.start(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        environment: mergedEnv,
        includeParentEnvironment: false,
        runInShell: needsWindowsBatchShell,
      );
    } on ProcessException catch (error) {
      stopwatch.stop();
      return MigrationProcessResult(
        exitCode: -1,
        commandDisplay: display,
        stderr: error.message,
        missingExecutable: true,
        duration: stopwatch.elapsed,
      );
    }

    var cancelled = false;
    final removeCancel = cancellationToken?.onCancel(() {
      cancelled = true;
      process.kill();
    });

    final stdoutBuf = StringBuffer();
    final stderrBuf = StringBuffer();

    final stdoutDone = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
          stdoutBuf.writeln(line);
          onOutputLine?.call(line);
        })
        .asFuture<void>();

    final stderrDone = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
          stderrBuf.writeln(line);
          onOutputLine?.call('[stderr] $line');
        })
        .asFuture<void>();

    if (stdinInput != null) {
      try {
        process.stdin.write(stdinInput);
        await process.stdin.flush();
      } catch (_) {
        // Process may close stdin early.
      } finally {
        try {
          await process.stdin.close();
        } catch (_) {}
      }
    }

    try {
      final code = await process.exitCode.timeout(timeout);
      await Future.wait([stdoutDone, stderrDone]).timeout(
        const Duration(seconds: 5),
        onTimeout: () => const [],
      );
      stopwatch.stop();
      return MigrationProcessResult(
        exitCode: code,
        commandDisplay: display,
        stdout: stdoutBuf.toString().trimRight(),
        stderr: stderrBuf.toString().trimRight(),
        cancelled: cancelled,
        duration: stopwatch.elapsed,
      );
    } on TimeoutException {
      process.kill();
      await Future.wait([stdoutDone, stderrDone]).timeout(
        const Duration(seconds: 2),
        onTimeout: () => const [],
      );
      stopwatch.stop();
      final err = stderrBuf.toString().trimRight();
      return MigrationProcessResult(
        exitCode: -1,
        commandDisplay: display,
        stdout: stdoutBuf.toString().trimRight(),
        stderr: err.isEmpty
            ? 'Quá thời gian chờ (${timeout.inSeconds}s), tiến trình đã dừng.'
            : '$err\nQuá thời gian chờ (${timeout.inSeconds}s), tiến trình đã dừng.',
        timedOut: true,
        duration: stopwatch.elapsed,
      );
    } finally {
      removeCancel?.call();
    }
  }
}
