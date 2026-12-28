import 'dart:io';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_error_classifier.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_playbooks.dart';
import 'package:app_management_center/app/services/ios_export_compliance_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

const _sampleMissingPlist = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>CFBundleDevelopmentRegion</key>
\t<string>\$(DEVELOPMENT_LANGUAGE)</string>
\t<key>CFBundleIdentifier</key>
\t<string>\$(PRODUCT_BUNDLE_IDENTIFIER)</string>
\t<key>CFBundleShortVersionString</key>
\t<string>\$(FLUTTER_BUILD_NAME)</string>
</dict>
</plist>
''';

const _sampleDeclaredTruePlist = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>CFBundleIdentifier</key>
\t<string>\$(PRODUCT_BUNDLE_IDENTIFIER)</string>
\t<key>ITSAppUsesNonExemptEncryption</key>
\t<true/>
</dict>
</plist>
''';

const _sampleDeclaredFalsePlist = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>\$(PRODUCT_BUNDLE_IDENTIFIER)</string>
  <key>ITSAppUsesNonExemptEncryption</key>
  <false/>
</dict>
</plist>
''';

const _sampleFirebasePlist = '''<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
\t<key>API_KEY</key>
\t<string>AIzaFakeKey</string>
\t<key>BUNDLE_ID</key>
\t<string>com.example.demo</string>
</dict>
</plist>
''';

void main() {
  const service = IosExportComplianceService();

  group('IosExportComplianceService', () {
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('amc_ios_compliance_');
    });

    tearDown(() async {
      if (temp.existsSync()) {
        await temp.delete(recursive: true);
      }
    });

    Future<File> writePlist(String projectName, String fileName, String content) async {
      final file = File(p.join(temp.path, projectName, 'ios', 'Runner', fileName));
      await file.create(recursive: true);
      await file.writeAsString(content);
      return file;
    }

    test('adds ITSAppUsesNonExemptEncryption=false when missing and preserves indentation', () async {
      final plist = await writePlist('app_missing', 'Info.plist', _sampleMissingPlist);
      final firebase = await writePlist(
        'app_missing',
        'GoogleService-Info.plist',
        _sampleFirebasePlist,
      );

      final before = await service.inspectProject(p.join(temp.path, 'app_missing'));
      expect(before.state, IosExportComplianceState.missing);
      expect(before.needsFix, isTrue);
      expect(before.missingFiles.map((f) => f.relativePath), ['ios/Runner/Info.plist']);

      final fix = await service.fixProject(p.join(temp.path, 'app_missing'));
      expect(fix.status, IosExportComplianceFixStatus.fixed);
      expect(fix.changed, isTrue);
      expect(fix.modifiedFiles, ['ios/Runner/Info.plist']);

      final updated = await plist.readAsString();
      expect(updated, contains('\t<key>ITSAppUsesNonExemptEncryption</key>\n\t<false/>\n</dict>'));
      expect(() => XmlDocument.parse(updated), returnsNormally);
      // GoogleService-Info.plist must never be touched.
      expect(await firebase.readAsString(), _sampleFirebasePlist);

      final after = await service.inspectProject(p.join(temp.path, 'app_missing'));
      expect(after.state, IosExportComplianceState.declaredFalse);
      expect(after.needsFix, isFalse);

      // Re-running is idempotent.
      final second = await service.fixProject(p.join(temp.path, 'app_missing'));
      expect(second.status, IosExportComplianceFixStatus.alreadyDeclared);
      expect(second.changed, isFalse);
    });

    test('never overwrites an existing true or false declaration', () async {
      final truePlist = await writePlist(
        'app_true',
        'Info.plist',
        _sampleDeclaredTruePlist,
      );
      final falsePlist = await writePlist(
        'app_false',
        'Info.plist',
        _sampleDeclaredFalsePlist,
      );

      final fixTrue = await service.fixProject(p.join(temp.path, 'app_true'));
      expect(fixTrue.status, IosExportComplianceFixStatus.alreadyDeclared);
      expect(await truePlist.readAsString(), _sampleDeclaredTruePlist);

      final fixFalse = await service.fixProject(p.join(temp.path, 'app_false'));
      expect(fixFalse.status, IosExportComplianceFixStatus.alreadyDeclared);
      expect(await falsePlist.readAsString(), _sampleDeclaredFalsePlist);
    });

    test('fixes flavor Info-*.plist alongside primary Info.plist', () async {
      await writePlist('app_flavors', 'Info.plist', _sampleDeclaredFalsePlist);
      final flavorPlist = await writePlist(
        'app_flavors',
        'Info-Prod.plist',
        _sampleMissingPlist,
      );

      final fix = await service.fixProject(p.join(temp.path, 'app_flavors'));
      expect(fix.status, IosExportComplianceFixStatus.fixed);
      expect(fix.modifiedFiles, ['ios/Runner/Info-Prod.plist']);
      expect(fix.alreadyDeclaredFiles, ['ios/Runner/Info.plist']);
      expect(
        await flavorPlist.readAsString(),
        contains('<key>ITSAppUsesNonExemptEncryption</key>'),
      );
    });

    test('batch fixes only undeclared projects and skips non-iOS folders', () async {
      final pMissing = p.join(temp.path, 'proj_a');
      final pDeclared = p.join(temp.path, 'proj_b');
      final pAndroidOnly = p.join(temp.path, 'proj_c');
      await writePlist('proj_a', 'Info.plist', _sampleMissingPlist);
      await writePlist('proj_b', 'Info.plist', _sampleDeclaredTruePlist);
      await Directory(pAndroidOnly).create(recursive: true);

      final batch = await service.fixProjects([
        pMissing,
        pDeclared,
        pAndroidOnly,
        pMissing, // duplicate path should be deduped
      ]);

      expect(batch.results, hasLength(3));
      expect(batch.fixedCount, 1);
      expect(batch.alreadyDeclaredCount, 1);
      expect(batch.skippedCount, 1);
      expect(batch.failedCount, 0);
    });

    test('standalone shell script fixes undeclared projects in --scan mode', () async {
      final missingFile = await writePlist(
        'cli_missing',
        'Info.plist',
        _sampleMissingPlist,
      );
      final declaredFile = await writePlist(
        'cli_declared',
        'Info.plist',
        _sampleDeclaredTruePlist,
      );

      final scriptPath = p.join(
        Directory.current.path,
        'tool',
        'fix_ios_missing_compliance.sh',
      );
      final dryRun = await Process.run('bash', [
        scriptPath,
        '--dry-run',
        '--scan',
        temp.path,
      ]);
      expect(dryRun.exitCode, 0, reason: '${dryRun.stdout}\n${dryRun.stderr}');
      expect(dryRun.stdout.toString(), contains('[NEEDS]'));
      expect(dryRun.stdout.toString(), contains('[OK]'));
      expect(await missingFile.readAsString(), _sampleMissingPlist);

      final apply = await Process.run('bash', [
        scriptPath,
        '--scan',
        temp.path,
      ]);
      expect(apply.exitCode, 0, reason: '${apply.stdout}\n${apply.stderr}');
      expect(apply.stdout.toString(), contains('[FIXED]'));
      expect(
        await missingFile.readAsString(),
        contains('<key>ITSAppUsesNonExemptEncryption</key>'),
      );
      expect(await declaredFile.readAsString(), _sampleDeclaredTruePlist);
    }, skip: Platform.isWindows);
  });

  group('ReleaseHealer Missing Compliance rule & playbook', () {
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('amc_healer_compliance_');
    });

    tearDown(() async {
      if (temp.existsSync()) {
        await temp.delete(recursive: true);
      }
    });

    test('classifies Missing Compliance and generates Tier 1 Info.plist patch', () async {
      final plist = File(p.join(temp.path, 'ios', 'Runner', 'Info.plist'));
      await plist.create(recursive: true);
      await plist.writeAsString(_sampleMissingPlist);

      const classifier = ReleaseErrorClassifier();
      final diagnosis = classifier.classify(
        output:
            'TestFlight 2.8.2+106: VALID. Thiếu Export Compliance: Missing Compliance.',
        platform: ReleaseHealPlatform.ios,
        stepLabel: 'iOS TestFlight',
        command: 'fastlane ios amc_ios',
      );

      expect(diagnosis.ruleId, 'ios_missing_export_compliance');
      expect(diagnosis.autoFixAllowed, isTrue);
      expect(diagnosis.isExcluded, isFalse);

      const registry = ReleasePlaybookRegistry();
      final proposal = await registry.matchAndBuildProposal(
        diagnosis: diagnosis,
        context: ReleaseHealContext(
          projectPath: temp.path,
          projectName: 'FizaHUB',
          platform: ReleaseHealPlatform.ios,
          flowSource: ReleaseHealFlowSource.iosWorkflow,
          stepLabel: 'iOS TestFlight',
          commandLabel: 'fastlane ios amc_ios',
        ),
        alreadyAppliedRules: const {},
      );

      expect(proposal, isNotNull);
      expect(proposal!.ruleId, 'pb_ios_export_compliance_plist');
      expect(proposal.requiresRebuild, isTrue);
      expect(proposal.filePatches, hasLength(1));
      expect(proposal.filePatches.single.relativePath, 'ios/Runner/Info.plist');
      expect(
        proposal.filePatches.single.replaceBlock,
        contains('<key>ITSAppUsesNonExemptEncryption</key>'),
      );
    });
  });
}
