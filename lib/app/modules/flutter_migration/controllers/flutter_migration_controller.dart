import 'dart:async';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_auto_healer_service.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

import '../models/migration_models.dart';
import '../models/migration_profile.dart';
import '../services/managed_toolchain_service.dart';
import '../services/migration_process_runner.dart';
import '../services/migration_project_scanner.dart';
import '../services/migration_project_source.dart';
import '../services/migration_verification_service.dart';
import '../services/migration_workspace_applier.dart';
import '../services/resumable_archive_downloader.dart';

/// Wizard tabs inside the Migration Flutter Android workspace.
enum MigrationWorkspaceStep { projects, toolchain, diffApply, verify }

/// Owns all state and orchestration for the Migration Flutter Android module,
/// completely decoupled from `HomeController`.
class FlutterMigrationController extends ChangeNotifier {
  FlutterMigrationController({
    MigrationProjectSource? projectSource,
    ManagedToolchainService? toolchainService,
    MigrationProjectScanner? scanner,
    MigrationWorkspaceApplier? workspaceApplier,
    MigrationVerificationService? verificationService,
    ReleaseAutoHealerService? autoHealer,
    bool? macStoreMode,
  }) : _projectSource = projectSource ?? MigrationProjectSource(),
       _toolchainService = toolchainService ?? ManagedToolchainService(),
       _scanner = scanner ?? const MigrationProjectScanner(),
       _workspaceApplier = workspaceApplier ?? MigrationWorkspaceApplier(),
       _autoHealer = autoHealer,
       isMacStoreMode = macStoreMode ?? isMacStoreBuild {
    _verificationService =
        verificationService ??
        MigrationVerificationService(
          toolchainService: _toolchainService,
          workspaceApplier: _workspaceApplier,
        );
    _selectedProfile = MigrationProfileRegistry.profiles.first;
    _selectedVerificationSteps = Set<MigrationVerificationStep>.from(
      _selectedProfile.defaultVerificationSteps,
    );
  }

  final MigrationProjectSource _projectSource;
  final ManagedToolchainService _toolchainService;
  final MigrationProjectScanner _scanner;
  final MigrationWorkspaceApplier _workspaceApplier;
  late final MigrationVerificationService _verificationService;
  final ReleaseAutoHealerService? _autoHealer;
  final bool isMacStoreMode;

  MigrationWorkspaceStep _activeStep = MigrationWorkspaceStep.projects;
  late MigrationProfile _selectedProfile;
  List<MigrationProjectCandidate> _candidates = const [];
  final Set<String> _selectedProjectPaths = <String>{};

  ToolchainStatusSnapshot? _toolchainSnapshot;
  ToolchainInstallProgress? _installProgress;
  final List<String> _toolchainLogs = <String>[];
  String _toolchainVerifySummary = '';
  bool _toolchainVerifiedOk = false;
  bool _lastInstallWasCancelled = false;

  final Map<String, MigrationProjectInspection> _inspections = {};
  final Map<String, Set<String>> _enabledGroupsByProject = {};
  final Map<String, MigrationApplyReport> _applyReports = {};
  final Map<String, MigrationUndoReport> _undoReports = {};
  final Map<String, List<MigrationBackupRunSummary>> _backupRuns = {};
  final Map<String, MigrationVerificationReport> _verificationReports = {};
  final Map<String, Map<MigrationVerificationStep, List<String>>>
  _liveStepLogs = {};

  late Set<MigrationVerificationStep> _selectedVerificationSteps;
  bool _verifyBuildOnStagingCopy = false;

  bool _initialized = false;
  bool _isLoadingProjects = false;
  bool _isCheckingToolchain = false;
  bool _isInstallingToolchain = false;
  bool _isVerifyingToolchain = false;
  bool _isScanning = false;
  bool _isApplying = false;
  bool _isVerifying = false;
  bool _isAutoHealing = false;
  String _statusBanner = '';
  String _errorBanner = '';

  MigrationCancellationToken? _activeCancellation;

