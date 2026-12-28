import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/data/amc_api_client.dart';
import 'package:app_management_center/app/models/release_project.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

class ReleaseNoteGenerationService extends GetxService {
  ReleaseNoteGenerationService({this.quotaFallback, Uri? geminiEndpoint})
    : _geminiEndpoint = geminiEndpoint ?? _geminiInteractionsUri;

  /// Takes over when Gemini answers 429: its quota or rate limit is spent.
  final ReleaseNoteFallbackModel? quotaFallback;
  final Uri _geminiEndpoint;

  /// Whether a fallback AI provider (e.g. Workers AI) is wired in.
  bool get hasFallbackModel => quotaFallback != null;

  Future<GeneratedReleaseNotes> generate({
    required ReleaseProject project,
    required String apiKey,
    required String customPrompt,
    String? releaseVersionName,
  }) async {
    final trimmedKey = apiKey.trim();
    final hasGeminiKey = trimmedKey.isNotEmpty;
    if (!hasGeminiKey && quotaFallback == null) {
      throw const ReleaseNoteGenerationException('Phải có Gemini API key.');
    }

    final history = await _collectGitHistory(project.path);
    if (history.commits.isEmpty) {
      throw const ReleaseNoteGenerationException(
        'Không tìm thấy commit git nào để tạo release note.',
      );
    }

    final appDisplayName = await resolveReleaseNoteAppName(project);
    final version = project.pubspecVersion?.trim();
    final displayVersionName = normalizeReleaseVersionName(
      releaseVersionName ?? version,
    );
    final input = _buildGeminiInput(
      project: project,
      history: history,
      customPrompt: customPrompt,
      appDisplayName: appDisplayName,
      displayVersionName: displayVersionName,
    );
    // Once Gemini's quota is spent — or when no Gemini key is set and Workers
    // AI is available — both the first attempt and any retry go to Workers AI.
    var usedQuotaFallback = !hasGeminiKey;
    Future<String> ask(String prompt) async {
      if (!usedQuotaFallback) {
        try {
          return await _requestGeminiReleaseNotes(
            apiKey: trimmedKey,
            input: prompt,
          );
        } on GeminiQuotaExceededException catch (error) {
          if (quotaFallback == null) rethrow;
          usedQuotaFallback = true;
          return _askQuotaFallback(prompt, error);
        }
      }
      return _askQuotaFallback(prompt, null);
    }

    var notes = await ask(input);
    if (_shouldRetryReleaseNote(notes, appDisplayName)) {
      notes = await ask(
        _buildRetryInput(
          input,
          notes,
          appDisplayName: appDisplayName,
          displayVersionName: displayVersionName,
        ),
      );
      if (_shouldRetryReleaseNote(notes, appDisplayName)) {
        notes = buildSafeFallbackReleaseNote(
          appDisplayName,
          versionName: displayVersionName,
        );
      }
    }

    return GeneratedReleaseNotes(
      notes: notes,
      appDisplayName: appDisplayName,
      version: version == null || version.isEmpty ? null : version,
      gitRangeLabel: history.rangeLabel,
      commitCount: history.commits.length,
      usedFallbackRange: history.usedFallbackRange,
      usedQuotaFallback: usedQuotaFallback,
    );
  }

  /// [geminiError] is set on the first fallback call, so a failure there
  /// explains that Gemini ran out first.
  Future<String> _askQuotaFallback(
    String prompt,
    GeminiQuotaExceededException? geminiError,
  ) async {
    try {
      final text = await quotaFallback!.generate(
        instructions: _systemInstruction,
        input: prompt,
      );
      return _normalizeReleaseNoteText(_stripCodeFence(text));
    } on ReleaseNoteGenerationException catch (error) {
      if (geminiError == null) rethrow;
      throw ReleaseNoteGenerationException(
        '${geminiError.message} Workers AI dự phòng cũng lỗi: ${error.message}',
      );
    }
  }

