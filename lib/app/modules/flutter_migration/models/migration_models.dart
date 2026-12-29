import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'migration_profile.dart';

/// Computes lowercase hex SHA-256 of UTF-8 text (preserving exact line endings).
String sha256Text(String content) => sha256.convert(utf8.encode(content)).toString();

/// Computes lowercase hex SHA-256 of raw bytes.
String sha256Bytes(List<int> bytes) => sha256.convert(bytes).toString();

/// Origin from which AMC discovered a local Flutter Android project.
enum MigrationProjectOrigin { active, recent, store, gitCatalog, folderPicker }

/// A local Flutter project candidate selectable in the migration batch list.
class MigrationProjectCandidate {
  const MigrationProjectCandidate({
    required this.path,
    required this.name,
    required this.origin,
    this.hasPubspec = true,
    this.hasAndroid = true,
    this.packageName = '',
  });

  final String path;
  final String name;
  final MigrationProjectOrigin origin;
  final bool hasPubspec;
  final bool hasAndroid;
  final String packageName;

  MigrationProjectCandidate copyWith({
    String? path,
    String? name,
    MigrationProjectOrigin? origin,
    bool? hasPubspec,
    bool? hasAndroid,
    String? packageName,
  }) {
    return MigrationProjectCandidate(
      path: path ?? this.path,
      name: name ?? this.name,
      origin: origin ?? this.origin,
      hasPubspec: hasPubspec ?? this.hasPubspec,
      hasAndroid: hasAndroid ?? this.hasAndroid,
      packageName: packageName ?? this.packageName,
    );
  }
}

/// An internal path-based plugin or sub-package that owns its own Android build.
class InternalAndroidPluginInfo {
  const InternalAndroidPluginInfo({
    required this.name,
    required this.relativePath,
    required this.androidBuildFile,
    this.currentAgp,
    this.currentKgp,
    this.compileSdk,
    this.minSdk,
    this.jvmTarget,
  });

  final String name;
  final String relativePath;
  final String androidBuildFile;
  final String? currentAgp;
  final String? currentKgp;
  final int? compileSdk;
  final int? minSdk;
  final String? jvmTarget;
}

/// Severity of a review or conflict item found during scanning.
enum MigrationIssueSeverity { info, warning, blocking }

/// Category of manual-review findings surfaced to the user before/after apply.
enum MigrationReviewCategory {
  gradleUncertainConfig,
  internalPluginNotice,
  minSdkBelowFloor,
  mixedMaterialOrCupertino,
  thirdPartyLegacyMaterial,
  localizationNotice,
  sdkOrJdkConflict,
}

/// A specific file/line finding that AMC intentionally does not guess on.
class MigrationReviewItem {
  const MigrationReviewItem({
    required this.relativePath,
    required this.category,
    required this.severity,
    required this.reason,
    this.line,
    this.symbol,
    this.dependencyName,
    this.suggestion = '',
  });

  final String relativePath;
  final MigrationReviewCategory category;
  final MigrationIssueSeverity severity;
  final String reason;
  final int? line;
  final String? symbol;
  final String? dependencyName;
  final String suggestion;

  String get location => line == null ? relativePath : '$relativePath:$line';
}

/// A hard project configuration conflict that forces a different SDK or JDK.
class MigrationConflict {
  const MigrationConflict({
    required this.relativePath,
    required this.settingName,
    required this.foundValue,
    required this.expectedValue,
    required this.reason,
    this.line,
    this.blocksBuild = true,
  });

  final String relativePath;
  final String settingName;
  final String foundValue;
  final String expectedValue;
  final String reason;
  final int? line;
  final bool blocksBuild;

  String get location => line == null ? relativePath : '$relativePath:$line';
}