  // --- Read-only getters ---
  MigrationWorkspaceStep get activeStep => _activeStep;
  MigrationProfile get selectedProfile => _selectedProfile;
  List<MigrationProfile> get availableProfiles =>
      MigrationProfileRegistry.profiles;
  List<MigrationProjectCandidate> get candidates => _candidates;
  Set<String> get selectedProjectPaths =>
      Set<String>.unmodifiable(_selectedProjectPaths);
  List<MigrationProjectCandidate> get selectedProjects => _candidates
      .where((c) => _selectedProjectPaths.contains(c.path))
      .toList(growable: false);

  ToolchainStatusSnapshot? get toolchainSnapshot => _toolchainSnapshot;
  ToolchainInstallProgress? get installProgress => _installProgress;
  List<String> get toolchainLogs => List<String>.unmodifiable(_toolchainLogs);
  String get toolchainVerifySummary => _toolchainVerifySummary;
  bool get toolchainVerifiedOk => _toolchainVerifiedOk;
  bool get lastInstallWasCancelled => _lastInstallWasCancelled;

  Map<String, MigrationProjectInspection> get inspections =>
      Map.unmodifiable(_inspections);
  Map<String, MigrationApplyReport> get applyReports =>
      Map.unmodifiable(_applyReports);
  Map<String, MigrationUndoReport> get undoReports =>
      Map.unmodifiable(_undoReports);
  Map<String, List<MigrationBackupRunSummary>> get backupRuns =>
      Map.unmodifiable(_backupRuns);
  Map<String, MigrationVerificationReport> get verificationReports =>
      Map.unmodifiable(_verificationReports);
  Set<MigrationVerificationStep> get selectedVerificationSteps =>
      Set.unmodifiable(_selectedVerificationSteps);
  bool get verifyBuildOnStagingCopy => _verifyBuildOnStagingCopy;

  bool get isLoadingProjects => _isLoadingProjects;
  bool get isCheckingToolchain => _isCheckingToolchain;
  bool get isInstallingToolchain => _isInstallingToolchain;
  bool get isVerifyingToolchain => _isVerifyingToolchain;
  bool get isScanning => _isScanning;
  bool get isApplying => _isApplying;
  bool get isVerifying => _isVerifying;
  bool get isAutoHealing => _isAutoHealing;
  bool get isBusy =>
      _isInstallingToolchain ||
      _isVerifyingToolchain ||
      _isScanning ||
      _isApplying ||
      _isVerifying ||
      _isAutoHealing;
  String get statusBanner => _statusBanner;
  String get errorBanner => _errorBanner;

  bool get canUseAutoHealer =>
      !isMacStoreMode &&
      (_autoHealer != null || Get.isRegistered<ReleaseAutoHealerService>());

  /// Union of compileSdk API levels required across all currently inspected selected projects.
  Set<int> get requiredCompileSdks {
    final apis = <int>{_selectedProfile.defaultCompileSdk};
    for (final path in _selectedProjectPaths) {
      final inspection = _inspections[path];
      if (inspection != null) {
        apis.addAll(
          inspection.requiredAndroidApiLevels(
            _selectedProfile.defaultCompileSdk,
          ),
        );
      }
    }
    return apis;
  }

  bool get anySelectedProjectRequiresNdk {
    for (final path in _selectedProjectPaths) {
      if (_inspections[path]?.requiresNdk == true) return true;
    }
    return false;
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    await refreshProjects();
    // Auto-select active project if present so user can jump straight in.
    final active = _candidates
        .where((c) => c.origin == MigrationProjectOrigin.active)
        .firstOrNull;
    if (active != null && _selectedProjectPaths.isEmpty) {
      _selectedProjectPaths.add(active.path);
      notifyListeners();
    }
    if (!isMacStoreMode) {
      await inspectToolchain();
    }
  }

  void setActiveStep(MigrationWorkspaceStep step) {
    if (_activeStep == step) return;
    _activeStep = step;
    notifyListeners();
  }

