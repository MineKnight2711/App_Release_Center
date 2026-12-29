import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../models/migration_models.dart';
import '../models/migration_profile.dart';
import 'pubspec_migration_scanner.dart';

class DartPackageMigrationScanResult {
  const DartPackageMigrationScanResult({
    required this.packageRoot,
    required this.usesMaterial,
    required this.usesCupertino,
    required this.fileChanges,
    required this.reviewItems,
    required this.legacyThirdPartyDependencies,
  });

  final String packageRoot;
  final bool usesMaterial;
  final bool usesCupertino;
  final List<MigrationFileChange> fileChanges;
  final List<MigrationReviewItem> reviewItems;
  final Set<String> legacyThirdPartyDependencies;
}

/// Scans Dart source files in a Flutter package for Flutter 3.50.3 Material &
/// Cupertino decoupling:
/// - Migrates `import`/`export` `package:flutter/material.dart` -> `package:material_ui/material_ui.dart`
/// - Migrates `import`/`export` `package:flutter/cupertino.dart` -> `package:cupertino_ui/cupertino_ui.dart`
/// - Synchronizes `package:flutter_localizations/flutter_localizations.dart`
///   (preserving `GlobalWidgetsLocalizations`, all locales, and custom app delegate order)
/// - Skips `gen-l10n` generated files (marked for regeneration via `flutter gen-l10n`)
/// - Flags mixed legacy/new Material or Cupertino usage and third-party
///   dependencies that still rely on legacy `package:flutter/material.dart` / `cupertino.dart`.
class DartMaterialCupertinoScanner {
  const DartMaterialCupertinoScanner();

  Future<DartPackageMigrationScanResult> scanPackage({
    required String projectPath,
    required PubspecInspectionInfo pubspecInfo,
    required MigrationProfile profile,
  }) async {
    final packageRoot = pubspecInfo.packageRoot;
    final packageDir = packageRoot == '.'
        ? projectPath
        : p.joinAll([projectPath, ...packageRoot.split('/')]);

    final generatedL10nPrefix = _detectGeneratedL10nPrefix(
      projectPath: projectPath,
      packageRoot: packageRoot,
    );

    // Detect third-party direct dependencies that still import legacy flutter/material or cupertino.
    final legacyThirdPartyDeps = _detectLegacyMaterialDependencies(
      projectPath: projectPath,
      directDependencies: pubspecInfo.directDependencies,
    );

    final dartFiles = _collectDartFiles(
      projectPath: projectPath,
      packageDir: packageDir,
      packageRoot: packageRoot,
      generatedL10nPrefix: generatedL10nPrefix,
    );

    final changes = <MigrationFileChange>[];
    final reviews = <MigrationReviewItem>[];
    var usesMaterial = false;
    var usesCupertino = false;

    // Pass 1: Find barrel files inside this package that re-export Material or Cupertino
    // (e.g. `lib/shared/ui.dart` with `export 'package:flutter/material.dart';`),
    // so importers of those barrels do not receive redundant `material_ui` imports.
    final materialBarrelRelPaths = <String>{};
    final cupertinoBarrelRelPaths = <String>{};
    final exportMaterialRe = RegExp(
      r'''^\s*export\s+['"]package:(?:flutter/material\.dart|material_ui/material_ui\.dart)['"]''',
      multiLine: true,
    );
    final exportCupertinoRe = RegExp(
      r'''^\s*export\s+['"]package:(?:flutter/cupertino\.dart|cupertino_ui/cupertino_ui\.dart)['"]''',
      multiLine: true,
    );
    for (final relPosix in dartFiles) {
      final raw = File(p.joinAll([projectPath, ...relPosix.split('/')]))
          .readAsStringSync();
      final code = _stripDartComments(raw);
      if (exportMaterialRe.hasMatch(code)) {
        materialBarrelRelPaths.add(relPosix);
      }
      if (exportCupertinoRe.hasMatch(code)) {
        cupertinoBarrelRelPaths.add(relPosix);
      }
    }

    for (final relPosix in dartFiles) {
      final file = File(p.joinAll([projectPath, ...relPosix.split('/')]));
      final raw = file.readAsStringSync();
      final outcome = _scanSingleDartFile(
        relativePath: relPosix,
        packageRoot: packageRoot,
        packageName: pubspecInfo.packageName,
        rawContent: raw,
        legacyThirdPartyDeps: legacyThirdPartyDeps,
        materialBarrelRelPaths: materialBarrelRelPaths,
        cupertinoBarrelRelPaths: cupertinoBarrelRelPaths,
      );
      if (outcome.usesMaterial) usesMaterial = true;
      if (outcome.usesCupertino) usesCupertino = true;
      if (outcome.change != null) changes.add(outcome.change!);
      reviews.addAll(outcome.reviewItems);
    }

    return DartPackageMigrationScanResult(
      packageRoot: packageRoot,
      usesMaterial: usesMaterial,
      usesCupertino: usesCupertino,
      fileChanges: changes,
      reviewItems: reviews,
      legacyThirdPartyDependencies: legacyThirdPartyDeps,
    );
  }

