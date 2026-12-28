import 'dart:io';
import 'dart:math' as math;

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/services/ios_export_compliance_service.dart';
import 'package:path/path.dart' as p;

/// Tier 1 deterministic playbooks for well-known, high-frequency release errors
/// (duplicate store builds, Gradle cache/OOM/gradlew, CocoaPods/Podfile sync,
/// Flutter pub sync, Fastlane Bundler/changelog limits, transient network).
class ReleasePlaybookRegistry {
  const ReleasePlaybookRegistry();

  Future<ReleaseFixProposal?> matchAndBuildProposal({
    required ReleaseErrorDiagnosis diagnosis,
    required ReleaseHealContext context,
    required Set<String> alreadyAppliedRules,
  }) async {
    if (!diagnosis.autoFixAllowed) return null;

    return switch (diagnosis.ruleId) {
      'play_duplicate_version_code' => _androidDuplicateVersionCode(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'ios_duplicate_build_number' => _iosDuplicateBuildNumber(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'gradle_cache_corrupt' => _gradleCacheCorrupt(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'gradle_daemon_oom' => _gradleDaemonOom(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'gradle_wrapper_permission' => _gradleWrapperPermission(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'pod_lock_out_of_sync' => _podLockOutOfSync(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'pod_repo_outdated' => _podRepoOutdated(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'pod_encoding_utf8' => _podEncodingUtf8(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'xcode_module_or_script_phase' => _xcodeModuleOrScriptPhase(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'flutter_pub_sync_required' => _flutterPubSync(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'ios_missing_export_compliance' => _iosMissingExportCompliance(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'fastlane_version_script_parse' => _directPubspecVersionSync(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'fastlane_locale_utf8' => _fastlaneLocaleUtf8Fallback(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'fastlane_bundler_mismatch' => _fastlaneBundlerMismatch(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'fastlane_changelog_too_long' => _fastlaneChangelogTooLong(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      'fastlane_transient_network' => _transientNetworkBackoff(
        diagnosis,
        context,
        alreadyAppliedRules,
      ),
      _ => null,
    };
  }

  Future<ReleaseFixProposal?> _androidDuplicateVersionCode(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    const playbookId = 'pb_android_duplicate_version_code';
    if (applied.contains(playbookId)) return null;

    final pubspecFile = File(p.join(context.projectPath, 'pubspec.yaml'));
    if (!await pubspecFile.exists()) return null;

    final source = await pubspecFile.readAsString();
    final versionLineMatch = RegExp(
      r'^(\s*version:\s*)([^\s+]+)\+(\d+)([^\r\n]*)$',
      multiLine: true,
    ).firstMatch(source);
    if (versionLineMatch == null) return null;

    final prefix = versionLineMatch.group(1)!;
    final versionName = versionLineMatch.group(2)!;
    final localCode = int.tryParse(versionLineMatch.group(3)!) ?? 0;
    final suffix = versionLineMatch.group(4) ?? '';

    int? storeCode;
    if (context.queryLatestAndroidVersionCode != null) {
      try {
        storeCode = await context.queryLatestAndroidVersionCode!();
      } catch (_) {
        // Fall back to parsed error metadata / local version if query fails.
      }
    }
    final parsedConflict =
        int.tryParse(diagnosis.extractedMetadata['conflictingVersionCode'] ?? '') ??
        0;
    final currentKnown = math.max(
      localCode,
      context.currentVersionCode ?? 0,
    );
    final highestUsed = math.max(
      currentKnown,
      math.max(storeCode ?? 0, parsedConflict),
    );
    final nextCode = highestUsed + 1;
    if (nextCode > 2100000000) return null;

    final oldLine = versionLineMatch.group(0)!;
    final newLine = '$prefix$versionName+$nextCode$suffix';
    final patches = <ReleaseFilePatch>[
      ReleaseFilePatch(
        relativePath: 'pubspec.yaml',
        searchBlock: oldLine,
        replaceBlock: newLine,
        reason:
            'Tăng Android versionCode từ $localCode lên $nextCode để tránh trùng bản trên CH Play.',
      ),
    ];

    // Also copy/create changelog file for the bumped version code if metadata dir exists.
    final changelogDir = Directory(
      p.join(
        context.projectPath,
        'android',
        'fastlane',
        'metadata',
        'android',
        'vi',
        'changelogs',
      ),
    );
    if (await changelogDir.exists()) {
      final oldChangelog = File(p.join(changelogDir.path, '$localCode.txt'));
      final defaultChangelog = File(p.join(changelogDir.path, 'default.txt'));
      final newChangelog = File(p.join(changelogDir.path, '$nextCode.txt'));
      String notes = 'Cải thiện độ ổn định và hiệu năng.\n';
      if (await oldChangelog.exists()) {
        notes = await oldChangelog.readAsString();
      } else if (await defaultChangelog.exists()) {
        notes = await defaultChangelog.readAsString();
      }
      if (!await newChangelog.exists()) {
        patches.add(
          ReleaseFilePatch(
            relativePath:
                'android/fastlane/metadata/android/vi/changelogs/$nextCode.txt',
            searchBlock: '',
            replaceBlock: notes,
            reason: 'Tạo changelog cho versionCode mới $nextCode.',
            isNewFile: true,
          ),
        );
      }
    }

    return ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Trùng versionCode trên CH Play (đã dùng đến $highestUsed). Tự tăng lên $versionName+$nextCode, build lại AAB và upload lại.',
      category: ReleaseErrorCategory.storeDuplicateBuild,
      confidence: 1.0,
      filePatches: patches,
      requiresRebuild: true,
      requiresVersionSync: true,
      newVersionCode: nextCode,
      providerLabel: 'Playbook · Android Duplicate Build',
    );
  }

  Future<ReleaseFixProposal?> _iosDuplicateBuildNumber(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    const playbookId = 'pb_ios_duplicate_build_number';
    if (applied.contains(playbookId)) return null;

    int? storeBuild;
    if (context.queryLatestIosBuildNumber != null) {
      try {
        storeBuild = await context.queryLatestIosBuildNumber!();
      } catch (_) {
        // Fallback below.
      }
    }
    final parsedConflict =
        int.tryParse(diagnosis.extractedMetadata['conflictingBuildNumber'] ?? '') ??
        0;
    final currentBuild = context.currentBuildNumber ?? 0;
    final highestUsed = math.max(
      currentBuild,
      math.max(storeBuild ?? 0, parsedConflict),
    );
    final nextBuild = highestUsed + 1;

    return ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Trùng build number trên App Store Connect (đã dùng đến $highestUsed). Tự tăng build number lên $nextBuild, build lại IPA và upload TestFlight.',
      category: ReleaseErrorCategory.storeDuplicateBuild,
      confidence: 1.0,
      requiresRebuild: true,
      requiresVersionSync: true,
      newBuildNumber: nextBuild,
      providerLabel: 'Playbook · iOS Duplicate Build',
    );
  }

  Future<ReleaseFixProposal?> _gradleCacheCorrupt(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    const playbookId = 'pb_gradle_clean_cache';
    if (applied.contains(playbookId)) return null;

    final gradlewExe = Platform.isWindows ? 'gradlew.bat' : './gradlew';
    final hasWrapper = File(
      p.join(
        context.projectPath,
        'android',
        Platform.isWindows ? 'gradlew.bat' : 'gradlew',
      ),
    ).existsSync();

    return ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Dừng Gradle daemon, dọn cache android/.gradle và đồng bộ lại flutter pub get.',
      category: ReleaseErrorCategory.gradleBuild,
      confidence: 0.95,
      directoriesToDelete: const ['android/.gradle'],
      preRetryCommands: [
        if (hasWrapper)
          ReleaseMaintenanceCommand(
            executable: gradlewExe,
            arguments: const ['--stop'],
            workingSubdirectory: 'android',
            description: 'Dừng Gradle daemon',
          ),
        const ReleaseMaintenanceCommand(
          executable: 'flutter',
          arguments: ['pub', 'get'],
          description: 'Đồng bộ lại Flutter dependencies',
        ),
      ],
      providerLabel: 'Playbook · Gradle Cache Recovery',
    );
  }

  Future<ReleaseFixProposal?> _gradleDaemonOom(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    const playbookId = 'pb_gradle_daemon_oom';
    if (applied.contains(playbookId)) return null;

    final gradlewExe = Platform.isWindows ? 'gradlew.bat' : './gradlew';
    final hasWrapper = File(
      p.join(
        context.projectPath,
        'android',
        Platform.isWindows ? 'gradlew.bat' : 'gradlew',
      ),
    ).existsSync();

    final patches = <ReleaseFilePatch>[];
    final propsFile = File(
      p.join(context.projectPath, 'android', 'gradle.properties'),
    );
    if (await propsFile.exists()) {
      final source = await propsFile.readAsString();
      final jvmMatch = RegExp(
        r'^org\.gradle\.jvmargs=.*$',
        multiLine: true,
      ).firstMatch(source);
      const targetLine =
          'org.gradle.jvmargs=-Xmx4G -XX:MaxMetaspaceSize=1G -Dfile.encoding=UTF-8';
      if (jvmMatch != null) {
        final currentLine = jvmMatch.group(0)!;
        if (!currentLine.contains('-Xmx4G') &&
            !currentLine.contains('-Xmx6G') &&
            !currentLine.contains('-Xmx8G')) {
          patches.add(
            ReleaseFilePatch(
              relativePath: 'android/gradle.properties',
              searchBlock: currentLine,
              replaceBlock: targetLine,
              reason: 'Tăng bộ nhớ Gradle JVM lên 4G heap / 1G Metaspace.',
            ),
          );
        }
      } else {
        final normalized = source.trimRight();
        if (normalized.isNotEmpty) {
          final lastLine = normalized.split('\n').last;
          patches.add(
            ReleaseFilePatch(
              relativePath: 'android/gradle.properties',
              searchBlock: lastLine,
              replaceBlock: '$lastLine\n$targetLine',
              reason: 'Bổ sung cấu hình bộ nhớ Gradle JVM (4G heap / 1G Metaspace).',
            ),
          );
        }
      }
    }

    return ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Gradle daemon thiếu bộ nhớ (OOM/Metaspace). Dừng daemon, nâng org.gradle.jvmargs và thử build lại.',
      category: ReleaseErrorCategory.gradleBuild,
      confidence: 0.92,
      filePatches: patches,
      preRetryCommands: [
        if (hasWrapper)
          ReleaseMaintenanceCommand(
            executable: gradlewExe,
            arguments: const ['--stop'],
            workingSubdirectory: 'android',
            description: 'Dừng Gradle daemon cũ',
          ),
      ],
      providerLabel: 'Playbook · Gradle Memory Tuning',
    );
  }

  Future<ReleaseFixProposal?> _gradleWrapperPermission(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    const playbookId = 'pb_gradle_wrapper_chmod';
    if (Platform.isWindows || applied.contains(playbookId)) return null;

    return const ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary: 'Cấp lại quyền thực thi cho android/gradlew.',
      category: ReleaseErrorCategory.gradleBuild,
      confidence: 1.0,
      preRetryCommands: [
        ReleaseMaintenanceCommand(
          executable: 'chmod',
          arguments: ['+x', 'android/gradlew'],
          description: 'chmod +x android/gradlew',
        ),
      ],
      providerLabel: 'Playbook · Gradle Wrapper Permission',
    );
  }

  Future<ReleaseFixProposal?> _podLockOutOfSync(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    if (!Platform.isMacOS) return null;

    const firstPass = 'pb_pod_install_sync';
    const secondPass = 'pb_pod_clean_reinstall';
    const utf8Env = {'LANG': 'en_US.UTF-8', 'LC_ALL': 'en_US.UTF-8'};

    if (!applied.contains(firstPass)) {
      return const ReleaseFixProposal(
        strategy: ReleaseHealStrategy.playbook,
        ruleId: firstPass,
        diagnosisSummary:
            'Đồng bộ lại Pods bằng flutter pub get và pod install --repo-update.',
        category: ReleaseErrorCategory.cocoapodsPodfile,
        confidence: 0.96,
        preRetryCommands: [
          ReleaseMaintenanceCommand(
            executable: 'flutter',
            arguments: ['pub', 'get'],
            description: 'Chạy flutter pub get',
          ),
          ReleaseMaintenanceCommand(
            executable: 'pod',
            arguments: ['install', '--repo-update'],
            workingSubdirectory: 'ios',
            environment: utf8Env,
            description: 'Chạy pod install --repo-update',
          ),
        ],
        providerLabel: 'Playbook · CocoaPods Sync',
      );
    }

    if (!applied.contains(secondPass)) {
      return const ReleaseFixProposal(
        strategy: ReleaseHealStrategy.playbook,
        ruleId: secondPass,
        diagnosisSummary:
            'Xoá ios/Pods và ios/Podfile.lock rồi cài lại sạch bằng pod install --repo-update.',
        category: ReleaseErrorCategory.cocoapodsPodfile,
        confidence: 0.9,
        directoriesToDelete: ['ios/Pods', 'ios/Podfile.lock'],
        preRetryCommands: [
          ReleaseMaintenanceCommand(
            executable: 'pod',
            arguments: ['install', '--repo-update'],
            workingSubdirectory: 'ios',
            environment: utf8Env,
            description: 'Cài lại sạch CocoaPods',
          ),
        ],
        providerLabel: 'Playbook · CocoaPods Clean Reinstall',
      );
    }

    return null;
  }

  Future<ReleaseFixProposal?> _podRepoOutdated(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    if (!Platform.isMacOS) return null;
    const playbookId = 'pb_pod_repo_update';
    if (applied.contains(playbookId)) return null;

    const utf8Env = {'LANG': 'en_US.UTF-8', 'LC_ALL': 'en_US.UTF-8'};
    return const ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Cập nhật CocoaPods spec repo và chạy lại pod install --repo-update.',
      category: ReleaseErrorCategory.cocoapodsPodfile,
      confidence: 0.92,
      preRetryCommands: [
        ReleaseMaintenanceCommand(
          executable: 'pod',
          arguments: ['repo', 'update'],
          workingSubdirectory: 'ios',
          environment: utf8Env,
          description: 'Cập nhật CocoaPods repo',
        ),
        ReleaseMaintenanceCommand(
          executable: 'pod',
          arguments: ['install', '--repo-update'],
          workingSubdirectory: 'ios',
          environment: utf8Env,
          description: 'Chạy pod install --repo-update',
        ),
      ],
      providerLabel: 'Playbook · CocoaPods Repo Update',
    );
  }

  Future<ReleaseFixProposal?> _podEncodingUtf8(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    if (!Platform.isMacOS) return null;
    const playbookId = 'pb_pod_utf8';
    if (applied.contains(playbookId)) return null;

    const utf8Env = {'LANG': 'en_US.UTF-8', 'LC_ALL': 'en_US.UTF-8'};
    return const ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Chạy lại pod install với môi trường UTF-8 (LANG/LC_ALL=en_US.UTF-8).',
      category: ReleaseErrorCategory.cocoapodsPodfile,
      confidence: 0.98,
      preRetryCommands: [
        ReleaseMaintenanceCommand(
          executable: 'pod',
          arguments: ['install'],
          workingSubdirectory: 'ios',
          environment: utf8Env,
          description: 'Chạy pod install với UTF-8',
        ),
      ],
      providerLabel: 'Playbook · CocoaPods UTF-8',
    );
  }

  Future<ReleaseFixProposal?> _xcodeModuleOrScriptPhase(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    if (!Platform.isMacOS) return null;
    const playbookId = 'pb_ios_clean_pub_pod';
    if (applied.contains(playbookId)) return null;

    const utf8Env = {'LANG': 'en_US.UTF-8', 'LC_ALL': 'en_US.UTF-8'};
    return const ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Chạy flutter clean, flutter pub get và pod install để dựng lại module/script Xcode.',
      category: ReleaseErrorCategory.cocoapodsPodfile,
      confidence: 0.88,
      preRetryCommands: [
        ReleaseMaintenanceCommand(
          executable: 'flutter',
          arguments: ['clean'],
          description: 'Chạy flutter clean',
        ),
        ReleaseMaintenanceCommand(
          executable: 'flutter',
          arguments: ['pub', 'get'],
          description: 'Chạy flutter pub get',
        ),
        ReleaseMaintenanceCommand(
          executable: 'pod',
          arguments: ['install', '--repo-update'],
          workingSubdirectory: 'ios',
          environment: utf8Env,
          description: 'Chạy pod install --repo-update',
        ),
      ],
      providerLabel: 'Playbook · Flutter + Pods Rebuild',
    );
  }

  Future<ReleaseFixProposal?> _flutterPubSync(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    const playbookId = 'pb_flutter_clean_pub_get';
    if (applied.contains(playbookId)) return null;

    return const ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Dọn build cũ và đồng bộ lại dependencies bằng flutter clean && flutter pub get.',
      category: ReleaseErrorCategory.flutterPubOrCodegen,
      confidence: 0.94,
      preRetryCommands: [
        ReleaseMaintenanceCommand(
          executable: 'flutter',
          arguments: ['clean'],
          description: 'Chạy flutter clean',
        ),
        ReleaseMaintenanceCommand(
          executable: 'flutter',
          arguments: ['pub', 'get'],
          description: 'Chạy flutter pub get',
        ),
      ],
      providerLabel: 'Playbook · Flutter Pub Sync',
    );
  }

  Future<ReleaseFixProposal?> _directPubspecVersionSync(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    const playbookId = 'pb_direct_pubspec_version_sync';
    if (applied.contains(playbookId)) return null;

    final targetName = context.targetVersionName?.trim();
    final targetCode = context.targetVersionCode;
    if ((targetName == null || targetName.isEmpty) && targetCode == null) {
      return null;
    }

    final pubspecFile = File(p.join(context.projectPath, 'pubspec.yaml'));
    if (!await pubspecFile.exists()) return null;

    final source = await pubspecFile.readAsString();
    final versionLineMatch = RegExp(
      r'^(\s*version:\s*)([^\s+]+)\+(\d+)([^\r\n]*)$',
      multiLine: true,
    ).firstMatch(source);
    if (versionLineMatch == null) return null;

    final prefix = versionLineMatch.group(1)!;
    final currentName = versionLineMatch.group(2)!;
    final currentCode = int.tryParse(versionLineMatch.group(3)!) ?? 0;
    final suffix = versionLineMatch.group(4) ?? '';

    final desiredName =
        targetName != null && targetName.isNotEmpty ? targetName : currentName;
    final desiredCode = targetCode ?? currentCode;
    final oldLine = versionLineMatch.group(0)!;
    final newLine = '$prefix$desiredName+$desiredCode$suffix';

    if (oldLine == newLine) {
      return ReleaseFixProposal(
        strategy: ReleaseHealStrategy.playbook,
        ruleId: playbookId,
        diagnosisSummary:
            'Script cập nhật version không parse được output Fastlane, nhưng pubspec.yaml đã khớp sẵn version $desiredName+$desiredCode. Tự xác minh và tiếp tục luồng release.',
        category: ReleaseErrorCategory.fastlaneEnvironment,
        confidence: 1.0,
        directVersionSynced: true,
        newVersionCode: desiredCode,
        providerLabel: 'Playbook · Direct Pubspec Version Sync',
      );
    }

    return ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Script cập nhật version không parse được output Fastlane. Tự ghi trực tiếp version $desiredName+$desiredCode vào pubspec.yaml và tiếp tục luồng release.',
      category: ReleaseErrorCategory.fastlaneEnvironment,
      confidence: 1.0,
      filePatches: [
        ReleaseFilePatch(
          relativePath: 'pubspec.yaml',
          searchBlock: oldLine,
          replaceBlock: newLine,
          reason:
              'Đồng bộ trực tiếp version thành $desiredName+$desiredCode trong pubspec.yaml.',
        ),
      ],
      directVersionSynced: true,
      newVersionCode: desiredCode,
      providerLabel: 'Playbook · Direct Pubspec Version Sync',
    );
  }

  Future<ReleaseFixProposal?> _fastlaneLocaleUtf8Fallback(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    // If this occurred during version code/name step, direct pubspec sync heals it cleanly.
    final direct = await _directPubspecVersionSync(diagnosis, context, applied);
    if (direct != null) return direct;

    // Otherwise retry non-upload steps with UTF-8 locale already enforced by runner.
    if (context.isUploadStep) return null;
    const playbookId = 'pb_fastlane_locale_utf8';
    if (applied.contains(playbookId)) return null;
    return const ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Chạy lại lệnh Fastlane với môi trường UTF-8 (LANG/LC_ALL=en_US.UTF-8).',
      category: ReleaseErrorCategory.fastlaneEnvironment,
      confidence: 0.9,
      requiresRebuild: true,
      providerLabel: 'Playbook · Fastlane UTF-8 Locale',
    );
  }

  Future<ReleaseFixProposal?> _fastlaneBundlerMismatch(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    const playbookId = 'pb_fastlane_bundle_install';
    if (applied.contains(playbookId)) return null;

    final candidates = context.platform == ReleaseHealPlatform.ios
        ? [
            ('ios', p.join(context.projectPath, 'ios', 'fastlane', 'Gemfile')),
            ('ios', p.join(context.projectPath, 'ios', 'Gemfile')),
          ]
        : [
            (
              'android',
              p.join(context.projectPath, 'android', 'fastlane', 'Gemfile'),
            ),
            ('android', p.join(context.projectPath, 'android', 'Gemfile')),
          ];

    for (final (subdir, gemfilePath) in candidates) {
      if (!File(gemfilePath).existsSync()) continue;
      return ReleaseFixProposal(
        strategy: ReleaseHealStrategy.playbook,
        ruleId: playbookId,
        diagnosisSummary:
            'Cài đặt lại gem theo Gemfile ($subdir) bằng bundle install.',
        category: ReleaseErrorCategory.fastlaneEnvironment,
        confidence: 0.95,
        preRetryCommands: [
          ReleaseMaintenanceCommand(
            executable: 'bundle',
            arguments: const ['install'],
            workingSubdirectory: subdir,
            environment: {'BUNDLE_GEMFILE': gemfilePath},
            description: 'Chạy bundle install ($subdir)',
          ),
        ],
        providerLabel: 'Playbook · Fastlane Bundler',
      );
    }
    return null;
  }

  Future<ReleaseFixProposal?> _fastlaneChangelogTooLong(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    const playbookId = 'pb_fastlane_trim_changelog';
    if (applied.contains(playbookId)) return null;

    final metadataRoot = Directory(
      p.join(context.projectPath, 'android', 'fastlane', 'metadata', 'android'),
    );
    if (!await metadataRoot.exists()) return null;

    final patches = <ReleaseFilePatch>[];
    await for (final entity in metadataRoot.list(recursive: true)) {
      if (entity is! File) continue;
      if (!entity.path.toLowerCase().endsWith('.txt')) continue;
      if (!entity.path.contains('${p.separator}changelogs${p.separator}')) {
        continue;
      }
      final raw = await entity.readAsString();
      if (raw.trim().runes.length <= 500) continue;

      final trimmed = _trimTo500Runes(raw);
      final rel = p
          .relative(entity.path, from: context.projectPath)
          .replaceAll(r'\', '/');
      patches.add(
        ReleaseFilePatch(
          relativePath: rel,
          searchBlock: raw,
          replaceBlock: '$trimmed\n',
          reason: 'Cắt gọn changelog về tối đa 500 ký tự theo quy định CH Play.',
        ),
      );
    }

    if (patches.isEmpty) return null;

    return ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Tự cắt gọn ${patches.length} file changelog CH Play về tối đa 500 ký tự.',
      category: ReleaseErrorCategory.fastlaneEnvironment,
      confidence: 0.99,
      filePatches: patches,
      providerLabel: 'Playbook · Changelog Limit',
    );
  }

  Future<ReleaseFixProposal?> _iosMissingExportCompliance(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    const playbookId = 'pb_ios_export_compliance_plist';
    if (applied.contains(playbookId)) return null;

    const compliance = IosExportComplianceService();
    final inspection = await compliance.inspectProject(context.projectPath);
    if (!inspection.needsFix) return null;

    final patches = <ReleaseFilePatch>[];
    for (final item in inspection.missingFiles) {
      final file = File(item.absolutePath);
      if (!await file.exists()) continue;
      final source = await file.readAsString();
      final updated = IosExportComplianceService.insertExportComplianceIntoXmlPlist(
        source,
      );
      if (updated == null) continue;
      patches.add(
        ReleaseFilePatch(
          relativePath: item.relativePath,
          searchBlock: source,
          replaceBlock: updated,
          reason:
              'Bổ sung ITSAppUsesNonExemptEncryption=false để tránh lỗi Missing Compliance trên TestFlight.',
        ),
      );
    }

    if (patches.isEmpty) return null;

    return ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Tự động bổ sung ITSAppUsesNonExemptEncryption=false vào ${patches.map((e) => e.relativePath).join(', ')} để hết lỗi Missing Compliance.',
      category: ReleaseErrorCategory.fastlaneEnvironment,
      confidence: 0.99,
      filePatches: patches,
      requiresRebuild: true,
      providerLabel: 'Playbook · iOS Export Compliance',
    );
  }

  Future<ReleaseFixProposal?> _transientNetworkBackoff(
    ReleaseErrorDiagnosis diagnosis,
    ReleaseHealContext context,
    Set<String> applied,
  ) async {
    // CRITICAL INVARIANT: Never blindly retry an upload step on network error
    // without verifying store state first.
    if (context.isUploadStep) return null;

    const playbookId = 'pb_transient_network_retry';
    if (applied.contains(playbookId)) return null;

    return const ReleaseFixProposal(
      strategy: ReleaseHealStrategy.playbook,
      ruleId: playbookId,
      diagnosisSummary:
          'Lỗi mạng tạm thời ở bước build/tải dependency. Đợi ngắn rồi thử chạy lại.',
      category: ReleaseErrorCategory.fastlaneEnvironment,
      confidence: 0.85,
      requiresRebuild: true,
      providerLabel: 'Playbook · Transient Network Retry',
    );
  }

  String _trimTo500Runes(String raw) {
    final normalized = raw.trim().replaceAll(RegExp(r'\n{3,}'), '\n\n');
    final runes = normalized.runes.toList();
    if (runes.length <= 500) return normalized;
    final cut = String.fromCharCodes(runes.take(499));
    final lastBreak = cut.lastIndexOf('\n');
    return '${lastBreak > 100 ? cut.substring(0, lastBreak) : cut}…';
  }
}
