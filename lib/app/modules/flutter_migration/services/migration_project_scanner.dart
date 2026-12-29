import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/migration_models.dart';
import '../models/migration_profile.dart';
import 'dart_material_cupertino_scanner.dart';
import 'gradle_android_migration_scanner.dart';
import 'pubspec_migration_scanner.dart';

/// Orchestrates Gradle/Android, pubspec.yaml, and Dart Material/Cupertino/l10n
/// scanning for a Flutter Android project and composes non-overlapping atomic
/// file changes when rule groups are toggled individually.
class MigrationProjectScanner {
  const MigrationProjectScanner({
    this.gradleScanner = const GradleAndroidMigrationScanner(),
    this.pubspecScanner = const PubspecMigrationScanner(),
    this.dartScanner = const DartMaterialCupertinoScanner(),
  });

  final GradleAndroidMigrationScanner gradleScanner;
  final PubspecMigrationScanner pubspecScanner;
  final DartMaterialCupertinoScanner dartScanner;

  Future<MigrationProjectInspection> scanProject({
    required String projectPath,
    required MigrationProfile profile,
    String? projectName,
    DateTime? now,
  }) async {
    final normalizedPath = p.normalize(projectPath);
    final resolvedName =
        (projectName != null && projectName.trim().isNotEmpty)
            ? projectName.trim()
            : p.basename(normalizedPath);

    final gradleResult = await gradleScanner.scan(
      projectPath: normalizedPath,
      profile: profile,
    );

    final rootPubspec = pubspecScanner.inspect(
      projectPath: normalizedPath,
      packageRoot: '.',
    );

    final patchGroups = <MigrationPatchGroup>[];
    final reviewItems = <MigrationReviewItem>[...gradleResult.reviewItems];

    // Group 1: Gradle / Android / Internal Plugins
    if (profile.ruleGroups.contains(MigrationRuleGroupId.gradleAndroid) &&
        gradleResult.fileChanges.isNotEmpty) {
      patchGroups.add(
        MigrationPatchGroup(
          id: 'gradle_android',
          ruleGroup: MigrationRuleGroupId.gradleAndroid,
          packageRoot: '.',
          title: 'Gradle, AGP, Kotlin & plugin nội bộ',
          description:
              'Gradle ${profile.gradleVersion}, AGP ${profile.agpVersion}, '
              'KGP ${profile.kgpVersion} (giữ minSdk, targetSdk và JVM target đã xác nhận).',
          changes: gradleResult.fileChanges,
        ),
      );
    }

    // Group 2: pubspec.yaml SDK/Flutter constraints (root + internal packages)
    final allPackageRoots = <String>{
      '.',
      for (final plugin in gradleResult.internalPlugins) plugin.relativePath,
      ..._discoverInternalDartPackages(normalizedPath),
    }.toList()
      ..sort((a, b) => a == '.' ? -1 : b == '.' ? 1 : a.compareTo(b));

    final pubspecInfosByRoot = <String, PubspecInspectionInfo>{};
    for (final pkgRoot in allPackageRoots) {
      final info = pubspecScanner.inspect(
        projectPath: normalizedPath,
        packageRoot: pkgRoot,
      );
      if (info != null) pubspecInfosByRoot[pkgRoot] = info;
    }

    if (profile.ruleGroups.contains(MigrationRuleGroupId.pubspecConstraints)) {
      final constraintChanges = <MigrationFileChange>[];
      for (final info in pubspecInfosByRoot.values) {
        final composed = pubspecScanner.composeUpdatedContent(
          info: info,
          profile: profile,
          updateEnvironmentConstraints: true,
          addMaterialUi: false,
          addCupertinoUi: false,
        );
        if (composed.content != info.rawContent) {
          constraintChanges.add(
            MigrationFileChange(
              relativePath: info.relativePath,
              ruleGroup: MigrationRuleGroupId.pubspecConstraints,
              packageRoot: info.packageRoot,
              existedBefore: true,
              originalContent: info.rawContent,
              proposedContent: composed.content,
              summaryReasons: composed.reasons,
            ),
          );
        }
      }
      if (constraintChanges.isNotEmpty) {
        patchGroups.add(
          MigrationPatchGroup(
            id: 'pubspec_constraints',
            ruleGroup: MigrationRuleGroupId.pubspecConstraints,
            packageRoot: '.',
            title: 'Ràng buộc SDK trong pubspec.yaml',
            description:
                'Cập nhật environment.sdk (${profile.pubspecSdkConstraint}) và environment.flutter khi cũ hơn profile.',
            changes: constraintChanges,
          ),
        );
      }
    }

    // Group 3 (per package): Atomic Material / Cupertino imports + exports + direct dependency + localization
    var hasMaterialImports = false;
    var hasCupertinoImports = false;

    if (profile.ruleGroups.contains(
      MigrationRuleGroupId.dartMaterialCupertinoL10n,
    )) {
      for (final info in pubspecInfosByRoot.values) {
        final dartScan = await dartScanner.scanPackage(
          projectPath: normalizedPath,
          pubspecInfo: info,
          profile: profile,
        );
        if (dartScan.usesMaterial) hasMaterialImports = true;
        if (dartScan.usesCupertino) hasCupertinoImports = true;
        reviewItems.addAll(dartScan.reviewItems);

        final needsMaterialDep =
            dartScan.usesMaterial && !info.hasMaterialUiDependency;
        final needsCupertinoDep =
            dartScan.usesCupertino && !info.hasCupertinoUiDependency;

        final groupChanges = <MigrationFileChange>[];
        if (needsMaterialDep || needsCupertinoDep) {
          final depComposed = pubspecScanner.composeUpdatedContent(
            info: info,
            profile: profile,
            updateEnvironmentConstraints: false,
            addMaterialUi: needsMaterialDep,
            addCupertinoUi: needsCupertinoDep,
          );
          if (depComposed.content != info.rawContent) {
            groupChanges.add(
              MigrationFileChange(
                relativePath: info.relativePath,
                ruleGroup: MigrationRuleGroupId.dartMaterialCupertinoL10n,
                packageRoot: info.packageRoot,
                existedBefore: true,
                originalContent: info.rawContent,
                proposedContent: depComposed.content,
                summaryReasons: depComposed.reasons,
              ),
            );
          }
        }
        groupChanges.addAll(dartScan.fileChanges);

        if (groupChanges.isNotEmpty) {
          final pkgLabel = info.packageRoot == '.'
              ? (info.packageName.isNotEmpty ? info.packageName : resolvedName)
              : info.packageRoot;
          final hasThirdPartyRisk = dartScan.reviewItems.any(
            (r) =>
                r.category == MigrationReviewCategory.thirdPartyLegacyMaterial,
          );
          patchGroups.add(
            MigrationPatchGroup(
              id: 'dart_material_cupertino:${info.packageRoot}',
              ruleGroup: MigrationRuleGroupId.dartMaterialCupertinoL10n,
              packageRoot: info.packageRoot,
              title: 'Material / Cupertino & Localization ($pkgLabel)',
              description: hasThirdPartyRisk
                  ? 'Đồng bộ import/export, dependency trực tiếp và localization (có dependency bên thứ ba dùng Material cũ — xem tab Cần xem xét).'
                  : 'Đồng bộ import/export, dependency trực tiếp và localization trong cùng package.',
              changes: groupChanges,
            ),
          );
        }
      }
    }

    return MigrationProjectInspection(
      projectPath: normalizedPath,
      projectName: resolvedName,
      profileId: profile.id,
      scannedAt: now ?? DateTime.now(),
      packageName: rootPubspec?.packageName ?? '',
      currentGradleVersion: gradleResult.currentGradleVersion,
      currentAgpVersion: gradleResult.currentAgpVersion,
      currentKgpVersion: gradleResult.currentKgpVersion,
      currentSdkConstraint: rootPubspec?.currentSdkConstraint,
      currentFlutterConstraint: rootPubspec?.currentFlutterConstraint,
      appCompileSdk: gradleResult.appCompileSdk,
      appCompileSdkUsesFlutterDefault:
          gradleResult.appCompileSdkUsesFlutterDefault,
      appMinSdk: gradleResult.appMinSdk,
      appTargetSdk: gradleResult.appTargetSdk,
      appJvmTarget: gradleResult.appJvmTarget,
      requiresNdk: gradleResult.requiresNdk,
      usesGenL10n: rootPubspec?.usesGenL10n ?? false,
      hasMaterialImports: hasMaterialImports,
      hasCupertinoImports: hasCupertinoImports,
      compileSdkRequirements: gradleResult.compileSdkRequirements,
      internalPlugins: gradleResult.internalPlugins,
      patchGroups: patchGroups,
      reviewItems: reviewItems,
      conflicts: gradleResult.conflicts,
    );
  }

