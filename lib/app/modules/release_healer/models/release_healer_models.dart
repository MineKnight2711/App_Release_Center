import 'dart:convert';

import 'package:app_management_center/app/l10n/app_l10n.dart';

/// Taxonomy of release/build/upload errors classified and recorded by AMC.
enum ReleaseErrorCategory {
  storeDuplicateBuild,
  gradleBuild,
  cocoapodsPodfile,
  flutterPubOrCodegen,
  fastlaneEnvironment,
  unknownSourceOrBuild,
  storePermissionExcluded,
  signingOrCredentialExcluded,
  storePolicyOrReviewExcluded;

  /// Categories that AMC MUST NEVER auto-fix or blindly retry.
  bool get isExcluded => switch (this) {
    ReleaseErrorCategory.storePermissionExcluded ||
    ReleaseErrorCategory.signingOrCredentialExcluded ||
    ReleaseErrorCategory.storePolicyOrReviewExcluded => true,
    _ => false,
  };

  String get shortCode => switch (this) {
    ReleaseErrorCategory.storeDuplicateBuild => 'DUPLICATE_BUILD',
    ReleaseErrorCategory.gradleBuild => 'GRADLE_BUILD',
    ReleaseErrorCategory.cocoapodsPodfile => 'COCOAPODS_PODFILE',
    ReleaseErrorCategory.flutterPubOrCodegen => 'FLUTTER_DART',
    ReleaseErrorCategory.fastlaneEnvironment => 'FASTLANE_ENV',
    ReleaseErrorCategory.unknownSourceOrBuild => 'BUILD_UNKNOWN',
    ReleaseErrorCategory.storePermissionExcluded => 'STORE_PERMISSION',
    ReleaseErrorCategory.signingOrCredentialExcluded => 'SIGNING_CREDENTIAL',
    ReleaseErrorCategory.storePolicyOrReviewExcluded => 'STORE_POLICY',
  };

  String get displayLabel => switch (this) {
    ReleaseErrorCategory.storeDuplicateBuild => trBi(
      'Trùng bản build từ Store',
      'Duplicate Store Build',
    ),
    ReleaseErrorCategory.gradleBuild => trBi('Lỗi Gradle', 'Gradle Error'),
    ReleaseErrorCategory.cocoapodsPodfile => trBi(
      'Lỗi Podfile / CocoaPods',
      'Podfile / CocoaPods Error',
    ),
    ReleaseErrorCategory.flutterPubOrCodegen => trBi(
      'Lỗi Flutter / Dart',
      'Flutter / Dart Error',
    ),
    ReleaseErrorCategory.fastlaneEnvironment => trBi(
      'Lỗi môi trường Fastlane',
      'Fastlane Environment Error',
    ),
    ReleaseErrorCategory.unknownSourceOrBuild => trBi(
      'Lỗi build / source khác',
      'Other Build / Source Error',
    ),
    ReleaseErrorCategory.storePermissionExcluded => trBi(
      'Lỗi quyền upload Store (Loại trừ)',
      'Store Upload Permission (Excluded)',
    ),
    ReleaseErrorCategory.signingOrCredentialExcluded => trBi(
      'Lỗi chứng chỉ ký / Keystore (Loại trừ)',
      'Signing / Keystore (Excluded)',
    ),
    ReleaseErrorCategory.storePolicyOrReviewExcluded => trBi(
      'Lỗi chính sách / trạng thái Store (Loại trừ)',
      'Store Policy / Status (Excluded)',
    ),
  };

  static ReleaseErrorCategory fromName(String? value) {
    return ReleaseErrorCategory.values.firstWhere(
      (item) => item.name == value,
      orElse: () => ReleaseErrorCategory.unknownSourceOrBuild,
    );
  }
}

/// Risk-tiered autonomy mode controlling how AMC applies fixes.
enum ReleaseHealAutonomyMode {
  /// Tier 1 playbooks run automatically; Tier 2 AI source patches ask for diff approval.
  tieredConfirm,

  /// Tier 1 and high-confidence Tier 2 patches auto-apply with per-file rollback protection.
  fullAuto,

  /// Classify & record all errors into Error Ledger without mutating workspace or retrying.
  diagnoseOnly;

  String get displayLabel => switch (this) {
    ReleaseHealAutonomyMode.tieredConfirm => trBi(
      'Phân tầng (Đề xuất)',
      'Tiered (Recommended)',
    ),
    ReleaseHealAutonomyMode.fullAuto => trBi('Tự chạy hoàn toàn', 'Full Auto'),
    ReleaseHealAutonomyMode.diagnoseOnly => trBi(
      'Chỉ ghi lỗi',
      'Diagnose Only',
    ),
  };

  static ReleaseHealAutonomyMode fromName(String? value) {
    return ReleaseHealAutonomyMode.values.firstWhere(
      (item) => item.name == value,
      orElse: () => ReleaseHealAutonomyMode.tieredConfirm,
    );
  }
}

/// AI provider used for Tier 2 source/config diagnosis and patch generation.
enum ReleaseAiFixProviderKind {
  geminiApi,
  claudeCli,
  geminiCli,
  codexCli,
  disabled;