  void selectProfile(MigrationProfile profile) {
    if (_selectedProfile.id == profile.id) return;
    _selectedProfile = profile;
    _selectedVerificationSteps = Set<MigrationVerificationStep>.from(
      profile.defaultVerificationSteps,
    );
    _inspections.clear();
    _enabledGroupsByProject.clear();
    _toolchainSnapshot = null;
    _toolchainVerifySummary = '';
    _toolchainVerifiedOk = false;
    notifyListeners();
    if (!isMacStoreMode) {
      unawaited(inspectToolchain());
    }
  }

  Future<void> refreshProjects() async {
    _isLoadingProjects = true;
    _errorBanner = '';
    notifyListeners();
    try {
      _candidates = await _projectSource.loadCandidates();
      // Remove selected paths that no longer exist.
      final validPaths = _candidates.map((c) => c.path).toSet();
      _selectedProjectPaths.removeWhere((p) => !validPaths.contains(p));
      for (final candidate in _candidates) {
        _backupRuns[candidate.path] = await _workspaceApplier.listBackupRuns(
          candidate.path,
        );
      }
    } catch (error) {
      _errorBanner = 'Không nạp được danh sách project: $error';
    } finally {
      _isLoadingProjects = false;
      notifyListeners();
    }
  }

  void toggleProjectSelection(String projectPath, bool selected) {
    if (selected) {
      _selectedProjectPaths.add(projectPath);
    } else {
      _selectedProjectPaths.remove(projectPath);
    }
    notifyListeners();
  }

  void selectAllProjects(bool selectAll) {
    _selectedProjectPaths.clear();
    if (selectAll) {
      _selectedProjectPaths.addAll(_candidates.map((c) => c.path));
    }
    notifyListeners();
  }

  Future<void> pickAndAddFolder() async {
    _errorBanner = '';
    final outcome = await _projectSource.pickAndAddProject();
    if (outcome.error != null) {
      _errorBanner = outcome.error!;
      notifyListeners();
      return;
    }
    final candidate = outcome.candidate;
    if (candidate == null) return;
    await refreshProjects();
    _selectedProjectPaths.add(candidate.path);
    _statusBanner = 'Đã thêm project ${candidate.name}.';
    notifyListeners();
  }

  Future<void> inspectToolchain({bool fetchRemoteCatalog = false}) async {
    if (isMacStoreMode) return;
    _isCheckingToolchain = true;
    _errorBanner = '';
    notifyListeners();
    try {
      _toolchainSnapshot = await _toolchainService.inspectToolchain(
        profile: _selectedProfile,
        requiredCompileSdks: requiredCompileSdks,
        requiresNdk: anySelectedProjectRequiresNdk,
        fetchRemoteCatalog: fetchRemoteCatalog,
      );
    } catch (error) {
      _errorBanner = 'Lỗi kiểm tra toolchain: $error';
    } finally {
      _isCheckingToolchain = false;
      notifyListeners();
    }
  }

  /// Loads Android SDK licenses that must be read and explicitly accepted by the
  /// user before installing Android SDK packages.
  Future<List<AndroidLicenseAgreement>> loadPendingAndroidLicenses() {
    return _toolchainService.loadRequiredAndroidLicenses(
      profile: _selectedProfile,
      requiredCompileSdks: requiredCompileSdks,
      requiresNdk: anySelectedProjectRequiresNdk,
    );
  }

