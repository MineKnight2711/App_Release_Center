import 'package:app_management_center/app/models/ch_play_credentials.dart';
import 'package:app_management_center/app/models/ch_play_project.dart';
import 'package:app_management_center/app/models/release_project.dart';
import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';

enum ReleaseStepStatus {
  pending,
  running,
  succeeded,
  failed,
  canceled,
  warning,
  skipped,
}

enum ReleaseWorkflowStepKind {
  preflight,
  versionCode,
  versionName,
  releaseNotes,
  commit,
  build,
  deploy,
  legacyBuildDeploy,
  release,
}

class ReleaseWorkflowConfig {
  const ReleaseWorkflowConfig({
    required this.project,
    required this.playProject,
    required this.credentials,
    required this.track,
    required this.geminiApiKey,
    required this.releaseNotePrompt,
    required this.uploadListingImages,
    required this.validateListingImages,
    this.postReleaseStepCount = 1,
    this.versionName,
    this.versionCode,
    this.enableAutoHeal,
    this.onApproveFix,
  });

  final ReleaseProject project;
  final ChPlayProject playProject;
  final ChPlayCredentials credentials;
  final String track;
  final String geminiApiKey;
  final String releaseNotePrompt;
  final bool uploadListingImages;
  final bool validateListingImages;
  final int postReleaseStepCount;

  /// Version the user typed for this release; null lets the workflow pick.
  final String? versionName;
  final int? versionCode;

  /// Overrides global auto-heal toggle for this run when non-null.
  final bool? enableAutoHeal;

  /// Desktop diff-approval callback for Tier 2 AI source patches.
  final ReleaseFixApprovalCallback? onApproveFix;
}

class ReleaseWorkflowStepRun {
  const ReleaseWorkflowStepRun({
    required this.kind,
    required this.label,
    this.status = ReleaseStepStatus.pending,
    this.startedAt,
    this.finishedAt,
    this.exitCode,
    this.logLines = const [],
    this.error,
    this.artifactPath,
    this.retryable = false,
    this.errorCategory,
    this.errorExcluded = false,
    this.healAttempts = const [],
  });

  final ReleaseWorkflowStepKind kind;
  final String label;
  final ReleaseStepStatus status;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final int? exitCode;
  final List<String> logLines;
  final String? error;
  final String? artifactPath;
  final bool retryable;
  final String? errorCategory;
  final bool errorExcluded;
  final List<ReleaseHealAttemptSummary> healAttempts;

  Duration? get duration {
    final start = startedAt;
    final finish = finishedAt;
    if (start == null) return null;
    return (finish ?? DateTime.now()).difference(start);
  }

  /// For the relay. A step's log is cut to its tail: the phone shows where a
  /// step stands, the full log stays on the desktop.
  Map<String, Object?> toJson({int logTail = 40}) => {
    'kind': kind.name,
    'label': label,
    'status': status.name,
    'startedAt': startedAt?.toUtc().toIso8601String(),
    'finishedAt': finishedAt?.toUtc().toIso8601String(),
    'exitCode': exitCode,
    'logLines': logLines.length > logTail
        ? logLines.sublist(logLines.length - logTail)
        : logLines,
    'error': error,
    'artifactPath': artifactPath,
    'retryable': retryable,
    if (errorCategory != null) 'errorCategory': errorCategory,
    if (errorExcluded) 'errorExcluded': errorExcluded,
    if (healAttempts.isNotEmpty)
      'healAttempts': [for (final attempt in healAttempts) attempt.toJson()],
  };

  factory ReleaseWorkflowStepRun.fromJson(Map<String, Object?> json) =>
      ReleaseWorkflowStepRun(
        kind: ReleaseWorkflowStepKind.values.firstWhere(
          (kind) => kind.name == json['kind'],
          orElse: () => ReleaseWorkflowStepKind.release,
        ),
        label: json['label']?.toString() ?? '',
        status: ReleaseStepStatus.values.firstWhere(
          (status) => status.name == json['status'],
          orElse: () => ReleaseStepStatus.pending,
        ),
        startedAt: _date(json['startedAt']),
        finishedAt: _date(json['finishedAt']),
        exitCode: json['exitCode'] is num
            ? (json['exitCode']! as num).toInt()
            : null,
        logLines: json['logLines'] is List
            ? (json['logLines']! as List).map((line) => '$line').toList()
            : const [],
        error: json['error']?.toString(),
        artifactPath: json['artifactPath']?.toString(),
        retryable: json['retryable'] == true,
        errorCategory: json['errorCategory']?.toString(),
        errorExcluded: json['errorExcluded'] == true,
        healAttempts: json['healAttempts'] is List
            ? (json['healAttempts']! as List)
                  .whereType<Map>()
                  .map(
                    (e) => ReleaseHealAttemptSummary.fromJson(
                      Map<String, Object?>.from(e),
                    ),
                  )
                  .toList()
            : const [],
      );