  bool get isCli => switch (this) {
    ReleaseAiFixProviderKind.claudeCli ||
    ReleaseAiFixProviderKind.geminiCli ||
    ReleaseAiFixProviderKind.codexCli => true,
    _ => false,
  };

  String get displayLabel => switch (this) {
    ReleaseAiFixProviderKind.geminiApi => 'Gemini API (.env)',
    ReleaseAiFixProviderKind.claudeCli => 'Claude Code CLI',
    ReleaseAiFixProviderKind.geminiCli => 'Gemini CLI',
    ReleaseAiFixProviderKind.codexCli => 'Codex CLI',
    ReleaseAiFixProviderKind.disabled => trBi('Tắt AI', 'Disabled'),
  };

  static ReleaseAiFixProviderKind fromName(String? value) {
    return ReleaseAiFixProviderKind.values.firstWhere(
      (item) => item.name == value,
      orElse: () => ReleaseAiFixProviderKind.geminiApi,
    );
  }
}

enum ReleaseHealPlatform {
  android,
  ios,
  unknown;

  static ReleaseHealPlatform fromName(String? value) {
    return ReleaseHealPlatform.values.firstWhere(
      (item) => item.name == value,
      orElse: () => ReleaseHealPlatform.unknown,
    );
  }
}

enum ReleaseHealFlowSource {
  androidWorkflow,
  iosWorkflow,
  fastlaneLane,
  script,
  apkBuild;

  String get displayLabel => switch (this) {
    ReleaseHealFlowSource.androidWorkflow => 'Android Release',
    ReleaseHealFlowSource.iosWorkflow => 'iOS Release',
    ReleaseHealFlowSource.fastlaneLane => 'Fastlane Lane',
    ReleaseHealFlowSource.script => 'Release Script',
    ReleaseHealFlowSource.apkBuild => 'Build APK',
  };

  static ReleaseHealFlowSource fromName(String? value) {
    return ReleaseHealFlowSource.values.firstWhere(
      (item) => item.name == value,
      orElse: () => ReleaseHealFlowSource.fastlaneLane,
    );
  }
}

enum ReleaseHealStrategy {
  playbook,
  geminiApi,
  cliAgent,
  none;

  String get displayLabel => switch (this) {
    ReleaseHealStrategy.playbook => 'Playbook (Tier 1)',
    ReleaseHealStrategy.geminiApi => 'Gemini AI (Tier 2)',
    ReleaseHealStrategy.cliAgent => 'CLI Agent (Tier 2)',
    ReleaseHealStrategy.none => trBi('Không áp dụng', 'None'),
  };

  static ReleaseHealStrategy fromName(String? value) {
    return ReleaseHealStrategy.values.firstWhere(
      (item) => item.name == value,
      orElse: () => ReleaseHealStrategy.none,
    );
  }
}

enum ReleaseHealAttemptOutcome {
  fixed,
  appliedNeedsRetry,
  failed,
  rejectedByUser,
  rolledBack,
  skippedExcluded,
  noAction;

  String get displayLabel => switch (this) {
    ReleaseHealAttemptOutcome.fixed => trBi('Đã tự sửa', 'Fixed'),
    ReleaseHealAttemptOutcome.appliedNeedsRetry => trBi(
      'Đã áp dụng',
      'Applied',
    ),
    ReleaseHealAttemptOutcome.failed => trBi('Thất bại', 'Failed'),
    ReleaseHealAttemptOutcome.rejectedByUser => trBi('Người dùng bỏ qua', 'Skipped'),
    ReleaseHealAttemptOutcome.rolledBack => trBi('Đã hoàn tác', 'Rolled back'),
    ReleaseHealAttemptOutcome.skippedExcluded => trBi(
      'Loại trừ (Không sửa)',
      'Excluded',
    ),
    ReleaseHealAttemptOutcome.noAction => trBi('Không có bản vá', 'No action'),
  };

  static ReleaseHealAttemptOutcome fromName(String? value) {
    return ReleaseHealAttemptOutcome.values.firstWhere(
      (item) => item.name == value,
      orElse: () => ReleaseHealAttemptOutcome.failed,
    );
  }
}

enum ReleaseErrorFinalOutcome {
  autoFixed,
  fixedWithApproval,
  excludedNoFix,
  unresolved,
  canceled;

  bool get isResolved =>
      this == ReleaseErrorFinalOutcome.autoFixed ||
      this == ReleaseErrorFinalOutcome.fixedWithApproval;

  String get displayLabel => switch (this) {
    ReleaseErrorFinalOutcome.autoFixed => trBi('Đã tự sửa', 'Auto-fixed'),
    ReleaseErrorFinalOutcome.fixedWithApproval => trBi(
      'Đã sửa (Duyệt)',
      'Fixed (Approved)',
    ),
    ReleaseErrorFinalOutcome.excludedNoFix => trBi(
      'Loại trừ',
      'Excluded',
    ),
    ReleaseErrorFinalOutcome.unresolved => trBi('Chưa xử lý', 'Unresolved'),
    ReleaseErrorFinalOutcome.canceled => trBi('Đã huỷ', 'Canceled'),
  };