/// One proposed deterministic file edit computed during scanning.
class MigrationFileChange {
  MigrationFileChange({
    required this.relativePath,
    required this.ruleGroup,
    required this.packageRoot,
    required this.existedBefore,
    required this.originalContent,
    required this.proposedContent,
    required this.summaryReasons,
    String? originalSha256,
    String? unifiedDiff,
  }) : usesCrlf = originalContent.contains('\r\n'),
       originalSha256 =
           originalSha256 ?? (existedBefore ? sha256Text(originalContent) : ''),
       unifiedDiff =
           unifiedDiff ??
           buildUnifiedDiff(
             relativePath: relativePath,
             before: originalContent,
             after: proposedContent,
           );

  final String relativePath;
  final MigrationRuleGroupId ruleGroup;

  /// `.` for the root project or relative package path (e.g. `packages/foo`).
  final String packageRoot;
  final bool existedBefore;
  final String originalContent;
  final String proposedContent;
  final bool usesCrlf;
  final String originalSha256;
  final List<String> summaryReasons;
  final String unifiedDiff;

  bool get hasChanges => originalContent != proposedContent;

  /// Proposed content converted back to the original file's line endings.
  String get finalDiskContent {
    final normalized = proposedContent.replaceAll('\r\n', '\n');
    return usesCrlf ? normalized.replaceAll('\n', '\r\n') : normalized;
  }
}

/// Logical group of file changes that must be toggled and applied atomically
/// (e.g., Material/Cupertino imports + direct dependency + localization).
class MigrationPatchGroup {
  const MigrationPatchGroup({
    required this.id,
    required this.ruleGroup,
    required this.packageRoot,
    required this.title,
    required this.description,
    required this.changes,
    this.enabledByDefault = true,
  });

  final String id;
  final MigrationRuleGroupId ruleGroup;
  final String packageRoot;
  final String title;
  final String description;
  final List<MigrationFileChange> changes;
  final bool enabledByDefault;

  int get fileCount => changes.length;
}

/// Full inspection snapshot of a single Flutter Android project against a profile.
class MigrationProjectInspection {
  const MigrationProjectInspection({
    required this.projectPath,
    required this.projectName,
    required this.profileId,
    required this.scannedAt,
    this.packageName = '',
    this.currentGradleVersion,
    this.currentAgpVersion,
    this.currentKgpVersion,
    this.currentSdkConstraint,
    this.currentFlutterConstraint,
    this.appCompileSdk,
    this.appCompileSdkUsesFlutterDefault = false,
    this.appMinSdk,
    this.appTargetSdk,
    this.appJvmTarget,
    this.requiresNdk = false,
    this.usesGenL10n = false,
    this.hasMaterialImports = false,
    this.hasCupertinoImports = false,
    this.compileSdkRequirements = const {},
    this.internalPlugins = const [],
    this.patchGroups = const [],
    this.reviewItems = const [],
    this.conflicts = const [],
  });

  final String projectPath;
  final String projectName;
  final String profileId;
  final DateTime scannedAt;
  final String packageName;
  final String? currentGradleVersion;
  final String? currentAgpVersion;
  final String? currentKgpVersion;
  final String? currentSdkConstraint;
  final String? currentFlutterConstraint;
  final int? appCompileSdk;
  final bool appCompileSdkUsesFlutterDefault;
  final String? appMinSdk;
  final String? appTargetSdk;
  final String? appJvmTarget;
  final bool requiresNdk;
  final bool usesGenL10n;
  final bool hasMaterialImports;
  final bool hasCupertinoImports;

  /// Map of module label (e.g. `app`, `plugins/xverify_sdk_flutter`) -> compileSdk int.
  final Map<String, int> compileSdkRequirements;
  final List<InternalAndroidPluginInfo> internalPlugins;
  final List<MigrationPatchGroup> patchGroups;
  final List<MigrationReviewItem> reviewItems;
  final List<MigrationConflict> conflicts;

  List<MigrationFileChange> get allFileChanges => [
    for (final group in patchGroups) ...group.changes,
  ];

  bool get hasBlockingConflicts => conflicts.any((c) => c.blocksBuild);