  Future<_GitHistory> _collectGitHistory(String projectPath) async {
    await _runGit(projectPath, const [
      'rev-parse',
      '--show-toplevel',
    ], failureMessage: 'Dự án đang chọn không phải git repository.');

    final tagResult = await _runGit(projectPath, const [
      'describe',
      '--tags',
      '--abbrev=0',
    ], allowFailure: true);
    final latestTag = tagResult.output.trim();
    final hasTag = tagResult.exitCode == 0 && latestTag.isNotEmpty;

    final releaseCommitBoundary = await _findLatestReleaseCommitBoundary(
      projectPath,
    );

    String? boundary;
    String? boundaryLabel;
    if (hasTag && releaseCommitBoundary != null) {
      final tagIsOlder = await _isStrictAncestor(
        projectPath,
        latestTag,
        releaseCommitBoundary.hash,
      );
      if (tagIsOlder) {
        boundary = releaseCommitBoundary.hash;
        boundaryLabel = '${releaseCommitBoundary.label}..HEAD';
      } else {
        boundary = latestTag;
        boundaryLabel = '$latestTag..HEAD';
      }
    } else if (hasTag) {
      boundary = latestTag;
      boundaryLabel = '$latestTag..HEAD';
    } else if (releaseCommitBoundary != null) {
      boundary = releaseCommitBoundary.hash;
      boundaryLabel = '${releaseCommitBoundary.label}..HEAD';
    }

    List<_GitCommit> commits = const [];
    var usedFallbackRange = boundary == null;
    var rangeLabel = boundaryLabel ?? 'latest 20 commits';

    if (boundary != null) {
      commits = await _readCommits(
        projectPath,
        range: '$boundary..HEAD',
        limit: 80,
        noMerges: true,
      );
      if (commits.isEmpty) {
        commits = await _readCommits(
          projectPath,
          range: '$boundary..HEAD',
          limit: 80,
          noMerges: false,
        );
      }
    }

    if (commits.isEmpty) {
      usedFallbackRange = true;
      rangeLabel = 'latest 20 commits';
      commits = await _readCommits(
        projectPath,
        limit: 20,
        noMerges: true,
      );
      if (commits.isEmpty) {
        commits = await _readCommits(
          projectPath,
          limit: 20,
          noMerges: false,
        );
      }
    }

    return _GitHistory(
      rangeLabel: rangeLabel,
      commits: _filterCommitsForReleaseNotes(commits),
      usedFallbackRange: usedFallbackRange,
    );
  }

