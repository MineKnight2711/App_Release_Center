import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_ai_fix_provider.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_log_sanitizer.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_workspace_guard.dart';
import 'package:path/path.dart' as p;

class CliAgentProcessResult {
  const CliAgentProcessResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
}

typedef CliProcessRunner =
    Future<CliAgentProcessResult> Function(
      String executable,
      List<String> arguments,
      String workingDirectory,
      Duration timeout,
    );

class CliAgentAvailability {
  const CliAgentAvailability({
    required this.kind,
    required this.commandName,
    required this.executablePath,
  });

  final ReleaseAiFixProviderKind kind;
  final String commandName;
  final String? executablePath;

  bool get isInstalled =>
      executablePath != null && executablePath!.trim().isNotEmpty;
}

/// Optional Tier 2 AI fixer backed by a local coding CLI agent installed on
/// the developer's machine (`claude`, `gemini`, or `codex`).
///
/// Safety guarantees:
/// - Captures a snapshot of pre-existing dirty files before invoking the CLI.
/// - Instructs the CLI strictly to fix ONLY the build/source error and never
///   touch credentials/secrets or run upload/push commands.
/// - After the CLI exits, verifies EVERY touched file against
///   [ReleaseWorkspaceGuard.isForbiddenPath]; any violation immediately reverts
///   all changes and throws.
/// - Builds a rollback snapshot of all CLI-modified files so
///   [ReleaseAutoHealerService] can ask user approval or rollback cleanly.
class CliAgentReleaseFixProvider implements ReleaseAiFixProvider {
  CliAgentReleaseFixProvider({
    required this.kind,
    required this.workspaceGuard,
    CliProcessRunner? processRunner,
    this.timeout = const Duration(minutes: 3),
  }) : assert(kind.isCli, 'CliAgentReleaseFixProvider requires a CLI kind.'),
       _processRunner = processRunner ?? _defaultProcessRunner;

  @override
  final ReleaseAiFixProviderKind kind;
  final ReleaseWorkspaceGuard workspaceGuard;
  final CliProcessRunner _processRunner;
  final Duration timeout;

  String get defaultCommandName => switch (kind) {
    ReleaseAiFixProviderKind.claudeCli => 'claude',
    ReleaseAiFixProviderKind.geminiCli => 'gemini',
    ReleaseAiFixProviderKind.codexCli => 'codex',
    _ => 'claude',
  };

  /// Probes the host machine for installed coding CLI agents (`claude`, `gemini`, `codex`).
  static Future<List<CliAgentAvailability>> detectInstalledClis() async {
    const specs = [
      (ReleaseAiFixProviderKind.claudeCli, 'claude'),
      (ReleaseAiFixProviderKind.geminiCli, 'gemini'),
      (ReleaseAiFixProviderKind.codexCli, 'codex'),
    ];
    final results = <CliAgentAvailability>[];
    for (final (kind, cmd) in specs) {
      results.add(
        CliAgentAvailability(
          kind: kind,
          commandName: cmd,
          executablePath: await _resolveExecutable(cmd),
        ),
      );
    }
    return results;
  }

