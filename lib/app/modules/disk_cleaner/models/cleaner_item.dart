/// The sections the scan sorts its findings into, in the order the page shows
/// them.
enum CleanerGroup {
  projects(
    'Project code (build, .dart_tool, Pods, node_modules)',
    'Output build và cache trong các thư mục code. Build lại / pub get / '
        'pod install sẽ tự tạo lại.',
  ),
  worktrees(
    'Git worktree',
    'Worktree phụ (vd. .claude/worktrees). Xoá worktree KHÔNG xoá nhánh hay '
        'commit.',
  ),
  xcode(
    'Xcode & iOS Simulator',
    'Runtime simulator cũ nằm ngoài Home: xoá trong Xcode → Settings → '
        'Components.',
  ),
  windows(
    'Windows & Hệ thống',
    'Tệp tạm Windows, bộ nhớ đệm GPU/DirectX, crash dump và Thùng rác.',
  ),
  android('Android', 'Emulator, Gradle, Android SDK.'),
  dart('Dart / Flutter cache', 'Cache của Dart analysis server, pub và FVM.'),
  caches(
    'Cache ứng dụng & công cụ',
    'Đóng app tương ứng trước khi xoá cache của nó.',
  ),
  bigFiles(
    'File lớn hơn 1 GB',
    'Chỉ để xem — bấm Finder để tự quyết định.',
    collapsedByDefault: true,
  ),
  overview(
    'Thư mục lớn nhất trong Home',
    'Chỉ để xem, giúp phát hiện chỗ chiếm dung lượng bất thường.',
    collapsedByDefault: true,
  );

  const CleanerGroup(
    this.title,
    this.description, {
    this.collapsedByDefault = false,
  });

  final String title;
  final String description;

  /// The look-only sections start folded: they are long and nothing in them
  /// can be ticked.
  final bool collapsedByDefault;

  /// Platform-appropriate description (e.g. "Explorer" on Windows vs "Finder"
  /// on macOS), optionally tailored to a specific Windows drive.
  String descriptionFor({
    required bool isWindows,
    String? driveLetter,
    bool isSystemDrive = true,
  }) {
    if (!isWindows) return description;
    if (!isSystemDrive && driveLetter != null && driveLetter.isNotEmpty) {
      return switch (this) {
        CleanerGroup.projects =>
          'Output build và cache trong các thư mục code trên ổ $driveLetter: '
              '(Flutter, Node, .NET, Rust). Build / cài gói lại sẽ tự tạo lại.',
        CleanerGroup.windows =>
          'Thùng rác, thư mục tạm và bộ nhớ đệm nằm trên ổ $driveLetter:.',
        CleanerGroup.bigFiles =>
          'Các tệp lớn hơn 1 GB trên ổ $driveLetter: — bấm Explorer để mở và '
              'tự quyết định.',
        CleanerGroup.overview =>
          'Chỉ để xem, giúp phát hiện thư mục chiếm dung lượng lớn nhất trên '
              'ổ $driveLetter:.',
        _ => description,
      };
    }
    return switch (this) {
      CleanerGroup.projects =>
        'Output build và cache trong các thư mục code (Flutter, Node, .NET, '
            'Rust, Gradle). Build / cài gói lại sẽ tự tạo lại.',
      CleanerGroup.bigFiles =>
        'Chỉ để xem — bấm Explorer để mở vị trí file và tự quyết định.',
      CleanerGroup.overview =>
        'Chỉ để xem, giúp phát hiện thư mục trong User Profile chiếm dung lượng bất thường.',
      _ => description,
    };
  }
}

/// How much thought an item deserves before it goes.
enum CleanerSafety {
  /// Rebuilt on its own, nothing to lose but time.
  safe('An toàn'),

  /// Comes back, but costs a download or a setup step, or holds something
  /// worth a look first.
  caution('Cẩn thận'),

  /// Deleting it loses work that exists nowhere else.
  review('Xem kỹ'),

  /// Shown for information only; the tool never deletes it.
  info('Chỉ xem');

  const CleanerSafety(this.label);

  final String label;
}

/// What cleaning an item does.
sealed class CleanerAction {
  const CleanerAction();
}

/// Look-only: no button deletes it.
final class NoCleanerAction extends CleanerAction {
  const NoCleanerAction();
}

/// Deletes each path outright.
final class RemovePathsAction extends CleanerAction {
  const RemovePathsAction(this.paths);

  final List<String> paths;
}

/// Empties each folder, keeping the folder itself (the Trash).
final class RemoveContentsAction extends CleanerAction {
  const RemoveContentsAction(this.paths);

  final List<String> paths;
}