  static ReleaseErrorFinalOutcome fromName(String? value) {
    return ReleaseErrorFinalOutcome.values.firstWhere(
      (item) => item.name == value,
      orElse: () => ReleaseErrorFinalOutcome.unresolved,
    );
  }
}

enum ReleaseFixApprovalDecision { applyAndRetry, applyOnly, reject }

/// Persistent configuration for AMC's Release Self-Healing Engine.
class ReleaseHealerSettings {
  const ReleaseHealerSettings({
    this.enabled = true,
    this.autonomyMode = ReleaseHealAutonomyMode.tieredConfirm,
    this.aiProvider = ReleaseAiFixProviderKind.geminiApi,
    this.maxRetriesPerStep = 2,
    this.rollbackOnFailedAiRetry = true,
    this.autoCommitHealedAndroidChanges = true,
    this.minFullAutoConfidence = 0.75,
    this.customCliPath = '',
  });

  final bool enabled;
  final ReleaseHealAutonomyMode autonomyMode;
  final ReleaseAiFixProviderKind aiProvider;
  final int maxRetriesPerStep;
  final bool rollbackOnFailedAiRetry;
  final bool autoCommitHealedAndroidChanges;
  final double minFullAutoConfidence;
  final String customCliPath;

  int get effectiveMaxRetries => maxRetriesPerStep.clamp(1, 3);

  ReleaseHealerSettings copyWith({
    bool? enabled,
    ReleaseHealAutonomyMode? autonomyMode,
    ReleaseAiFixProviderKind? aiProvider,
    int? maxRetriesPerStep,
    bool? rollbackOnFailedAiRetry,
    bool? autoCommitHealedAndroidChanges,
    double? minFullAutoConfidence,
    String? customCliPath,
  }) {
    return ReleaseHealerSettings(
      enabled: enabled ?? this.enabled,
      autonomyMode: autonomyMode ?? this.autonomyMode,
      aiProvider: aiProvider ?? this.aiProvider,
      maxRetriesPerStep: maxRetriesPerStep ?? this.maxRetriesPerStep,
      rollbackOnFailedAiRetry:
          rollbackOnFailedAiRetry ?? this.rollbackOnFailedAiRetry,
      autoCommitHealedAndroidChanges:
          autoCommitHealedAndroidChanges ?? this.autoCommitHealedAndroidChanges,
      minFullAutoConfidence:
          minFullAutoConfidence ?? this.minFullAutoConfidence,
      customCliPath: customCliPath ?? this.customCliPath,
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'autonomyMode': autonomyMode.name,
    'aiProvider': aiProvider.name,
    'maxRetriesPerStep': effectiveMaxRetries,
    'rollbackOnFailedAiRetry': rollbackOnFailedAiRetry,
    'autoCommitHealedAndroidChanges': autoCommitHealedAndroidChanges,
    'minFullAutoConfidence': minFullAutoConfidence,
    'customCliPath': customCliPath,
  };

  factory ReleaseHealerSettings.fromJson(Map<String, Object?> json) {
    final retries = json['maxRetriesPerStep'] is num
        ? (json['maxRetriesPerStep']! as num).toInt().clamp(1, 3)
        : 2;
    final minConf = json['minFullAutoConfidence'] is num
        ? (json['minFullAutoConfidence']! as num).toDouble().clamp(0.5, 0.99)
        : 0.75;
    return ReleaseHealerSettings(
      enabled: json['enabled'] != false,
      autonomyMode: ReleaseHealAutonomyMode.fromName(
        json['autonomyMode']?.toString(),
      ),
      aiProvider: ReleaseAiFixProviderKind.fromName(
        json['aiProvider']?.toString(),
      ),
      maxRetriesPerStep: retries,
      rollbackOnFailedAiRetry: json['rollbackOnFailedAiRetry'] != false,
      autoCommitHealedAndroidChanges:
          json['autoCommitHealedAndroidChanges'] != false,
      minFullAutoConfidence: minConf,
      customCliPath: json['customCliPath']?.toString() ?? '',
    );
  }
}

/// Allowlisted maintenance command executed prior to retrying a failed step.
class ReleaseMaintenanceCommand {
  const ReleaseMaintenanceCommand({
    required this.executable,
    this.arguments = const [],
    this.workingSubdirectory = '',
    this.environment = const {},
    this.description = '',
  });

  final String executable;
  final List<String> arguments;
  final String workingSubdirectory;
  final Map<String, String> environment;
  final String description;

  String get displayCommand {
    final prefix = workingSubdirectory.isEmpty
        ? ''
        : '[$workingSubdirectory] ';
    return '$prefix$executable ${arguments.join(' ')}'.trim();
  }

  Map<String, Object?> toJson() => {
    'executable': executable,
    'arguments': arguments,
    'workingSubdirectory': workingSubdirectory,
    'environment': environment,
    'description': description,
  };