  Future<bool> installMissingToolchain({
    required Set<String> acceptedLicenseIds,
    bool resetPartialDownloads = false,
  }) async {
    if (isMacStoreMode) {
      _errorBanner =
          'Bản Mac App Store không cài toolchain cục bộ. Hãy dùng bản AMC Desktop cài trực tiếp.';
      notifyListeners();
      return false;
    }
    _isInstallingToolchain = true;
    _lastInstallWasCancelled = false;
    _errorBanner = '';
    _statusBanner = 'Đang cài đặt bộ công cụ cho ${_selectedProfile.displayName}…';
    _activeCancellation = MigrationCancellationToken();
    notifyListeners();

    try {
      _toolchainSnapshot = await _toolchainService.installMissingTools(
        profile: _selectedProfile,
        requiredCompileSdks: requiredCompileSdks,
        requiresNdk: anySelectedProjectRequiresNdk,
        acceptedLicenseIds: acceptedLicenseIds,
        resetPartialDownloads: resetPartialDownloads,
        cancellationToken: _activeCancellation,
        onProgress: (progress) {
          _installProgress = progress;
          notifyListeners();
        },
        onLogLine: (line) {
          _appendToolchainLog(line);
          notifyListeners();
        },
      );
      _statusBanner = 'Đã hoàn tất cài đặt công cụ cho ${_selectedProfile.displayName}.';
      return true;
    } on AndroidLicenseRequiredException {
      rethrow;
    } on ToolchainDownloadException catch (error) {
      if (error.isCancelled) {
        _lastInstallWasCancelled = true;
        _statusBanner = error.message;
      } else {
        _errorBanner = error.message;
      }
      return false;
    } catch (error) {
      _errorBanner = 'Cài đặt công cụ lỗi: $error';
      return false;
    } finally {
      _isInstallingToolchain = false;
      _installProgress = null;
      _activeCancellation = null;
      notifyListeners();
    }
  }

  void cancelActiveOperation() {
    _activeCancellation?.cancel();
  }

  Future<void> verifyToolchain() async {
    if (isMacStoreMode) return;
    _isVerifyingToolchain = true;
    _errorBanner = '';
    _toolchainVerifySummary = '';
    _activeCancellation = MigrationCancellationToken();
    notifyListeners();

    try {
      final snapshot =
          _toolchainSnapshot ??
          await _toolchainService.inspectToolchain(
            profile: _selectedProfile,
            requiredCompileSdks: requiredCompileSdks,
            requiresNdk: anySelectedProjectRequiresNdk,
          );
      _toolchainSnapshot = snapshot;
      final samplePath = _selectedProjectPaths.isEmpty
          ? null
          : _selectedProjectPaths.first;
      final res = await _toolchainService.verifyActiveToolchain(
        profile: _selectedProfile,
        snapshot: snapshot,
        sampleProjectPath: samplePath,
        cancellationToken: _activeCancellation,
        onLogLine: (line) {
          _appendToolchainLog(line);
          notifyListeners();
        },
      );
      _toolchainVerifiedOk = res.ok;
      _toolchainVerifySummary = res.summary;
      if (!res.ok) {
        _errorBanner = res.summary;
      } else {
        _statusBanner = res.summary;
      }
    } catch (error) {
      _toolchainVerifiedOk = false;
      _errorBanner = 'Xác minh toolchain lỗi: $error';
    } finally {
      _isVerifyingToolchain = false;
      _activeCancellation = null;
      notifyListeners();
    }
  }