/// One command of a [RunCommandsAction].
class CleanerCommandStep {
  const CleanerCommandStep(this.argv, {this.ignoreErrors = false});

  final List<String> argv;

  /// A failing step that only prepares the next one (shutting simulators down
  /// before erasing them) should not stop the run.
  final bool ignoreErrors;
}

/// Hands the work to the tool that owns the data (`simctl`, `brew`, `git`).
final class RunCommandsAction extends CleanerAction {
  const RunCommandsAction(this.steps);

  final List<CleanerCommandStep> steps;

  String get commandLine => steps.map((s) => s.argv.join(' ')).join(' && ');
}

/// `git worktree remove --force`, so git forgets the worktree as well.
final class RemoveWorktreeAction extends CleanerAction {
  const RemoveWorktreeAction({required this.repo, required this.path});

  final String repo;
  final String path;
}

enum CleanerItemStatus { measuring, ready, cleaning, done, error }

/// One line of the result list: something the scan found and could free.
///
/// Mutable on purpose: its size arrives after it is listed, and its status
/// moves along as it is cleaned, while the page keeps showing the same row.
class CleanerItem {
  CleanerItem({
    required this.id,
    required this.group,
    required this.title,
    this.sub = '',
    this.paths = const [],
    this.safety = CleanerSafety.safe,
    this.note = '',
    this.action = const NoCleanerAction(),
    this.size,
    this.minSize = 0,
    this.status = CleanerItemStatus.ready,
  });

  final String id;
  final CleanerGroup group;
  final String title;
  final String sub;
  final List<String> paths;
  final CleanerSafety safety;
  final String note;
  final CleanerAction action;

  /// Below this size the item is dropped once measured: a 2 MB app cache is
  /// noise in a list meant to find gigabytes.
  final int minSize;

  int? size;
  CleanerItemStatus status;
  int? freed;
  String? error;

  bool get canClean => action is! NoCleanerAction;

  /// Whether it can be ticked right now.
  bool get isCleanable =>
      canClean &&
      (status == CleanerItemStatus.ready || status == CleanerItemStatus.error);

  String? get commandLine => switch (action) {
    RunCommandsAction(:final commandLine) => commandLine,
    _ => null,
  };
}

/// The volume Home lives on.
class DiskUsage {
  const DiskUsage({
    required this.total,
    required this.used,
    required this.free,
    this.volumeLabel = '',
  });

  static const empty = DiskUsage(total: 0, used: 0, free: 0);

  final int total;
  final int used;
  final int free;

  /// Optional OS volume identifier (e.g. `C:` on Windows).
  final String volumeLabel;
}

/// Hardware / mount classification for a Windows drive volume.
enum WindowsDriveKind { fixed, removable, network, other }

/// One ready Windows drive volume (e.g. `C:\`, `E:\ Extra`, `F:\ Fantasy`).
class WindowsDriveInfo {
  const WindowsDriveInfo({
    required this.letter,
    required this.rootPath,
    required this.total,
    required this.used,
    required this.free,
    this.label = '',
    this.kind = WindowsDriveKind.fixed,
    this.isSystemDrive = false,
  });

  /// Single uppercase drive letter (e.g. `'C'`, `'E'`).
  final String letter;

  /// Root path on disk (e.g. `C:\`, `E:\`).
  final String rootPath;

  final int total;
  final int used;
  final int free;

  /// Windows volume label if configured (e.g. `'Extra'`, `'Fantasy'`).
  final String label;

  final WindowsDriveKind kind;

  /// True for the drive hosting the user's profile (`%USERPROFILE%`).
  final bool isSystemDrive;

  String get displayName =>
      label.isEmpty ? 'Ổ $letter:' : '$label ($letter:)';

  double get usedRatio => total > 0 ? (used / total).clamp(0.0, 1.0) : 0.0;

  DiskUsage toDiskUsage() => DiskUsage(
    total: total,
    used: used,
    free: free,
    volumeLabel: label.isEmpty ? '$letter:' : '$letter: · $label',
  );

  WindowsDriveInfo copyWith({
    int? total,
    int? used,
    int? free,
    String? label,
    bool? isSystemDrive,
  }) => WindowsDriveInfo(
    letter: letter,
    rootPath: rootPath,
    total: total ?? this.total,
    used: used ?? this.used,
    free: free ?? this.free,
    label: label ?? this.label,
    kind: kind,
    isSystemDrive: isSystemDrive ?? this.isSystemDrive,
  );
}

/// Decimal units, the way Finder counts.
String formatBytes(int? bytes) {
  if (bytes == null) return '—';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value.abs() >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  return unit < 2
      ? '${value.truncate()} ${units[unit]}'
      : '${value.toStringAsFixed(1)} ${units[unit]}';
}
