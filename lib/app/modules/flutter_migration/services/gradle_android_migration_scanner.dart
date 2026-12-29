import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../models/migration_models.dart';
import '../models/migration_profile.dart';

class GradleAndroidScanResult {
  const GradleAndroidScanResult({
    this.currentGradleVersion,
    this.currentAgpVersion,
    this.currentKgpVersion,
    this.appCompileSdk,
    this.appCompileSdkUsesFlutterDefault = false,
    this.appMinSdk,
    this.appTargetSdk,
    this.appJvmTarget,
    this.requiresNdk = false,
    this.compileSdkRequirements = const {},
    this.internalPlugins = const [],
    this.fileChanges = const [],
    this.reviewItems = const [],
    this.conflicts = const [],
  });

  final String? currentGradleVersion;
  final String? currentAgpVersion;
  final String? currentKgpVersion;
  final int? appCompileSdk;
  final bool appCompileSdkUsesFlutterDefault;
  final String? appMinSdk;
  final String? appTargetSdk;
  final String? appJvmTarget;
  final bool requiresNdk;
  final Map<String, int> compileSdkRequirements;
  final List<InternalAndroidPluginInfo> internalPlugins;
  final List<MigrationFileChange> fileChanges;
  final List<MigrationReviewItem> reviewItems;
  final List<MigrationConflict> conflicts;
}

/// Scans and builds deterministic patches for Android Gradle Wrapper, AGP,
/// Kotlin Gradle Plugin (Groovy & Kotlin DSL, plugins block & buildscript block,
/// Version Catalogs), AGP 9 compatibility flags, kotlinOptions -> compilerOptions
/// (preserving confirmed JVM target), internal Android plugins, and project-level
/// SDK/JDK conflicts.
class GradleAndroidMigrationScanner {
  const GradleAndroidMigrationScanner();