  @override
  Future<ReleaseFixProposal?> diagnoseAndPropose({
    required ReleaseHealContext context,
    required ReleaseErrorDiagnosis diagnosis,
    required String rawOutput,
    required ReleaseHealerSettings settings,
  }) async {
    if (!diagnosis.autoFixAllowed) return null;

    final executable = settings.customCliPath.trim().isNotEmpty
        ? settings.customCliPath.trim()
        : await _resolveExecutable(defaultCommandName);
    if (executable == null || executable.isEmpty) {
      throw StateError(
        'Không tìm thấy CLI "$defaultCommandName" trên máy. Hãy cài đặt hoặc chọn Gemini API.',
      );
    }

    // 1. Capture pre-CLI dirty files & their exact contents before CLI runs.
    final beforeStatus = await _gitStatusFiles(context.projectPath);
    final preDirtyBackups = <String, List<int>>{};
    for (final rel in beforeStatus) {
      if (ReleaseWorkspaceGuard.isForbiddenPath(rel)) continue;
      final file = File(p.joinAll([context.projectPath, ...rel.split('/')]));
      if (await file.exists()) {
        preDirtyBackups[rel] = await file.readAsBytes();
      }
    }

    final excerpt = ReleaseLogSanitizer.extractErrorExcerpt(
      rawOutput,
      maxLines: 140,
      maxChars: 10000,
    );
    final prompt = _buildCliPrompt(
      context: context,
      diagnosis: diagnosis,
      sanitizedExcerpt: excerpt,
    );
    final args = _cliArguments(prompt);

    final runResult = await _processRunner(
      executable,
      args,
      context.projectPath,
      timeout,
    );

    // 2. Inspect files modified/created by CLI.
    final afterStatus = await _gitStatusFiles(context.projectPath);
    final touchedFiles = <String>{};
    for (final rel in afterStatus) {
      final file = File(p.joinAll([context.projectPath, ...rel.split('/')]));
      if (!beforeStatus.contains(rel)) {
        touchedFiles.add(rel);
      } else if (preDirtyBackups.containsKey(rel) && await file.exists()) {
        final afterBytes = await file.readAsBytes();
        if (!_bytesEqual(afterBytes, preDirtyBackups[rel]!)) {
          touchedFiles.add(rel);
        }
      }
    }

    if (touchedFiles.isEmpty) {
      final cliSummary = ReleaseLogSanitizer.sanitize(
        runResult.stdout.trim().isNotEmpty
            ? runResult.stdout.trim()
            : runResult.stderr.trim(),
      );
      return ReleaseFixProposal(
        strategy: ReleaseHealStrategy.cliAgent,
        ruleId: 'cli_${defaultCommandName}_no_change',
        diagnosisSummary: cliSummary.isEmpty
            ? '${kind.displayLabel} không sửa file nào (exit ${runResult.exitCode}).'
            : _shorten(cliSummary),
        category: diagnosis.category,
        confidence: 0.0,
        cannotAutoFixReason:
            '${kind.displayLabel} không tạo ra thay đổi source nào để sửa lỗi.',
        providerLabel: kind.displayLabel,
      );
    }

    // 3. Enforce hard security boundary: reject immediately if any forbidden file changed.
    final forbiddenTouched = touchedFiles
        .where(ReleaseWorkspaceGuard.isForbiddenPath)
        .toList();
    if (forbiddenTouched.isNotEmpty) {
      await _revertTouchedFiles(
        projectPath: context.projectPath,
        touchedFiles: touchedFiles,
        beforeStatus: beforeStatus,
        preDirtyBackups: preDirtyBackups,
      );
      throw StateError(
        '${kind.displayLabel} đã chạm vào file nhạy cảm bị cấm '
        '(${forbiddenTouched.join(', ')}); AMC đã hoàn tác ngay lập tức.',
      );
    }

    // 4. Capture git diff AND build a clean per-file rollback snapshot of pre-CLI state.
    final diffResult = await _processRunner(
      'git',
      ['diff', '--', ...touchedFiles],
      context.projectPath,
      const Duration(seconds: 20),
    );
    final diffText = ReleaseLogSanitizer.sanitize(diffResult.stdout.trim());

    // Temporarily save post-CLI bytes so we can snapshot exact pre-CLI state
    // through ReleaseWorkspaceGuard cleanly, then restore post-CLI bytes!
    final postCliContents = <String, List<int>>{};
    for (final rel in touchedFiles) {
      final file = File(p.joinAll([context.projectPath, ...rel.split('/')]));
      if (await file.exists()) {
        postCliContents[rel] = await file.readAsBytes();
      }
    }

    await _revertTouchedFiles(
      projectPath: context.projectPath,
      touchedFiles: touchedFiles,
      beforeStatus: beforeStatus,
      preDirtyBackups: preDirtyBackups,
    );

    final snapshotId = await workspaceGuard.createSnapshot(
      projectPath: context.projectPath,
      relativePaths: touchedFiles,
    );

    // Re-apply CLI's validated edits (or convert to ReleaseFilePatch list).
    final patches = <ReleaseFilePatch>[];
    for (final rel in touchedFiles) {
      final file = File(p.joinAll([context.projectPath, ...rel.split('/')]));
      final preText = await file.exists() ? await file.readAsString() : '';
      final postBytes = postCliContents[rel];
      if (postBytes != null) {
        await file.parent.create(recursive: true);
        await file.writeAsBytes(postBytes, flush: true);
        final postText = utf8.decode(postBytes, allowMalformed: true);
        patches.add(
          ReleaseFilePatch(
            relativePath: rel,
            searchBlock: preText,
            replaceBlock: postText,
            reason: 'Chỉnh sửa đề xuất bởi ${kind.displayLabel}.',
            isNewFile: preText.isEmpty && !beforeStatus.contains(rel),
          ),
        );
      }
    }

    final summaryOutput = ReleaseLogSanitizer.sanitize(runResult.stdout.trim());
    return ReleaseFixProposal(
      strategy: ReleaseHealStrategy.cliAgent,
      ruleId: 'cli_${defaultCommandName}_${diagnosis.category.name}',
      diagnosisSummary: summaryOutput.isNotEmpty
          ? _shorten(summaryOutput)
          : '${kind.displayLabel} đã sửa ${touchedFiles.length} file (${touchedFiles.join(', ')}).',
      category: diagnosis.category,
      confidence: runResult.exitCode == 0 ? 0.82 : 0.55,
      filePatches: patches,
      providerLabel: kind.displayLabel,
      alreadyAppliedSnapshotId: snapshotId,
      rawDiffPreview: diffText.isEmpty ? null : diffText,
    );
  }

  List<String> _cliArguments(String prompt) => switch (kind) {
    ReleaseAiFixProviderKind.claudeCli => [
      '-p',
      prompt,
      '--output-format',
      'text',
    ],
    ReleaseAiFixProviderKind.geminiCli => ['-p', prompt],
    ReleaseAiFixProviderKind.codexCli => ['exec', prompt],
    _ => ['-p', prompt],
  };