  bool get isUpToDate => allFileChanges.isEmpty && !hasBlockingConflicts;

  /// All distinct compileSdk API levels required by this project (app + plugins).
  Set<int> requiredAndroidApiLevels(int profileDefaultCompileSdk) {
    final levels = <int>{profileDefaultCompileSdk};
    for (final level in compileSdkRequirements.values) {
      if (level > 0) levels.add(level);
    }
    if (appCompileSdk != null && appCompileSdk! > 0) {
      levels.add(appCompileSdk!);
    }
    return levels;
  }
}

/// Record of one file written during an apply run, persisted for content-matched undo.
class AppliedFileJournalEntry {
  const AppliedFileJournalEntry({
    required this.relativePath,
    required this.existedBefore,
    required this.beforeSha256,
    required this.afterSha256,
    this.backupFileName,
    this.applied = true,
  });

  final String relativePath;
  final bool existedBefore;
  final String beforeSha256;
  final String afterSha256;
  final String? backupFileName;
  final bool applied;

  Map<String, Object?> toJson() => {
    'relativePath': relativePath,
    'existedBefore': existedBefore,
    'beforeSha256': beforeSha256,
    'afterSha256': afterSha256,
    'backupFileName': backupFileName,
    'applied': applied,
  };

  factory AppliedFileJournalEntry.fromJson(Map<String, Object?> json) {
    return AppliedFileJournalEntry(
      relativePath: json['relativePath']?.toString() ?? '',
      existedBefore: json['existedBefore'] == true,
      beforeSha256: json['beforeSha256']?.toString() ?? '',
      afterSha256: json['afterSha256']?.toString() ?? '',
      backupFileName: json['backupFileName']?.toString(),
      applied: json['applied'] != false,
    );
  }
}

/// Outcome of applying patches to one project.
class MigrationApplyReport {
  const MigrationApplyReport({
    required this.runId,
    required this.projectPath,
    required this.projectName,
    required this.succeeded,
    this.appliedFiles = const [],
    this.staleFiles = const [],
    this.rolledBackFiles = const [],
    this.errorMessage = '',
    this.appliedAt,
  });

  final String runId;
  final String projectPath;
  final String projectName;
  final bool succeeded;
  final List<String> appliedFiles;
  final List<String> staleFiles;
  final List<String> rolledBackFiles;
  final String errorMessage;
  final DateTime? appliedAt;

  bool get failedDueToExternalChange => staleFiles.isNotEmpty;
}

/// Outcome of rolling back a previous apply run for one project.
class MigrationUndoReport {
  const MigrationUndoReport({
    required this.runId,
    required this.projectPath,
    required this.restoredFiles,
    required this.skippedModifiedFiles,
    this.errorMessage = '',
  });

  final String runId;
  final String projectPath;
  final List<String> restoredFiles;
  final List<String> skippedModifiedFiles;
  final String errorMessage;

  bool get succeeded => errorMessage.isEmpty;
}

/// Structured diagnostic parsed from analyzer, test, or Gradle/Kotlin build output.
class MigrationDiagnostic {
  const MigrationDiagnostic({
    required this.category,
    required this.severity,
    required this.message,
    this.filePath,
    this.line,
    this.column,
    this.code,
    this.suggestion = '',
  });

  final MigrationDiagnosticCategory category;
  final MigrationIssueSeverity severity;
  final String message;
  final String? filePath;
  final int? line;
  final int? column;
  final String? code;
  final String suggestion;

  String get location {
    if (filePath == null || filePath!.isEmpty) return '';
    if (line == null) return filePath!;
    if (column == null) return '$filePath:$line';
    return '$filePath:$line:$column';
  }
}

enum MigrationDiagnosticCategory {
  materialTypeMismatch,
  ambiguousLocalizationImport,
  dartAnalyzeError,
  dartFixAvailable,
  widgetTestFailure,
  gradleDslOrPluginError,
  kotlinCompilerError,
  sdkOrToolchainConflict,
  generalBuildError,
}

