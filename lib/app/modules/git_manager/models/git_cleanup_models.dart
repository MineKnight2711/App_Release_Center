import '../../disk_cleaner/models/cleaner_item.dart';

enum GitCleanupKind {
  flutterBuild('Flutter build'),
  dartTool('Dart tool cache'),
  pods('CocoaPods (Pods)'),
  nodeModules('Node modules'),
  localPubCache('Local PUB_CACHE'),
  gradleLocal('Local Gradle cache');

  const GitCleanupKind(this.label);

  final String label;
}

/// One rebuildable artifact inside a paused Git repository that AMC can safely
/// remove after explicit user confirmation.
class GitCleanupCandidate {
  GitCleanupCandidate({
    required this.id,
    required this.kind,
    required this.title,
    required this.relativePath,
    required this.absolutePath,
    required this.sizeBytes,
    this.safety = CleanerSafety.safe,
    this.note = '',
    this.selected = true,
  });

  final String id;
  final GitCleanupKind kind;
  final String title;
  final String relativePath;
  final String absolutePath;
  final int sizeBytes;
  final CleanerSafety safety;
  final String note;
  bool selected;
}

/// Preview built before deleting anything when a repository switches to
/// **Tạm dừng**.
class GitCleanupPreview {
  const GitCleanupPreview({
    required this.repoKey,
    required this.repoName,
    required this.repoPath,
    required this.candidates,
    this.skippedNotes = const [],
    this.warnings = const [],
    this.restoreCommands = const [],
  });

  final String repoKey;
  final String repoName;
  final String repoPath;
  final List<GitCleanupCandidate> candidates;
  final List<String> skippedNotes;
  final List<String> warnings;
  final List<String> restoreCommands;

  int get totalBytes =>
      candidates.fold<int>(0, (sum, item) => sum + item.sizeBytes);

  int get selectedBytes => candidates
      .where((item) => item.selected)
      .fold<int>(0, (sum, item) => sum + item.sizeBytes);

  List<GitCleanupCandidate> get selectedCandidates =>
      candidates.where((item) => item.selected).toList(growable: false);
}

/// Outcome returned after executing a confirmed cleanup preview.
class GitCleanupResult {
  const GitCleanupResult({
    required this.freedBytes,
    required this.deletedCount,
    this.errors = const {},
    this.restoreCommands = const [],
  });

  final int freedBytes;
  final int deletedCount;

  /// Map of relative path -> human-readable error for any item that could not
  /// be completely removed.
  final Map<String, String> errors;
  final List<String> restoreCommands;

  bool get completedAll => errors.isEmpty;
}