  factory ReleaseMaintenanceCommand.fromJson(Map<String, Object?> json) =>
      ReleaseMaintenanceCommand(
        executable: json['executable']?.toString() ?? '',
        arguments: json['arguments'] is List
            ? (json['arguments']! as List).map((e) => '$e').toList()
            : const [],
        workingSubdirectory: json['workingSubdirectory']?.toString() ?? '',
        environment: json['environment'] is Map
            ? (json['environment']! as Map).map(
                (k, v) => MapEntry(k.toString(), v.toString()),
              )
            : const {},
        description: json['description']?.toString() ?? '',
      );
}

/// A single validated file edit inside a [ReleaseFixProposal].
class ReleaseFilePatch {
  const ReleaseFilePatch({
    required this.relativePath,
    required this.searchBlock,
    required this.replaceBlock,
    this.reason = '',
    this.isNewFile = false,
  });

  final String relativePath;
  final String searchBlock;
  final String replaceBlock;
  final String reason;
  final bool isNewFile;

  String toUnifiedDiff() {
    final buffer = StringBuffer()
      ..writeln('--- a/$relativePath')
      ..writeln('+++ b/$relativePath');
    if (reason.trim().isNotEmpty) {
      buffer.writeln('@@ ${reason.trim()} @@');
    }
    if (!isNewFile && searchBlock.isNotEmpty) {
      for (final line in searchBlock.split('\n')) {
        buffer.writeln('- $line');
      }
    }
    if (replaceBlock.isNotEmpty) {
      for (final line in replaceBlock.split('\n')) {
        buffer.writeln('+ $line');
      }
    }
    return buffer.toString().trimRight();
  }

  Map<String, Object?> toJson() => {
    'relativePath': relativePath,
    'searchBlock': searchBlock,
    'replaceBlock': replaceBlock,
    'reason': reason,
    'isNewFile': isNewFile,
  };

  factory ReleaseFilePatch.fromJson(Map<String, Object?> json) =>
      ReleaseFilePatch(
        relativePath: json['relativePath']?.toString() ?? '',
        searchBlock: json['searchBlock']?.toString() ?? '',
        replaceBlock: json['replaceBlock']?.toString() ?? '',
        reason: json['reason']?.toString() ?? '',
        isNewFile: json['isNewFile'] == true,
      );
}

/// Proposed remediation from either a Tier 1 playbook or Tier 2 AI provider.
class ReleaseFixProposal {
  const ReleaseFixProposal({
    required this.strategy,
    required this.ruleId,
    required this.diagnosisSummary,
    required this.category,
    this.confidence = 1.0,
    this.filePatches = const [],
    this.preRetryCommands = const [],
    this.directoriesToDelete = const [],
    this.cannotAutoFixReason,
    this.requiresRebuild = false,
    this.requiresVersionSync = false,
    this.directVersionSynced = false,
    this.newVersionCode,
    this.newBuildNumber,
    this.providerLabel = '',
    this.alreadyAppliedSnapshotId,
    this.rawDiffPreview,
  });

  final ReleaseHealStrategy strategy;
  final String ruleId;
  final String diagnosisSummary;
  final ReleaseErrorCategory category;
  final double confidence;
  final List<ReleaseFilePatch> filePatches;
  final List<ReleaseMaintenanceCommand> preRetryCommands;

  /// Scoped project-relative cache directories to remove (e.g., `android/.gradle`, `ios/Pods`).
  final List<String> directoriesToDelete;
  final String? cannotAutoFixReason;
  final bool requiresRebuild;
  final bool requiresVersionSync;

  /// True when a playbook directly synced/verified `pubspec.yaml` version
  /// because a legacy shell version script failed to parse Fastlane output.
  final bool directVersionSynced;
  final int? newVersionCode;
  final int? newBuildNumber;
  final String providerLabel;

  /// Set when a CLI coding agent edited files directly (backed by a workspace snapshot).
  final String? alreadyAppliedSnapshotId;
  final String? rawDiffPreview;

  bool get isActionable =>
      cannotAutoFixReason == null &&
      (filePatches.isNotEmpty ||
          preRetryCommands.isNotEmpty ||
          directoriesToDelete.isNotEmpty ||
          requiresRebuild ||
          directVersionSynced ||
          alreadyAppliedSnapshotId != null);

  bool get mutatesSourceFiles =>
      filePatches.isNotEmpty || alreadyAppliedSnapshotId != null;

  String get diffPreview {
    if (rawDiffPreview != null && rawDiffPreview!.trim().isNotEmpty) {
      return rawDiffPreview!.trim();
    }
    return filePatches.map((patch) => patch.toUnifiedDiff()).join('\n\n');
  }