/// Incidental modification produced by Flutter's built-in migrators during build.
class IncidentalBuildFileChange {
  const IncidentalBuildFileChange({
    required this.relativePath,
    required this.existedBefore,
    required this.beforeContent,
    required this.afterContent,
    required this.afterSha256,
    required this.unifiedDiff,
  });

  final String relativePath;
  final bool existedBefore;
  final String beforeContent;
  final String afterContent;
  final String afterSha256;
  final String unifiedDiff;
}

/// Result of one verification command inside one project.
class MigrationStepResult {
  const MigrationStepResult({
    required this.step,
    required this.label,
    required this.commandDisplay,
    required this.exitCode,
    required this.duration,
    required this.output,
    this.skipped = false,
    this.skipReason = '',
    this.diagnostics = const [],
  });

  final MigrationVerificationStep step;
  final String label;
  final String commandDisplay;
  final int exitCode;
  final Duration duration;
  final String output;
  final bool skipped;
  final String skipReason;
  final List<MigrationDiagnostic> diagnostics;

  bool get passed => !skipped && exitCode == 0;
  bool get failed => !skipped && exitCode != 0;
}

/// Aggregated verification result for one project (isolated from sibling projects).
class MigrationVerificationReport {
  const MigrationVerificationReport({
    required this.projectPath,
    required this.projectName,
    required this.startedAt,
    required this.finishedAt,
    required this.stepResults,
    this.haltedByConflict = false,
    this.conflictSummary = '',
    this.incidentalBuildChanges = const [],
    this.incidentalBackupRunId,
    this.verifiedInStagingCopy = false,
    this.verifiedFlutterVersion = '',
    this.verifiedDartVersion = '',
    this.verifiedJavaVersion = '',
  });

  final String projectPath;
  final String projectName;
  final DateTime startedAt;
  final DateTime finishedAt;
  final List<MigrationStepResult> stepResults;
  final bool haltedByConflict;
  final String conflictSummary;
  final List<IncidentalBuildFileChange> incidentalBuildChanges;
  final String? incidentalBackupRunId;
  final bool verifiedInStagingCopy;
  final String verifiedFlutterVersion;
  final String verifiedDartVersion;
  final String verifiedJavaVersion;

  bool get allPassed =>
      !haltedByConflict &&
      stepResults.isNotEmpty &&
      stepResults.every((r) => r.passed || r.skipped);

  bool get hasFailures =>
      haltedByConflict || stepResults.any((r) => r.failed);

  List<MigrationDiagnostic> get allDiagnostics => [
    for (final step in stepResults) ...step.diagnostics,
  ];
}

/// Status of one required toolchain component.
enum ToolchainComponentState {
  readyManaged,
  readySystemMatch,
  versionMismatch,
  missing,
  licenseRequired,
  error,
}

class ToolchainComponentStatus {
  const ToolchainComponentStatus({
    required this.id,
    required this.label,
    required this.requiredVersion,
    required this.state,
    this.managedVersion,
    this.managedPath,
    this.systemVersion,
    this.systemPath,
    this.detail = '',
    this.androidPackageId,
  });

  final String id;
  final String label;
  final String requiredVersion;
  final ToolchainComponentState state;
  final String? managedVersion;
  final String? managedPath;
  final String? systemVersion;
  final String? systemPath;
  final String detail;
  final String? androidPackageId;

  bool get isReady =>
      state == ToolchainComponentState.readyManaged ||
      state == ToolchainComponentState.readySystemMatch;

  bool get needsInstall => !isReady;
}

class AndroidLicenseAgreement {
  const AndroidLicenseAgreement({
    required this.id,
    required this.title,
    required this.body,
    required this.packageIds,
    this.accepted = false,
  });

  final String id;
  final String title;
  final String body;
  final List<String> packageIds;
  final bool accepted;