  ({
    bool usesMaterial,
    bool usesCupertino,
    MigrationFileChange? change,
    List<MigrationReviewItem> reviewItems,
  })
  _scanSingleDartFile({
    required String relativePath,
    required String packageRoot,
    required String packageName,
    required String rawContent,
    required Set<String> legacyThirdPartyDeps,
    required Set<String> materialBarrelRelPaths,
    required Set<String> cupertinoBarrelRelPaths,
  }) {
    final normalized = rawContent.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    final reviews = <MigrationReviewItem>[];
    final reasons = <String>[];

    // Match single-line import/export directives (ignoring commented lines).
    final directiveRe = RegExp(
      r'''^(\s*(?:import|export)\s+)(['"])([^'"]+)\2(.*)$''',
    );

    var hasLegacyMaterialDirective = false;
    var hasNewMaterialDirective = false;
    var hasLegacyCupertinoDirective = false;
    var hasNewCupertinoDirective = false;
    var hasFlutterLocalizationsImport = false;
    int? legacyMaterialLine;
    int? newMaterialLine;
    int? legacyCupertinoLine;
    int? newCupertinoLine;
    final flutterL10nLineIndices = <int>[];
    final importedLegacyThirdParty = <({String pkg, int line})>[];

    var inBlockComment = false;
    for (var i = 0; i < lines.length; i++) {
      final rawLine = lines[i];
      final trimmed = rawLine.trimLeft();
      if (inBlockComment) {
        if (trimmed.contains('*/')) inBlockComment = false;
        continue;
      }
      if (trimmed.startsWith('/*')) {
        if (!trimmed.contains('*/')) inBlockComment = true;
        continue;
      }
      if (trimmed.startsWith('//')) continue;

      final m = directiveRe.firstMatch(rawLine);
      if (m == null) continue;
      final uri = m.group(3)!;

      if (uri == 'package:flutter/material.dart') {
        hasLegacyMaterialDirective = true;
        legacyMaterialLine ??= i + 1;
      } else if (uri == 'package:material_ui/material_ui.dart') {
        hasNewMaterialDirective = true;
        newMaterialLine ??= i + 1;
      } else if (uri == 'package:flutter/cupertino.dart') {
        hasLegacyCupertinoDirective = true;
        legacyCupertinoLine ??= i + 1;
      } else if (uri == 'package:cupertino_ui/cupertino_ui.dart') {
        hasNewCupertinoDirective = true;
        newCupertinoLine ??= i + 1;
      } else if (uri == 'package:flutter_localizations/flutter_localizations.dart') {
        if (m.group(1)!.trimLeft().startsWith('import')) {
          hasFlutterLocalizationsImport = true;
          flutterL10nLineIndices.add(i);
        }
      } else if (uri.startsWith('package:flutter/src/material/') ||
          uri.startsWith('package:flutter/src/cupertino/')) {
        reviews.add(
          MigrationReviewItem(
            relativePath: relativePath,
            line: i + 1,
            category: MigrationReviewCategory.mixedMaterialOrCupertino,
            severity: MigrationIssueSeverity.warning,
            symbol: uri,
            reason:
                'Import nội bộ "$uri" từ Flutter SDK cũ; không tự động đổi vì có thể không tương đương trong material_ui/cupertino_ui.',
            suggestion:
                'Chuyển sang API công khai của package:material_ui/material_ui.dart hoặc package:cupertino_ui/cupertino_ui.dart.',
          ),
        );
      } else if (uri.startsWith('package:')) {
        final pkgName = uri.substring('package:'.length).split('/').first;
        if (legacyThirdPartyDeps.contains(pkgName)) {
          importedLegacyThirdParty.add((pkg: pkgName, line: i + 1));
        }
      }
    }

    // Check mixed old + new Material or Cupertino in the same file.
    if (hasLegacyMaterialDirective && hasNewMaterialDirective) {
      reviews.add(
        MigrationReviewItem(
          relativePath: relativePath,
          line: legacyMaterialLine ?? newMaterialLine,
          category: MigrationReviewCategory.mixedMaterialOrCupertino,
          severity: MigrationIssueSeverity.warning,
          reason:
              'File đang trộn cả package:flutter/material.dart (dòng $legacyMaterialLine) '
              'và package:material_ui/material_ui.dart (dòng $newMaterialLine). Hai thư viện có kiểu khác nhau và dễ gây lỗi type/runtime.',
          suggestion:
              'Thống nhất một thư viện Material hoặc dùng prefix tách biệt rõ ràng nơi cần tương thích dependency cũ.',
        ),
      );
      return (
        usesMaterial: true,
        usesCupertino: hasLegacyCupertinoDirective || hasNewCupertinoDirective,
        change: null,
        reviewItems: reviews,
      );
    }

    if (hasLegacyCupertinoDirective && hasNewCupertinoDirective) {
      reviews.add(
        MigrationReviewItem(
          relativePath: relativePath,
          line: legacyCupertinoLine ?? newCupertinoLine,
          category: MigrationReviewCategory.mixedMaterialOrCupertino,
          severity: MigrationIssueSeverity.warning,
          reason:
              'File đang trộn cả package:flutter/cupertino.dart (dòng $legacyCupertinoLine) '
              'và package:cupertino_ui/cupertino_ui.dart (dòng $newCupertinoLine).',
          suggestion: 'Thống nhất dùng một thư viện Cupertino trong file này.',
        ),
      );
      return (
        usesMaterial: hasLegacyMaterialDirective || hasNewMaterialDirective,
        usesCupertino: true,
        change: null,
        reviewItems: reviews,
      );
    }

    final codeWithoutComments = _stripDartComments(normalized);
    final usesGlobalMaterialL10n = RegExp(
      r'\b(?:GlobalMaterialLocalizations|kMaterialSupportedLanguages|getMaterialTranslation|MaterialLocalization[A-Z]\w*)\b',
    ).hasMatch(codeWithoutComments);
    final usesGlobalCupertinoL10n = RegExp(
      r'\b(?:GlobalCupertinoLocalizations|kCupertinoSupportedLanguages|getCupertinoTranslation|CupertinoLocalization[A-Z]\w*)\b',
    ).hasMatch(codeWithoutComments);
    final usesGlobalWidgetsL10n = RegExp(
      r'\b(?:GlobalWidgetsLocalizations|WidgetsLocalization[A-Z]\w*)\b',
    ).hasMatch(codeWithoutComments);

    final willUseMaterialUi =
        hasLegacyMaterialDirective ||
        hasNewMaterialDirective ||
        (hasFlutterLocalizationsImport && usesGlobalMaterialL10n);
    final willUseCupertinoUi =
        hasLegacyCupertinoDirective ||
        hasNewCupertinoDirective ||
        (hasFlutterLocalizationsImport && usesGlobalCupertinoL10n);

    // Flag third-party dependencies still using legacy Material/Cupertino when this
    // file also uses Material/Cupertino widgets/types.
    if ((willUseMaterialUi || willUseCupertinoUi) &&
        importedLegacyThirdParty.isNotEmpty) {
      for (final hit in importedLegacyThirdParty) {
        reviews.add(
          MigrationReviewItem(
            relativePath: relativePath,
            line: hit.line,
            category: MigrationReviewCategory.thirdPartyLegacyMaterial,
            severity: MigrationIssueSeverity.warning,
            dependencyName: hit.pkg,
            reason:
                'Dependency bên thứ ba "${hit.pkg}" vẫn đang import package:flutter/material.dart (hoặc cupertino.dart) cũ. Khi chuyển file này sang material_ui/cupertino_ui có thể phát sinh lệch kiểu ThemeData/Material/Localizations.',
            suggestion:
                'Kiểm tra lại bằng flutter analyze + widget test sau khi áp dụng, nâng cấp "${hit.pkg}", hoặc tạm bỏ chọn nhóm material_ui cho project này.',
          ),
        );
      }
    }

    // Apply deterministic rewrites line-by-line preserving quotes, combinators, comments.
    final updatedLines = List<String>.from(lines);
    var materialImportPresentAfter = hasNewMaterialDirective;
    var cupertinoImportPresentAfter = hasNewCupertinoDirective;
    var insertUiImportAfterIndex = -1;

    for (var i = 0; i < updatedLines.length; i++) {
      final line = updatedLines[i];
      if (line.trimLeft().startsWith('//')) continue;
      final m = directiveRe.firstMatch(line);
      if (m == null) continue;

      final prefix = m.group(1)!;
      final quote = m.group(2)!;
      final uri = m.group(3)!;
      final suffix = m.group(4)!;

      // Check if this import brings in a package barrel that already re-exports material_ui/cupertino_ui.
      if (prefix.trimLeft().startsWith('import') &&
          !RegExp(r'\b(?:as|show)\b').hasMatch(suffix)) {
        final resolvedTarget = _resolveLocalImportPath(
          fromRelativePath: relativePath,
          packageRoot: packageRoot,
          packageName: packageName,
          importUri: uri,
        );
        if (resolvedTarget != null) {
          if (materialBarrelRelPaths.contains(resolvedTarget)) {
            materialImportPresentAfter = true;
          }
          if (cupertinoBarrelRelPaths.contains(resolvedTarget)) {
            cupertinoImportPresentAfter = true;
          }
        }
      }

      if (uri == 'package:flutter/material.dart') {
        updatedLines[i] =
            '$prefix${quote}package:material_ui/material_ui.dart$quote$suffix';
        if (prefix.trimLeft().startsWith('import')) {
          materialImportPresentAfter = true;
        }
        reasons.add(
          prefix.trimLeft().startsWith('export')
              ? 'Chuyển export flutter/material.dart → material_ui'
              : 'Chuyển import flutter/material.dart → material_ui',
        );
      } else if (uri == 'package:flutter/cupertino.dart') {
        updatedLines[i] =
            '$prefix${quote}package:cupertino_ui/cupertino_ui.dart$quote$suffix';
        if (prefix.trimLeft().startsWith('import')) {
          cupertinoImportPresentAfter = true;
        }
        reasons.add(
          prefix.trimLeft().startsWith('export')
              ? 'Chuyển export flutter/cupertino.dart → cupertino_ui'
              : 'Chuyển import flutter/cupertino.dart → cupertino_ui',
        );
      }
    }

    // Synchronize package:flutter_localizations/flutter_localizations.dart imports.
    if (hasFlutterLocalizationsImport &&
        (usesGlobalMaterialL10n || usesGlobalCupertinoL10n)) {
      final linesToRemove = <int>[];
      for (final idx in flutterL10nLineIndices) {
        insertUiImportAfterIndex = idx;
        final line = updatedLines[idx];
        final m = directiveRe.firstMatch(line);
        if (m == null) continue;
        final suffix = m.group(4)!;
        final hasAlias = RegExp(r'\bas\s+\w+').hasMatch(suffix);
        if (hasAlias) {
          reviews.add(
            MigrationReviewItem(
              relativePath: relativePath,
              line: idx + 1,
              category: MigrationReviewCategory.localizationNotice,
              severity: MigrationIssueSeverity.warning,
              reason:
                  'Import flutter_localizations dùng alias ("as ..."), không tự động tách để tránh hỏng tham chiếu có tiền tố.',
              suggestion:
                  'Chuyển GlobalMaterialLocalizations sang package:material_ui/material_ui.dart và giữ GlobalWidgetsLocalizations từ flutter_localizations nếu cần.',
            ),
          );
          continue;
        }

        if (usesGlobalWidgetsL10n) {
          // Keep GlobalWidgetsLocalizations from flutter_localizations while
          // avoiding ambiguous_import with material_ui / cupertino_ui!
          final quote = m.group(2)!;
          final alreadyShowWidgetsOnly = RegExp(
            r'^\s*show\s+GlobalWidgetsLocalizations\s*;',
          ).hasMatch(suffix);
          if (!alreadyShowWidgetsOnly) {
            updatedLines[idx] =
                '${m.group(1)}${quote}package:flutter_localizations/flutter_localizations.dart$quote show GlobalWidgetsLocalizations;';
            reasons.add(
              'Thu hẹp flutter_localizations sang show GlobalWidgetsLocalizations để tránh xung đột với material_ui/cupertino_ui',
            );
          }
        } else {
          // Only Material/Cupertino localizations were used -> drop redundant flutter_localizations import.
          linesToRemove.add(idx);
          reasons.add(
            'Chuyển GlobalMaterialLocalizations/GlobalCupertinoLocalizations sang material_ui/cupertino_ui và gỡ import flutter_localizations trùng lặp',
          );
        }
      }

      // If this file used GlobalMaterialLocalizations / GlobalCupertinoLocalizations
      // without already importing material_ui / cupertino_ui directly, add the targeted import.
      final extraImports = <String>[];
      if (usesGlobalMaterialL10n && !materialImportPresentAfter) {
        extraImports.add(
          "import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;",
        );
      }
      if (usesGlobalCupertinoL10n && !cupertinoImportPresentAfter) {
        extraImports.add(
          "import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;",
        );
      }

      if (extraImports.isNotEmpty && insertUiImportAfterIndex >= 0) {
        updatedLines.insertAll(insertUiImportAfterIndex + 1, extraImports);
      }
      for (final idx in linesToRemove.reversed) {
        updatedLines.removeAt(idx);
      }
    }

    final proposed = rawContent.contains('\r\n')
        ? updatedLines.join('\r\n')
        : updatedLines.join('\n');

    final change = proposed == rawContent
        ? null
        : MigrationFileChange(
            relativePath: relativePath,
            ruleGroup: MigrationRuleGroupId.dartMaterialCupertinoL10n,
            packageRoot: packageRoot,
            existedBefore: true,
            originalContent: rawContent,
            proposedContent: proposed,
            summaryReasons: reasons.toSet().toList(),
          );

    return (
      usesMaterial: willUseMaterialUi,
      usesCupertino: willUseCupertinoUi,
      change: change,
      reviewItems: reviews,
    );
  }