  /// Scans every selected project against [_selectedProfile] and refreshes the
  /// required Android SDK packages (e.g. compileSdk 37 on Tôm 360).
  Future<void> scanSelectedProjects({bool navigateToDiff = true}) async {
    if (_selectedProjectPaths.isEmpty) {
      _errorBanner = 'Hãy chọn ít nhất một project Flutter Android để quét.';
      notifyListeners();
      return;
    }

    _isScanning = true;
    _errorBanner = '';
    _statusBanner = 'Đang quét ${_selectedProjectPaths.length} project…';
    notifyListeners();

    try {
      for (final project in selectedProjects) {
        if (isMacStoreMode) {
          await MacStoreRepositoryAccess.restore(project.path);
        }
        final inspection = await _scanner.scanProject(
          projectPath: project.path,
          profile: _selectedProfile,
          projectName: project.name,
        );
        _inspections[project.path] = inspection;
        _enabledGroupsByProject[project.path] = {
          for (final group in inspection.patchGroups)
            if (group.enabledByDefault) group.id,
        };
        _backupRuns[project.path] = await _workspaceApplier.listBackupRuns(
          project.path,
        );
      }

      if (!isMacStoreMode) {
        _toolchainSnapshot = await _toolchainService.inspectToolchain(
          profile: _selectedProfile,
          requiredCompileSdks: requiredCompileSdks,
          requiresNdk: anySelectedProjectRequiresNdk,
        );
      }

      final totalChanges = selectedProjects.fold<int>(
        0,
        (sum, proj) => sum + effectiveChangesFor(proj.path).length,
      );
      final totalReviews = selectedProjects.fold<int>(
        0,
        (sum, proj) => sum + (_inspections[proj.path]?.reviewItems.length ?? 0),
      );
      _statusBanner =
          'Đã quét ${selectedProjects.length} project · $totalChanges file dự kiến vá · '
          '$totalReviews mục cần xem xét.';
      if (navigateToDiff) {
        _activeStep = MigrationWorkspaceStep.diffApply;
      }
    } catch (error) {
      _errorBanner = 'Lỗi khi quét project: $error';
    } finally {
      _isScanning = false;
      notifyListeners();
    }
  }

  Set<String> enabledGroupsFor(String projectPath) {
    return Set<String>.unmodifiable(
      _enabledGroupsByProject[projectPath] ?? const <String>{},
    );
  }

  void togglePatchGroup(String projectPath, String groupId, bool enabled) {
    final set = _enabledGroupsByProject.putIfAbsent(projectPath, () => {});
    if (enabled) {
      set.add(groupId);
    } else {
      set.remove(groupId);
    }
    notifyListeners();
  }

  List<MigrationFileChange> effectiveChangesFor(String projectPath) {
    final inspection = _inspections[projectPath];
    if (inspection == null) return const [];
    return _scanner.composeEffectiveChanges(
      inspection: inspection,
      profile: _selectedProfile,
      enabledGroupIds: _enabledGroupsByProject[projectPath] ?? const {},
    );
  }

  /// Applies enabled patches for all selected projects independently.
  Future<void> applySelectedProjects() async {
    if (_selectedProjectPaths.isEmpty) return;

    _isApplying = true;
    _errorBanner = '';
    _statusBanner = 'Đang áp dụng bản vá cho ${selectedProjects.length} project…';
    notifyListeners();

    var succeededCount = 0;
    var failedCount = 0;
    final runId = 'mig_${DateTime.now().microsecondsSinceEpoch}';

    try {
      for (final project in selectedProjects) {
        final inspection = _inspections[project.path];
        if (inspection == null) continue;
        if (isMacStoreMode) {
          await MacStoreRepositoryAccess.restore(
            project.path,
            requireWrite: true,
          );
        }
        final changes = effectiveChangesFor(project.path);
        final report = await _workspaceApplier.applyChanges(
          projectPath: project.path,
          projectName: project.name,
          changes: changes,
          runId: runId,
        );
        _applyReports[project.path] = report;
        _backupRuns[project.path] = await _workspaceApplier.listBackupRuns(
          project.path,
        );
        if (report.succeeded) {
          succeededCount++;
        } else {
          failedCount++;
        }
      }

      _statusBanner =
          'Áp dụng xong: $succeededCount project thành công'
          '${failedCount > 0 ? ', $failedCount project cần xử lý lại' : ''}.';
      if (failedCount > 0) {
        _errorBanner =
            'Một số project không ghi được (xem chi tiết từng project — có thể file đã thay đổi bên ngoài sau khi quét).';
      }
    } catch (error) {
      _errorBanner = 'Lỗi khi áp dụng bản vá: $error';
    } finally {
      _isApplying = false;
      notifyListeners();
    }
  }