  AndroidLicenseAgreement copyWith({bool? accepted}) {
    return AndroidLicenseAgreement(
      id: id,
      title: title,
      body: body,
      packageIds: packageIds,
      accepted: accepted ?? this.accepted,
    );
  }
}

class ToolchainStatusSnapshot {
  const ToolchainStatusSnapshot({
    required this.profileId,
    required this.checkedAt,
    required this.managedRootPath,
    required this.components,
    required this.requiredAndroidPackages,
    this.pendingLicenses = const [],
    this.flutterPath,
    this.dartPath,
    this.jdkHomePath,
    this.androidSdkPath,
    this.isolatedConfigPath,
    this.verifiedSummary = '',
  });

  final String profileId;
  final DateTime checkedAt;
  final String managedRootPath;
  final List<ToolchainComponentStatus> components;
  final List<String> requiredAndroidPackages;
  final List<AndroidLicenseAgreement> pendingLicenses;
  final String? flutterPath;
  final String? dartPath;
  final String? jdkHomePath;
  final String? androidSdkPath;
  final String? isolatedConfigPath;
  final String verifiedSummary;

  bool get isAllReady =>
      components.isNotEmpty &&
      components.every((c) => c.isReady) &&
      pendingLicenses.isEmpty;

  List<ToolchainComponentStatus> get missingComponents =>
      components.where((c) => c.needsInstall).toList(growable: false);
}

/// Live progress update emitted while downloading, verifying, or installing tools.
class ToolchainInstallProgress {
  const ToolchainInstallProgress({
    required this.itemId,
    required this.label,
    required this.phase,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.detail = '',
    this.resumable = false,
  });

  final String itemId;
  final String label;
  final String phase;
  final int receivedBytes;
  final int totalBytes;
  final String detail;
  final bool resumable;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
}

/// Generates a clean unified diff (context = 3 lines) between [before] and [after].
String buildUnifiedDiff({
  required String relativePath,
  required String before,
  required String after,
  int contextLines = 3,
}) {
  final oldLines = _splitLinesNormalized(before);
  final newLines = _splitLinesNormalized(after);
  if (_listEquals(oldLines, newLines)) return '';

  // Compute LCS diff operations using Myers-like DP (bounded for huge files).
  final ops = _diffLines(oldLines, newLines);
  final buf = StringBuffer()
    ..writeln('--- a/$relativePath')
    ..writeln('+++ b/$relativePath');

  // Identify changed indices and group into hunks with contextLines.
  final changedIndices = <int>[];
  for (var i = 0; i < ops.length; i++) {
    if (ops[i].kind != _DiffOpKind.equal) changedIndices.add(i);
  }
  if (changedIndices.isEmpty) return '';

  final hunks = <(int start, int end)>[];
  var hunkStart = (changedIndices.first - contextLines).clamp(0, ops.length - 1);
  var hunkEnd = (changedIndices.first + contextLines).clamp(0, ops.length - 1);

  for (var i = 1; i < changedIndices.length; i++) {
    final nextStart = (changedIndices[i] - contextLines).clamp(0, ops.length - 1);
    final nextEnd = (changedIndices[i] + contextLines).clamp(0, ops.length - 1);
    if (nextStart <= hunkEnd + 1) {
      if (nextEnd > hunkEnd) hunkEnd = nextEnd;
    } else {
      hunks.add((hunkStart, hunkEnd));
      hunkStart = nextStart;
      hunkEnd = nextEnd;
    }
  }
  hunks.add((hunkStart, hunkEnd));

  for (final (start, end) in hunks) {
    final slice = ops.sublist(start, end + 1);
    final oldStart = slice.first.oldLine;
    final newStart = slice.first.newLine;
    final oldCount = slice.where((o) => o.kind != _DiffOpKind.insert).length;
    final newCount = slice.where((o) => o.kind != _DiffOpKind.delete).length;
    buf.writeln('@@ -$oldStart,$oldCount +$newStart,$newCount @@');
    for (final op in slice) {
      final prefix = switch (op.kind) {
        _DiffOpKind.equal => ' ',
        _DiffOpKind.delete => '-',
        _DiffOpKind.insert => '+',
      };
      buf.writeln('$prefix${op.text}');
    }
  }

  return buf.toString().trimRight();
}

