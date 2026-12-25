import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Durable local storage for every classified release error and its healing
/// attempts, persisted atomically under `<ApplicationSupport>/release_healer/`.
class ReleaseErrorLedgerStore extends GetxService {
  ReleaseErrorLedgerStore({Directory? rootDirectory, this.maxRecords = 500})
    : _rootDirectory = rootDirectory;

  Directory? _rootDirectory;
  final int maxRecords;

  final records = <ReleaseErrorRecord>[].obs;
  final isLoaded = false.obs;
  Future<void>? _loadFuture;

  Future<Directory> get root async {
    final existing = _rootDirectory;
    if (existing != null) {
      await existing.create(recursive: true);
      return existing;
    }
    final support = await getApplicationSupportDirectory();
    final directory = Directory(p.join(support.path, 'release_healer'));
    await directory.create(recursive: true);
    _rootDirectory = directory;
    return directory;
  }

  Future<File> get ledgerFile async =>
      File(p.join((await root).path, 'error_ledger.json'));

  Future<void> ensureLoaded() => _loadFuture ??= _load();

  Future<void> _load() async {
    try {
      final file = await ledgerFile;
      if (await file.exists()) {
        final raw = await file.readAsString();
        if (raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is List) {
            final parsed = <ReleaseErrorRecord>[];
            for (final entry in decoded) {
              if (entry is! Map) continue;
              try {
                parsed.add(
                  ReleaseErrorRecord.fromJson(
                    Map<String, Object?>.from(entry),
                  ),
                );
              } catch (_) {
                // Skip malformed entry without dropping the rest of history.
              }
            }
            parsed.sort((a, b) => b.timestamp.compareTo(a.timestamp));
            records.assignAll(parsed.take(maxRecords));
          }
        }
      }
    } catch (_) {
      // Fall back to empty ledger if disk read fails.
    } finally {
      isLoaded.value = true;
    }
  }

  Future<void> upsert(ReleaseErrorRecord record) async {
    await ensureLoaded();
    final index = records.indexWhere((item) => item.id == record.id);
    if (index >= 0) {
      records[index] = record;
    } else {
      records.insert(0, record);
    }
    records.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    if (records.length > maxRecords) {
      records.removeRange(maxRecords, records.length);
    }
    records.refresh();
    await _persist();
  }

  Future<void> deleteById(String id) async {
    await ensureLoaded();
    records.removeWhere((item) => item.id == id);
    await _persist();
  }

  Future<void> clearAll() async {
    await ensureLoaded();
    records.clear();
    await _persist();
  }

  Future<void> _persist() async {
    final file = await ledgerFile;
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    final payload = const JsonEncoder.withIndent(
      '  ',
    ).convert([for (final record in records) record.toJson()]);
    await temp.writeAsString(payload, flush: true);
    await temp.rename(file.path);
  }

  ReleaseErrorStats computeStats({
    String? projectPath,
    ReleaseHealPlatform? platform,
  }) {
    final normalizedProject = projectPath == null || projectPath.trim().isEmpty
        ? null
        : p.normalize(projectPath).toLowerCase();

    final filtered = records.where((record) {
      if (normalizedProject != null &&
          p.normalize(record.projectPath).toLowerCase() != normalizedProject) {
        return false;
      }
      if (platform != null && record.platform != platform) {
        return false;
      }
      return true;
    }).toList();

    var autoFixed = 0;
    var approvedFixed = 0;
    var excluded = 0;
    var unresolved = 0;
    final byCategory = <ReleaseErrorCategory, int>{};
    final byRule = <String, ({ReleaseErrorCategory category, int count})>{};

    for (final record in filtered) {
      byCategory[record.category] = (byCategory[record.category] ?? 0) + 1;
      final existingRule = byRule[record.ruleId];
      byRule[record.ruleId] = (
        category: record.category,
        count: (existingRule?.count ?? 0) + 1,
      );
      switch (record.finalOutcome) {
        case ReleaseErrorFinalOutcome.autoFixed:
          autoFixed++;
        case ReleaseErrorFinalOutcome.fixedWithApproval:
          approvedFixed++;
        case ReleaseErrorFinalOutcome.excludedNoFix:
          excluded++;
        case ReleaseErrorFinalOutcome.unresolved:
        case ReleaseErrorFinalOutcome.canceled:
          unresolved++;
      }
    }

    final topRules =
        byRule.entries
            .map(
              (entry) => (
                ruleId: entry.key,
                category: entry.value.category,
                count: entry.value.count,
              ),
            )
            .toList()
          ..sort((a, b) => b.count.compareTo(a.count));

    return ReleaseErrorStats(
      totalErrors: filtered.length,
      autoFixedCount: autoFixed,
      fixedWithApprovalCount: approvedFixed,
      excludedCount: excluded,
      unresolvedCount: unresolved,
      countsByCategory: byCategory,
      topRules: topRules.take(8).toList(),
    );
  }

  /// Generates a clean Markdown incident report suitable for copying to tickets/chat.
  String exportMarkdownReport(ReleaseErrorRecord record) {
    final buffer = StringBuffer()
      ..writeln('# Báo cáo lỗi Release: ${record.title}')
      ..writeln()
      ..writeln('- **Dự án:** ${record.projectName} (`${record.projectPath}`)')
      ..writeln(
        '- **Nền tảng / Luồng:** ${record.platform.name.toUpperCase()} · ${record.flowSource.displayLabel}',
      )
      ..writeln('- **Bước:** ${record.stepLabel}')
      ..writeln('- **Lệnh:** `${record.command}`')
      ..writeln(
        '- **Loại lỗi:** `${record.category.shortCode}` (${record.category.displayLabel})',
      )
      ..writeln('- **Rule ID:** `${record.ruleId}` (`${record.fingerprint}`)')
      ..writeln('- **Kết quả:** ${record.finalOutcome.displayLabel}')
      ..writeln('- **Thời gian:** ${record.timestamp.toIso8601String()}');

    if (record.isExcluded && record.exclusionReason != null) {
      buffer
        ..writeln()
        ..writeln('> **Loại trừ tự sửa:** ${record.exclusionReason}');
    }

    buffer
      ..writeln()
      ..writeln('## Tóm tắt')
      ..writeln(record.summary);

    if (record.healAttempts.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('## Lịch sử tự sửa');
      for (final attempt in record.healAttempts) {
        buffer.writeln(
          '- **Lượt ${attempt.attemptNumber}** (${attempt.strategy.displayLabel} · `${attempt.ruleId}`): '
          '${attempt.outcome.displayLabel} — ${attempt.summary}',
        );
        if (attempt.filesModified.isNotEmpty) {
          buffer.writeln(
            '  - File đã sửa: ${attempt.filesModified.map((f) => '`$f`').join(', ')}',
          );
        }
        if (attempt.commandsRun.isNotEmpty) {
          buffer.writeln(
            '  - Lệnh phụ trợ: ${attempt.commandsRun.map((c) => '`$c`').join(', ')}',
          );
        }
      }
    }

    if (record.logExcerpt.trim().isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('## Trích đoạn log (đã che bí mật)')
        ..writeln('```text')
        ..writeln(record.logExcerpt.trim())
        ..writeln('```');
    }
    return buffer.toString();
  }
}
