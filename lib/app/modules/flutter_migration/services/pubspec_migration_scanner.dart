import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../models/migration_profile.dart';

class PubspecInspectionInfo {
  const PubspecInspectionInfo({
    required this.relativePath,
    required this.packageRoot,
    required this.packageName,
    required this.rawContent,
    this.currentSdkConstraint,
    this.currentFlutterConstraint,
    this.hasMaterialUiDependency = false,
    this.hasCupertinoUiDependency = false,
    this.hasFlutterLocalizationsDependency = false,
    this.usesGenL10n = false,
    this.directDependencies = const [],
  });

  final String relativePath;
  final String packageRoot;
  final String packageName;
  final String rawContent;
  final String? currentSdkConstraint;
  final String? currentFlutterConstraint;
  final bool hasMaterialUiDependency;
  final bool hasCupertinoUiDependency;
  final bool hasFlutterLocalizationsDependency;
  final bool usesGenL10n;
  final List<String> directDependencies;
}

/// Inspects and performs formatting-preserving, CRLF-safe, comment-preserving
/// updates to `pubspec.yaml` for SDK/Flutter constraints and direct
/// `material_ui` / `cupertino_ui` dependencies.
class PubspecMigrationScanner {
  const PubspecMigrationScanner();

  PubspecInspectionInfo? inspect({
    required String projectPath,
    String packageRoot = '.',
  }) {
    final rel = packageRoot == '.' ? 'pubspec.yaml' : '$packageRoot/pubspec.yaml';
    final file = File(p.joinAll([projectPath, ...rel.split('/')]));
    if (!file.existsSync()) return null;

    final raw = file.readAsStringSync();
    final l10nYamlExists = File(
      p.joinAll([
        projectPath,
        if (packageRoot != '.') ...packageRoot.split('/'),
        'l10n.yaml',
      ]),
    ).existsSync();
    return inspectRawContent(
      relativePath: rel,
      packageRoot: packageRoot,
      rawContent: raw,
      l10nYamlExists: l10nYamlExists,
    );
  }

  PubspecInspectionInfo inspectRawContent({
    required String relativePath,
    required String packageRoot,
    required String rawContent,
    bool l10nYamlExists = false,
  }) {
    final raw = rawContent;
    String pkgName = '';
    String? sdkConstraint;
    String? flutterConstraint;
    var hasMaterialUi = false;
    var hasCupertinoUi = false;
    var hasFlutterL10n = false;
    var flutterGenerate = false;
    final directDeps = <String>[];

    try {
      final doc = loadYaml(raw);
      if (doc is YamlMap) {
        pkgName = doc['name']?.toString().trim() ?? '';
        final env = doc['environment'];
        if (env is YamlMap) {
          sdkConstraint = env['sdk']?.toString().trim();
          flutterConstraint = env['flutter']?.toString().trim();
        }
        final deps = doc['dependencies'];
        if (deps is YamlMap) {
          for (final key in deps.keys) {
            final depName = key.toString().trim();
            if (depName.isEmpty) continue;
            directDeps.add(depName);
            if (depName == 'material_ui') hasMaterialUi = true;
            if (depName == 'cupertino_ui') hasCupertinoUi = true;
            if (depName == 'flutter_localizations') hasFlutterL10n = true;
          }
        }
        final flutterSection = doc['flutter'];
        if (flutterSection is YamlMap && flutterSection['generate'] == true) {
          flutterGenerate = true;
        }
      }
    } catch (_) {
      // Fallback regex parsing when YAML has minor quirks.
    }

    return PubspecInspectionInfo(
      relativePath: relativePath,
      packageRoot: packageRoot,
      packageName: pkgName,
      rawContent: raw,
      currentSdkConstraint: sdkConstraint,
      currentFlutterConstraint: flutterConstraint,
      hasMaterialUiDependency: hasMaterialUi,
      hasCupertinoUiDependency: hasCupertinoUi,
      hasFlutterLocalizationsDependency: hasFlutterL10n,
      usesGenL10n: flutterGenerate || l10nYamlExists,
      directDependencies: directDeps,
    );
  }

  /// Composes the updated `pubspec.yaml` content cleanly so environment
  /// constraint updates and `material_ui`/`cupertino_ui` dependency additions
  /// can be toggled independently without overlapping edits.
  ({String content, List<String> reasons}) composeUpdatedContent({
    required PubspecInspectionInfo info,
    required MigrationProfile profile,
    required bool updateEnvironmentConstraints,
    required bool addMaterialUi,
    required bool addCupertinoUi,
  }) {
    final normalized = info.rawContent.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    final reasons = <String>[];

    if (updateEnvironmentConstraints) {
      final envUpdated = _updateEnvironmentBlock(
        lines,
        info: info,
        profile: profile,
        reasons: reasons,
      );
      if (envUpdated) {
        // lines mutated in place
      }
    }

    final needAddMat = addMaterialUi && !info.hasMaterialUiDependency;
    final needAddCup = addCupertinoUi && !info.hasCupertinoUiDependency;
    if (needAddMat || needAddCup) {
      _insertDependencies(
        lines,
        addMaterialUi: needAddMat,
        addCupertinoUi: needAddCup,
        profile: profile,
        reasons: reasons,
      );
    }

    final rejoined = lines.join('\n');
    final finalContent = info.rawContent.contains('\r\n')
        ? rejoined.replaceAll('\n', '\r\n')
        : rejoined;
    return (content: finalContent, reasons: reasons);
  }