List<String> _splitLinesNormalized(String text) {
  if (text.isEmpty) return const [];
  final normalized = text.replaceAll('\r\n', '\n');
  final lines = normalized.split('\n');
  if (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  return lines;
}

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

enum _DiffOpKind { equal, delete, insert }

class _DiffOp {
  const _DiffOp(this.kind, this.text, this.oldLine, this.newLine);

  final _DiffOpKind kind;
  final String text;
  final int oldLine;
  final int newLine;
}

List<_DiffOp> _diffLines(List<String> oldLines, List<String> newLines) {
  // Trim common prefix and suffix first to keep DP fast even on large files.
  var prefix = 0;
  final minLen =
      oldLines.length < newLines.length ? oldLines.length : newLines.length;
  while (prefix < minLen && oldLines[prefix] == newLines[prefix]) {
    prefix++;
  }

  var suffix = 0;
  while (suffix < minLen - prefix &&
      oldLines[oldLines.length - 1 - suffix] ==
          newLines[newLines.length - 1 - suffix]) {
    suffix++;
  }

  final ops = <_DiffOp>[];
  for (var i = 0; i < prefix; i++) {
    ops.add(_DiffOp(_DiffOpKind.equal, oldLines[i], i + 1, i + 1));
  }

  final midOld = oldLines.sublist(prefix, oldLines.length - suffix);
  final midNew = newLines.sublist(prefix, newLines.length - suffix);

  if (midOld.length * midNew.length <= 250000) {
    final m = midOld.length;
    final n = midNew.length;
    final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
    for (var i = m - 1; i >= 0; i--) {
      for (var j = n - 1; j >= 0; j--) {
        if (midOld[i] == midNew[j]) {
          dp[i][j] = dp[i + 1][j + 1] + 1;
        } else {
          dp[i][j] = dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1];
        }
      }
    }
    var i = 0;
    var j = 0;
    while (i < m && j < n) {
      if (midOld[i] == midNew[j]) {
        ops.add(
          _DiffOp(_DiffOpKind.equal, midOld[i], prefix + i + 1, prefix + j + 1),
        );
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        ops.add(
          _DiffOp(
            _DiffOpKind.delete,
            midOld[i],
            prefix + i + 1,
            prefix + j + 1,
          ),
        );
        i++;
      } else {
        ops.add(
          _DiffOp(
            _DiffOpKind.insert,
            midNew[j],
            prefix + i + 1,
            prefix + j + 1,
          ),
        );
        j++;
      }
    }
    while (i < m) {
      ops.add(
        _DiffOp(_DiffOpKind.delete, midOld[i], prefix + i + 1, prefix + j + 1),
      );
      i++;
    }
    while (j < n) {
      ops.add(
        _DiffOp(_DiffOpKind.insert, midNew[j], prefix + i + 1, prefix + j + 1),
      );
      j++;
    }
  } else {
    // Safe linear fallback for extremely large diffs.
    for (var i = 0; i < midOld.length; i++) {
      ops.add(
        _DiffOp(_DiffOpKind.delete, midOld[i], prefix + i + 1, prefix + 1),
      );
    }
    for (var j = 0; j < midNew.length; j++) {
      ops.add(
        _DiffOp(
          _DiffOpKind.insert,
          midNew[j],
          prefix + midOld.length + 1,
          prefix + j + 1,
        ),
      );
    }
  }

  for (var s = 0; s < suffix; s++) {
    final oldIdx = oldLines.length - suffix + s;
    final newIdx = newLines.length - suffix + s;
    ops.add(_DiffOp(_DiffOpKind.equal, oldLines[oldIdx], oldIdx + 1, newIdx + 1));
  }

  return ops;
}