  Map<String, Object?> toJson() => {
    'strategy': strategy.name,
    'ruleId': ruleId,
    'diagnosisSummary': diagnosisSummary,
    'category': category.name,
    'confidence': confidence,
    'filePatches': [for (final patch in filePatches) patch.toJson()],
    'preRetryCommands': [for (final cmd in preRetryCommands) cmd.toJson()],
    'directoriesToDelete': directoriesToDelete,
    'cannotAutoFixReason': cannotAutoFixReason,
    'requiresRebuild': requiresRebuild,
    'requiresVersionSync': requiresVersionSync,
    'directVersionSynced': directVersionSynced,
    'newVersionCode': newVersionCode,
    'newBuildNumber': newBuildNumber,
    'providerLabel': providerLabel,
    'alreadyAppliedSnapshotId': alreadyAppliedSnapshotId,
    'rawDiffPreview': rawDiffPreview,
  };

  factory ReleaseFixProposal.fromJson(Map<String, Object?> json) =>
      ReleaseFixProposal(
        strategy: ReleaseHealStrategy.fromName(json['strategy']?.toString()),
        ruleId: json['ruleId']?.toString() ?? '',
        diagnosisSummary: json['diagnosisSummary']?.toString() ?? '',
        category: ReleaseErrorCategory.fromName(json['category']?.toString()),
        confidence: json['confidence'] is num
            ? (json['confidence']! as num).toDouble()
            : 0.0,
        filePatches: json['filePatches'] is List
            ? (json['filePatches']! as List)
                  .whereType<Map>()
                  .map(
                    (e) => ReleaseFilePatch.fromJson(
                      Map<String, Object?>.from(e),
                    ),
                  )
                  .toList()
            : const [],
        preRetryCommands: json['preRetryCommands'] is List
            ? (json['preRetryCommands']! as List)
                  .whereType<Map>()
                  .map(
                    (e) => ReleaseMaintenanceCommand.fromJson(
                      Map<String, Object?>.from(e),
                    ),
                  )
                  .toList()
            : const [],
        directoriesToDelete: json['directoriesToDelete'] is List
            ? (json['directoriesToDelete']! as List)
                  .map((e) => '$e')
                  .toList()
            : const [],
        cannotAutoFixReason: json['cannotAutoFixReason']?.toString(),
        requiresRebuild: json['requiresRebuild'] == true,
        requiresVersionSync: json['requiresVersionSync'] == true,
        directVersionSynced: json['directVersionSynced'] == true,
        newVersionCode: json['newVersionCode'] is num
            ? (json['newVersionCode']! as num).toInt()
            : null,
        newBuildNumber: json['newBuildNumber'] is num
            ? (json['newBuildNumber']! as num).toInt()
            : null,
        providerLabel: json['providerLabel']?.toString() ?? '',
        alreadyAppliedSnapshotId: json['alreadyAppliedSnapshotId']?.toString(),
        rawDiffPreview: json['rawDiffPreview']?.toString(),
      );
}

/// Result of classifying raw command/build output.
class ReleaseErrorDiagnosis {
  const ReleaseErrorDiagnosis({
    required this.category,
    required this.ruleId,
    required this.fingerprint,
    required this.title,
    required this.summary,
    required this.isExcluded,
    this.exclusionReason,
    this.matchedLines = const [],
    this.suggestedTier = 2,
    this.extractedMetadata = const {},
  });

  final ReleaseErrorCategory category;
  final String ruleId;
  final String fingerprint;
  final String title;
  final String summary;
  final bool isExcluded;
  final String? exclusionReason;
  final List<String> matchedLines;

  /// `0` = excluded, `1` = deterministic playbook, `2` = AI source diagnosis.
  final int suggestedTier;
  final Map<String, String> extractedMetadata;

  bool get autoFixAllowed => !isExcluded && !category.isExcluded;

  Map<String, Object?> toJson() => {
    'category': category.name,
    'ruleId': ruleId,
    'fingerprint': fingerprint,
    'title': title,
    'summary': summary,
    'isExcluded': isExcluded,
    'exclusionReason': exclusionReason,
    'matchedLines': matchedLines,
    'suggestedTier': suggestedTier,
    'extractedMetadata': extractedMetadata,
  };

  factory ReleaseErrorDiagnosis.fromJson(Map<String, Object?> json) =>
      ReleaseErrorDiagnosis(
        category: ReleaseErrorCategory.fromName(json['category']?.toString()),
        ruleId: json['ruleId']?.toString() ?? '',
        fingerprint: json['fingerprint']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        summary: json['summary']?.toString() ?? '',
        isExcluded: json['isExcluded'] == true,
        exclusionReason: json['exclusionReason']?.toString(),
        matchedLines: json['matchedLines'] is List
            ? (json['matchedLines']! as List).map((e) => '$e').toList()
            : const [],
        suggestedTier: json['suggestedTier'] is num
            ? (json['suggestedTier']! as num).toInt()
            : 2,
        extractedMetadata: json['extractedMetadata'] is Map
            ? (json['extractedMetadata']! as Map).map(
                (k, v) => MapEntry(k.toString(), v.toString()),
              )
            : const {},
      );
}

/// Record of one self-healing attempt within an incident.
class ReleaseHealAttemptRecord {
  const ReleaseHealAttemptRecord({
    required this.attemptNumber,
    required this.strategy,
    required this.ruleId,
    required this.summary,
    required this.outcome,
    required this.timestamp,
    this.commandsRun = const [],
    this.filesModified = const [],
    this.diffPreview = '',
    this.snapshotId,
    this.durationMs = 0,
    this.errorMessage,
  });