  Future<({String hash, String label})?> _findLatestReleaseCommitBoundary(
    String projectPath,
  ) async {
    final result = await _runGit(projectPath, const [
      'log',
      '-n',
      '2',
      '--format=%H%x1f%h%x1f%s',
      '--grep=^chore(release): v',
    ], allowFailure: true);
    if (result.exitCode != 0 || result.output.trim().isEmpty) return null;

    final headResult = await _runGit(projectPath, const [
      'rev-parse',
      'HEAD',
    ], allowFailure: true);
    final headHash = headResult.exitCode == 0 ? headResult.output.trim() : '';

    final entries = result.output
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) => line.split('\x1f'))
        .where((parts) => parts.length >= 2)
        .toList();
    if (entries.isEmpty) return null;

    for (final parts in entries) {
      final fullHash = parts[0].trim();
      final shortHash = parts[1].trim();
      final subject = parts.length > 2 ? parts[2].trim() : '';
      if (fullHash.isEmpty || fullHash == headHash) continue;
      final versionMatch = RegExp(
        r'^chore\(release\):\s*(v\S+)',
        caseSensitive: false,
      ).firstMatch(subject);
      final label = versionMatch?.group(1) ?? shortHash;
      return (hash: fullHash, label: label);
    }
    return null;
  }

  Future<bool> _isStrictAncestor(
    String projectPath,
    String olderRef,
    String newerRef,
  ) async {
    final sameCheck = await _runGit(projectPath, [
      'rev-parse',
      '$olderRef^{commit}',
    ], allowFailure: true);
    if (sameCheck.exitCode == 0 && sameCheck.output.trim() == newerRef) {
      return false;
    }
    final ancestorCheck = await _runGit(projectPath, [
      'merge-base',
      '--is-ancestor',
      olderRef,
      newerRef,
    ], allowFailure: true);
    return ancestorCheck.exitCode == 0;
  }

  Future<List<_GitCommit>> _readCommits(
    String projectPath, {
    String? range,
    required int limit,
    required bool noMerges,
  }) async {
    final args = <String>[
      'log',
      if (noMerges) '--no-merges',
      ?range,
      '-n',
      '$limit',
      '--date=short',
      r'--pretty=format:%x1e%h%x1f%ad%x1f%s%x1f%b',
    ];
    final logResult = await _runGit(projectPath, args);
    return _parseCommits(logResult.output);
  }

  List<_GitCommit> _filterCommitsForReleaseNotes(List<_GitCommit> commits) {
    if (commits.isEmpty) return commits;

    final withoutReleaseBumps = commits
        .where((commit) => !_releaseCommitSubjectPattern.hasMatch(commit.subject))
        .toList();
    final base = withoutReleaseBumps.isNotEmpty ? withoutReleaseBumps : commits;

    final withoutMergeNoise = base
        .where((commit) => !_mergeCommitSubjectPattern.hasMatch(commit.subject))
        .toList();
    final cleanBase = withoutMergeNoise.isNotEmpty ? withoutMergeNoise : base;

    final userFacing = cleanBase
        .where(
          (commit) => !_internalChoreCommitPattern.hasMatch(commit.subject),
        )
        .toList();
    return userFacing.isNotEmpty ? userFacing : cleanBase;
  }

  Future<_CommandResult> _runGit(
    String projectPath,
    List<String> arguments, {
    bool allowFailure = false,
    String? failureMessage,
  }) async {
    try {
      final result = await Process.run(
        'git',
        arguments,
        workingDirectory: projectPath,
        runInShell: false,
      );
      final output = '${result.stdout}${result.stderr}'.trim();
      if (!allowFailure && result.exitCode != 0) {
        throw ReleaseNoteGenerationException(
          failureMessage ?? 'Lệnh git lỗi: $output',
        );
      }
      return _CommandResult(exitCode: result.exitCode, output: output);
    } on ProcessException catch (error) {
      if (allowFailure) {
        return _CommandResult(exitCode: -1, output: error.message);
      }
      throw ReleaseNoteGenerationException(
        failureMessage ?? 'Chạy git lỗi: ${error.message}',
      );
    }
  }

  List<_GitCommit> _parseCommits(String output) {
    final records = output
        .split('\x1e')
        .map((record) => record.trim())
        .where((record) => record.isNotEmpty);
    final commits = <_GitCommit>[];

    for (final record in records) {
      final parts = record.split('\x1f');
      if (parts.length < 3) continue;
      commits.add(
        _GitCommit(
          hash: parts[0].trim(),
          date: parts[1].trim(),
          subject: parts[2].trim(),
          body: parts.length > 3 ? parts.sublist(3).join('\x1f').trim() : '',
        ),
      );
    }

    return commits;
  }

  String _buildGeminiInput({
    required ReleaseProject project,
    required _GitHistory history,
    required String customPrompt,
    required String appDisplayName,
    String? displayVersionName,
  }) {
    final openingLine = displayVersionName == null
        ? 'Xin chào! $appDisplayName phiên bản mới có gì mới:'
        : 'Xin chào! $appDisplayName $displayVersionName có gì mới:';
    final closingLine =
        'Mời bạn cập nhật ngay để có trải nghiệm tốt nhất. Cảm ơn bạn đã đồng hành cùng $appDisplayName!';

    final buffer = StringBuffer()
      ..writeln('Project: ${project.name}')
      ..writeln('App display name: $appDisplayName')
      ..writeln('Version: ${displayVersionName ?? 'phiên bản mới'}')
      ..writeln('Git range: ${history.rangeLabel}')
      ..writeln()
      ..writeln('Required Vietnamese format (follow strictly):')
      ..writeln(openingLine)
      ..writeln('- <Cải tiến hoặc tính năng hướng người dùng 1>')
      ..writeln('- <Cải tiến hoặc tính năng hướng người dùng 2>')
      ..writeln('- <Cải tiến hoặc tính năng hướng người dùng 3>')
      ..writeln(closingLine)
      ..writeln()
      ..writeln('Release note rules:')
      ..writeln('- Start with the exact opening line: "$openingLine"')
      ..writeln('- Include 2-4 concise bullet lines starting with "- ".')
      ..writeln('- End with the exact closing line: "$closingLine"')
      ..writeln('- Write natural Vietnamese for app end users, not developers.')
      ..writeln('- Convert technical commit subjects into concrete user benefits.')
      ..writeln('- Skip merge commits, chore, build tooling, Flutter tests, CI/CD,')
      ..writeln('  Codex/agent configs, and internal refactors.')
      ..writeln('- Never copy raw English commit subjects, PR numbers, or hashes.')
      ..writeln('- Avoid internal words such as architecture, refactor, API,')
      ..writeln('  service, controller, module, database, migration, merge, commit.')
      ..writeln('- If changes are only technical, write 1-2 safe bullets about')
      ..writeln('  performance, stability, and user experience improvements.')
      ..writeln('- Keep the entire release note under 500 Unicode characters.')
      ..writeln()
      ..writeln('User custom prompt:')
      ..writeln(
        customPrompt.trim().isEmpty
            ? defaultReleaseNotePrompt
            : customPrompt.trim(),
      )
      ..writeln()
      ..writeln('Git commits:');

    var totalChars = 0;
    for (final commit in history.commits) {
      final formatted = commit.formatForPrompt();
      if (totalChars + formatted.length > _maxPromptCommitChars) {
        buffer.writeln('- Additional commits omitted to keep prompt compact.');
        break;
      }
      buffer.writeln(formatted);
      totalChars += formatted.length;
    }

    return buffer.toString();
  }

  Future<String> _requestGeminiReleaseNotes({
    required String apiKey,
    required String input,
  }) async {
    final client = HttpClient()..connectionTimeout = _connectionTimeout;

    try {
      final request = await client.postUrl(_geminiEndpoint);
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      request.headers.set('x-goog-api-key', apiKey);
      final payload = utf8.encode(
        jsonEncode({
          'model': defaultGeminiReleaseNoteModel,
          'system_instruction': _systemInstruction,
          'input': input,
          'generation_config': {
            'temperature': 0.25,
            'max_output_tokens': _geminiReleaseNoteMaxOutputTokens,
            'thinking_level': 'low',
          },
        }),
      );
      request.contentLength = payload.length;
      request.add(payload);

      final response = await request.close().timeout(_requestTimeout);
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode == HttpStatus.tooManyRequests) {
        throw GeminiQuotaExceededException(
          _geminiErrorMessage(response.statusCode, body),
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ReleaseNoteGenerationException(
          _geminiErrorMessage(response.statusCode, body),
        );
      }

      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        throw const ReleaseNoteGenerationException(
          'Gemini trả về phản hồi lạ.',
        );
      }

      final text = _extractResponseText(decoded).trim();
      if (text.isEmpty) {
        throw const ReleaseNoteGenerationException(
          'Gemini không trả về nội dung release note.',
        );
      }

      return _normalizeReleaseNoteText(_stripCodeFence(text));
    } on TimeoutException {
      throw const ReleaseNoteGenerationException('Request tới Gemini quá hạn.');
    } on SocketException catch (error) {
      throw ReleaseNoteGenerationException(
        'Lỗi mạng khi gọi Gemini: ${error.message}',
      );
    } on FormatException {
      throw const ReleaseNoteGenerationException(
        'Gemini trả về JSON không hợp lệ.',
      );
    } finally {
      client.close(force: true);
    }
  }

  String _extractResponseText(Map response) {
    final outputText = response['output_text'];
    if (outputText is String && outputText.trim().isNotEmpty) {
      return outputText;
    }

    final steps = response['steps'];
    if (steps is List) {
      final parts = <String>[];
      for (final step in steps) {
        if (step is! Map) continue;
        if (step['type'] != 'model_output') continue;
        final content = step['content'];
        if (content is! List) continue;
        for (final item in content) {
          if (item is! Map) continue;
          final text = item['text'];
          if (item['type'] == 'text' && text is String) {
            parts.add(text);
          }
        }
      }
      if (parts.isNotEmpty) return parts.join('\n').trim();
    }

    final outputs = response['outputs'];
    if (outputs is List) {
      final parts = <String>[];
      for (final item in outputs) {
        if (item is! Map) continue;
        final text = item['text'];
        if (item['type'] == 'text' && text is String) {
          parts.add(text);
        }
      }
      if (parts.isNotEmpty) return parts.join('\n').trim();
    }

    final candidates = response['candidates'];
    if (candidates is List) {
      final parts = <String>[];
      for (final candidate in candidates) {
        if (candidate is! Map) continue;
        final content = candidate['content'];
        if (content is! Map) continue;
        final candidateParts = content['parts'];
        if (candidateParts is! List) continue;
        for (final part in candidateParts) {
          if (part is! Map) continue;
          final text = part['text'];
          if (text is String) parts.add(text);
        }
      }
      if (parts.isNotEmpty) return parts.join('\n').trim();
    }

    return '';
  }

  String _stripCodeFence(String value) {
    final trimmed = value.trim();
    if (!trimmed.startsWith('```') || !trimmed.endsWith('```')) {
      return trimmed;
    }

    final firstLineBreak = trimmed.indexOf('\n');
    if (firstLineBreak < 0) return trimmed;
    return trimmed.substring(firstLineBreak + 1, trimmed.length - 3).trim();
  }

  String _normalizeReleaseNoteText(String value) {
    var text = value
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .trim();
    if (text.length >= 2) {
      final first = text[0];
      final last = text[text.length - 1];
      final wrappedInQuotes =
          (first == '"' && last == '"') ||
          (first == "'" && last == "'") ||
          (first == '“' && last == '”') ||
          (first == '‘' && last == '’');
      if (wrappedInQuotes) {
        text = text.substring(1, text.length - 1).trim();
      }
    }

    final lines = <String>[];
    for (final rawLine in text.split('\n')) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;
      line = line.replaceAll('**', '');
      final isBullet = _bulletPrefixPattern.hasMatch(line);
      if (isBullet) {
        line = line.replaceFirst(_bulletPrefixPattern, '');
      }
      line = line
          .replaceFirst(RegExp(r'''^[`'"“”‘’:\s]+'''), '')
          .replaceFirst(_conventionalCommitPrefixPattern, '')
          .trim();
      if (line.isEmpty) continue;
      lines.add(isBullet ? '- $line' : line);
    }

    return lines.join('\n').trim();
  }

  bool _looksInternalReleaseNote(String notes) {
    final normalized = notes.toLowerCase();
    return _internalReleaseNoteTerms.any(normalized.contains) ||
        _rawCommitLeakPattern.hasMatch(notes);
  }

  bool _shouldRetryReleaseNote(String notes, String appDisplayName) {
    return _looksInternalReleaseNote(notes) ||
        !isUsableGeneratedReleaseNote(
          notes: notes,
          appDisplayName: appDisplayName,
        );
  }

  String _buildRetryInput(
    String input,
    String previousOutput, {
    required String appDisplayName,
    String? displayVersionName,
  }) {
    final safeExample = buildSafeFallbackReleaseNote(
      appDisplayName,
      versionName: displayVersionName,
    );
    return '$input\n\n'
        'The previous output was incomplete, leaked raw commit text, or was too technical for Google Play users:\n'
        '$previousOutput\n\n'
        'Rewrite it in natural Vietnamese for end users using the exact opening, '
        '2-4 "- " bullet points, and closing CTA under 500 characters. '
        'Never copy English commit subjects, PR/merge messages, or use words '
        'like "triển khai", "kiến trúc", "refactor", "API", "service", '
        '"controller", "module", "database", "merge", or "commit". '
        'If the commits are only internal work, output:\n$safeExample';
  }

  String _geminiErrorMessage(int statusCode, String body) {
    var message = body.trim();
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final error = decoded['error'];
        if (error is Map && error['message'] is String) {
          message = error['message'] as String;
        }
      }
    } catch (_) {
      // Keep the raw response body when it is not JSON.
    }

    final prefix = switch (statusCode) {
      401 || 403 => 'Gemini API key sai hoặc không đủ quyền',
      429 => 'Đã vượt giới hạn gọi Gemini',
      >= 500 => 'Dịch vụ Gemini lỗi',
      _ => 'Gọi Gemini lỗi',
    };

    if (message.isEmpty) return '$prefix ($statusCode).';
    return '$prefix ($statusCode): $message';
  }
}