  bool get isTerminal => switch (status) {
    ReleaseStepStatus.succeeded ||
    ReleaseStepStatus.failed ||
    ReleaseStepStatus.canceled ||
    ReleaseStepStatus.warning ||
    ReleaseStepStatus.skipped => true,
    ReleaseStepStatus.pending || ReleaseStepStatus.running => false,
  };

  ReleaseWorkflowStepRun copyWith({
    ReleaseStepStatus? status,
    DateTime? startedAt,
    bool clearStartedAt = false,
    DateTime? finishedAt,
    bool clearFinishedAt = false,
    int? exitCode,
    bool clearExitCode = false,
    List<String>? logLines,
    String? error,
    bool clearError = false,
    String? artifactPath,
    bool clearArtifactPath = false,
    bool? retryable,
    String? errorCategory,
    bool clearErrorCategory = false,
    bool? errorExcluded,
    List<ReleaseHealAttemptSummary>? healAttempts,
  }) {
    return ReleaseWorkflowStepRun(
      kind: kind,
      label: label,
      status: status ?? this.status,
      startedAt: clearStartedAt ? null : startedAt ?? this.startedAt,
      finishedAt: clearFinishedAt ? null : finishedAt ?? this.finishedAt,
      exitCode: clearExitCode ? null : exitCode ?? this.exitCode,
      logLines: logLines ?? this.logLines,
      error: clearError ? null : error ?? this.error,
      artifactPath: clearArtifactPath
          ? null
          : artifactPath ?? this.artifactPath,
      retryable: retryable ?? this.retryable,
      errorCategory: clearErrorCategory
          ? null
          : errorCategory ?? this.errorCategory,
      errorExcluded: errorExcluded ?? this.errorExcluded,
      healAttempts: healAttempts ?? this.healAttempts,
    );
  }
}

class ReleaseWorkflowRun {
  const ReleaseWorkflowRun({
    required this.id,
    required this.projectPath,
    required this.projectName,
    required this.track,
    required this.currentBranch,
    required this.currentVersion,
    required this.proposedVersion,
    required this.changedFiles,
    required this.supportsSplitBuildDeploy,
    required this.steps,
    required this.createdAt,
    this.androidFlavor,
    this.startedAt,
    this.finishedAt,
    this.releaseNotes = '',
    this.artifactPath,
  });

  final String id;
  final String projectPath;
  final String projectName;
  final String track;
  final String currentBranch;
  final String currentVersion;
  final String proposedVersion;
  final List<String> changedFiles;
  final bool supportsSplitBuildDeploy;
  final List<ReleaseWorkflowStepRun> steps;
  final DateTime createdAt;
  final String? androidFlavor;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final String releaseNotes;
  final String? artifactPath;

  ReleaseWorkflowStepRun? get activeStep {
    for (final step in steps) {
      if (step.status == ReleaseStepStatus.running) return step;
    }
    return null;
  }

  ReleaseWorkflowStepRun? get retryableStep {
    for (final step in steps) {
      if (step.status == ReleaseStepStatus.failed ||
          step.status == ReleaseStepStatus.canceled ||
          (step.status == ReleaseStepStatus.warning && step.retryable)) {
        return step;
      }
    }
    return null;
  }

  bool get isRunning => activeStep != null;

  Map<String, Object?> toJson() => {
    'id': id,
    'projectPath': projectPath,
    'projectName': projectName,
    'track': track,
    'currentBranch': currentBranch,
    'currentVersion': currentVersion,
    'proposedVersion': proposedVersion,
    'changedFiles': changedFiles.take(50).toList(),
    'supportsSplitBuildDeploy': supportsSplitBuildDeploy,
    if (androidFlavor != null) 'androidFlavor': androidFlavor,
    'steps': [for (final step in steps) step.toJson()],
    'createdAt': createdAt.toUtc().toIso8601String(),
    'startedAt': startedAt?.toUtc().toIso8601String(),
    'finishedAt': finishedAt?.toUtc().toIso8601String(),
    'releaseNotes': releaseNotes,
    'artifactPath': artifactPath,
  };