  Future<GradleAndroidScanResult> scan({
    required String projectPath,
    required MigrationProfile profile,
  }) async {
    final changes = <MigrationFileChange>[];
    final reviewItems = <MigrationReviewItem>[];
    final conflicts = <MigrationConflict>[];
    final compileSdkRequirements = <String, int>{};
    final internalPlugins = <InternalAndroidPluginInfo>[];

    String? currentGradle;
    String? currentAgp;
    String? currentKgp;
    int? appCompileSdk;
    var appCompileSdkUsesFlutterDefault = false;
    String? appMinSdk;
    String? appTargetSdk;
    String? appJvmTarget;
    var requiresNdk = false;
    var usesExternalKotlinPlugin = false;

    // 1. Scan android/gradle/wrapper/gradle-wrapper.properties
    final wrapperRel = 'android/gradle/wrapper/gradle-wrapper.properties';
    final wrapperFile = _projectFile(projectPath, wrapperRel);
    if (wrapperFile.existsSync()) {
      final raw = wrapperFile.readAsStringSync();
      final wrapperOutcome = _scanGradleWrapper(
        relativePath: wrapperRel,
        rawContent: raw,
        targetGradleVersion: profile.gradleVersion,
      );
      currentGradle = wrapperOutcome.detectedVersion;
      if (wrapperOutcome.change != null) changes.add(wrapperOutcome.change!);
      reviewItems.addAll(wrapperOutcome.reviewItems);
    } else {
      reviewItems.add(
        const MigrationReviewItem(
          relativePath: 'android/gradle/wrapper/gradle-wrapper.properties',
          category: MigrationReviewCategory.gradleUncertainConfig,
          severity: MigrationIssueSeverity.warning,
          reason: 'Không tìm thấy gradle-wrapper.properties trong android/.',
          suggestion: 'Kiểm tra lại cấu trúc Gradle wrapper của project.',
        ),
      );
    }

    // 2. Scan settings.gradle / settings.gradle.kts & top-level build.gradle(.kts)
    //    plus optional libs.versions.toml for AGP & KGP.
    final settingsRel = _firstExistingRelative(projectPath, const [
      'android/settings.gradle.kts',
      'android/settings.gradle',
    ]);
    final rootBuildRel = _firstExistingRelative(projectPath, const [
      'android/build.gradle.kts',
      'android/build.gradle',
    ]);
    final tomlRel = _firstExistingRelative(projectPath, const [
      'android/gradle/libs.versions.toml',
    ]);

    var foundAgpInAnyFile = false;
    var foundKgpInAnyFile = false;

    for (final rel in [settingsRel, rootBuildRel].whereType<String>()) {
      final raw = _projectFile(projectPath, rel).readAsStringSync();
      final outcome = _scanAgpAndKgpFile(
        relativePath: rel,
        packageRoot: '.',
        rawContent: raw,
        profile: profile,
      );
      if (outcome.detectedAgp != null) {
        currentAgp ??= outcome.detectedAgp;
        foundAgpInAnyFile = true;
      }
      if (outcome.detectedKgp != null) {
        currentKgp ??= outcome.detectedKgp;
        foundKgpInAnyFile = true;
      }
      if (outcome.usesExternalKotlin) usesExternalKotlinPlugin = true;
      if (outcome.change != null) changes.add(outcome.change!);
      reviewItems.addAll(outcome.reviewItems);
    }

    if (tomlRel != null && (!foundAgpInAnyFile || !foundKgpInAnyFile)) {
      final raw = _projectFile(projectPath, tomlRel).readAsStringSync();
      final outcome = _scanVersionCatalog(
        relativePath: tomlRel,
        rawContent: raw,
        profile: profile,
      );
      if (outcome.detectedAgp != null) {
        currentAgp ??= outcome.detectedAgp;
        foundAgpInAnyFile = true;
      }
      if (outcome.detectedKgp != null) {
        currentKgp ??= outcome.detectedKgp;
        foundKgpInAnyFile = true;
      }
      if (outcome.change != null) changes.add(outcome.change!);
      reviewItems.addAll(outcome.reviewItems);
    }

    if (!foundAgpInAnyFile) {
      reviewItems.add(
        MigrationReviewItem(
          relativePath: settingsRel ?? rootBuildRel ?? 'android/',
          category: MigrationReviewCategory.gradleUncertainConfig,
          severity: MigrationIssueSeverity.warning,
          reason:
              'Không nhận diện chắc chắn nơi khai báo AGP (com.android.application / com.android.tools.build:gradle).',
          suggestion:
              'Kiểm tra cấu hình Gradle/plugin tùy biến và cập nhật AGP lên ${profile.agpVersion} thủ công.',
        ),
      );
    }

    // 3. Scan android/app/build.gradle(.kts) for compileSdk, minSdk, targetSdk,
    //    JVM target, kotlinOptions -> compilerOptions, and NDK usage.
    final appBuildRel = _firstExistingRelative(projectPath, const [
      'android/app/build.gradle.kts',
      'android/app/build.gradle',
    ]);
    if (appBuildRel != null) {
      final raw = _projectFile(projectPath, appBuildRel).readAsStringSync();
      final appOutcome = _scanModuleBuildGradle(
        relativePath: appBuildRel,
        packageRoot: '.',
        moduleLabel: 'app',
        rawContent: raw,
        profile: profile,
      );
      appCompileSdk = appOutcome.compileSdk;
      appCompileSdkUsesFlutterDefault = appOutcome.compileSdkUsesFlutterDefault;
      appMinSdk = appOutcome.minSdk;
      appTargetSdk = appOutcome.targetSdk;
      appJvmTarget = appOutcome.jvmTarget;
      if (appOutcome.requiresNdk) requiresNdk = true;
      if (appOutcome.usesExternalKotlin) usesExternalKotlinPlugin = true;
      if (appOutcome.compileSdk != null) {
        compileSdkRequirements['app'] = appOutcome.compileSdk!;
      }
      if (appOutcome.change != null) changes.add(appOutcome.change!);
      reviewItems.addAll(appOutcome.reviewItems);
      conflicts.addAll(appOutcome.conflicts);
    }

    // Check CMakeLists.txt for NDK usage.
    if (File(p.join(projectPath, 'android', 'app', 'CMakeLists.txt')).existsSync() ||
        File(p.join(projectPath, 'android', 'CMakeLists.txt')).existsSync()) {
      requiresNdk = true;
    }

    // 4. Discover and scan internal Android plugins (path dependencies, packages/*, plugins/*).
    final internalPluginPaths = _discoverInternalAndroidPlugins(projectPath);
    for (final pluginRelDir in internalPluginPaths) {
      final pluginBuildRel = _firstExistingRelative(projectPath, [
        '$pluginRelDir/android/build.gradle.kts',
        '$pluginRelDir/android/build.gradle',
      ]);
      if (pluginBuildRel == null) continue;
      final pluginRaw = _projectFile(projectPath, pluginBuildRel).readAsStringSync();
      final pluginName = p.posix.basename(pluginRelDir);

      // Scan AGP/KGP inside internal plugin's android/build.gradle(.kts) first,
      // then kotlinOptions / compileSdk / minSdk / jvmTarget on the updated buffer.
      final agpKgp = _scanAgpAndKgpFile(
        relativePath: pluginBuildRel,
        packageRoot: pluginRelDir,
        rawContent: pluginRaw,
        profile: profile,
      );
      final intermediate = agpKgp.change?.proposedContent ?? pluginRaw;
      final moduleScan = _scanModuleBuildGradle(
        relativePath: pluginBuildRel,
        packageRoot: pluginRelDir,
        moduleLabel: pluginRelDir,
        rawContent: intermediate,
        profile: profile,
      );

      final finalContent = moduleScan.change?.proposedContent ?? intermediate;
      if (finalContent != pluginRaw) {
        final combinedReasons = <String>[
          ...?agpKgp.change?.summaryReasons,
          ...?moduleScan.change?.summaryReasons,
        ];
        changes.add(
          MigrationFileChange(
            relativePath: pluginBuildRel,
            ruleGroup: MigrationRuleGroupId.gradleAndroid,
            packageRoot: pluginRelDir,
            existedBefore: true,
            originalContent: pluginRaw,
            proposedContent: finalContent,
            summaryReasons: combinedReasons,
          ),
        );
      }

      if (agpKgp.usesExternalKotlin || moduleScan.usesExternalKotlin) {
        usesExternalKotlinPlugin = true;
      }
      if (moduleScan.requiresNdk) requiresNdk = true;
      if (moduleScan.compileSdk != null) {
        compileSdkRequirements[pluginRelDir] = moduleScan.compileSdk!;
      }

      internalPlugins.add(
        InternalAndroidPluginInfo(
          name: pluginName,
          relativePath: pluginRelDir,
          androidBuildFile: pluginBuildRel,
          currentAgp: agpKgp.detectedAgp,
          currentKgp: agpKgp.detectedKgp,
          compileSdk: moduleScan.compileSdk,
          minSdk: int.tryParse(moduleScan.minSdk ?? ''),
          jvmTarget: moduleScan.jvmTarget,
        ),
      );
      reviewItems.addAll(agpKgp.reviewItems);
      reviewItems.addAll(moduleScan.reviewItems);
      conflicts.addAll(moduleScan.conflicts);
    }

    // 5. Scan android/gradle.properties for AGP 9 compat flags & org.gradle.java.home conflicts.
    final gradlePropsRel = 'android/gradle.properties';
    final gradlePropsFile = _projectFile(projectPath, gradlePropsRel);
    final gradlePropsRaw = gradlePropsFile.existsSync()
        ? gradlePropsFile.readAsStringSync()
        : '';
    final propsOutcome = _scanGradleProperties(
      relativePath: gradlePropsRel,
      existedBefore: gradlePropsFile.existsSync(),
      rawContent: gradlePropsRaw,
      profile: profile,
      needsLegacyCompatFlags:
          profile.enableAgp9LegacyCompatFlags &&
          (usesExternalKotlinPlugin || internalPlugins.isNotEmpty),
    );
    if (propsOutcome.change != null) changes.add(propsOutcome.change!);
    conflicts.addAll(propsOutcome.conflicts);

    // 6. Check project-level SDK/JDK pinning conflicts across well-known config files.
    conflicts.addAll(
      _scanProjectSdkJdkConflicts(projectPath: projectPath, profile: profile),
    );

    return GradleAndroidScanResult(
      currentGradleVersion: currentGradle,
      currentAgpVersion: currentAgp,
      currentKgpVersion: currentKgp,
      appCompileSdk: appCompileSdk,
      appCompileSdkUsesFlutterDefault: appCompileSdkUsesFlutterDefault,
      appMinSdk: appMinSdk,
      appTargetSdk: appTargetSdk,
      appJvmTarget: appJvmTarget,
      requiresNdk: requiresNdk,
      compileSdkRequirements: compileSdkRequirements,
      internalPlugins: internalPlugins,
      fileChanges: changes,
      reviewItems: reviewItems,
      conflicts: conflicts,
    );
  }

