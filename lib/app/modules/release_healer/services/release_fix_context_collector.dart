import 'dart:io';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_log_sanitizer.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_workspace_guard.dart';
import 'package:path/path.dart' as p;

class ReleaseFixFileContext {
  const ReleaseFixFileContext({
    required this.relativePath,
    required this.content,
    this.truncated = false,
  });

  final String relativePath;
  final String content;
  final bool truncated;
}

class ReleaseFixCollectedContext {
  const ReleaseFixCollectedContext({
    required this.sanitizedErrorExcerpt,
    required this.files,
  });

  final String sanitizedErrorExcerpt;
  final List<ReleaseFixFileContext> files;
}

/// Safely gathers non-sensitive source & build configuration files referenced
/// by a release failure log for Tier 2 AI diagnosis.
///
/// Strictly enforces [ReleaseWorkspaceGuard.isForbiddenPath] and redacts any
/// secrets via [ReleaseLogSanitizer].
class ReleaseFixContextCollector {
  const ReleaseFixContextCollector({
    this.maxFileChars = 8192,
    this.maxTotalChars = 32768,
    this.maxFiles = 6,
  });

  final int maxFileChars;
  final int maxTotalChars;
  final int maxFiles;

  static final _pathInLogPattern = RegExp(
    r'''(?:lib|android|ios|macos|windows)/[A-Za-z0-9_.\-/]+\.(?:dart|gradle|gradle\.kts|xml|properties|yaml|plist|xcconfig|swift|m|h|rb)|ios/Podfile\b|pubspec\.yaml\b''',
  );

  static final _dartLinePattern = RegExp(r'(lib/[^\s:]+\.dart):(\d+):');

  Future<ReleaseFixCollectedContext> collect({
    required String projectPath,
    required ReleaseHealPlatform platform,
    required ReleaseErrorDiagnosis diagnosis,
    required String rawOutput,
  }) async {
    final sanitizedExcerpt = ReleaseLogSanitizer.extractErrorExcerpt(
      rawOutput,
      maxLines: 140,
      maxChars: 12000,
    );

    final focusLines = <String, int>{};
    for (final match in _dartLinePattern.allMatches(sanitizedExcerpt)) {
      final path = ReleaseWorkspaceGuard.normalizeRelativePath(match.group(1)!);
      final line = int.tryParse(match.group(2)!);
      if (path != null && line != null) {
        focusLines.putIfAbsent(path, () => line);
      }
    }

    final candidates = <String>[];
    void addCandidate(String rawPath) {
      final rel = ReleaseWorkspaceGuard.normalizeRelativePath(rawPath);
      if (rel == null || ReleaseWorkspaceGuard.isForbiddenPath(rel)) return;
      if (!candidates.contains(rel)) candidates.add(rel);
    }

    // 1. Files explicitly referenced in the error output (highest priority).
    for (final match in _pathInLogPattern.allMatches(sanitizedExcerpt)) {
      addCandidate(match.group(0)!);
    }
    if (diagnosis.extractedMetadata['dartErrorFile'] case final dartFile?) {
      addCandidate(dartFile);
    }

    // 2. Relevant build manifests by category & platform.
    addCandidate('pubspec.yaml');
    if (platform == ReleaseHealPlatform.android ||
        diagnosis.category == ReleaseErrorCategory.gradleBuild) {
      addCandidate('android/app/build.gradle.kts');
      addCandidate('android/app/build.gradle');
      addCandidate('android/build.gradle.kts');
      addCandidate('android/build.gradle');
      addCandidate('android/settings.gradle.kts');
      addCandidate('android/settings.gradle');
      addCandidate('android/gradle.properties');
      addCandidate('android/app/src/main/AndroidManifest.xml');
    }
    if (platform == ReleaseHealPlatform.ios ||
        diagnosis.category == ReleaseErrorCategory.cocoapodsPodfile) {
      addCandidate('ios/Podfile');
      addCandidate('ios/Flutter/Release.xcconfig');
      addCandidate('ios/Runner/Info.plist');
    }

    final files = <ReleaseFixFileContext>[];
    var totalChars = 0;

    for (final rel in candidates) {
      if (files.length >= maxFiles || totalChars >= maxTotalChars) break;
      final file = File(p.joinAll([projectPath, ...rel.split('/')]));
      if (!await file.exists()) continue;
      final length = await file.length();
      if (length > 512 * 1024) continue; // Skip huge generated files.

      String rawContent;
      try {
        rawContent = await file.readAsString();
      } catch (_) {
        continue; // Skip binary files.
      }

      final sanitizedContent = ReleaseLogSanitizer.sanitize(rawContent);
      final remainingBudget = maxTotalChars - totalChars;
      final perFileBudget = remainingBudget < maxFileChars
          ? remainingBudget
          : maxFileChars;
      if (perFileBudget < 200) break;

      final sliced = _sliceAroundFocus(
        sanitizedContent,
        focusLine: focusLines[rel],
        maxChars: perFileBudget,
      );
      files.add(
        ReleaseFixFileContext(
          relativePath: rel,
          content: sliced.text,
          truncated: sliced.truncated,
        ),
      );
      totalChars += sliced.text.length;
    }

    return ReleaseFixCollectedContext(
      sanitizedErrorExcerpt: sanitizedExcerpt,
      files: files,
    );
  }

  ({String text, bool truncated}) _sliceAroundFocus(
    String content, {
    int? focusLine,
    required int maxChars,
  }) {
    if (content.length <= maxChars) {
      return (text: content, truncated: false);
    }

    if (focusLine != null && focusLine > 0) {
      final lines = content.split('\n');
      final start = (focusLine - 40).clamp(0, lines.length);
      final end = (focusLine + 40).clamp(start, lines.length);
      final window = lines.sublist(start, end).join('\n');
      if (window.length <= maxChars) {
        return (
          text:
              '// [Showing lines ${start + 1}..$end of ${lines.length}]\n$window',
          truncated: true,
        );
      }
    }

    return (
      text: '${content.substring(0, maxChars)}\n// [Truncated]',
      truncated: true,
    );
  }
}