  final int attemptNumber;
  final ReleaseHealStrategy strategy;
  final String ruleId;
  final String summary;
  final ReleaseHealAttemptOutcome outcome;
  final DateTime timestamp;
  final List<String> commandsRun;
  final List<String> filesModified;
  final String diffPreview;
  final String? snapshotId;
  final int durationMs;
  final String? errorMessage;

  ReleaseHealAttemptSummary toSummary() => ReleaseHealAttemptSummary(
    attemptNumber: attemptNumber,
    strategy: strategy,
    ruleId: ruleId,
    summary: summary,
    outcome: outcome,
    filesModified: filesModified,
    snapshotId: snapshotId,
  );

  ReleaseHealAttemptRecord copyWith({
    ReleaseHealAttemptOutcome? outcome,
    String? errorMessage,
    int? durationMs,
  }) {
    return ReleaseHealAttemptRecord(
      attemptNumber: attemptNumber,
      strategy: strategy,
      ruleId: ruleId,
      summary: summary,
      outcome: outcome ?? this.outcome,
      timestamp: timestamp,
      commandsRun: commandsRun,
      filesModified: filesModified,
      diffPreview: diffPreview,
      snapshotId: snapshotId,
      durationMs: durationMs ?? this.durationMs,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }

  Map<String, Object?> toJson() => {
    'attemptNumber': attemptNumber,
    'strategy': strategy.name,
    'ruleId': ruleId,
    'summary': summary,
    'outcome': outcome.name,
    'timestamp': timestamp.toUtc().toIso8601String(),
    'commandsRun': commandsRun,
    'filesModified': filesModified,
    'diffPreview': diffPreview,
    'snapshotId': snapshotId,
    'durationMs': durationMs,
    'errorMessage': errorMessage,
  };

  factory ReleaseHealAttemptRecord.fromJson(Map<String, Object?> json) =>
      ReleaseHealAttemptRecord(
        attemptNumber: json['attemptNumber'] is num
            ? (json['attemptNumber']! as num).toInt()
            : 1,
        strategy: ReleaseHealStrategy.fromName(json['strategy']?.toString()),
        ruleId: json['ruleId']?.toString() ?? '',
        summary: json['summary']?.toString() ?? '',
        outcome: ReleaseHealAttemptOutcome.fromName(
          json['outcome']?.toString(),
        ),
        timestamp:
            DateTime.tryParse(json['timestamp']?.toString() ?? '')?.toLocal() ??
            DateTime.now(),
        commandsRun: json['commandsRun'] is List
            ? (json['commandsRun']! as List).map((e) => '$e').toList()
            : const [],
        filesModified: json['filesModified'] is List
            ? (json['filesModified']! as List).map((e) => '$e').toList()
            : const [],
        diffPreview: json['diffPreview']?.toString() ?? '',
        snapshotId: json['snapshotId']?.toString(),
        durationMs: json['durationMs'] is num
            ? (json['durationMs']! as num).toInt()
            : 0,
        errorMessage: json['errorMessage']?.toString(),
      );
}

/// Compact summary embedded directly in [ReleaseWorkflowStepRun] for UI & relay.
class ReleaseHealAttemptSummary {
  const ReleaseHealAttemptSummary({
    required this.attemptNumber,
    required this.strategy,
    required this.ruleId,
    required this.summary,
    required this.outcome,
    this.filesModified = const [],
    this.snapshotId,
  });

  final int attemptNumber;
  final ReleaseHealStrategy strategy;
  final String ruleId;
  final String summary;
  final ReleaseHealAttemptOutcome outcome;
  final List<String> filesModified;
  final String? snapshotId;

  Map<String, Object?> toJson() => {
    'attemptNumber': attemptNumber,
    'strategy': strategy.name,
    'ruleId': ruleId,
    'summary': summary,
    'outcome': outcome.name,
    'filesModified': filesModified,
    'snapshotId': snapshotId,
  };

  factory ReleaseHealAttemptSummary.fromJson(Map<String, Object?> json) =>
      ReleaseHealAttemptSummary(
        attemptNumber: json['attemptNumber'] is num
            ? (json['attemptNumber']! as num).toInt()
            : 1,
        strategy: ReleaseHealStrategy.fromName(json['strategy']?.toString()),
        ruleId: json['ruleId']?.toString() ?? '',
        summary: json['summary']?.toString() ?? '',
        outcome: ReleaseHealAttemptOutcome.fromName(
          json['outcome']?.toString(),
        ),
        filesModified: json['filesModified'] is List
            ? (json['filesModified']! as List).map((e) => '$e').toList()
            : const [],
        snapshotId: json['snapshotId']?.toString(),
      );
}

/// Persistent incident record stored in the Release Error Ledger.
class ReleaseErrorRecord {
  const ReleaseErrorRecord({
    required this.id,
    required this.timestamp,
    required this.projectPath,
    required this.projectName,
    required this.platform,
    required this.flowSource,
    required this.stepLabel,
    required this.command,
    required this.category,
    required this.ruleId,
    required this.fingerprint,
    required this.title,
    required this.summary,
    required this.logExcerpt,
    required this.isExcluded,
    required this.finalOutcome,
    this.exitCode,
    this.exclusionReason,
    this.healAttempts = const [],
    this.pendingProposal,
  });