  ({
    String? detectedVersion,
    MigrationFileChange? change,
    List<MigrationReviewItem> reviewItems,
  })
  _scanGradleWrapper({
    required String relativePath,
    required String rawContent,
    required String targetGradleVersion,
  }) {
    final normalized = rawContent.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    final reviews = <MigrationReviewItem>[];
    String? detected;
    var modified = false;

    final standardUrlRe = RegExp(
      r'^(\s*distributionUrl\s*=\s*https\\?://services\.gradle\.org/distributions/gradle-)([\d.]+)(-(?:bin|all)\.zip\s*)$',
    );
    final anyUrlRe = RegExp(r'^\s*distributionUrl\s*=\s*(.+)$');

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trimLeft().startsWith('#')) continue;
      final match = standardUrlRe.firstMatch(line);
      if (match != null) {
        detected = match.group(2);
        if (detected != targetGradleVersion) {
          lines[i] = '${match.group(1)}$targetGradleVersion${match.group(3)}';
          modified = true;
        }
        break;
      }
      final anyMatch = anyUrlRe.firstMatch(line);
      if (anyMatch != null) {
        reviews.add(
          MigrationReviewItem(
            relativePath: relativePath,
            line: i + 1,
            category: MigrationReviewCategory.gradleUncertainConfig,
            severity: MigrationIssueSeverity.warning,
            reason:
                'distributionUrl không dùng URL chuẩn services.gradle.org (${anyMatch.group(1)!.trim()}).',
            suggestion:
                'Cập nhật thủ công Gradle wrapper lên $targetGradleVersion nếu dùng mirror nội bộ.',
          ),
        );
        break;
      }
    }

    if (!modified) {
      return (detectedVersion: detected, change: null, reviewItems: reviews);
    }

    final proposed = _restoreLineEndings(lines.join('\n'), rawContent);
    return (
      detectedVersion: detected,
      change: MigrationFileChange(
        relativePath: relativePath,
        ruleGroup: MigrationRuleGroupId.gradleAndroid,
        packageRoot: '.',
        existedBefore: true,
        originalContent: rawContent,
        proposedContent: proposed,
        summaryReasons: [
          'Cập nhật Gradle wrapper $detected → $targetGradleVersion',
        ],
      ),
      reviewItems: reviews,
    );
  }

  ({
    String? detectedAgp,
    String? detectedKgp,
    bool usesExternalKotlin,
    MigrationFileChange? change,
    List<MigrationReviewItem> reviewItems,
  })
  _scanAgpAndKgpFile({
    required String relativePath,
    required String packageRoot,
    required String rawContent,
    required MigrationProfile profile,
  }) {
    final normalized = rawContent.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    final reasons = <String>[];
    final reviews = <MigrationReviewItem>[];
    String? detectedAgp;
    String? detectedKgp;
    var usesExternalKotlin = false;
    var inBlockComment = false;

    // 1. plugins { id("com.android.application|library") version "..." }
    final agpPluginRe = RegExp(
      r'''(\bid\s*\(?\s*['"]com\.android\.(?:application|library)['"]\s*\)?\s+version\s*\(?\s*['"])(\d+(?:\.\d+){1,2}(?:-[A-Za-z0-9.]+)?)(['"]\s*\)?)''',
    );
    // 2. plugins { id("org.jetbrains.kotlin.android") version "..." }
    final kgpPluginRe = RegExp(
      r'''(\bid\s*\(?\s*['"]org\.jetbrains\.kotlin\.android['"]\s*\)?\s+version\s*\(?\s*['"])(\d+(?:\.\d+){1,2}(?:-[A-Za-z0-9.]+)?)(['"]\s*\)?)''',
    );
    // 3. plugins { kotlin("android") version "..." }
    final kgpShortRe = RegExp(
      r'''(\bkotlin\s*\(\s*['"]android['"]\s*\)\s+version\s*\(?\s*['"])(\d+(?:\.\d+){1,2}(?:-[A-Za-z0-9.]+)?)(['"]\s*\)?)''',
    );
    // 4. buildscript classpath com.android.tools.build:gradle:X.Y.Z
    final agpClasspathRe = RegExp(
      r'''(\b(?:classpath|compileOnly)\b\s*\(?\s*['"]com\.android\.tools\.build:gradle:)(\d+(?:\.\d+){1,2}(?:-[A-Za-z0-9.]+)?)(['"]\s*\)?)''',
    );
    // 5. buildscript ext.kotlin_version = '...' or val kotlin_version = "..."
    final kotlinVersionVarRe = RegExp(
      r'''((?:ext\.kotlin_version|val\s+kotlin_version|def\s+kotlin_version|extra\[['"]kotlin_version['"]\])\s*=\s*['"])(\d+(?:\.\d+){1,2}(?:-[A-Za-z0-9.]+)?)(['"])''',
    );
    // 6. buildscript classpath org.jetbrains.kotlin:kotlin-gradle-plugin:X.Y.Z (literal version)
    final kgpClasspathLiteralRe = RegExp(
      r'''(\bclasspath\b\s*\(?\s*['"]org\.jetbrains\.kotlin:kotlin-gradle-plugin:)(\d+(?:\.\d+){1,2}(?:-[A-Za-z0-9.]+)?)(['"]\s*\)?)''',
    );
    // 7. Dynamic/uncertain AGP or KGP variable reference (e.g. version agpVersion)
    final dynamicAgpRe = RegExp(
      r'''\bid\s*\(?\s*['"]com\.android\.(?:application|library)['"]\s*\)?\s+version\s+[A-Za-z_$]''',
    );
    final dynamicClasspathAgpRe = RegExp(
      r'''com\.android\.tools\.build:gradle:\$''',
    );
    final externalKotlinApplyRe = RegExp(
      r'''(?:org\.jetbrains\.kotlin\.android|kotlin-android)''',
    );

    for (var i = 0; i < lines.length; i++) {
      final originalLine = lines[i];
      final trimmed = originalLine.trimLeft();
      if (inBlockComment) {
        if (trimmed.contains('*/')) inBlockComment = false;
        continue;
      }
      if (trimmed.startsWith('/*')) {
        if (!trimmed.contains('*/')) inBlockComment = true;
        continue;
      }
      if (trimmed.startsWith('//')) continue;

      final codePart = _stripInlineLineComment(originalLine);
      if (externalKotlinApplyRe.hasMatch(codePart)) {
        usesExternalKotlin = true;
      }

      var line = originalLine;

      final agpPluginMatch = agpPluginRe.firstMatch(codePart);
      if (agpPluginMatch != null) {
        final oldVer = agpPluginMatch.group(2)!;
        detectedAgp ??= oldVer;
        if (oldVer != profile.agpVersion) {
          line = line.replaceFirst(
            agpPluginRe,
            '${agpPluginMatch.group(1)}${profile.agpVersion}${agpPluginMatch.group(3)}',
          );
          reasons.add('Cập nhật AGP $oldVer → ${profile.agpVersion}');
        }
      } else if (agpClasspathRe.hasMatch(codePart)) {
        final m = agpClasspathRe.firstMatch(codePart)!;
        final oldVer = m.group(2)!;
        detectedAgp ??= oldVer;
        if (oldVer != profile.agpVersion) {
          line = line.replaceFirst(
            agpClasspathRe,
            '${m.group(1)}${profile.agpVersion}${m.group(3)}',
          );
          reasons.add('Cập nhật AGP classpath $oldVer → ${profile.agpVersion}');
        }
      } else if (dynamicAgpRe.hasMatch(codePart) ||
          dynamicClasspathAgpRe.hasMatch(codePart)) {
        reviews.add(
          MigrationReviewItem(
            relativePath: relativePath,
            line: i + 1,
            category: MigrationReviewCategory.gradleUncertainConfig,
            severity: MigrationIssueSeverity.warning,
            reason:
                'Phiên bản AGP được khai báo qua biến động, không tự sửa để tránh ghi đè sai.',
            suggestion:
                'Kiểm tra biến nguồn và nâng AGP lên ${profile.agpVersion}.',
          ),
        );
      }

      if (kgpPluginRe.hasMatch(codePart)) {
        final m = kgpPluginRe.firstMatch(codePart)!;
        final oldVer = m.group(2)!;
        detectedKgp ??= oldVer;
        usesExternalKotlin = true;
        if (oldVer != profile.kgpVersion) {
          line = line.replaceFirst(
            kgpPluginRe,
            '${m.group(1)}${profile.kgpVersion}${m.group(3)}',
          );
          reasons.add('Cập nhật Kotlin Gradle Plugin $oldVer → ${profile.kgpVersion}');
        }
      } else if (kgpShortRe.hasMatch(codePart)) {
        final m = kgpShortRe.firstMatch(codePart)!;
        final oldVer = m.group(2)!;
        detectedKgp ??= oldVer;
        usesExternalKotlin = true;
        if (oldVer != profile.kgpVersion) {
          line = line.replaceFirst(
            kgpShortRe,
            '${m.group(1)}${profile.kgpVersion}${m.group(3)}',
          );
          reasons.add('Cập nhật Kotlin Gradle Plugin $oldVer → ${profile.kgpVersion}');
        }
      } else if (kotlinVersionVarRe.hasMatch(codePart)) {
        final m = kotlinVersionVarRe.firstMatch(codePart)!;
        final oldVer = m.group(2)!;
        detectedKgp ??= oldVer;
        usesExternalKotlin = true;
        if (oldVer != profile.kgpVersion) {
          line = line.replaceFirst(
            kotlinVersionVarRe,
            '${m.group(1)}${profile.kgpVersion}${m.group(3)}',
          );
          reasons.add('Cập nhật kotlin_version $oldVer → ${profile.kgpVersion}');
        }
      } else if (kgpClasspathLiteralRe.hasMatch(codePart)) {
        final m = kgpClasspathLiteralRe.firstMatch(codePart)!;
        final oldVer = m.group(2)!;
        detectedKgp ??= oldVer;
        usesExternalKotlin = true;
        if (oldVer != profile.kgpVersion) {
          line = line.replaceFirst(
            kgpClasspathLiteralRe,
            '${m.group(1)}${profile.kgpVersion}${m.group(3)}',
          );
          reasons.add('Cập nhật Kotlin classpath $oldVer → ${profile.kgpVersion}');
        }
      }

      lines[i] = line;
    }

    final proposed = _restoreLineEndings(lines.join('\n'), rawContent);
    final change = proposed == rawContent
        ? null
        : MigrationFileChange(
            relativePath: relativePath,
            ruleGroup: MigrationRuleGroupId.gradleAndroid,
            packageRoot: packageRoot,
            existedBefore: true,
            originalContent: rawContent,
            proposedContent: proposed,
            summaryReasons: reasons.toSet().toList(),
          );

    return (
      detectedAgp: detectedAgp,
      detectedKgp: detectedKgp,
      usesExternalKotlin: usesExternalKotlin,
      change: change,
      reviewItems: reviews,
    );
  }

  ({
    String? detectedAgp,
    String? detectedKgp,
    MigrationFileChange? change,
    List<MigrationReviewItem> reviewItems,
  })
  _scanVersionCatalog({
    required String relativePath,
    required String rawContent,
    required MigrationProfile profile,
  }) {
    final normalized = rawContent.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    final reasons = <String>[];
    String? detectedAgp;
    String? detectedKgp;

    // Identify version.ref names for com.android.application and org.jetbrains.kotlin.android
    final agpRefRe = RegExp(
      r'''id\s*=\s*["']com\.android\.(?:application|library)["'][^\n]*version\.ref\s*=\s*["']([^"']+)["']''',
    );
    final kgpRefRe = RegExp(
      r'''id\s*=\s*["']org\.jetbrains\.kotlin\.android["'][^\n]*version\.ref\s*=\s*["']([^"']+)["']''',
    );

    final agpRef = agpRefRe.firstMatch(normalized)?.group(1) ?? 'agp';
    final kgpRef = kgpRefRe.firstMatch(normalized)?.group(1) ?? 'kotlin';

    var inVersions = false;
    for (var i = 0; i < lines.length; i++) {
      final trimmed = lines[i].trim();
      if (trimmed.startsWith('[')) {
        inVersions = trimmed == '[versions]';
        continue;
      }
      if (!inVersions || trimmed.startsWith('#')) continue;

      final agpEntryRe = RegExp(
        '^(\\s*${RegExp.escape(agpRef)}\\s*=\\s*["\'])(\\d+(?:\\.\\d+){1,2})(["\'])',
      );
      final kgpEntryRe = RegExp(
        '^(\\s*${RegExp.escape(kgpRef)}\\s*=\\s*["\'])(\\d+(?:\\.\\d+){1,2})(["\'])',
      );
      final am = agpEntryRe.firstMatch(lines[i]);
      if (am != null) {
        detectedAgp = am.group(2);
        if (detectedAgp != profile.agpVersion) {
          lines[i] = lines[i].replaceFirst(
            agpEntryRe,
            '${am.group(1)}${profile.agpVersion}${am.group(3)}',
          );
          reasons.add('Cập nhật AGP trong libs.versions.toml: $detectedAgp → ${profile.agpVersion}');
        }
      }
      final km = kgpEntryRe.firstMatch(lines[i]);
      if (km != null) {
        detectedKgp = km.group(2);
        if (detectedKgp != profile.kgpVersion) {
          lines[i] = lines[i].replaceFirst(
            kgpEntryRe,
            '${km.group(1)}${profile.kgpVersion}${km.group(3)}',
          );
          reasons.add('Cập nhật KGP trong libs.versions.toml: $detectedKgp → ${profile.kgpVersion}');
        }
      }
    }

    final proposed = _restoreLineEndings(lines.join('\n'), rawContent);
    return (
      detectedAgp: detectedAgp,
      detectedKgp: detectedKgp,
      change: proposed == rawContent
          ? null
          : MigrationFileChange(
              relativePath: relativePath,
              ruleGroup: MigrationRuleGroupId.gradleAndroid,
              packageRoot: '.',
              existedBefore: true,
              originalContent: rawContent,
              proposedContent: proposed,
              summaryReasons: reasons,
            ),
      reviewItems: const [],
    );
  }

  ({
    int? compileSdk,
    bool compileSdkUsesFlutterDefault,
    String? minSdk,
    String? targetSdk,
    String? jvmTarget,
    bool requiresNdk,
    bool usesExternalKotlin,
    MigrationFileChange? change,
    List<MigrationReviewItem> reviewItems,
    List<MigrationConflict> conflicts,
  })
  _scanModuleBuildGradle({
    required String relativePath,
    required String packageRoot,
    required String moduleLabel,
    required String rawContent,
    required MigrationProfile profile,
  }) {
    final normalized = rawContent.replaceAll('\r\n', '\n');
    final isKotlinDsl = relativePath.endsWith('.kts');
    final reviews = <MigrationReviewItem>[];
    final conflicts = <MigrationConflict>[];
    final reasons = <String>[];

    final uncommented = _stripCommentsPreservingLines(normalized);

    // compileSdk detection
    int? compileSdk;
    var compileSdkUsesFlutter = false;
    final compileSdkIntRe = RegExp(
      r'^\s*compileSdk(?:Version)?\s*(?:=\s*|\s+)(\d+)\b',
      multiLine: true,
    );
    final compileSdkFlutterRe = RegExp(
      r'^\s*compileSdk(?:Version)?\s*(?:=\s*|\s+)flutter\.compileSdkVersion\b',
      multiLine: true,
    );
    final compileSdkAnyRe = RegExp(
      r'^\s*compileSdk(?:Version)?\s*(?:=\s*|\s+)(.+)$',
      multiLine: true,
    );

    final intMatch = compileSdkIntRe.firstMatch(uncommented);
    if (intMatch != null) {
      compileSdk = int.tryParse(intMatch.group(1)!);
    } else if (compileSdkFlutterRe.hasMatch(uncommented)) {
      compileSdk = profile.defaultCompileSdk;
      compileSdkUsesFlutter = true;
    } else {
      final anyMatch = compileSdkAnyRe.firstMatch(uncommented);
      if (anyMatch != null) {
        final lineNum = _lineNumberAt(uncommented, anyMatch.start);
        reviews.add(
          MigrationReviewItem(
            relativePath: relativePath,
            line: lineNum,
            category: MigrationReviewCategory.gradleUncertainConfig,
            severity: MigrationIssueSeverity.info,
            reason:
                'compileSdk của $moduleLabel dùng biểu thức động (${anyMatch.group(1)!.trim()}); không xác định được API level tĩnh.',
            suggestion:
                'Đảm bảo Android SDK của AMC có đủ platform API mà biểu thức này giải ra.',
          ),
        );
      }
    }

    // minSdk & targetSdk (READ and PRESERVE confirmed config; warn if literal < 24)
    final minSdkMatch = RegExp(
      r'^\s*minSdk(?:Version)?\s*(?:=\s*|\s+)([^\s/]+)',
      multiLine: true,
    ).firstMatch(uncommented);
    final minSdk = minSdkMatch?.group(1);
    final minSdkInt = int.tryParse(minSdk ?? '');
    if (minSdkInt != null && minSdkInt < profile.minSupportedMinSdk) {
      reviews.add(
        MigrationReviewItem(
          relativePath: relativePath,
          line: _lineNumberAt(uncommented, minSdkMatch!.start),
          category: MigrationReviewCategory.minSdkBelowFloor,
          severity: MigrationIssueSeverity.warning,
          reason:
              'minSdk=$minSdkInt của $moduleLabel thấp hơn ngưỡng hỗ trợ tối thiểu ${profile.minSupportedMinSdk} của Flutter ${profile.flutterVersion}. AMC giữ nguyên minSdk đã xác nhận để tránh tự thay đổi phạm vi thiết bị.',
          suggestion:
              'Xác nhận lại nếu muốn nâng minSdk lên ${profile.minSupportedMinSdk} (hoặc flutter.minSdkVersion).',
        ),
      );
    }

    final targetSdkMatch = RegExp(
      r'^\s*targetSdk(?:Version)?\s*(?:=\s*|\s+)([^\s/]+)',
      multiLine: true,
    ).firstMatch(uncommented);
    final targetSdk = targetSdkMatch?.group(1);

    // JVM target detection (preserving project's confirmed JVM target!)
    String? jvmTarget;
    final compilerOptJvm = RegExp(
      r'jvmTarget(?:\.set)?\s*\(?\s*(?:org\.jetbrains\.kotlin\.gradle\.dsl\.)?JvmTarget\.JVM_(\d+)',
    ).firstMatch(uncommented);
    final kotlinOptJvm = RegExp(
      r'''jvmTarget\s*=\s*(?:JavaVersion\.VERSION_(\d+)(?:\.toString\(\))?|['"]?(\d+(?:\.\d+)?)['"]?)''',
    ).firstMatch(uncommented);
    final compileOptJvm = RegExp(
      r'sourceCompatibility\s*=\s*JavaVersion\.VERSION_(\d+)',
    ).firstMatch(uncommented);

    if (compilerOptJvm != null) {
      jvmTarget = compilerOptJvm.group(1);
    } else if (kotlinOptJvm != null) {
      final raw = kotlinOptJvm.group(1) ?? kotlinOptJvm.group(2) ?? '';
      jvmTarget = raw == '1.8' ? '8' : raw.replaceFirst('1_', '');
    } else if (compileOptJvm != null) {
      jvmTarget = compileOptJvm.group(1);
    }

    final requiresNdk =
        RegExp(r'\bexternalNativeBuild\b|\bcmake\b|\bndk\s*\{').hasMatch(
          uncommented,
        );
    final usesExternalKotlin = RegExp(
      r'''(?:org\.jetbrains\.kotlin\.android|kotlin-android)''',
    ).hasMatch(uncommented);

    // Check legacy kotlinOptions { jvmTarget = ... } block -> migrate to kotlin { compilerOptions { ... } }
    // ONLY when the block is simple & unambiguous; otherwise emit a ReviewItem!
    var updated = normalized;
    final kotlinOptionsRe = RegExp(
      r'^([ \t]*)kotlinOptions\s*\{([^{}]*)\}[ \t]*\n?',
      multiLine: true,
    );
    final kotlinOptionsMatch = kotlinOptionsRe.firstMatch(updated);
    if (kotlinOptionsMatch != null) {
      final body = kotlinOptionsMatch.group(2)!;
      final nonEmptyLines = body
          .split('\n')
          .map((l) => _stripInlineLineComment(l).trim())
          .where((l) => l.isNotEmpty)
          .toList();

      if (nonEmptyLines.length == 1 &&
          RegExp(r'^jvmTarget\s*=').hasMatch(nonEmptyLines.first)) {
        final targetDigits = _extractJvmDigits(nonEmptyLines.first) ?? jvmTarget ?? '17';
        jvmTarget ??= targetDigits;
        final jvmEnum = targetDigits == '8' ? 'JVM_1_8' : 'JVM_$targetDigits';

        // Remove kotlinOptions block inside android { ... }
        updated = updated.replaceRange(
          kotlinOptionsMatch.start,
          kotlinOptionsMatch.end,
          '',
        );

        // Append top-level kotlin { compilerOptions { ... } } (if not already present)
        if (!RegExp(r'\bcompilerOptions\s*\{').hasMatch(updated)) {
          final compilerBlock = isKotlinDsl
              ? '\nkotlin {\n    compilerOptions {\n        jvmTarget.set(JvmTarget.$jvmEnum)\n    }\n}\n'
              : '\nkotlin {\n    compilerOptions {\n        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.$jvmEnum\n    }\n}\n';

          if (isKotlinDsl &&
              !updated.contains(
                'import org.jetbrains.kotlin.gradle.dsl.JvmTarget',
              )) {
            updated =
                'import org.jetbrains.kotlin.gradle.dsl.JvmTarget\n$updated';
          }

          final flutterBlockIdx = updated.indexOf(RegExp(r'^\s*flutter\s*\{', multiLine: true));
          if (flutterBlockIdx >= 0) {
            updated =
                '${updated.substring(0, flutterBlockIdx)}${compilerBlock.trimLeft()}\n${updated.substring(flutterBlockIdx)}';
          } else {
            updated = '${updated.trimRight()}\n$compilerBlock';
          }
          reasons.add(
            'Chuyển kotlinOptions sang kotlin.compilerOptions (giữ nguyên JVM $targetDigits)',
          );
        }
      } else {
        reviews.add(
          MigrationReviewItem(
            relativePath: relativePath,
            line: _lineNumberAt(normalized, kotlinOptionsMatch.start),
            category: MigrationReviewCategory.gradleUncertainConfig,
            severity: MigrationIssueSeverity.warning,
            reason:
                'Khối kotlinOptions chứa nhiều tuỳ chọn tùy biến; Kotlin ${profile.kgpVersion} yêu cầu chuyển sang kotlin.compilerOptions.',
            suggestion:
                'Chuyển thủ công toàn bộ tuỳ chọn trong kotlinOptions sang khối kotlin { compilerOptions { ... } } và giữ nguyên JVM target.',
          ),
        );
      }
    }

    // Check jvmToolchain(X) hard mismatch if explicitly pinned to unsupported <17.
    final jvmToolchainMatch = RegExp(
      r'\bjvmToolchain\s*\(\s*(\d+)\s*\)',
    ).firstMatch(uncommented);
    if (jvmToolchainMatch != null) {
      final pinned = int.tryParse(jvmToolchainMatch.group(1)!);
      if (pinned != null && pinned != profile.jdkMajor) {
        reviews.add(
          MigrationReviewItem(
            relativePath: relativePath,
            line: _lineNumberAt(uncommented, jvmToolchainMatch.start),
            category: MigrationReviewCategory.gradleUncertainConfig,
            severity: MigrationIssueSeverity.warning,
            reason:
                'Module khai báo jvmToolchain($pinned) khác với JDK ${profile.jdkMajor} trong profile.',
            suggestion:
                'Kiểm tra xem module có cố ý ghim toolchain JDK $pinned hay không.',
          ),
        );
      }
    }

    final proposed = _restoreLineEndings(updated, rawContent);
    final change = proposed == rawContent
        ? null
        : MigrationFileChange(
            relativePath: relativePath,
            ruleGroup: MigrationRuleGroupId.gradleAndroid,
            packageRoot: packageRoot,
            existedBefore: true,
            originalContent: rawContent,
            proposedContent: proposed,
            summaryReasons: reasons,
          );

    return (
      compileSdk: compileSdk,
      compileSdkUsesFlutterDefault: compileSdkUsesFlutter,
      minSdk: minSdk,
      targetSdk: targetSdk,
      jvmTarget: jvmTarget,
      requiresNdk: requiresNdk,
      usesExternalKotlin: usesExternalKotlin,
      change: change,
      reviewItems: reviews,
      conflicts: conflicts,
    );
  }

  ({
    MigrationFileChange? change,
    List<MigrationConflict> conflicts,
  })
  _scanGradleProperties({
    required String relativePath,
    required bool existedBefore,
    required String rawContent,
    required MigrationProfile profile,
    required bool needsLegacyCompatFlags,
  }) {
    final normalized = rawContent.replaceAll('\r\n', '\n');
    final conflicts = <MigrationConflict>[];
    final lines = normalized.split('\n');

    // Check org.gradle.java.home hard override conflict.
    for (var i = 0; i < lines.length; i++) {
      final trimmed = lines[i].trim();
      if (trimmed.isEmpty || trimmed.startsWith('#') || trimmed.startsWith('!')) {
        continue;
      }
      final javaHomeMatch = RegExp(
        r'^org\.gradle\.java\.home\s*[=:]\s*(.+)$',
      ).firstMatch(trimmed);
      if (javaHomeMatch != null) {
        final configuredHome = javaHomeMatch.group(1)!.trim();
        final mentionsProfileJdk =
            configuredHome.contains('temurin-${profile.jdkMajor}') ||
            configuredHome.contains('jdk-${profile.jdkMajor}') ||
            configuredHome.contains('openjdk@${profile.jdkMajor}') ||
            configuredHome.contains('java-${profile.jdkMajor}');
        if (!mentionsProfileJdk) {
          conflicts.add(
            MigrationConflict(
              relativePath: relativePath,
              line: i + 1,
              settingName: 'org.gradle.java.home',
              foundValue: configuredHome,
              expectedValue: 'JDK ${profile.jdkMajor} (AMC managed)',
              reason:
                  'android/gradle.properties đang buộc org.gradle.java.home trỏ sang JDK khác; bước build của project này sẽ dừng để tránh build sai JDK.',
            ),
          );
        }
      }
    }

    if (!needsLegacyCompatFlags) {
      return (change: null, conflicts: conflicts);
    }

    final hasNewDsl = RegExp(
      r'^\s*android\.newDsl(?=[ \t=:])',
      multiLine: true,
    ).hasMatch(normalized);
    final hasBuiltInKotlin = RegExp(
      r'^\s*android\.builtInKotlin(?=[ \t=:])',
      multiLine: true,
    ).hasMatch(normalized);

    if (hasNewDsl && hasBuiltInKotlin) {
      return (change: null, conflicts: conflicts);
    }

    final additions = <String>[];
    final reasons = <String>[];
    if (!hasNewDsl) {
      additions.add('android.newDsl=false');
      reasons.add('Thêm android.newDsl=false cho tương thích AGP ${profile.agpVersion}');
    }
    if (!hasBuiltInKotlin) {
      additions.add('android.builtInKotlin=false');
      reasons.add(
        'Thêm android.builtInKotlin=false cho plugin Kotlin ngoài trên AGP ${profile.agpVersion}',
      );
    }

    final buf = StringBuffer(normalized);
    if (normalized.isNotEmpty && !normalized.endsWith('\n')) {
      buf.writeln();
    }
    buf.writeln('# Compatibility flags for AGP ${profile.agpVersion} & Flutter plugins');
    for (final flag in additions) {
      buf.writeln(flag);
    }

    final proposed = _restoreLineEndings(buf.toString(), rawContent);
    return (
      change: MigrationFileChange(
        relativePath: relativePath,
        ruleGroup: MigrationRuleGroupId.gradleAndroid,
        packageRoot: '.',
        existedBefore: existedBefore,
        originalContent: rawContent,
        proposedContent: proposed,
        summaryReasons: reasons,
      ),
      conflicts: conflicts,
    );
  }

  List<MigrationConflict> _scanProjectSdkJdkConflicts({
    required String projectPath,
    required MigrationProfile profile,
  }) {
    final conflicts = <MigrationConflict>[];

    // 1. android/gradle/gradle-daemon-jvm.properties (Gradle 9 JVM daemon pin)
    final daemonJvmRel = 'android/gradle/gradle-daemon-jvm.properties';
    final daemonJvmFile = _projectFile(projectPath, daemonJvmRel);
    if (daemonJvmFile.existsSync()) {
      final lines = daemonJvmFile.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final match = RegExp(
          r'^\s*toolchainVersion\s*[=:]\s*(\d+)',
        ).firstMatch(lines[i]);
        if (match != null) {
          final ver = int.tryParse(match.group(1)!);
          if (ver != null && ver != profile.jdkMajor) {
            conflicts.add(
              MigrationConflict(
                relativePath: daemonJvmRel,
                line: i + 1,
                settingName: 'toolchainVersion',
                foundValue: '$ver',
                expectedValue: '${profile.jdkMajor}',
                reason:
                    'gradle-daemon-jvm.properties buộc Gradle daemon dùng JDK $ver thay vì JDK ${profile.jdkMajor}.',
              ),
            );
          }
        }
      }
    }

    // 2. .fvmrc or .fvm/fvm_config.json
    for (final rel in const ['.fvmrc', '.fvm/fvm_config.json']) {
      final file = _projectFile(projectPath, rel);
      if (!file.existsSync()) continue;
      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is Map) {
          final pinned =
              (decoded['flutter'] ?? decoded['flutterSdkVersion'])
                  ?.toString()
                  .trim() ??
              '';
          if (pinned.isNotEmpty &&
              pinned != profile.flutterVersion &&
              pinned != profile.flutterChannel) {
            conflicts.add(
              MigrationConflict(
                relativePath: rel,
                settingName: 'flutter',
                foundValue: pinned,
                expectedValue: profile.flutterVersion,
                reason:
                    'Project đang ghim FVM Flutter "$pinned", xung đột với profile Flutter ${profile.flutterVersion}.',
              ),
            );
          }
        }
      } catch (_) {
        // Ignore malformed FVM file.
      }
    }

    // 3. .flutter-version
    final fvFile = _projectFile(projectPath, '.flutter-version');
    if (fvFile.existsSync()) {
      final pinned = fvFile.readAsStringSync().trim();
      if (pinned.isNotEmpty && pinned != profile.flutterVersion) {
        conflicts.add(
          MigrationConflict(
            relativePath: '.flutter-version',
            settingName: '.flutter-version',
            foundValue: pinned,
            expectedValue: profile.flutterVersion,
            reason:
                '.flutter-version đang ghim "$pinned", xung đột với Flutter ${profile.flutterVersion}.',
          ),
        );
      }
    }

    return conflicts;
  }

  /// Finds internal sub-packages / plugins inside [projectPath] that own their
  /// own Android Gradle build (`android/build.gradle` or `android/build.gradle.kts`).
  List<String> _discoverInternalAndroidPlugins(String projectPath) {
    final found = <String>{};

    void checkCandidate(String relPosix) {
      final norm = p.posix.normalize(relPosix);
      if (norm.isEmpty || norm == '.' || norm.startsWith('..')) return;
      final dir = Directory(p.joinAll([projectPath, ...norm.split('/')]));
      if (!dir.existsSync()) return;
      final hasGradle =
          File(p.join(dir.path, 'android', 'build.gradle')).existsSync() ||
          File(p.join(dir.path, 'android', 'build.gradle.kts')).existsSync();
      if (hasGradle) found.add(norm);
    }

    // Check conventional directories: packages/* and plugins/*
    for (final parentName in const ['packages', 'plugins']) {
      final parentDir = Directory(p.join(projectPath, parentName));
      if (!parentDir.existsSync()) continue;
      for (final child in parentDir.listSync().whereType<Directory>()) {
        checkCandidate('$parentName/${p.basename(child.path)}');
      }
    }

    // Also inspect pubspec.yaml for `path:` dependencies located inside the project.
    final pubspecFile = File(p.join(projectPath, 'pubspec.yaml'));
    if (pubspecFile.existsSync()) {
      try {
        final doc = loadYaml(pubspecFile.readAsStringSync());
        if (doc is YamlMap) {
          for (final section in const [
            'dependencies',
            'dev_dependencies',
            'dependency_overrides',
          ]) {
            final map = doc[section];
            if (map is! YamlMap) continue;
            for (final value in map.values) {
              if (value is YamlMap && value['path'] is String) {
                final rel = (value['path'] as String).replaceAll(r'\', '/');
                checkCandidate(rel);
              }
            }
          }
        }
      } catch (_) {
        // Malformed pubspec is handled separately.
      }
    }

    return found.toList()..sort();
  }

  File _projectFile(String projectPath, String relPosix) =>
      File(p.joinAll([projectPath, ...relPosix.split('/')]));

  String? _firstExistingRelative(String projectPath, List<String> candidates) {
    for (final rel in candidates) {
      if (_projectFile(projectPath, rel).existsSync()) return rel;
    }
    return null;
  }

  static String _restoreLineEndings(String normalized, String original) =>
      original.contains('\r\n')
          ? normalized.replaceAll('\n', '\r\n')
          : normalized;

  static String _stripInlineLineComment(String line) {
    var inSingle = false;
    var inDouble = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == "'" && !inDouble && (i == 0 || line[i - 1] != r'\')) {
        inSingle = !inSingle;
      } else if (ch == '"' && !inSingle && (i == 0 || line[i - 1] != r'\')) {
        inDouble = !inDouble;
      } else if (!inSingle &&
          !inDouble &&
          ch == '/' &&
          i + 1 < line.length &&
          line[i + 1] == '/') {
        return line.substring(0, i);
      }
    }
    return line;
  }

  static String _stripCommentsPreservingLines(String input) {
    final buf = StringBuffer();
    var i = 0;
    var inBlock = false;
    var inLine = false;
    var inSingle = false;
    var inDouble = false;

    while (i < input.length) {
      final ch = input[i];
      final next = i + 1 < input.length ? input[i + 1] : '';
      if (inLine) {
        if (ch == '\n') {
          inLine = false;
          buf.write('\n');
        }
        i++;
        continue;
      }
      if (inBlock) {
        if (ch == '*' && next == '/') {
          inBlock = false;
          i += 2;
        } else {
          if (ch == '\n') buf.write('\n');
          i++;
        }
        continue;
      }
      if (!inSingle && !inDouble && ch == '/' && next == '/') {
        inLine = true;
        i += 2;
        continue;
      }
      if (!inSingle && !inDouble && ch == '/' && next == '*') {
        inBlock = true;
        i += 2;
        continue;
      }
      if (ch == "'" && !inDouble && (i == 0 || input[i - 1] != r'\')) {
        inSingle = !inSingle;
      } else if (ch == '"' && !inSingle && (i == 0 || input[i - 1] != r'\')) {
        inDouble = !inDouble;
      }
      buf.write(ch);
      i++;
    }
    return buf.toString();
  }

  static int _lineNumberAt(String text, int offset) {
    var line = 1;
    for (var i = 0; i < offset && i < text.length; i++) {
      if (text.codeUnitAt(i) == 10) line++;
    }
    return line;
  }

  static String? _extractJvmDigits(String line) {
    final versionEnum = RegExp(r'JavaVersion\.VERSION_(\d+)').firstMatch(line);
    if (versionEnum != null) return versionEnum.group(1);
    final quoted = RegExp(r'''['"](?:1\.)?(\d+)['"]''').firstMatch(line);
    if (quoted != null) return quoted.group(1);
    final bare = RegExp(r'=\s*(?:1\.)?(\d+)\b').firstMatch(line);
    return bare?.group(1);
  }
}