  String _buildCliPrompt({
    required ReleaseHealContext context,
    required ReleaseErrorDiagnosis diagnosis,
    required String sanitizedExcerpt,
  }) {
    return '''
Fix ONLY the following Flutter/${context.platform.name} release build error in this repository.

Rules (STRICT):
1. Do NOT modify or read secrets/credentials (.env, env.properties, key.properties, *.jks, *.p8, google-play*.json, google-services.json, GoogleService-Info.plist).
2. Do NOT run git push, fastlane upload/supply/deliver, or publish commands.
3. Make the smallest surgical source/Gradle/Podfile fix needed so the build succeeds.
4. Respond with a concise Vietnamese summary (2-3 sentences) of the root cause and files edited.

Step: ${context.stepLabel}
Command: ${context.commandLabel}
Detected error: ${diagnosis.title} (${diagnosis.ruleId})

Error log excerpt:
$sanitizedExcerpt
''';
  }

  Future<Set<String>> _gitStatusFiles(String projectPath) async {
    final result = await _processRunner(
      'git',
      ['status', '--porcelain', '-uall'],
      projectPath,
      const Duration(seconds: 15),
    );
    if (result.exitCode != 0) return const {};
    final files = <String>{};
    for (final line in result.stdout.split(RegExp(r'\r?\n'))) {
      if (line.length <= 3) continue;
      var rawPath = line.substring(3).trim();
      if (rawPath.contains(' -> ')) {
        rawPath = rawPath.split(' -> ').last.trim();
      }
      if (rawPath.startsWith('"') && rawPath.endsWith('"')) {
        rawPath = rawPath.substring(1, rawPath.length - 1);
      }
      final normalized = ReleaseWorkspaceGuard.normalizeRelativePath(rawPath);
      if (normalized != null) files.add(normalized);
    }
    return files;
  }

  Future<void> _revertTouchedFiles({
    required String projectPath,
    required Set<String> touchedFiles,
    required Set<String> beforeStatus,
    required Map<String, List<int>> preDirtyBackups,
  }) async {
    for (final rel in touchedFiles) {
      final file = File(p.joinAll([projectPath, ...rel.split('/')]));
      if (preDirtyBackups.containsKey(rel)) {
        await file.parent.create(recursive: true);
        await file.writeAsBytes(preDirtyBackups[rel]!, flush: true);
      } else if (!beforeStatus.contains(rel)) {
        // Check if tracked in HEAD; if so restore HEAD version, otherwise delete untracked file.
        final headCheck = await _processRunner(
          'git',
          ['ls-files', '--error-unmatch', '--', rel],
          projectPath,
          const Duration(seconds: 10),
        );
        if (headCheck.exitCode == 0) {
          await _processRunner(
            'git',
            ['checkout', 'HEAD', '--', rel],
            projectPath,
            const Duration(seconds: 15),
          );
        } else if (await file.exists()) {
          await file.delete();
        }
      }
    }
  }

  static Future<String?> _resolveExecutable(String name) async {
    if (Platform.isWindows) {
      final result = await Process.run('where', [name]);
      if (result.exitCode == 0) {
        final first = result.stdout
            .toString()
            .split(RegExp(r'\r?\n'))
            .map((e) => e.trim())
            .firstWhere((e) => e.isNotEmpty, orElse: () => '');
        if (first.isNotEmpty) return first;
      }
      return null;
    }

    if (Platform.isMacOS && File('/bin/zsh').existsSync()) {
      try {
        final result = await Process.run(
          '/bin/zsh',
          ['-lic', 'command -v $name'],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        ).timeout(const Duration(seconds: 5));
        if (result.exitCode == 0) {
          final candidates = result.stdout
              .toString()
              .split(RegExp(r'\r?\n'))
              .map((line) => line.trim())
              .where((line) => line.startsWith('/'))
              .toList();
          if (candidates.isNotEmpty) return candidates.last;
        }
      } catch (_) {
        // Fallback to which below.
      }
    }

    try {
      final result = await Process.run('which', [name]);
      if (result.exitCode == 0) {
        final resolved = result.stdout.toString().trim();
        if (resolved.isNotEmpty) return resolved;
      }
    } catch (_) {
      // Not found.
    }
    return null;
  }

  static Future<CliAgentProcessResult> _defaultProcessRunner(
    String executable,
    List<String> arguments,
    String workingDirectory,
    Duration timeout,
  ) async {
    final result = await Process.run(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      runInShell: false,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    ).timeout(timeout);
    return CliAgentProcessResult(
      exitCode: result.exitCode,
      stdout: result.stdout?.toString() ?? '',
      stderr: result.stderr?.toString() ?? '',
    );
  }

  bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  String _shorten(String text) {
    final compact = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return compact.length > 280 ? '${compact.substring(0, 280)}…' : compact;
  }
}