  /// Selective content-matched undo for one project (or an incidental build backup).
  Future<MigrationUndoReport> undoProjectRun({
    required String projectPath,
    required String runId,
  }) async {
    _errorBanner = '';
    final report = await _workspaceApplier.undoRun(
      runId: runId,
      projectPath: projectPath,
    );
    _undoReports[projectPath] = report;
    _backupRuns[projectPath] = await _workspaceApplier.listBackupRuns(
      projectPath,
    );
    if (!report.succeeded) {
      _errorBanner = report.errorMessage;
    } else if (report.skippedModifiedFiles.isNotEmpty) {
      _statusBanner =
          'Đã khôi phục ${report.restoredFiles.length} file; bỏ qua '
          '${report.skippedModifiedFiles.length} file đã bị chỉnh sửa sau khi áp dụng '
          '(${report.skippedModifiedFiles.join(', ')}).';
    } else {
      _statusBanner = 'Đã khôi phục ${report.restoredFiles.length} file về trạng thái trước khi vá.';
    }
    notifyListeners();
    return report;
  }

  void toggleVerificationStep(MigrationVerificationStep step, bool enabled) {
    if (enabled) {
      _selectedVerificationSteps.add(step);
    } else {
      _selectedVerificationSteps.remove(step);
    }
    notifyListeners();
  }

  void setVerifyBuildOnStagingCopy(bool value) {
    _verifyBuildOnStagingCopy = value;
    notifyListeners();
  }

  List<String> liveLogsFor(String projectPath, MigrationVerificationStep step) {
    return _liveStepLogs[projectPath]?[step] ?? const [];
  }

  /// Runs selected verification steps per project independently.
  Future<void> verifySelectedProjects() async {
    if (isMacStoreMode) {
      _errorBanner =
          'Bản Mac App Store không chạy lệnh xác minh cục bộ. Hãy dùng bản AMC Desktop cài trực tiếp hoặc Mac build host.';
      notifyListeners();
      return;
    }
    if (_selectedProjectPaths.isEmpty) {
      _errorBanner = 'Hãy chọn ít nhất một project để xác minh.';
      notifyListeners();
      return;
    }
    if (_selectedVerificationSteps.isEmpty) {
      _errorBanner = 'Hãy chọn ít nhất một bước xác minh.';
      notifyListeners();
      return;
    }

    _isVerifying = true;
    _errorBanner = '';
    _activeStep = MigrationWorkspaceStep.verify;
    _activeCancellation = MigrationCancellationToken();
    _statusBanner =
        'Đang xác minh ${selectedProjects.length} project bằng ${_selectedProfile.displayName}…';
    notifyListeners();

    try {
      final toolchain =
          _toolchainSnapshot ??
          await _toolchainService.inspectToolchain(
            profile: _selectedProfile,
            requiredCompileSdks: requiredCompileSdks,
            requiresNdk: anySelectedProjectRequiresNdk,
          );
      _toolchainSnapshot = toolchain;

      var passed = 0;
      var failed = 0;

      for (final project in selectedProjects) {
        if (_activeCancellation?.isCancelled == true) break;
        final inspection =
            _inspections[project.path] ??
            await _scanner.scanProject(
              projectPath: project.path,
              profile: _selectedProfile,
              projectName: project.name,
            );
        _inspections[project.path] = inspection;
        _liveStepLogs[project.path] = {};

        final report = await _verificationService.verifyProject(
          inspection: inspection,
          profile: _selectedProfile,
          toolchain: toolchain,
          selectedSteps: _selectedVerificationSteps,
          verifyBuildOnStagingCopy: _verifyBuildOnStagingCopy,
          cancellationToken: _activeCancellation,
          onStepOutput: (step, line) {
            final bucket = _liveStepLogs[project.path]!.putIfAbsent(
              step,
              () => <String>[],
            );
            bucket.add(line);
            if (bucket.length > 600) bucket.removeAt(0);
            notifyListeners();
          },
        );

        _verificationReports[project.path] = report;
        _backupRuns[project.path] = await _workspaceApplier.listBackupRuns(
          project.path,
        );
        if (report.allPassed) {
          passed++;
        } else {
          failed++;
        }
        notifyListeners();
      }

      _statusBanner =
          'Xác minh xong: $passed đạt${failed > 0 ? ', $failed có lỗi/xung đột' : ''}.';
    } catch (error) {
      _errorBanner = 'Lỗi trong quá trình xác minh: $error';
    } finally {
      _isVerifying = false;
      _activeCancellation = null;
      notifyListeners();
    }
  }