  factory ReleaseWorkflowRun.fromJson(Map<String, Object?> json) =>
      ReleaseWorkflowRun(
        id: json['id']?.toString() ?? '',
        projectPath: json['projectPath']?.toString() ?? '',
        projectName: json['projectName']?.toString() ?? '',
        track: json['track']?.toString() ?? '',
        currentBranch: json['currentBranch']?.toString() ?? '',
        currentVersion: json['currentVersion']?.toString() ?? '',
        proposedVersion: json['proposedVersion']?.toString() ?? '',
        changedFiles: json['changedFiles'] is List
            ? (json['changedFiles']! as List).map((file) => '$file').toList()
            : const [],
        supportsSplitBuildDeploy: json['supportsSplitBuildDeploy'] == true,
        steps: json['steps'] is List
            ? (json['steps']! as List)
                  .whereType<Map>()
                  .map(
                    (step) => ReleaseWorkflowStepRun.fromJson(
                      Map<String, Object?>.from(step),
                    ),
                  )
                  .toList()
            : const [],
        createdAt: _date(json['createdAt']) ?? DateTime.now(),
        androidFlavor: json['androidFlavor']?.toString(),
        startedAt: _date(json['startedAt']),
        finishedAt: _date(json['finishedAt']),
        releaseNotes: json['releaseNotes']?.toString() ?? '',
        artifactPath: json['artifactPath']?.toString(),
      );

  bool get isCompleted =>
      steps.isNotEmpty &&
      steps.every(
        (step) =>
            step.status == ReleaseStepStatus.succeeded ||
            step.status == ReleaseStepStatus.warning ||
            step.status == ReleaseStepStatus.skipped,
      );

  bool get hasWarning =>
      steps.any((step) => step.status == ReleaseStepStatus.warning);

  double get progress {
    if (steps.isEmpty) return 0;
    final completed = steps.where((step) => step.isTerminal).length;
    return completed / steps.length;
  }

  Duration? get duration {
    final start = startedAt;
    if (start == null) return null;
    return (finishedAt ?? DateTime.now()).difference(start);
  }

  ReleaseWorkflowRun copyWith({
    String? proposedVersion,
    List<ReleaseWorkflowStepRun>? steps,
    DateTime? startedAt,
    bool clearStartedAt = false,
    DateTime? finishedAt,
    bool clearFinishedAt = false,
    String? releaseNotes,
    String? artifactPath,
    bool clearArtifactPath = false,
  }) {
    return ReleaseWorkflowRun(
      id: id,
      projectPath: projectPath,
      projectName: projectName,
      track: track,
      currentBranch: currentBranch,
      currentVersion: currentVersion,
      proposedVersion: proposedVersion ?? this.proposedVersion,
      changedFiles: changedFiles,
      supportsSplitBuildDeploy: supportsSplitBuildDeploy,
      steps: steps ?? this.steps,
      createdAt: createdAt,
      androidFlavor: androidFlavor,
      startedAt: clearStartedAt ? null : startedAt ?? this.startedAt,
      finishedAt: clearFinishedAt ? null : finishedAt ?? this.finishedAt,
      releaseNotes: releaseNotes ?? this.releaseNotes,
      artifactPath: clearArtifactPath
          ? null
          : artifactPath ?? this.artifactPath,
    );
  }
}

class ReleaseWorkflowPostContext {
  const ReleaseWorkflowPostContext({
    required this.project,
    required this.appDisplayName,
    required this.fullVersion,
    required this.releaseNotes,
    this.androidFlavor,
  });

  final ReleaseProject project;
  final String appDisplayName;
  final String fullVersion;
  final String releaseNotes;
  final String? androidFlavor;
}

class ReleaseWorkflowPostResult {
  const ReleaseWorkflowPostResult({this.artifactPath, this.warning});

  final String? artifactPath;
  final String? warning;
}

typedef ReleaseWorkflowPostProcessor =
    Future<ReleaseWorkflowPostResult> Function(
      ReleaseWorkflowPostContext context,
    );

class ReleaseWorkflowException implements Exception {
  const ReleaseWorkflowException(this.message);

  final String message;

  @override
  String toString() => message;
}

DateTime? _date(Object? value) =>
    DateTime.tryParse(value?.toString() ?? '')?.toLocal();
