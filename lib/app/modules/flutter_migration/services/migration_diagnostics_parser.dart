import '../models/migration_models.dart';
import '../models/migration_profile.dart';

/// Parses raw stdout/stderr from `flutter analyze`, `dart fix --dry-run`,
/// `flutter test`, and `flutter build apk --debug` into structured
/// [MigrationDiagnostic] items grouped by migration error category.
class MigrationDiagnosticsParser {
  const MigrationDiagnosticsParser();

  List<MigrationDiagnostic> parse({
    required MigrationVerificationStep step,
    required String output,
    required int exitCode,
  }) {
    if (output.trim().isEmpty) return const [];

    return switch (step) {
      MigrationVerificationStep.analyze => _parseAnalyze(output),
      MigrationVerificationStep.dartFixDryRun => _parseDartFix(output),
      MigrationVerificationStep.widgetTest => _parseTestOutput(output, exitCode),
      MigrationVerificationStep.buildApkDebug => _parseBuildOutput(output, exitCode),
      MigrationVerificationStep.pubGet ||
      MigrationVerificationStep.genL10n ||
      MigrationVerificationStep.dartFixApply => _parseGeneric(output, exitCode),
    };
  }

  List<MigrationDiagnostic> _parseAnalyze(String output) {
    final results = <MigrationDiagnostic>[];
    // Standard format:
    //   error • The argument type '...' can't be assigned ... • lib/main.dart:12:15 • argument_type_not_assignable
    // or hyphen format:
    //   error - lib/main.dart:12:15 - message - code
    final bulletRe = RegExp(
      r'^\s*(error|warning|info)\s*[•\-]\s*(.+?)\s*[•\-]\s*([^•\-\s]+):(\d+):(\d+)\s*[•\-]\s*([a-z0-9_]+)\s*$',
      caseSensitive: false,
    );
    final altRe = RegExp(
      r'^\s*(error|warning|info)\s*-\s*([^:\s]+):(\d+):(\d+)\s*-\s*(.+?)\s*-\s*([a-z0-9_]+)\s*$',
      caseSensitive: false,
    );

    for (final rawLine in output.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      String? sevRaw;
      String? message;
      String? filePath;
      int? lineNum;
      int? colNum;
      String? code;

      final m1 = bulletRe.firstMatch(line);
      if (m1 != null) {
        sevRaw = m1.group(1);
        message = m1.group(2);
        filePath = m1.group(3);
        lineNum = int.tryParse(m1.group(4)!);
        colNum = int.tryParse(m1.group(5)!);
        code = m1.group(6);
      } else {
        final m2 = altRe.firstMatch(line);
        if (m2 != null) {
          sevRaw = m2.group(1);
          filePath = m2.group(2);
          lineNum = int.tryParse(m2.group(3)!);
          colNum = int.tryParse(m2.group(4)!);
          message = m2.group(5);
          code = m2.group(6);
        }
      }

      if (message == null || sevRaw == null) continue;

      final severity = switch (sevRaw.toLowerCase()) {
        'error' => MigrationIssueSeverity.blocking,
        'warning' => MigrationIssueSeverity.warning,
        _ => MigrationIssueSeverity.info,
      };

      final classified = _classifyDartDiagnostic(message, code ?? '');
      results.add(
        MigrationDiagnostic(
          category: classified.category,
          severity: severity,
          message: message,
          filePath: filePath?.replaceAll(r'\', '/'),
          line: lineNum,
          column: colNum,
          code: code,
          suggestion: classified.suggestion,
        ),
      );
    }

    return results;
  }

  List<MigrationDiagnostic> _parseDartFix(String output) {
    final results = <MigrationDiagnostic>[];
    final fileHeaderRe = RegExp(r'^([A-Za-z0-9_./\\-]+\.dart)$');
    final fixBulletRe = RegExp(r'^\s+([a-z0-9_]+)\s*[•\-]\s*(\d+)\s+fix');

    String? currentFile;
    for (final rawLine in output.split(RegExp(r'\r?\n'))) {
      final trimmed = rawLine.trim();
      if (fileHeaderRe.hasMatch(trimmed)) {
        currentFile = trimmed.replaceAll(r'\', '/');
        continue;
      }
      final m = fixBulletRe.firstMatch(rawLine);
      if (m != null && currentFile != null) {
        final code = m.group(1)!;
        final count = m.group(2)!;
        results.add(
          MigrationDiagnostic(
            category: MigrationDiagnosticCategory.dartFixAvailable,
            severity: MigrationIssueSeverity.info,
            filePath: currentFile,
            code: code,
            message: 'dart fix có thể tự sửa $count vị trí ($code).',
            suggestion: 'Chạy bước "dart fix --apply" để áp dụng tự động.',
          ),
        );
      }
    }
    return results;
  }

  List<MigrationDiagnostic> _parseTestOutput(String output, int exitCode) {
    if (exitCode == 0) return const [];
    final results = <MigrationDiagnostic>[];
    final failRe = RegExp(r'^\d{2}:\d{2}\s+\+\d+\s+-\d+:\s*(.+?)\s*\[E\]$');
    final noMaterialRe = RegExp(
      r'No Material widget found|No MaterialLocalizations found|No CupertinoLocalizations found',
    );

    for (final rawLine in output.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      final m = failRe.firstMatch(line);
      if (m != null) {
        results.add(
          MigrationDiagnostic(
            category: MigrationDiagnosticCategory.widgetTestFailure,
            severity: MigrationIssueSeverity.blocking,
            message: 'Widget/Unit test lỗi: ${m.group(1)!.trim()}',
          ),
        );
      } else if (noMaterialRe.hasMatch(line)) {
        results.add(
          MigrationDiagnostic(
            category: MigrationDiagnosticCategory.materialTypeMismatch,
            severity: MigrationIssueSeverity.blocking,
            message: line,
            suggestion:
                'Có khả năng đang trộn widget/Localizations giữa package:flutter/material.dart và package:material_ui/material_ui.dart (hoặc thiếu GlobalMaterialLocalizations.delegates từ material_ui).',
          ),
        );
      }
    }

    if (results.isEmpty) {
      results.add(
        MigrationDiagnostic(
          category: MigrationDiagnosticCategory.widgetTestFailure,
          severity: MigrationIssueSeverity.blocking,
          message: _firstErrorSnippet(output, 'flutter test thất bại (exit $exitCode).'),
        ),
      );
    }
    return results;
  }

  List<MigrationDiagnostic> _parseBuildOutput(String output, int exitCode) {
    if (exitCode == 0) return const [];
    final results = <MigrationDiagnostic>[];
    final kotlinErrRe = RegExp(r'^e:\s*file:///(.+?):(\d+):(\d+)\s+(.+)$');

    for (final rawLine in output.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      final km = kotlinErrRe.firstMatch(line);
      if (km != null) {
        results.add(
          MigrationDiagnostic(
            category: MigrationDiagnosticCategory.kotlinCompilerError,
            severity: MigrationIssueSeverity.blocking,
            filePath: km.group(1),
            line: int.tryParse(km.group(2)!),
            column: int.tryParse(km.group(3)!),
            message: km.group(4)!.trim(),
            suggestion: 'Kiểm tra cú pháp Kotlin / JVM target và plugin tương thích Kotlin 2.4.x.',
          ),
        );
        continue;
      }

      if (line.contains('android.builtInKotlin') ||
          line.contains('android.newDsl') ||
          line.contains('kotlinOptions') ||
          line.contains('Android Gradle plugin requires')) {
        results.add(
          MigrationDiagnostic(
            category: MigrationDiagnosticCategory.gradleDslOrPluginError,
            severity: MigrationIssueSeverity.blocking,
            message: line,
            suggestion:
                'Kiểm tra lại android/gradle.properties (android.newDsl=false, android.builtInKotlin=false) và cấu hình AGP/KGP.',
          ),
        );
      }
    }

    if (results.isEmpty) {
      results.add(
        MigrationDiagnostic(
          category: MigrationDiagnosticCategory.generalBuildError,
          severity: MigrationIssueSeverity.blocking,
          message: _firstErrorSnippet(
            output,
            'flutter build apk --debug thất bại (exit $exitCode).',
          ),
        ),
      );
    }
    return results;
  }

  List<MigrationDiagnostic> _parseGeneric(String output, int exitCode) {
    if (exitCode == 0) return const [];
    return [
      MigrationDiagnostic(
        category: MigrationDiagnosticCategory.generalBuildError,
        severity: MigrationIssueSeverity.blocking,
        message: _firstErrorSnippet(output, 'Lệnh kết thúc với mã lỗi $exitCode.'),
      ),
    ];
  }

  ({MigrationDiagnosticCategory category, String suggestion})
  _classifyDartDiagnostic(String message, String code) {
    final lowerMsg = message.toLowerCase();
    final lowerCode = code.toLowerCase();

    if (lowerCode == 'ambiguous_import' &&
        (lowerMsg.contains('globalmateriallocalizations') ||
            lowerMsg.contains('globalcupertinolocalizations'))) {
      return (
        category: MigrationDiagnosticCategory.ambiguousLocalizationImport,
        suggestion:
            'Thu hẹp import package:flutter_localizations/flutter_localizations.dart thành show GlobalWidgetsLocalizations hoặc gỡ nếu không dùng GlobalWidgetsLocalizations.',
      );
    }

    if ((lowerMsg.contains('package:material_ui') &&
            lowerMsg.contains('package:flutter/src/material')) ||
        (lowerMsg.contains('package:cupertino_ui') &&
            lowerMsg.contains('package:flutter/src/cupertino'))) {
      return (
        category: MigrationDiagnosticCategory.materialTypeMismatch,
        suggestion:
            'Xung đột kiểu giữa thư viện Material/Cupertino mới và dependency còn dùng SDK cũ. Nâng cấp dependency hoặc tạm giữ Material cũ cho module này.',
      );
    }

    return (
      category: MigrationDiagnosticCategory.dartAnalyzeError,
      suggestion: lowerCode == 'deprecated_member_use'
          ? 'Có thể chạy dart fix --apply để cập nhật API mới.'
          : '',
    );
  }

  String _firstErrorSnippet(String output, String fallback) {
    final lines = output
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final match = lines.firstWhere(
      (l) =>
          l.startsWith('Error:') ||
          l.startsWith('FAILURE:') ||
          l.startsWith('* What went wrong:') ||
          l.contains('Exception:') ||
          l.contains('Could not resolve'),
      orElse: () => lines.isEmpty ? fallback : lines.last,
    );
    return match.length > 360 ? '${match.substring(0, 360)}…' : match;
  }
}