class GeneratedReleaseNotes {
  const GeneratedReleaseNotes({
    required this.notes,
    required this.appDisplayName,
    required this.version,
    required this.gitRangeLabel,
    required this.commitCount,
    required this.usedFallbackRange,
    this.usedQuotaFallback = false,
  });

  final String notes;
  final String appDisplayName;
  final String? version;
  final String gitRangeLabel;
  final int commitCount;
  final bool usedFallbackRange;

  /// Gemini's quota was spent, so Workers AI wrote the note.
  final bool usedQuotaFallback;
}

class ReleaseNoteGenerationException implements Exception {
  const ReleaseNoteGenerationException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Gemini answered 429: the key's quota or rate limit is used up.
class GeminiQuotaExceededException extends ReleaseNoteGenerationException {
  const GeminiQuotaExceededException(super.message);
}

/// A model that writes the note when Gemini cannot.
abstract interface class ReleaseNoteFallbackModel {
  /// Throws [ReleaseNoteGenerationException] with a user-facing message.
  Future<String> generate({
    required String instructions,
    required String input,
  });
}

/// The amc-api Worker's Workers AI free tier (cloudflare/amc-api/src/ai.ts).
/// Needs a signed-in AMC session.
class WorkersAiReleaseNoteModel implements ReleaseNoteFallbackModel {
  WorkersAiReleaseNoteModel(this._api);