  /// Resolves generated l10n output directory from `l10n.yaml` so generated
  /// localization files are refreshed via `flutter gen-l10n`, not hand-patched.
  String? _detectGeneratedL10nPrefix({
    required String projectPath,
    required String packageRoot,
  }) {
    final l10nFile = File(
      p.joinAll([
        projectPath,
        if (packageRoot != '.') ...packageRoot.split('/'),
        'l10n.yaml',
      ]),
    );
    if (!l10nFile.existsSync()) return null;
    try {
      final doc = loadYaml(l10nFile.readAsStringSync());
      if (doc is YamlMap) {
        final outputDir = doc['output-dir']?.toString().trim();
        final arbDir = doc['arb-dir']?.toString().trim() ?? 'lib/l10n';
        final chosen = (outputDir != null && outputDir.isNotEmpty)
            ? outputDir
            : arbDir;
        final normalized = p.posix.normalize(chosen.replaceAll(r'\', '/'));
        return packageRoot == '.' ? normalized : '$packageRoot/$normalized';
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  List<String> _collectDartFiles({
    required String projectPath,
    required String packageDir,
    required String packageRoot,
    required String? generatedL10nPrefix,
  }) {
    final files = <String>[];
    for (final sub in const ['lib', 'test', 'integration_test']) {
      final dir = Directory(p.join(packageDir, sub));
      if (!dir.existsSync()) continue;
      for (final entity in dir.listSync(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        if (!entity.path.endsWith('.dart')) continue;
        final base = p.basename(entity.path);
        if (base.endsWith('.g.dart') || base.endsWith('.freezed.dart')) {
          continue;
        }
        final rel = p
            .relative(entity.path, from: projectPath)
            .replaceAll(r'\', '/');
        if (generatedL10nPrefix != null &&
            rel.startsWith('$generatedL10nPrefix/') &&
            _looksLikeGeneratedL10nFile(entity)) {
          continue;
        }
        files.add(rel);
      }
    }
    files.sort();
    return files;
  }

  bool _looksLikeGeneratedL10nFile(File file) {
    try {
      final head = file.readAsLinesSync().take(8).join('\n');
      return head.contains('flutter gen-l10n') ||
          head.contains('GENERATED CODE') ||
          head.contains('ignore_for_file: type=lint');
    } catch (_) {
      return false;
    }
  }

  /// Inspects `.dart_tool/package_config.json` to find direct third-party
  /// dependencies whose `lib/` still imports legacy `package:flutter/material.dart`
  /// or `package:flutter/cupertino.dart`.
  Set<String> _detectLegacyMaterialDependencies({
    required String projectPath,
    required List<String> directDependencies,
  }) {
    final result = <String>{};
    final configFile = File(
      p.join(projectPath, '.dart_tool', 'package_config.json'),
    );
    if (!configFile.existsSync()) return result;

    const ignoredSdkOrFirstParty = {
      'flutter',
      'flutter_test',
      'flutter_localizations',
      'flutter_web_plugins',
      'integration_test',
      'material_ui',
      'cupertino_ui',
    };

    try {
      final decoded = jsonDecode(configFile.readAsStringSync());
      if (decoded is! Map) return result;
      final packages = decoded['packages'];
      if (packages is! List) return result;

      final directSet = directDependencies.toSet();
      final configDir = configFile.parent.path;

      for (final entry in packages.whereType<Map>()) {
        final name = entry['name']?.toString().trim() ?? '';
        if (name.isEmpty ||
            !directSet.contains(name) ||
            ignoredSdkOrFirstParty.contains(name)) {
          continue;
        }
        final rawRootUri = entry['rootUri']?.toString().trim() ?? '';
        final pkgUri = entry['packageUri']?.toString().trim() ?? 'lib/';
        if (rawRootUri.isEmpty) continue;

        final Directory libDir;
        if (rawRootUri.startsWith('file://')) {
          final rootPath = Uri.parse(rawRootUri).toFilePath();
          libDir = Directory(p.join(rootPath, pkgUri));
        } else {
          final resolvedRoot = p.normalize(p.join(configDir, rawRootUri));
          // Skip internal path packages inside this project — they are migrated directly.
          if (p.isWithin(p.normalize(projectPath), resolvedRoot)) continue;
          libDir = Directory(p.join(resolvedRoot, pkgUri));
        }
        if (!libDir.existsSync()) continue;

        if (_packageDirUsesLegacyMaterialOrCupertino(libDir)) {
          result.add(name);
        }
      }
    } catch (_) {
      // Never fail scan on malformed package_config.json.
    }

    return result;
  }

  bool _packageDirUsesLegacyMaterialOrCupertino(Directory libDir) {
    final legacyRe = RegExp(
      r'''^\s*(?:import|export)\s+['"]package:flutter/(?:material|cupertino)\.dart['"]''',
      multiLine: true,
    );
    var checkedFiles = 0;
    try {
      for (final entity in libDir.listSync(recursive: true, followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        checkedFiles++;
        if (checkedFiles > 60) break;
        final text = entity.readAsStringSync();
        if (legacyRe.hasMatch(text)) return true;
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  static String? _resolveLocalImportPath({
    required String fromRelativePath,
    required String packageRoot,
    required String packageName,
    required String importUri,
  }) {
    if (importUri.startsWith('dart:')) return null;
    if (importUri.startsWith('package:')) {
      if (packageName.isEmpty) return null;
      final prefix = 'package:$packageName/';
      if (!importUri.startsWith(prefix)) return null;
      final inner = importUri.substring(prefix.length);
      return packageRoot == '.'
          ? p.posix.normalize('lib/$inner')
          : p.posix.normalize('$packageRoot/lib/$inner');
    }
    final baseDir = p.posix.dirname(fromRelativePath);
    return p.posix.normalize(p.posix.join(baseDir, importUri));
  }

  static String _stripDartComments(String input) {
    final withoutBlock = input.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');
    return withoutBlock.replaceAll(RegExp(r'//[^\n]*'), '');
  }
}