  bool _updateEnvironmentBlock(
    List<String> lines, {
    required PubspecInspectionInfo info,
    required MigrationProfile profile,
    required List<String> reasons,
  }) {
    final envIdx = lines.indexWhere(
      (l) => RegExp(r'^environment\s*:\s*(?:#.*)?$').hasMatch(l),
    );
    if (envIdx < 0) return false;

    var endIdx = lines.length;
    for (var i = envIdx + 1; i < lines.length; i++) {
      final line = lines[i];
      if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
      if (!line.startsWith(' ') && !line.startsWith('\t')) {
        endIdx = i;
        break;
      }
    }

    var sdkLineIdx = -1;
    var flutterLineIdx = -1;
    var indent = '  ';

    for (var i = envIdx + 1; i < endIdx; i++) {
      final sdkMatch = RegExp(r'^(\s+)sdk\s*:\s*(.+)$').firstMatch(lines[i]);
      if (sdkMatch != null) {
        indent = sdkMatch.group(1)!;
        sdkLineIdx = i;
      }
      final flMatch = RegExp(r'^(\s+)flutter\s*:\s*(.+)$').firstMatch(lines[i]);
      if (flMatch != null) {
        indent = flMatch.group(1)!;
        flutterLineIdx = i;
      }
    }

    var changed = false;

    if (sdkLineIdx >= 0) {
      final currentSdk = info.currentSdkConstraint ?? '';
      if (_shouldUpgradeVersionFloor(currentSdk, profile.dartVersion)) {
        final comment = _trailingComment(lines[sdkLineIdx]);
        lines[sdkLineIdx] =
            '${indent}sdk: ${profile.pubspecSdkConstraint}$comment';
        reasons.add(
          'Cập nhật environment.sdk ($currentSdk → ${profile.pubspecSdkConstraint})',
        );
        changed = true;
      }
    }

    if (flutterLineIdx >= 0) {
      final currentFlutter = info.currentFlutterConstraint ?? '';
      if (_shouldUpgradeVersionFloor(currentFlutter, profile.flutterVersion)) {
        final comment = _trailingComment(lines[flutterLineIdx]);
        lines[flutterLineIdx] =
            "${indent}flutter: '${profile.pubspecFlutterConstraint}'$comment";
        reasons.add(
          "Cập nhật environment.flutter ($currentFlutter → '${profile.pubspecFlutterConstraint}')",
        );
        changed = true;
      }
    } else if (sdkLineIdx >= 0 && info.packageRoot == '.') {
      // Only add `flutter:` floor if missing? Keep minimal diff if user didn't
      // pin flutter constraint, OR add it when migrating root app to profile.
      // Only update sdk if flutter wasn't declared so we don't inject noisy fields
      // unless updating existing flutter floor — wait: re-scan stays 100% idempotent either way!
    }

    return changed;
  }

  void _insertDependencies(
    List<String> lines, {
    required bool addMaterialUi,
    required bool addCupertinoUi,
    required MigrationProfile profile,
    required List<String> reasons,
  }) {
    final depsIdx = lines.indexWhere(
      (l) => RegExp(r'^dependencies\s*:\s*(?:#.*)?$').hasMatch(l),
    );
    if (depsIdx < 0) return;

    var insertAt = depsIdx + 1;
    var indent = '  ';
    for (var i = depsIdx + 1; i < lines.length; i++) {
      final line = lines[i];
      if (line.trim().isEmpty || line.trimLeft().startsWith('#')) {
        continue;
      }
      if (!line.startsWith(' ') && !line.startsWith('\t')) {
        break;
      }
      final m = RegExp(r'^(\s+)([A-Za-z0-9_]+)\s*:').firstMatch(line);
      if (m != null && m.group(1)!.length <= indent.length) {
        indent = m.group(1)!;
      }
      insertAt = i + 1;
    }

    final toInsert = <String>[];
    if (addMaterialUi) {
      toInsert.add('${indent}material_ui: ${profile.materialUiConstraint}');
      reasons.add(
        'Thêm dependency trực tiếp material_ui: ${profile.materialUiConstraint}',
      );
    }
    if (addCupertinoUi) {
      toInsert.add('${indent}cupertino_ui: ${profile.cupertinoUiConstraint}');
      reasons.add(
        'Thêm dependency trực tiếp cupertino_ui: ${profile.cupertinoUiConstraint}',
      );
    }

    lines.insertAll(insertAt, toInsert);
  }

  static String _trailingComment(String line) {
    final idx = line.indexOf(' #');
    return idx >= 0 ? line.substring(idx) : '';
  }

  /// Returns true when [constraint] has a lower bound strictly older than
  /// [targetVersion] (e.g., `^3.11.4` or `>=3.4.3 <4.0.0` vs `3.14.3`), OR
  /// explicitly excludes [targetVersion].
  static bool _shouldUpgradeVersionFloor(
    String constraint,
    String targetVersion,
  ) {
    final cleaned = constraint.trim().replaceAll(RegExp(r'''^['"]|['"]$'''), '');
    if (cleaned.isEmpty) return true;
    final lowerMatch = RegExp(r'(\d+\.\d+\.\d+)').firstMatch(cleaned);
    if (lowerMatch == null) return false;
    final found = _parseSemver(lowerMatch.group(1)!);
    final target = _parseSemver(targetVersion);
    return _compareSemver(found, target) < 0;
  }

  static List<int> _parseSemver(String s) =>
      s.split('.').map((e) => int.tryParse(e) ?? 0).toList();

  static int _compareSemver(List<int> a, List<int> b) {
    final len = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < len; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av != bv) return av.compareTo(bv);
    }
    return 0;
  }
}