  final String id;
  final DateTime timestamp;
  final String projectPath;
  final String projectName;
  final ReleaseHealPlatform platform;
  final ReleaseHealFlowSource flowSource;
  final String stepLabel;
  final String command;
  final int? exitCode;
  final ReleaseErrorCategory category;
  final String ruleId;
  final String fingerprint;
  final String title;
  final String summary;
  final String logExcerpt;
  final bool isExcluded;
  final String? exclusionReason;
  final List<ReleaseHealAttemptRecord> healAttempts;
  final ReleaseErrorFinalOutcome finalOutcome;
  final ReleaseFixProposal? pendingProposal;

  String? get latestSnapshotId {
    for (final attempt in healAttempts.reversed) {
      if (attempt.snapshotId != null &&
          attempt.snapshotId!.isNotEmpty &&
          attempt.outcome != ReleaseHealAttemptOutcome.rolledBack) {
        return attempt.snapshotId;
      }
    }
    return null;
  }

  ReleaseErrorRecord copyWith({
    ReleaseErrorCategory? category,
    String? ruleId,
    String? title,
    String? summary,
    List<ReleaseHealAttemptRecord>? healAttempts,
    ReleaseErrorFinalOutcome? finalOutcome,
    ReleaseFixProposal? pendingProposal,
    bool clearPendingProposal = false,
  }) {
    return ReleaseErrorRecord(
      id: id,
      timestamp: timestamp,
      projectPath: projectPath,
      projectName: projectName,
      platform: platform,
      flowSource: flowSource,
      stepLabel: stepLabel,
      command: command,
      exitCode: exitCode,
      category: category ?? this.category,
      ruleId: ruleId ?? this.ruleId,
      fingerprint: fingerprint,
      title: title ?? this.title,
      summary: summary ?? this.summary,
      logExcerpt: logExcerpt,
      isExcluded: isExcluded,
      exclusionReason: exclusionReason,
      healAttempts: healAttempts ?? this.healAttempts,
      finalOutcome: finalOutcome ?? this.finalOutcome,
      pendingProposal: clearPendingProposal
          ? null
          : pendingProposal ?? this.pendingProposal,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'timestamp': timestamp.toUtc().toIso8601String(),
    'projectPath': projectPath,
    'projectName': projectName,
    'platform': platform.name,
    'flowSource': flowSource.name,
    'stepLabel': stepLabel,
    'command': command,
    'exitCode': exitCode,
    'category': category.name,
    'ruleId': ruleId,
    'fingerprint': fingerprint,
    'title': title,
    'summary': summary,
    'logExcerpt': logExcerpt,
    'isExcluded': isExcluded,
    'exclusionReason': exclusionReason,
    'healAttempts': [for (final attempt in healAttempts) attempt.toJson()],
    'finalOutcome': finalOutcome.name,
    'pendingProposal': pendingProposal?.toJson(),
  };

  factory ReleaseErrorRecord.fromJson(Map<String, Object?> json) =>
      ReleaseErrorRecord(
        id: json['id']?.toString() ?? '',
        timestamp:
            DateTime.tryParse(json['timestamp']?.toString() ?? '')?.toLocal() ??
            DateTime.now(),
        projectPath: json['projectPath']?.toString() ?? '',
        projectName: json['projectName']?.toString() ?? '',
        platform: ReleaseHealPlatform.fromName(json['platform']?.toString()),
        flowSource: ReleaseHealFlowSource.fromName(
          json['flowSource']?.toString(),
        ),
        stepLabel: json['stepLabel']?.toString() ?? '',
        command: json['command']?.toString() ?? '',
        exitCode: json['exitCode'] is num
            ? (json['exitCode']! as num).toInt()
            : null,
        category: ReleaseErrorCategory.fromName(json['category']?.toString()),
        ruleId: json['ruleId']?.toString() ?? '',
        fingerprint: json['fingerprint']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        summary: json['summary']?.toString() ?? '',
        logExcerpt: json['logExcerpt']?.toString() ?? '',
        isExcluded: json['isExcluded'] == true,
        exclusionReason: json['exclusionReason']?.toString(),
        healAttempts: json['healAttempts'] is List
            ? (json['healAttempts']! as List)
                  .whereType<Map>()
                  .map(
                    (e) => ReleaseHealAttemptRecord.fromJson(
                      Map<String, Object?>.from(e),
                    ),
                  )
                  .toList()
            : const [],
        finalOutcome: ReleaseErrorFinalOutcome.fromName(
          json['finalOutcome']?.toString(),
        ),
        pendingProposal: json['pendingProposal'] is Map
            ? ReleaseFixProposal.fromJson(
                Map<String, Object?>.from(json['pendingProposal']! as Map),
              )
            : null,
      );

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());
}

/// Aggregated insights computed from [ReleaseErrorLedgerStore].
class ReleaseErrorStats {
  const ReleaseErrorStats({
    required this.totalErrors,
    required this.autoFixedCount,
    required this.fixedWithApprovalCount,
    required this.excludedCount,
    required this.unresolvedCount,
    required this.countsByCategory,
    required this.topRules,
  });