  /// Optional Tier-3 handoff to AMC's ReleaseAutoHealerService (always requiring
  /// explicit user diff approval via [requestApproval]) for fixing residual
  /// post-migration analyze/test/build errors.
  Future<String> runAutoHealForFailedStep({
    required String projectPath,
    required String projectName,
    required MigrationStepResult failedStep,
    required ReleaseFixApprovalCallback requestApproval,
  }) async {
    final healer =
        _autoHealer ??
        (Get.isRegistered<ReleaseAutoHealerService>()
            ? Get.find<ReleaseAutoHealerService>()
            : null);
    if (healer == null) {
      return 'Auto-Healer chưa được kích hoạt trong phiên AMC này.';
    }

    _isAutoHealing = true;
    _errorBanner = '';
    _statusBanner =
        'Đang phân tích lỗi ${failedStep.label} của $projectName qua Auto-Healer…';
    notifyListeners();

    try {
      final res = await healer.runWithHealing<int>(
        context: ReleaseHealContext(
          projectPath: projectPath,
          projectName: projectName,
          platform: ReleaseHealPlatform.android,
          flowSource: ReleaseHealFlowSource.apkBuild,
          stepLabel: 'Migration: ${failedStep.label}',
          commandLabel: failedStep.commandDisplay,
          enableAutoHeal: true,
          autonomyOverride: ReleaseHealAutonomyMode.tieredConfirm,
        ),
        requestApproval: requestApproval,
        execute: (attempt, state) async {
          if (attempt == 1) {
            return HealedAttemptOutput<int>(
              value: failedStep.exitCode,
              succeeded: false,
              exitCode: failedStep.exitCode,
              output: failedStep.output,
            );
          }
          // After user approves a fix, re-run only the failed verification step!
          final inspection = _inspections[projectPath];
          final toolchain = _toolchainSnapshot;
          if (inspection == null || toolchain == null) {
            return const HealedAttemptOutput<int>(
              value: -1,
              succeeded: false,
              exitCode: -1,
              output: 'Thiếu thông tin quét/toolchain để kiểm chứng lại.',
            );
          }
          final recheck = await _verificationService.verifyProject(
            inspection: inspection,
            profile: _selectedProfile,
            toolchain: toolchain,
            selectedSteps: {failedStep.step},
          );
          _verificationReports[projectPath] = recheck;
          final rerunStep = recheck.stepResults.firstOrNull;
          return HealedAttemptOutput<int>(
            value: rerunStep?.exitCode ?? -1,
            succeeded: recheck.allPassed,
            exitCode: rerunStep?.exitCode ?? -1,
            output: rerunStep?.output ?? recheck.conflictSummary,
          );
        },
      );
      final detail = res.lastErrorMessage?.trim() ?? '';
      final msg = res.succeeded
          ? 'Auto-Healer đã sửa và kiểm chứng đạt cho ${failedStep.label} ($projectName).'
          : (detail.isNotEmpty
                ? detail
                : 'Auto-Healer không áp dụng hoặc chưa sửa hết lỗi cho $projectName.');
      _statusBanner = msg;
      return msg;
    } catch (error) {
      _errorBanner = 'Auto-Healer lỗi: $error';
      return _errorBanner;
    } finally {
      _isAutoHealing = false;
      notifyListeners();
    }
  }

  void _appendToolchainLog(String line) {
    _toolchainLogs.add(line);
    if (_toolchainLogs.length > 500) {
      _toolchainLogs.removeAt(0);
    }
  }

  @override
  void dispose() {
    _activeCancellation?.cancel();
    super.dispose();
  }
}
