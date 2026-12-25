import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_ai_fix_provider.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_fix_context_collector.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_workspace_guard.dart';
import 'package:app_management_center/app/services/gemini_env_service.dart';
import 'package:app_management_center/app/services/release_note_generation_service.dart';

class GeminiReleaseFixException implements Exception {
  const GeminiReleaseFixException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Built-in Tier 2 AI diagnosis & structured patch provider powered by Gemini
/// API (reusing AMC's `.env` `GEMINI_API_KEY` managed by [GeminiEnvService]).
class GeminiReleaseFixProvider implements ReleaseAiFixProvider {
  GeminiReleaseFixProvider({
    required this.geminiEnv,
    this.collector = const ReleaseFixContextCollector(),
    HttpClient Function()? clientFactory,
    Uri? endpoint,
    this.model = defaultGeminiReleaseNoteModel,
    this.requestTimeout = const Duration(seconds: 75),
  }) : _clientFactory = clientFactory ?? HttpClient.new,
       _endpoint = endpoint ?? _defaultGeminiInteractionsUri;

  final GeminiEnvService geminiEnv;
  final ReleaseFixContextCollector collector;
  final HttpClient Function() _clientFactory;
  final Uri _endpoint;
  final String model;
  final Duration requestTimeout;

  @override
  ReleaseAiFixProviderKind get kind => ReleaseAiFixProviderKind.geminiApi;

  @override
  Future<ReleaseFixProposal?> diagnoseAndPropose({
    required ReleaseHealContext context,
    required ReleaseErrorDiagnosis diagnosis,
    required String rawOutput,
    required ReleaseHealerSettings settings,
  }) async {
    if (!diagnosis.autoFixAllowed) return null;

    final apiKey =
        (context.geminiApiKeyOverride?.trim().isNotEmpty == true
                ? context.geminiApiKeyOverride!.trim()
                : (await geminiEnv.readApiKey())?.trim()) ??
            '';
    if (apiKey.isEmpty) {
      throw const GeminiReleaseFixException(
        'Chưa cấu hình GEMINI_API_KEY trong .env (Options -> Release -> Gemini AI).',
      );
    }

    final collected = await collector.collect(
      projectPath: context.projectPath,
      platform: context.platform,
      diagnosis: diagnosis,
      rawOutput: rawOutput,
    );

    final prompt = _buildPrompt(
      context: context,
      diagnosis: diagnosis,
      collected: collected,
    );
    final rawJsonText = await _callGemini(apiKey: apiKey, input: prompt);
    return _parseAndValidateProposal(rawJsonText, diagnosis);
  }

  String _buildPrompt({
    required ReleaseHealContext context,
    required ReleaseErrorDiagnosis diagnosis,
    required ReleaseFixCollectedContext collected,
  }) {
    final buffer = StringBuffer()
      ..writeln('Project: ${context.projectName}')
      ..writeln('Platform: ${context.platform.name}')
      ..writeln('Flow: ${context.flowSource.name}')
      ..writeln('Step: ${context.stepLabel}')
      ..writeln('Command: ${context.commandLabel}')
      ..writeln('Initial classification: ${diagnosis.category.name} (${diagnosis.ruleId})')
      ..writeln()
      ..writeln('=== SANITIZED ERROR LOG ===')
      ..writeln(collected.sanitizedErrorExcerpt)
      ..writeln()
      ..writeln('=== RELEVANT PROJECT FILES ===');

    for (final file in collected.files) {
      buffer
        ..writeln('--- FILE: ${file.relativePath} ---')
        ..writeln(file.content)
        ..writeln();
    }

    buffer
      ..writeln('=== RESPONSE FORMAT (STRICT JSON ONLY) ===')
      ..writeln('''
Return ONLY a valid JSON object matching this exact schema (no markdown fences, no commentary):
{
  "cannotAutoFixReason": string | null,
  "diagnosisSummary": "Concise Vietnamese explanation of the root cause and fix",
  "category": "storeDuplicateBuild" | "gradleBuild" | "cocoapodsPodfile" | "flutterPubOrCodegen" | "fastlaneEnvironment" | "unknownSourceOrBuild",
  "confidence": 0.0 to 1.0,
  "filePatches": [
    {
      "relativePath": "project-relative/path/to/file",
      "searchBlock": "EXACT contiguous existing snippet from the file above (must match uniquely)",
      "replaceBlock": "Replacement snippet",
      "reason": "Short Vietnamese reason",
      "isNewFile": false
    }
  ],
  "preRetryCommands": [
    {
      "executable": "flutter" | "dart" | "pod" | "bundle" | "./gradlew",
      "arguments": ["..."],
      "workingSubdirectory": "" | "android" | "ios",
      "description": "Short Vietnamese description"
    }
  ]
}''');
    return buffer.toString();
  }