  final AmcApiClient _api;

  @override
  Future<String> generate({
    required String instructions,
    required String input,
  }) async {
    final Map<String, Object?> response;
    try {
      response = await _api.post(
        '/ai/release-notes',
        body: {'instructions': instructions, 'input': input},
        timeout: _requestTimeout,
      );
    } on AmcApiException catch (error) {
      throw ReleaseNoteGenerationException(
        error.isUnauthorized
            ? 'Cần đăng nhập AMC để dùng Workers AI.'
            : error.message,
      );
    }
    final text = response['text'];
    if (text is! String || text.trim().isEmpty) {
      throw const ReleaseNoteGenerationException(
        'Workers AI không trả về nội dung release note.',
      );
    }
    return text;
  }
}

class _CommandResult {
  const _CommandResult({required this.exitCode, required this.output});

  final int exitCode;
  final String output;
}

class _GitHistory {
  const _GitHistory({
    required this.rangeLabel,
    required this.commits,
    required this.usedFallbackRange,
  });

  final String rangeLabel;
  final List<_GitCommit> commits;
  final bool usedFallbackRange;
}

class _GitCommit {
  const _GitCommit({
    required this.hash,
    required this.date,
    required this.subject,
    required this.body,
  });

  final String hash;
  final String date;
  final String subject;
  final String body;

