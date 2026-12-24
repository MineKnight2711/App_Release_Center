import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Result of running a text-output `adb` process.
class AdbProcessResult {
  const AdbProcessResult({
    required this.exitCode,
    this.stdout = '',
    this.stderr = '',
    this.missingExecutable = false,
    this.timedOut = false,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
  final bool missingExecutable;
  final bool timedOut;

  bool get ok => exitCode == 0 && !missingExecutable && !timedOut;

  String get output {
    final err = stderr.trim();
    final out = stdout.trim();
    if (err.isNotEmpty && out.isNotEmpty) return '$out\n$err';
    return err.isNotEmpty ? err : out;
  }
}

/// Result of running a binary `adb exec-out` command.
class AdbBinaryResult {
  const AdbBinaryResult({
    required this.exitCode,
    required this.bytes,
    this.stderr = '',
    this.missingExecutable = false,
    this.timedOut = false,
    this.truncated = false,
  });

  final int exitCode;
  final Uint8List bytes;
  final String stderr;
  final bool missingExecutable;
  final bool timedOut;
  final bool truncated;

  bool get ok => exitCode == 0 && !missingExecutable && !timedOut && !truncated;
}

/// Locates `adb` across macOS, Windows and Linux even when AMC is launched from
/// Finder/Start Menu with a minimal `PATH`.
class AdbLocator {
  const AdbLocator._();

  static String get _exe => Platform.isWindows ? '.exe' : '';

  static String? locate({
    String? customPath,
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    if (customPath != null && customPath.trim().isNotEmpty) {
      final cleaned = customPath.trim();
      if (File(cleaned).existsSync()) return cleaned;
    }

    final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
    final localAppData = env['LOCALAPPDATA'] ?? '';

    final directCandidates = <String>[
      if ((env['ANDROID_HOME'] ?? '').trim().isNotEmpty)
        p.join(env['ANDROID_HOME']!.trim(), 'platform-tools', 'adb$_exe'),
      if ((env['ANDROID_SDK_ROOT'] ?? '').trim().isNotEmpty)
        p.join(env['ANDROID_SDK_ROOT']!.trim(), 'platform-tools', 'adb$_exe'),
      if (Platform.isMacOS) ...[
        if (home.isNotEmpty)
          p.join(home, 'Library', 'Android', 'sdk', 'platform-tools', 'adb'),
        '/opt/homebrew/bin/adb',
        '/opt/homebrew/share/android-commandlinetools/platform-tools/adb',
        '/usr/local/bin/adb',
        '/usr/local/share/android-commandlinetools/platform-tools/adb',
      ],
      if (Platform.isWindows) ...[
        if (localAppData.isNotEmpty)
          p.join(localAppData, 'Android', 'Sdk', 'platform-tools', 'adb.exe'),
        if (home.isNotEmpty)
          p.join(
            home,
            'AppData',
            'Local',
            'Android',
            'Sdk',
            'platform-tools',
            'adb.exe',
          ),
        r'C:\Android\platform-tools\adb.exe',
        r'C:\platform-tools\adb.exe',
      ],
      if (Platform.isLinux) ...[
        if (home.isNotEmpty)
          p.join(home, 'Android', 'Sdk', 'platform-tools', 'adb'),
        '/usr/bin/adb',
        '/usr/local/bin/adb',
      ],
    ];

    for (final candidate in directCandidates) {
      if (candidate.isNotEmpty && File(candidate).existsSync()) {
        return candidate;
      }
    }

    // Fall back to searching PATH.
    final separator = Platform.isWindows ? ';' : ':';
    final pathEntries = (env['PATH'] ?? '')
        .split(separator)
        .map((dir) => dir.trim())
        .where((dir) => dir.isNotEmpty);
    for (final dir in pathEntries) {
      final candidate = p.join(dir, 'adb$_exe');
      if (File(candidate).existsSync()) return candidate;
    }

    return null;
  }
}

/// Thin wrapper around `Process.start` for `adb` so backend and controller
/// tests can substitute a fake shell without spawning real processes.
class AdbShell {
  AdbShell({this.customAdbPath, Map<String, String>? environment})
    : _environment = environment;

  String? customAdbPath;
  final Map<String, String>? _environment;

  String? resolveExecutable() =>
      AdbLocator.locate(customPath: customAdbPath, environment: _environment);

  Future<AdbProcessResult> run(
    List<String> args, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final executable = resolveExecutable();
    if (executable == null) {
      return const AdbProcessResult(
        exitCode: 127,
        stderr: 'Không tìm thấy adb (Android Platform Tools).',
        missingExecutable: true,
      );
    }

    final Process process;
    try {
      process = await Process.start(executable, args, runInShell: false);
    } on ProcessException catch (error) {
      return AdbProcessResult(
        exitCode: 127,
        stderr: error.message,
        missingExecutable: true,
      );
    }

    final out = StringBuffer();
    final err = StringBuffer();
    const decoder = Utf8Decoder(allowMalformed: true);
    final outDone = process.stdout.transform(decoder).forEach(out.write);
    final errDone = process.stderr.transform(decoder).forEach(err.write);

    var timedOut = false;
    final timer = Timer(timeout, () {
      timedOut = true;
      process.kill();
    });
    final code = await process.exitCode;
    timer.cancel();
    await Future.wait([outDone, errDone]);

    return AdbProcessResult(
      exitCode: code,
      stdout: out.toString(),
      stderr: err.toString(),
      timedOut: timedOut,
    );
  }

  Future<AdbProcessResult> runForDevice(
    String serial,
    List<String> args, {
    Duration timeout = const Duration(seconds: 60),
  }) {
    return run(['-s', serial, ...args], timeout: timeout);
  }

  /// Runs a POSIX command string through `/system/bin/sh -c` on the device.
  Future<AdbProcessResult> shell(
    String serial,
    String command, {
    Duration timeout = const Duration(seconds: 90),
  }) {
    return runForDevice(serial, ['shell', command], timeout: timeout);
  }

  /// Pulls a remote file to [localPath] using `adb pull`.
  Future<AdbProcessResult> pull(
    String serial,
    String remotePath,
    String localPath, {
    Duration timeout = const Duration(minutes: 5),
  }) {
    return runForDevice(
      serial,
      ['pull', remotePath, localPath],
      timeout: timeout,
    );
  }

  /// Streams raw stdout bytes from `adb -s <serial> exec-out ...`.
  Future<AdbBinaryResult> execOut(
    String serial,
    List<String> args, {
    Duration timeout = const Duration(seconds: 30),
    int maxBytes = 16 * 1024 * 1024,
  }) async {
    final executable = resolveExecutable();
    if (executable == null) {
      return AdbBinaryResult(
        exitCode: 127,
        bytes: Uint8List(0),
        stderr: 'Không tìm thấy adb (Android Platform Tools).',
        missingExecutable: true,
      );
    }

    final Process process;
    try {
      process = await Process.start(
        executable,
        ['-s', serial, 'exec-out', ...args],
        runInShell: false,
      );
    } on ProcessException catch (error) {
      return AdbBinaryResult(
        exitCode: 127,
        bytes: Uint8List(0),
        stderr: error.message,
        missingExecutable: true,
      );
    }

    final builder = BytesBuilder(copy: false);
    final err = StringBuffer();
    var truncated = false;
    final outCompleter = Completer<void>();

    late final StreamSubscription<List<int>> outSub;
    outSub = process.stdout.listen(
      (chunk) {
        if (truncated) return;
        if (builder.length + chunk.length > maxBytes) {
          truncated = true;
          process.kill();
          unawaited(outSub.cancel());
          if (!outCompleter.isCompleted) outCompleter.complete();
          return;
        }
        builder.add(chunk);
      },
      onDone: () {
        if (!outCompleter.isCompleted) outCompleter.complete();
      },
      onError: (_) {
        if (!outCompleter.isCompleted) outCompleter.complete();
      },
      cancelOnError: true,
    );

    const decoder = Utf8Decoder(allowMalformed: true);
    final errDone = process.stderr.transform(decoder).forEach(err.write);

    var timedOut = false;
    final timer = Timer(timeout, () {
      timedOut = true;
      process.kill();
    });
    final code = await process.exitCode;
    timer.cancel();
    await Future.wait([outCompleter.future, errDone]);

    return AdbBinaryResult(
      exitCode: code,
      bytes: truncated ? Uint8List(0) : builder.takeBytes(),
      stderr: err.toString(),
      timedOut: timedOut,
      truncated: truncated,
    );
  }
}
