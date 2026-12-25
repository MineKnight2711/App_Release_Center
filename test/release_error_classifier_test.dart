import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_error_classifier.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_log_sanitizer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const classifier = ReleaseErrorClassifier();

  group('ReleaseErrorClassifier — Exclusion Guard (highest priority)', () {
    test(
      'excludes Google Play 403 permission errors even when gradle/fastlane appear in log',
      () {
        const log = '''
Running fastlane android upload_to_chplay
Gradle task finished
[!] Google::Apis::ClientError: forbidden: The caller does not have permission
''';
        final diagnosis = classifier.classify(
          output: log,
          platform: ReleaseHealPlatform.android,
          stepLabel: 'Deploy CH Play',
          command: 'fastlane android upload_to_chplay',
          exitCode: 1,
        );

        expect(diagnosis.category, ReleaseErrorCategory.storePermissionExcluded);
        expect(diagnosis.isExcluded, isTrue);
        expect(diagnosis.autoFixAllowed, isFalse);
        expect(diagnosis.suggestedTier, 0);
        expect(diagnosis.exclusionReason, isNotNull);
      },
    );

    test('excludes App Store Connect unauthorized / API key permission errors', () {
      const log = '''
[!] Bundle ID not accessible with this API key
HTTP 403 NOT_AUTHORIZED on App Store Connect API
''';
      final diagnosis = classifier.classify(
        output: log,
        platform: ReleaseHealPlatform.ios,
        stepLabel: 'iOS Upload TestFlight',
        exitCode: 1,
      );

      expect(diagnosis.category, ReleaseErrorCategory.storePermissionExcluded);
      expect(diagnosis.isExcluded, isTrue);
      expect(diagnosis.autoFixAllowed, isFalse);
    });

    test('excludes Apple Developer Program License Agreement blocks', () {
      const log = '''
You must first sign the relevant schedule in App Store Connect (Paid Applications Agreement).
''';
      final diagnosis = classifier.classify(
        output: log,
        platform: ReleaseHealPlatform.ios,
      );

      expect(diagnosis.category, ReleaseErrorCategory.storePermissionExcluded);
      expect(diagnosis.isExcluded, isTrue);
      expect(diagnosis.autoFixAllowed, isFalse);
    });

    test('excludes Android keystore / wrong signing key errors', () {
      const log = '''
Execution failed for task ':app:signReleaseBundle'.
> Keystore was tampered with, or password was incorrect
''';
      final diagnosis = classifier.classify(
        output: log,
        platform: ReleaseHealPlatform.android,
      );

      expect(
        diagnosis.category,
        ReleaseErrorCategory.signingOrCredentialExcluded,
      );
      expect(diagnosis.isExcluded, isTrue);
      expect(diagnosis.autoFixAllowed, isFalse);
    });
  });

  group('ReleaseErrorClassifier — Auto-Healable Rules', () {
    test('detects CH Play duplicate versionCode and extracts code', () {
      const log = '''
[!] Google Api Error: Invalid request - Version code 42 has already been used. Try another version code.
''';
      final diagnosis = classifier.classify(
        output: log,
        platform: ReleaseHealPlatform.android,
      );

      expect(diagnosis.category, ReleaseErrorCategory.storeDuplicateBuild);
      expect(diagnosis.ruleId, 'play_duplicate_version_code');
      expect(diagnosis.autoFixAllowed, isTrue);
      expect(diagnosis.suggestedTier, 1);
      expect(diagnosis.extractedMetadata['conflictingVersionCode'], '42');
    });

    test('detects iOS ITMS-90189 duplicate build number', () {
      const log = '''
ERROR ITMS-90189: "Redundant Binary Upload. You've already uploaded a build with build number '19' for version number '1.2.0'."
CFBundleVersion '19' must be higher than previously uploaded version.
''';
      final diagnosis = classifier.classify(
        output: log,
        platform: ReleaseHealPlatform.ios,
      );

      expect(diagnosis.category, ReleaseErrorCategory.storeDuplicateBuild);
      expect(diagnosis.ruleId, 'ios_duplicate_build_number');
      expect(diagnosis.autoFixAllowed, isTrue);
      expect(diagnosis.suggestedTier, 1);
      expect(diagnosis.extractedMetadata['conflictingBuildNumber'], '19');
    });

    test('detects CocoaPods sandbox out of sync with Podfile.lock', () {
      const log = '''
error: The sandbox is not in sync with the Podfile.lock. Run 'pod install' or update your CocoaPods installation.
''';
      final diagnosis = classifier.classify(
        output: log,
        platform: ReleaseHealPlatform.ios,
      );

      expect(diagnosis.category, ReleaseErrorCategory.cocoapodsPodfile);
      expect(diagnosis.ruleId, 'pod_lock_out_of_sync');
      expect(diagnosis.suggestedTier, 1);
    });

    test('detects Gradle cache corruption and OOM errors', () {
      final cacheDiag = classifier.classify(
        output: 'Could not open cp_proj generic class cache for build file',
        platform: ReleaseHealPlatform.android,
      );
      expect(cacheDiag.category, ReleaseErrorCategory.gradleBuild);
      expect(cacheDiag.ruleId, 'gradle_cache_corrupt');
      expect(cacheDiag.suggestedTier, 1);

      final oomDiag = classifier.classify(
        output: 'Expiring Daemon because JVM heap space is exhausted\njava.lang.OutOfMemoryError: Metaspace',
        platform: ReleaseHealPlatform.android,
      );
      expect(oomDiag.category, ReleaseErrorCategory.gradleBuild);
      expect(oomDiag.ruleId, 'gradle_daemon_oom');
      expect(oomDiag.suggestedTier, 1);
    });

    test('detects Dart compile error and extracts file & line', () {
      const log = '''
lib/features/home/home_page.dart:84:12: Error: Undefined name 'totalPrice'.
Target kernel_snapshot_program failed: Exception
''';
      final diagnosis = classifier.classify(
        output: log,
        platform: ReleaseHealPlatform.android,
      );

      expect(diagnosis.category, ReleaseErrorCategory.flutterPubOrCodegen);
      expect(diagnosis.ruleId, 'dart_compile_error');
      expect(diagnosis.suggestedTier, 2);
      expect(
        diagnosis.extractedMetadata['dartErrorFile'],
        'lib/features/home/home_page.dart',
      );
      expect(diagnosis.extractedMetadata['dartErrorLine'], '84');
    });

    test('detects Fastlane bundler mismatch and changelog > 500 chars', () {
      final bundlerDiag = classifier.classify(
        output:
            'You have already activated fastlane 2.220.0, but your Gemfile requires fastlane 2.225.0.',
        platform: ReleaseHealPlatform.android,
      );
      expect(bundlerDiag.category, ReleaseErrorCategory.fastlaneEnvironment);
      expect(bundlerDiag.ruleId, 'fastlane_bundler_mismatch');

      final changelogDiag = classifier.classify(
        output:
            'Google Api Error: The changelog for language vi exceeds the maximum length of 500 characters.',
        platform: ReleaseHealPlatform.android,
      );
      expect(changelogDiag.category, ReleaseErrorCategory.fastlaneEnvironment);
      expect(changelogDiag.ruleId, 'fastlane_changelog_too_long');
    });
  });

  group('ReleaseLogSanitizer', () {
    test('redacts private keys, passwords, bearer tokens, and API keys', () {
      const dirty = '''
-----BEGIN PRIVATE KEY-----
SUPER_SECRET_P8_KEY_BODY
-----END PRIVATE KEY-----
{"private_key": "-----BEGIN PRIVATE KEY-----\\nABC\\n-----END PRIVATE KEY-----"}
STORE_PASSWORD=mySuperSecret123
Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig
x-goog-api-key: AIzaSyDummyKeyValue12345678901234567890
https://user:secretpass@github.com/org/repo.git
''';

      final clean = ReleaseLogSanitizer.sanitize(dirty);
      expect(clean, isNot(contains('SUPER_SECRET_P8_KEY_BODY')));
      expect(clean, isNot(contains('mySuperSecret123')));
      expect(clean, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
      expect(clean, isNot(contains('AIzaSyDummyKeyValue')));
      expect(clean, isNot(contains('secretpass')));
      expect(clean, contains('[PRIVATE KEY REDACTED]'));
    });
  });
}
