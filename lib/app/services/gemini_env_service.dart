import 'dart:io';

import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class GeminiEnvService extends GetxService {
  GeminiEnvService({
    Directory? rootDirectory,
    Future<Directory> Function()? supportDirectoryProvider,
    Directory Function()? currentDirectoryProvider,
  }) : _explicitRootDirectory = rootDirectory,
       _supportDirectoryProvider =
           supportDirectoryProvider ?? getApplicationSupportDirectory,
       _currentDirectoryProvider =
           currentDirectoryProvider ?? (() => Directory.current);

  final Directory? _explicitRootDirectory;
  final Future<Directory> Function() _supportDirectoryProvider;
  final Directory Function() _currentDirectoryProvider;

  Directory? _cachedWritableRoot;

  /// Legacy synchronous accessor used by tests with an explicit [rootDirectory].
  File get envFile => File(
    p.join(
      (_explicitRootDirectory ?? _cachedWritableRoot ?? _currentDirectoryProvider())
          .path,
      '.env',
    ),
  );

  Future<File> resolveEnvFile() async {
    final explicit = _explicitRootDirectory;
    if (explicit != null) {
      return File(p.join(explicit.path, '.env'));
    }
    final dir = _cachedWritableRoot ??= await _supportDirectoryProvider();
    return File(p.join(dir.path, '.env'));
  }

  File? _devFallbackEnvFile() {
    if (_explicitRootDirectory != null) return null;
    final currentPath = _currentDirectoryProvider().path;
    // Packaged macOS `.app` bundles launch with CWD = `/` (read-only).
    if (currentPath == '/' || currentPath.isEmpty) return null;
    final file = File(p.join(currentPath, '.env'));
    return file.existsSync() ? file : null;
  }

  Future<String?> readApiKey() async {
    final fromFile = await readValue(_geminiApiKeyName);
    if (fromFile != null && fromFile.trim().isNotEmpty) {
      return fromFile.trim();
    }

    final fromGeminiEnv = Platform.environment[_geminiApiKeyName]?.trim();
    if (fromGeminiEnv != null && fromGeminiEnv.isNotEmpty) {
      return fromGeminiEnv;
    }

    final fromGoogleEnv = Platform.environment['GOOGLE_API_KEY']?.trim();
    if (fromGoogleEnv != null && fromGoogleEnv.isNotEmpty) {
      return fromGoogleEnv;
    }

    return null;
  }

  Future<void> saveApiKey(String apiKey) async {
    final trimmed = apiKey.trim();
    if (trimmed.isEmpty) {
      throw const GeminiEnvException('Gemini API key is required.');
    }

    await writeValue(_geminiApiKeyName, trimmed);
  }

  Future<String?> readValue(String key) async {
    final primary = await resolveEnvFile();
    final fromPrimary = await _readKeyFromFile(primary, key);
    if (fromPrimary != null) return fromPrimary;

    final fallback = _devFallbackEnvFile();
    if (fallback != null && !p.equals(fallback.path, primary.path)) {
      return _readKeyFromFile(fallback, key);
    }

    return null;
  }

  Future<void> writeValue(String key, String value) async {
    final target = await resolveEnvFile();
    await target.parent.create(recursive: true);

    // Seed existing keys from a local dev `.env` on first write so keys such
    // as ARC_RESOURCE_EXPORT_KEY stay intact when migrating to App Support.
    if (!target.existsSync()) {
      final fallback = _devFallbackEnvFile();
      if (fallback != null && !p.equals(fallback.path, target.path)) {
        try {
          await fallback.copy(target.path);
        } on FileSystemException {
          // Proceed with a fresh .env if copying fails.
        }
      }
    }

    final encodedLine = '$key=${_encodeEnvValue(value)}';
    final newline = await _preferredNewline(target);
    final lines = target.existsSync()
        ? await target.readAsLines()
        : <String>[];
    final keyPattern = _keyPattern(key);
    var replaced = false;

    final nextLines = lines.map((line) {
      if (keyPattern.hasMatch(line)) {
        replaced = true;
        return encodedLine;
      }
      return line;
    }).toList();

    if (!replaced) {
      nextLines.add(encodedLine);
    }

    await target.writeAsString('${nextLines.join(newline)}$newline');
  }

  Future<String?> _readKeyFromFile(File file, String key) async {
    if (!file.existsSync()) return null;

    final keyPattern = _keyPattern(key);
    for (final line in await file.readAsLines()) {
      final match = keyPattern.firstMatch(line);
      if (match == null) continue;
      return _decodeEnvValue(match.group(1) ?? '');
    }

    return null;
  }

  Future<String> _preferredNewline(File file) async {
    if (!file.existsSync()) return Platform.lineTerminator;
    final source = await file.readAsString();
    return source.contains('\r\n') ? '\r\n' : '\n';
  }

  RegExp _keyPattern(String key) {
    return RegExp('^\\s*${RegExp.escape(key)}\\s*=\\s*(.*)\\s*\$');
  }

  String _decodeEnvValue(String rawValue) {
    final trimmed = rawValue.trim();
    if (trimmed.length >= 2) {
      final quote = trimmed[0];
      if ((quote == '"' || quote == "'") && trimmed.endsWith(quote)) {
        final inner = trimmed.substring(1, trimmed.length - 1);
        if (quote == '"') {
          return inner
              .replaceAll(r'\"', '"')
              .replaceAll(r'\\', '\\')
              .replaceAll(r'\n', '\n');
        }
        return inner;
      }
    }

    final commentStart = trimmed.indexOf(' #');
    if (commentStart >= 0) {
      return trimmed.substring(0, commentStart).trimRight();
    }
    return trimmed;
  }

  String _encodeEnvValue(String value) {
    if (!value.contains(RegExp(r'''[\s#"\\']'''))) return value;
    final escaped = value
        .replaceAll('\\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n');
    return '"$escaped"';
  }
}

class GeminiEnvException implements Exception {
  const GeminiEnvException(this.message);

  final String message;

  @override
  String toString() => message;
}

const _geminiApiKeyName = 'GEMINI_API_KEY';