  /// Resolves the final deduplicated list of [MigrationFileChange]s for the
  /// user's [enabledGroupIds], cleanly merging `pubspec.yaml` when both
  /// `pubspec_constraints` and `dart_material_cupertino:<root>` are enabled.
  List<MigrationFileChange> composeEffectiveChanges({
    required MigrationProjectInspection inspection,
    required MigrationProfile profile,
    required Set<String> enabledGroupIds,
  }) {
    final enabledGroups = inspection.patchGroups
        .where((g) => enabledGroupIds.contains(g.id))
        .toList(growable: false);

    final byPath = <String, List<MigrationFileChange>>{};
    for (final group in enabledGroups) {
      for (final change in group.changes) {
        byPath.putIfAbsent(change.relativePath, () => []).add(change);
      }
    }

    final merged = <MigrationFileChange>[];
    for (final entry in byPath.entries) {
      final path = entry.key;
      final list = entry.value;
      if (list.length == 1) {
        merged.add(list.single);
        continue;
      }

      // Multiple groups touched the same pubspec.yaml (e.g. environment + material_ui/cupertino_ui).
      // Always compose from the SCANNED originalContent so external edits on
      // disk are still caught by the pre-write staleness check!
      if (p.posix.basename(path) == 'pubspec.yaml') {
        final pkgRoot = list.first.packageRoot;
        final info = pubspecScanner.inspectRawContent(
          relativePath: path,
          packageRoot: pkgRoot,
          rawContent: list.first.originalContent,
        );
        final wantsEnv = list.any(
          (c) => c.ruleGroup == MigrationRuleGroupId.pubspecConstraints,
        );
        final wantsMat = list.any(
          (c) => c.proposedContent.contains('material_ui:'),
        );
        final wantsCup = list.any(
          (c) => c.proposedContent.contains('cupertino_ui:'),
        );
        final composed = pubspecScanner.composeUpdatedContent(
          info: info,
          profile: profile,
          updateEnvironmentConstraints: wantsEnv,
          addMaterialUi: wantsMat,
          addCupertinoUi: wantsCup,
        );
        merged.add(
          MigrationFileChange(
            relativePath: path,
            ruleGroup: MigrationRuleGroupId.pubspecConstraints,
            packageRoot: pkgRoot,
            existedBefore: true,
            originalContent: list.first.originalContent,
            proposedContent: composed.content,
            originalSha256: list.first.originalSha256,
            summaryReasons: composed.reasons,
          ),
        );
        continue;
      }

      // Fallback: last writer wins while keeping the scanned originalSha256.
      merged.add(list.last);
    }

    merged.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    return merged;
  }

  List<String> _discoverInternalDartPackages(String projectPath) {
    final result = <String>[];
    for (final parentName in const ['packages', 'plugins']) {
      final parentDir = Directory(p.join(projectPath, parentName));
      if (!parentDir.existsSync()) continue;
      for (final child in parentDir.listSync().whereType<Directory>()) {
        if (File(p.join(child.path, 'pubspec.yaml')).existsSync()) {
          result.add('$parentName/${p.basename(child.path)}');
        }
      }
    }
    return result;
  }
}
