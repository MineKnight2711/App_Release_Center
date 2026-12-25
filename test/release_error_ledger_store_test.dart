import 'dart:io';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_error_ledger_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('amc_ledger_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('persists error records across reloads and computes accurate stats', () async {
    final store = ReleaseErrorLedgerStore(rootDirectory: tempDir);
    await store.upsert(
      ReleaseErrorRecord(
        id: 'err_1',
        timestamp: DateTime(2026, 12, 25, 10, 0),
        projectPath: '/tmp/app_a',
        projectName: 'App A',
        platform: ReleaseHealPlatform.android,
        flowSource: ReleaseHealFlowSource.androidWorkflow,
        stepLabel: 'Deploy CH Play',
        command: 'fastlane android upload_to_chplay',
        exitCode: 1,
        category: ReleaseErrorCategory.storeDuplicateBuild,
        ruleId: 'play_duplicate_version_code',
        fingerprint: 'fp1',
        title: 'Trùng versionCode',
        summary: 'Version code 10 already used',
        logExcerpt: 'Version code 10 has already been used',
        isExcluded: false,
        finalOutcome: ReleaseErrorFinalOutcome.autoFixed,
      ),
    );
    await store.upsert(
      ReleaseErrorRecord(
        id: 'err_2',
        timestamp: DateTime(2026, 12, 25, 10, 5),
        projectPath: '/tmp/app_a',
        projectName: 'App A',
        platform: ReleaseHealPlatform.android,
        flowSource: ReleaseHealFlowSource.androidWorkflow,
        stepLabel: 'Deploy CH Play',
        command: 'fastlane android upload_to_chplay',
        exitCode: 1,
        category: ReleaseErrorCategory.storePermissionExcluded,
        ruleId: 'play_store_permission_denied',
        fingerprint: 'fp2',
        title: 'Lỗi quyền upload CH Play',
        summary: '403 Forbidden',
        logExcerpt: 'The caller does not have permission',
        isExcluded: true,
        exclusionReason: 'Loại trừ tự sửa',
        finalOutcome: ReleaseErrorFinalOutcome.excludedNoFix,
      ),
    );
    await store.upsert(
      ReleaseErrorRecord(
        id: 'err_3',
        timestamp: DateTime(2026, 12, 25, 10, 10),
        projectPath: '/tmp/app_b',
        projectName: 'App B',
        platform: ReleaseHealPlatform.ios,
        flowSource: ReleaseHealFlowSource.iosWorkflow,
        stepLabel: 'iOS Build IPA',
        command: 'flutter build ipa --release',
        exitCode: 1,
        category: ReleaseErrorCategory.cocoapodsPodfile,
        ruleId: 'pod_lock_out_of_sync',
        fingerprint: 'fp3',
        title: 'Podfile.lock out of sync',
        summary: 'Sandbox out of sync',
        logExcerpt: 'The sandbox is not in sync with the Podfile.lock',
        isExcluded: false,
        finalOutcome: ReleaseErrorFinalOutcome.unresolved,
      ),
    );

    // Reload from disk in a brand new instance.
    final reloaded = ReleaseErrorLedgerStore(rootDirectory: tempDir);
    await reloaded.ensureLoaded();
    expect(reloaded.records.length, 3);
    expect(reloaded.records.first.id, 'err_3'); // newest first

    final globalStats = reloaded.computeStats();
    expect(globalStats.totalErrors, 3);
    expect(globalStats.autoFixedCount, 1);
    expect(globalStats.excludedCount, 1);
    expect(globalStats.unresolvedCount, 1);
    // 1 fixed out of 2 eligible (excluding the 1 permission error) = 50%.
    expect(globalStats.healSuccessRate, closeTo(0.5, 0.001));

    final appAStats = reloaded.computeStats(projectPath: '/tmp/app_a');
    expect(appAStats.totalErrors, 2);
    expect(appAStats.healSuccessRate, closeTo(1.0, 0.001));

    final md = reloaded.exportMarkdownReport(reloaded.records.first);
    expect(md, contains('# Báo cáo lỗi Release: Podfile.lock out of sync'));
    expect(md, contains('COCOAPODS_PODFILE'));
  });
}
