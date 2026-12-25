import 'dart:io';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_error_ledger_store.dart';
import 'package:app_management_center/app/modules/release_healer/views/release_error_ledger_view.dart';
import 'package:app_management_center/app/modules/release_healer/views/release_fix_approval_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'ReleaseErrorLedgerView renders KPI metrics, category pills, and excluded permission callout',
    (tester) async {
      late Directory tempDir;
      late ReleaseErrorLedgerStore ledger;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('amc_ledger_ui_');
        ledger = ReleaseErrorLedgerStore(rootDirectory: tempDir);
        await ledger.upsert(
          ReleaseErrorRecord(
            id: 'r1',
            timestamp: DateTime(2026, 12, 25, 9, 30),
            projectPath: '/work/demo',
            projectName: 'DemoApp',
            platform: ReleaseHealPlatform.android,
            flowSource: ReleaseHealFlowSource.androidWorkflow,
            stepLabel: 'Deploy CH Play',
            command: 'fastlane android upload_to_chplay',
            exitCode: 1,
            category: ReleaseErrorCategory.storePermissionExcluded,
            ruleId: 'play_store_permission_denied',
            fingerprint: 'fp-perm',
            title: 'Lỗi quyền upload Google Play',
            summary: '403 Forbidden',
            logExcerpt: 'The caller does not have permission',
            isExcluded: true,
            exclusionReason:
                'Loại trừ tự sửa: cần cấp quyền cho service account.',
            finalOutcome: ReleaseErrorFinalOutcome.excludedNoFix,
          ),
        );
      });
      addTearDown(() async {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: ReleaseErrorLedgerView(ledgerOverride: ledger),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('release-error-ledger-view')), findsOneWidget);
      expect(find.textContaining('Lỗi quyền upload Google Play'), findsWidgets);
      expect(find.textContaining('ĐÃ LOẠI TRỪ TỰ SỬA'), findsOneWidget);
      expect(find.text('STORE_PERMISSION (1)'), findsOneWidget);
    },
  );

  testWidgets(
    'showReleaseFixApprovalDialog shows diff preview and returns Apply & Retry decision',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      ReleaseFixApprovalDecision? decision;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    decision = await showReleaseFixApprovalDialog(
                      context,
                      diagnosis: const ReleaseErrorDiagnosis(
                        category: ReleaseErrorCategory.gradleBuild,
                        ruleId: 'gradle_config_or_dependency_error',
                        fingerprint: 'fp-gradle',
                        title: 'Lỗi cấu hình Gradle',
                        summary: 'Namespace not specified',
                        isExcluded: false,
                      ),
                      proposal: const ReleaseFixProposal(
                        strategy: ReleaseHealStrategy.geminiApi,
                        ruleId: 'gemini_ai_gradle',
                        diagnosisSummary: 'Thêm namespace vào build.gradle.',
                        category: ReleaseErrorCategory.gradleBuild,
                        confidence: 0.91,
                        providerLabel: 'Gemini API',
                        filePatches: [
                          ReleaseFilePatch(
                            relativePath: 'android/app/build.gradle',
                            searchBlock: 'android {',
                            replaceBlock: 'android {\n    namespace "com.demo"',
                            reason: 'Thêm namespace cho AGP 8',
                          ),
                        ],
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('release-fix-approval-dialog')),
        findsOneWidget,
      );
      expect(find.textContaining('91%'), findsOneWidget);
      expect(find.textContaining('namespace "com.demo"'), findsOneWidget);

      await tester.tap(find.byKey(const Key('apply-retry-fix-proposal')));
      await tester.pumpAndSettle();

      expect(decision, ReleaseFixApprovalDecision.applyAndRetry);
    },
  );
}