  String formatForPrompt() {
    final compactBody = body
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .take(4)
        .join(' ');
    final details = compactBody.isEmpty ? '' : ' Details: $compactBody';
    return '- $date $hash: ${_truncate(subject, 220)}$details';
  }

  String _truncate(String value, int maxChars) {
    if (value.length <= maxChars) return value;
    return '${value.substring(0, maxChars - 3)}...';
  }
}

const defaultGeminiReleaseNoteModel = 'gemini-3.5-flash';

Future<String> resolveReleaseNoteAppName(ReleaseProject project) async {
  final androidAppName = await readAndroidAppDisplayName(project.path);
  if (androidAppName != null && androidAppName.trim().isNotEmpty) {
    return androidAppName.trim();
  }

  return releaseNoteAppName(project.name);
}

Future<String?> readAndroidAppDisplayName(String projectPath) async {
  final manifest = File(
    p.join(projectPath, 'android', 'app', 'src', 'main', 'AndroidManifest.xml'),
  );
  if (!manifest.existsSync()) return null;

  try {
    final label = parseAndroidManifestLabel(await manifest.readAsString());
    if (label == null || label.trim().isEmpty) return null;

    final stringName = androidStringResourceName(label);
    if (stringName != null) {
      return await _readAndroidStringResource(projectPath, stringName);
    }

    if (label.trim().startsWith('@')) return null;
    return normalizeAndroidResourceText(label);
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

String? parseAndroidManifestLabel(String source) {
  final applicationTag = RegExp(
    r'<application\b[^>]*>',
    dotAll: true,
  ).firstMatch(_removeXmlComments(source))?.group(0);
  if (applicationTag == null) return null;

  return _parseXmlAttribute(applicationTag, 'android:label') ??
      _parseXmlAttribute(applicationTag, 'label');
}

String? parseAndroidStringResource(String source, String name) {
  final cleaned = _removeXmlComments(source);
  final escapedName = RegExp.escape(name);
  final stringPattern = RegExp(
    '<string\\b(?=[^>]*\\bname\\s*=\\s*["\']$escapedName["\'])[^>]*>'
    r'(.*?)</string>',
    dotAll: true,
  );
  final match = stringPattern.firstMatch(cleaned);
  if (match == null) return null;

  return normalizeAndroidResourceText(match.group(1) ?? '');
}

String? androidStringResourceName(String value) {
  final match = RegExp(r'^@string/([A-Za-z0-9_.]+)$').firstMatch(value.trim());
  return match?.group(1);
}

String? normalizeReleaseVersionName(String? rawVersion) {
  final trimmed = rawVersion?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final nameOnly = trimmed.split('+').first.trim();
  return nameOnly.isEmpty ? null : nameOnly;
}

String buildSafeFallbackReleaseNote(String appName, {String? versionName}) {
  final cleanVersion = normalizeReleaseVersionName(versionName);
  final opening = cleanVersion == null
      ? 'Xin chào! $appName phiên bản mới có gì mới:'
      : 'Xin chào! $appName $cleanVersion có gì mới:';
  return '$opening\n'
      '- Cải thiện hiệu năng, độ ổn định và trải nghiệm sử dụng ứng dụng\n'
      'Mời bạn cập nhật ngay để có trải nghiệm tốt nhất. Cảm ơn bạn đã đồng hành cùng $appName!';
}

String releaseNoteAppName(String projectName) {
  final normalized = projectName.toLowerCase();
  if (normalized.contains('vnetrip') || normalized.contains('vntrip')) {
    return 'VNeTrip';
  }
  return projectName
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .trim()
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');
}

bool isUsableGeneratedReleaseNote({
  required String notes,
  required String appDisplayName,
}) {
  final trimmed = notes.trim();
  if (trimmed.runes.length < _minimumGeneratedReleaseNoteRunes) {
    return false;
  }

  if (_commitHashOnlyPattern.hasMatch(trimmed) ||
      _analysisLeakPattern.hasMatch(trimmed)) {
    return false;
  }

  final normalized = trimmed.toLowerCase();
  final normalizedAppName = appDisplayName.trim().toLowerCase();
  if (normalizedAppName.isNotEmpty && !normalized.contains(normalizedAppName)) {
    return false;
  }

  if (!_releaseNoteCtaPattern.hasMatch(normalized)) {
    return false;
  }

  if (_incompleteThankYouPattern.hasMatch(normalized)) {
    return false;
  }

  return true;
}

Future<String?> _readAndroidStringResource(
  String projectPath,
  String name,
) async {
  final valuesDirectory = Directory(
    p.join(projectPath, 'android', 'app', 'src', 'main', 'res', 'values'),
  );
  if (!valuesDirectory.existsSync()) return null;

  final files = <File>[];
  final preferred = File(p.join(valuesDirectory.path, 'strings.xml'));
  if (preferred.existsSync()) files.add(preferred);

  try {
    final otherFiles =
        valuesDirectory
            .listSync()
            .whereType<File>()
            .where((file) => p.extension(file.path).toLowerCase() == '.xml')
            .where((file) => !p.equals(file.path, preferred.path))
            .toList()
          ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
    files.addAll(otherFiles);
  } on FileSystemException {
    return null;
  }

  for (final file in files) {
    try {
      final value = parseAndroidStringResource(await file.readAsString(), name);
      if (value != null && value.trim().isNotEmpty) return value.trim();
    } on FileSystemException {
      continue;
    } on FormatException {
      continue;
    }
  }

  return null;
}

String? _parseXmlAttribute(String tag, String name) {
  final escapedName = RegExp.escape(name);
  final doubleQuoted = RegExp(
    '\\b$escapedName\\s*=\\s*"([^"]*)"',
    dotAll: true,
  ).firstMatch(tag);
  if (doubleQuoted != null) {
    return normalizeAndroidResourceText(doubleQuoted.group(1) ?? '');
  }

  final singleQuoted = RegExp(
    "\\b$escapedName\\s*=\\s*'([^']*)'",
    dotAll: true,
  ).firstMatch(tag);
  if (singleQuoted != null) {
    return normalizeAndroidResourceText(singleQuoted.group(1) ?? '');
  }

  return null;
}

String normalizeAndroidResourceText(String value) {
  final withoutCdata = value.replaceAllMapped(
    RegExp(r'<!\[CDATA\[(.*?)\]\]>', dotAll: true),
    (match) => match.group(1) ?? '',
  );
  final withoutTags = withoutCdata.replaceAll(RegExp(r'<[^>]+>'), '');
  return _decodeXmlEntities(withoutTags)
      .replaceAllMapped(RegExp(r'\\u([0-9A-Fa-f]{4})'), (match) {
        final codePoint = int.tryParse(match.group(1)!, radix: 16);
        return codePoint == null
            ? match.group(0)!
            : String.fromCharCode(codePoint);
      })
      .replaceAll(r'\n', ' ')
      .replaceAll(r'\t', ' ')
      .replaceAll(r'\"', '"')
      .replaceAll(r"\'", "'")
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

String _removeXmlComments(String source) {
  return source.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
}

String _decodeXmlEntities(String value) {
  return value
      .replaceAllMapped(RegExp(r'&#x([0-9A-Fa-f]+);'), (match) {
        final codePoint = int.tryParse(match.group(1)!, radix: 16);
        return codePoint == null
            ? match.group(0)!
            : String.fromCharCode(codePoint);
      })
      .replaceAllMapped(RegExp(r'&#([0-9]+);'), (match) {
        final codePoint = int.tryParse(match.group(1)!);
        return codePoint == null
            ? match.group(0)!
            : String.fromCharCode(codePoint);
      })
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");
}

const defaultReleaseNotePrompt =
    'Viết release note tiếng Việt ngắn gọn, thân thiện cho người dùng trên Google Play '
    'theo đúng cấu trúc sau:\n'
    'Xin chào! <Tên ứng dụng> <Phiên bản> có gì mới:\n'
    '- <Cải tiến hoặc tính năng nổi bật hướng người dùng 1>\n'
    '- <Cải tiến hoặc tính năng nổi bật hướng người dùng 2>\n'
    '- <Cải tiến hoặc tính năng nổi bật hướng người dùng 3>\n'
    'Mời bạn cập nhật ngay để có trải nghiệm tốt nhất. Cảm ơn bạn đã đồng hành cùng <Tên ứng dụng>!\n'
    'Chuyển commit kỹ thuật thành lợi ích dễ hiểu cho người dùng cuối; bỏ qua commit merge, '
    'chore, cấu hình build, test, CI/CD, refactor. Không chép nguyên văn commit tiếng Anh, '
    'không nêu mã commit, PR, branch, kiến trúc, API, service, module hay database. '
    'Không bịa tính năng. Giữ tổng độ dài dưới 500 ký tự.';

const _systemInstruction =
    'You generate mobile app release notes in Vietnamese from git history. '
    'Write only the final release note text. Do not include headings, markdown '
    'fences, bold markers, commit hashes, PR numbers, internal branch names, '
    'or implementation-only details. Follow this exact structure:\n'
    'Xin chào! <App display name> <Version> có gì mới:\n'
    '- <User-facing improvement 1 in natural Vietnamese>\n'
    '- <User-facing improvement 2 in natural Vietnamese>\n'
    '- <User-facing improvement 3 in natural Vietnamese>\n'
    'Mời bạn cập nhật ngay để có trải nghiệm tốt nhất. Cảm ơn bạn đã đồng hành cùng <App display name>!\n'
    'Use 2 to 4 concise bullet points starting with "- ". Ignore merge commits, '
    'chore, build tooling, tests, CI/CD, and internal refactors. Never copy '
    'commit subjects verbatim. Avoid technical wording such as triển khai, '
    'kiến trúc, refactor, API, service, controller, module, database, migration, '
    'merge, and commit. If commits are mostly internal, summarize them as '
    'performance, stability, and experience improvements. Keep it truthful, '
    'user-facing, concise, and strictly under 500 Unicode characters.';

const _maxPromptCommitChars = 30000;
const _geminiReleaseNoteMaxOutputTokens = 2048;
const _minimumGeneratedReleaseNoteRunes = 45;
const _connectionTimeout = Duration(seconds: 20);
const _requestTimeout = Duration(seconds: 60);
final _geminiInteractionsUri = Uri.parse(
  'https://generativelanguage.googleapis.com/v1beta/interactions',
);

final _bulletPrefixPattern = RegExp(r'^(?:[-*•–—]|\d+[.)])\s+');
final _conventionalCommitPrefixPattern = RegExp(
  r'^(?:feat|fix|chore|refactor|perf|build|ci|docs|test|style)'
  r'(?:\([^)]+\))?!?:\s*',
  caseSensitive: false,
);
final _releaseCommitSubjectPattern = RegExp(
  r'^chore\(release\):',
  caseSensitive: false,
);
final _mergeCommitSubjectPattern = RegExp(
  r'^merge\s+(?:pull\s+request|branch|remote-tracking\s+branch)\b',
  caseSensitive: false,
);
final _internalChoreCommitPattern = RegExp(
  r'^(?:chore|ci|build|test|docs|style|refactor)(?:\([^)]+\))?!?:\s*',
  caseSensitive: false,
);
final _rawCommitLeakPattern = RegExp(
  r'(?:^|\n)\s*-?\s*(?:merge\s+(?:pull\s+request|branch)\b|'
  r'(?:feat|fix|chore|refactor|perf|build|ci|docs|test|style)(?:\([^)]+\))?!?:\s+)',
  caseSensitive: false,
);
final _releaseNoteCtaPattern = RegExp(
  r'(cập nhật|tải|download|trải nghiệm|khám phá)',
  caseSensitive: false,
);
final _commitHashOnlyPattern = RegExp(
  r'''^[\s`'",.;:\-\[\]()]*[0-9a-f]{6,40}[\s`'",.;:\-\[\](),]*$''',
  caseSensitive: false,
);
final _analysisLeakPattern = RegExp(
  r'(^|\n)\s*\d+\.\s+\*\*|final polish|no markdown|plain text',
  caseSensitive: false,
);
final _incompleteThankYouPattern = RegExp(
  r'cảm ơn bạn đã tin tưởng sử dụng\s*$',
  caseSensitive: false,
);

const _internalReleaseNoteTerms = [
  'triển khai kiến trúc',
  'kiến trúc',
  'refactor',
  'api',
  'service',
  'controller',
  'module',
  'database',
  'migration',
  'schema',
  'repository',
  'endpoint',
  'commit',
  'merge pull request',
  'merge branch',
  'pull request #',
];