  final int totalErrors;
  final int autoFixedCount;
  final int fixedWithApprovalCount;
  final int excludedCount;
  final int unresolvedCount;
  final Map<ReleaseErrorCategory, int> countsByCategory;
  final List<({String ruleId, ReleaseErrorCategory category, int count})>
  topRules;

  int get resolvedCount => autoFixedCount + fixedWithApprovalCount;
  int get eligibleForHealCount => totalErrors - excludedCount;

  double get healSuccessRate =>
      eligibleForHealCount <= 0 ? 0.0 : resolvedCount / eligibleForHealCount;
}

/// Input context for running a command/step under self-healing supervision.
class ReleaseHealContext {
  const ReleaseHealContext({
    required this.projectPath,
    required this.projectName,
    required this.platform,
    required this.flowSource,
    required this.stepLabel,
    required this.commandLabel,
    this.isUploadStep = false,
    this.enableAutoHeal,
    this.autonomyOverride,
    this.queryLatestAndroidVersionCode,
    this.queryLatestIosBuildNumber,
    this.currentVersionCode,
    this.currentBuildNumber,
    this.targetVersionName,
    this.targetVersionCode,
    this.geminiApiKeyOverride,
  });

  final String projectPath;
  final String projectName;
  final ReleaseHealPlatform platform;
  final ReleaseHealFlowSource flowSource;
  final String stepLabel;
  final String commandLabel;

  /// Upload steps never perform blind network retries without store verification.
  final bool isUploadStep;
  final bool? enableAutoHeal;
  final ReleaseHealAutonomyMode? autonomyOverride;
  final Future<int?> Function()? queryLatestAndroidVersionCode;
  final Future<int?> Function()? queryLatestIosBuildNumber;
  final int? currentVersionCode;
  final int? currentBuildNumber;
  final String? targetVersionName;
  final int? targetVersionCode;
  final String? geminiApiKeyOverride;
}

/// Output from one attempt of the caller's execution closure.
class HealedAttemptOutput<T> {
  const HealedAttemptOutput({
    required this.succeeded,
    required this.output,
    this.value,
    this.exitCode,
    this.errorMessage,
  });

  final bool succeeded;
  final T? value;
  final String output;
  final int? exitCode;
  final String? errorMessage;
}

/// Mutation metadata passed back to workflows after a fix is applied.
class ReleaseHealMutation {
  const ReleaseHealMutation({
    required this.diagnosis,
    required this.proposal,
    required this.modifiedFiles,
    required this.commandsExecuted,
    this.snapshotId,
  });

  final ReleaseErrorDiagnosis diagnosis;
  final ReleaseFixProposal proposal;
  final List<String> modifiedFiles;
  final List<String> commandsExecuted;
  final String? snapshotId;
}

/// Mutable runtime state passed to each retry iteration.
class ReleaseHealRuntimeState {
  ReleaseHealRuntimeState({this.versionCode, this.buildNumber});

  int? versionCode;
  int? buildNumber;
  bool needsRebuildBeforeUpload = false;
  bool directVersionSynced = false;
  final List<String> mutatedFiles = <String>[];
}

/// Final outcome returned by [ReleaseAutoHealerService.runWithHealing].
class HealedExecutionResult<T> {
  const HealedExecutionResult({
    required this.succeeded,
    required this.attemptsRun,
    this.value,
    this.lastOutput = '',
    this.lastExitCode,
    this.lastErrorMessage,
    this.diagnosis,
    this.errorRecord,
    this.healAttempts = const [],
  });

  final bool succeeded;
  final int attemptsRun;
  final T? value;
  final String lastOutput;
  final int? lastExitCode;
  final String? lastErrorMessage;
  final ReleaseErrorDiagnosis? diagnosis;
  final ReleaseErrorRecord? errorRecord;
  final List<ReleaseHealAttemptRecord> healAttempts;

  List<ReleaseHealAttemptSummary> get attemptSummaries => [
    for (final attempt in healAttempts) attempt.toSummary(),
  ];
}

/// Input for recording a failure without looping inside `runWithHealing`.
class ReleaseFailureInput {
  const ReleaseFailureInput({
    required this.context,
    required this.output,
    this.exitCode,
    this.errorMessage,
  });

  final ReleaseHealContext context;
  final String output;
  final int? exitCode;
  final String? errorMessage;
}

typedef ReleaseFixApprovalCallback =
    Future<ReleaseFixApprovalDecision> Function(
      ReleaseErrorDiagnosis diagnosis,
      ReleaseFixProposal proposal,
    );
