/// Redacts credentials, keys, and tokens before logs are sent to AI or
/// persisted in the local Release Error Ledger.
class ReleaseLogSanitizer {
  const ReleaseLogSanitizer._();

  static final _ansiPattern = RegExp(
    r'\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[@-Z\\-_])',
  );

  static final _pemBlockPattern = RegExp(
    r'-----BEGIN [^-]*PRIVATE KEY-----.*?-----END [^-]*PRIVATE KEY-----',
    dotAll: true,
  );

  static final _jsonPrivateKeyPattern = RegExp(
    r'"private_key"\s*:\s*"(?:\\.|[^"\\])*"',
    caseSensitive: false,
  );

  static final _bearerPattern = RegExp(
    r'(Authorization\s*:\s*Bearer\s+|Bearer\s+)[A-Za-z0-9\-._~+/]+=*',
    caseSensitive: false,
  );

  static final _googleApiKeyPattern = RegExp(r'AIza[0-9A-Za-z\-_]{30,}');

  static final _genericSecretTokensPattern = RegExp(
    r'\b(?:sk-[A-Za-z0-9\-_]{20,}|ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b',
  );

  static final _envSecretAssignPattern = RegExp(
    r'\b(STORE_PASSWORD|KEY_PASSWORD|FASTLANE_PASSWORD|MATCH_PASSWORD|GEMINI_API_KEY|GOOGLE_API_KEY|AMC_KEY_ID|AMC_ISSUER_ID|APP_STORE_CONNECT_API_KEY|x-goog-api-key|api_key|apiKey|password|secret|token)\s*([=:])\s*([^\s,\r\n"'"'"']+|"(?:\\.|[^"\\])*"|'
    "'(?:\\.|[^'\\\\])*')",
    caseSensitive: false,
  );

  static final _urlCredentialsPattern = RegExp(
    r'(https?://)([^/\s:@]+):([^/\s@]+)@',
    caseSensitive: false,
  );

  static final _highSignalLinePattern = RegExp(
    r'(FAILURE:|What went wrong|Error:|ERROR|Exception|\[!\]|ITMS-\d+|'
    r'Google::Apis|fastlane|Execution failed for task|Could not |'
    r'Manifest merger|Duplicate class|Unable to find a specification|'
    r'sandbox is not in sync|Command PhaseScriptExecution|No such module|'
    r'Version code|CFBundleVersion|exit code|exited with|forbidden|unauthorized|'
    r'permission|Keystore|signing|certificate|Provisioning|OutOfMemoryError|'
    r'Metaspace|Bundler::|lib/[^\s:]+\.dart:\d+)',
    caseSensitive: false,
  );

  static String stripAnsi(String raw) {
    return raw
        .replaceAll(_ansiPattern, '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
  }

  /// Removes ANSI escapes and redacts sensitive secrets from [raw].
  static String sanitize(String raw) {
    if (raw.isEmpty) return '';
    var text = stripAnsi(raw);
    text = text.replaceAll(_pemBlockPattern, '[PRIVATE KEY REDACTED]');
    text = text.replaceAll(
      _jsonPrivateKeyPattern,
      '"private_key": "[REDACTED]"',
    );
    text = text.replaceAllMapped(
      _bearerPattern,
      (m) => '${m.group(1)}[REDACTED]',
    );
    text = text.replaceAll(_googleApiKeyPattern, '[API_KEY_REDACTED]');
    text = text.replaceAll(_genericSecretTokensPattern, '[TOKEN_REDACTED]');
    text = text.replaceAllMapped(
      _envSecretAssignPattern,
      (m) => '${m.group(1)}${m.group(2)}[REDACTED]',
    );
    text = text.replaceAllMapped(
      _urlCredentialsPattern,
      (m) => '${m.group(1)}[REDACTED]@',
    );
    return text;
  }

  static String sanitizeCommand(String command) => sanitize(command).trim();

  /// Extracts the highest-signal error lines plus trailing lines, sanitized and
  /// capped at [maxLines] and [maxChars].
  static String extractErrorExcerpt(
    String raw, {
    int maxLines = 100,
    int maxChars = 4096,
  }) {
    final cleaned = sanitize(raw);
    if (cleaned.trim().isEmpty) return '';

    final allLines = cleaned
        .split('\n')
        .map((line) => line.trimRight())
        .where((line) => line.isNotEmpty)
        .toList();
    if (allLines.isEmpty) return '';

    final selectedIndices = <int>{};
    // Keep high-signal lines with +-2 lines of surrounding context.
    for (var i = 0; i < allLines.length; i++) {
      if (_highSignalLinePattern.hasMatch(allLines[i])) {
        for (var offset = -2; offset <= 2; offset++) {
          final target = i + offset;
          if (target >= 0 && target < allLines.length) {
            selectedIndices.add(target);
          }
        }
      }
    }

    // Always include the tail of the log where final stack traces/summaries sit.
    final tailStart = (allLines.length - 45).clamp(0, allLines.length);
    for (var i = tailStart; i < allLines.length; i++) {
      selectedIndices.add(i);
    }

    final sorted = selectedIndices.toList()..sort();
    final trimmedIndices = sorted.length > maxLines
        ? sorted.sublist(sorted.length - maxLines)
        : sorted;

    final buffer = StringBuffer();
    int? prev;
    for (final index in trimmedIndices) {
      if (prev != null && index > prev + 1) {
        buffer.writeln('...');
      }
      buffer.writeln(allLines[index]);
      prev = index;
    }

    var excerpt = buffer.toString().trim();
    if (excerpt.length > maxChars) {
      excerpt = excerpt.substring(excerpt.length - maxChars);
      final newline = excerpt.indexOf('\n');
      if (newline > 0 && newline < 200) {
        excerpt = excerpt.substring(newline + 1);
      }
    }
    return excerpt;
  }
}