  Future<String> _callGemini({
    required String apiKey,
    required String input,
  }) async {
    final client = _clientFactory()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.postUrl(_endpoint);
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      request.headers.set('x-goog-api-key', apiKey);
      final payload = utf8.encode(
        jsonEncode({
          'model': model,
          'system_instruction': _systemInstruction,
          'input': input,
          'generation_config': {
            'temperature': 0.15,
            'max_output_tokens': 4096,
            'thinking_level': 'low',
          },
        }),
      );
      request.contentLength = payload.length;
      request.add(payload);

      final response = await request.close().timeout(requestTimeout);
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode == HttpStatus.tooManyRequests) {
        throw const GeminiReleaseFixException(
          'Gemini API hết quota (HTTP 429).',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw GeminiReleaseFixException(
          'Gemini API lỗi (HTTP ${response.statusCode}): ${_shorten(body)}',
        );
      }

      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        throw const GeminiReleaseFixException('Gemini trả về phản hồi lạ.');
      }
      final text = _extractText(decoded).trim();
      if (text.isEmpty) {
        throw const GeminiReleaseFixException(
          'Gemini không trả về nội dung chẩn đoán.',
        );
      }
      return text;
    } on TimeoutException {
      throw const GeminiReleaseFixException('Gọi Gemini phân tích lỗi quá hạn.');
    } on SocketException catch (error) {
      throw GeminiReleaseFixException('Lỗi mạng khi gọi Gemini: ${error.message}');
    } on FormatException {
      throw const GeminiReleaseFixException('Gemini trả về JSON không hợp lệ.');
    } finally {
      client.close(force: true);
    }
  }

  ReleaseFixProposal _parseAndValidateProposal(
    String rawText,
    ReleaseErrorDiagnosis diagnosis,
  ) {
    final jsonString = _extractJsonObject(rawText);
    final decoded = jsonDecode(jsonString);
    if (decoded is! Map) {
      throw const GeminiReleaseFixException(
        'Phản hồi AI không phải JSON object.',
      );
    }
    final map = Map<String, Object?>.from(decoded);
    final cannotFix = map['cannotAutoFixReason']?.toString().trim();
    final summary = map['diagnosisSummary']?.toString().trim() ?? '';
    final confidence = map['confidence'] is num
        ? (map['confidence']! as num).toDouble().clamp(0.0, 1.0)
        : 0.5;

    final rawCategory = ReleaseErrorCategory.fromName(
      map['category']?.toString(),
    );
    final safeCategory = rawCategory.isExcluded
        ? diagnosis.category
        : rawCategory;

    if (cannotFix != null && cannotFix.isNotEmpty) {
      return ReleaseFixProposal(
        strategy: ReleaseHealStrategy.geminiApi,
        ruleId: 'gemini_cannot_fix',
        diagnosisSummary: summary.isEmpty ? cannotFix : summary,
        category: safeCategory,
        confidence: confidence,
        cannotAutoFixReason: cannotFix,
        providerLabel: 'Gemini API ($model)',
      );
    }

    // Validate every file patch through ReleaseWorkspaceGuard.
    final validatedPatches = <ReleaseFilePatch>[];
    if (map['filePatches'] is List) {
      for (final item in map['filePatches']! as List) {
        if (item is! Map) continue;
        final patch = ReleaseFilePatch.fromJson(
          Map<String, Object?>.from(item),
        );
        final rel = ReleaseWorkspaceGuard.normalizeRelativePath(
          patch.relativePath,
        );
        if (rel == null || ReleaseWorkspaceGuard.isForbiddenPath(rel)) {
          throw GeminiReleaseFixException(
            'AI đề xuất sửa file nằm trong danh sách cấm bảo mật: ${patch.relativePath}',
          );
        }
        if (!patch.isNewFile && patch.searchBlock.trim().isEmpty) continue;
        validatedPatches.add(
          ReleaseFilePatch(
            relativePath: rel,
            searchBlock: patch.searchBlock,
            replaceBlock: patch.replaceBlock,
            reason: patch.reason,
            isNewFile: patch.isNewFile,
          ),
        );
      }
    }

    // Validate every maintenance command through ReleaseWorkspaceGuard.
    final validatedCommands = <ReleaseMaintenanceCommand>[];
    if (map['preRetryCommands'] is List) {
      for (final item in map['preRetryCommands']! as List) {
        if (item is! Map) continue;
        final cmd = ReleaseMaintenanceCommand.fromJson(
          Map<String, Object?>.from(item),
        );
        if (ReleaseWorkspaceGuard.isAllowedMaintenanceCommand(cmd)) {
          validatedCommands.add(cmd);
        }
      }
    }

    return ReleaseFixProposal(
      strategy: ReleaseHealStrategy.geminiApi,
      ruleId: 'gemini_ai_${safeCategory.name}',
      diagnosisSummary: summary.isEmpty
          ? 'Gemini đề xuất bản vá cho lỗi ${diagnosis.title}.'
          : summary,
      category: safeCategory,
      confidence: confidence,
      filePatches: validatedPatches,
      preRetryCommands: validatedCommands,
      providerLabel: 'Gemini API ($model)',
    );
  }

  String _extractText(Map response) {
    final outputText = response['output_text'];
    if (outputText is String && outputText.trim().isNotEmpty) {
      return outputText;
    }

    final steps = response['steps'];
    if (steps is List) {
      final parts = <String>[];
      for (final step in steps) {
        if (step is! Map || step['type'] != 'model_output') continue;
        final content = step['content'];
        if (content is! List) continue;
        for (final item in content) {
          if (item is Map && item['type'] == 'text' && item['text'] is String) {
            parts.add(item['text'] as String);
          }
        }
      }
      if (parts.isNotEmpty) return parts.join('\n');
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
          if (part is Map && part['text'] is String) {
            parts.add(part['text'] as String);
          }
        }
      }
      if (parts.isNotEmpty) return parts.join('\n');
    }
    return '';
  }

  String _extractJsonObject(String text) {
    var cleaned = text.trim();
    if (cleaned.startsWith('```')) {
      final firstNewline = cleaned.indexOf('\n');
      if (firstNewline >= 0) {
        cleaned = cleaned.substring(firstNewline + 1);
      }
      if (cleaned.endsWith('```')) {
        cleaned = cleaned.substring(0, cleaned.length - 3);
      }
      cleaned = cleaned.trim();
    }
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start >= 0 && end > start) {
      return cleaned.substring(start, end + 1);
    }
    return cleaned;
  }

  String _shorten(String text) {
    final compact = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return compact.length > 260 ? '${compact.substring(0, 260)}…' : compact;
  }
}

final _defaultGeminiInteractionsUri = Uri.parse(
  'https://generativelanguage.googleapis.com/v1beta/interactions',
);

const _systemInstruction =
    'You are an expert Flutter, Android Gradle, iOS CocoaPods/Xcode, and Fastlane '
    'release engineer fixing build failures safely and minimally. '
    'NEVER propose edits to credentials, secrets, .env, env.properties, key.properties, '
    'keystores (.jks), .p8 keys, google-services.json, GoogleService-Info.plist, or signing certs. '
    'If the failure is caused by store upload permissions (401/403), missing signing keys, '
    'keystore passwords, or App Store Connect agreements, set cannotAutoFixReason and leave '
    'filePatches empty. '
    'Only propose minimal, surgical searchBlock/replaceBlock edits that match the provided '
    'file content verbatim. Output strict JSON only.';
