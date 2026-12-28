import 'dart:convert';

/// High-level product category for a repository in AMC's Git Manager catalog.
enum GitRepoGroup {
  mobileApp('mobile_app', 'Mobile App'),
  miniApp('mini_app', 'Mini App'),
  kiosk('kiosk', 'Kiosk'),
  legacy('legacy', 'Legacy'),
  extended('extended', 'Mở rộng');

  const GitRepoGroup(this.id, this.label);

  final String id;
  final String label;

  static GitRepoGroup fromId(String? raw) {
    for (final value in values) {
      if (value.id == raw) return value;
    }
    return GitRepoGroup.extended;
  }
}

/// Maintenance lifecycle of a repository (mutually exclusive).
enum GitMaintenanceStatus {
  unknown('unknown', 'Chưa xác định'),
  maintaining('maintaining', 'Còn maintain'),
  paused('paused', 'Tạm dừng'),
  shutdown('shutdown', 'Đã shutdown');

  const GitMaintenanceStatus(this.id, this.label);

  final String id;
  final String label;

  static GitMaintenanceStatus fromId(String? raw) {
    for (final value in values) {
      if (value.id == raw) return value;
    }
    return GitMaintenanceStatus.unknown;
  }
}

/// Separate deployment status so a repository can simultaneously be
/// [GitMaintenanceStatus.maintaining] and [GitDeploymentStatus.deployed].
enum GitDeploymentStatus {
  unknown('unknown', 'Chưa xác định'),
  deployed('deployed', 'Đã triển khai');

  const GitDeploymentStatus(this.id, this.label);

  final String id;
  final String label;

  static GitDeploymentStatus fromId(String? raw) {
    for (final value in values) {
      if (value.id == raw) return value;
    }
    return GitDeploymentStatus.unknown;
  }
}

/// Canonical `(host, owner, repo)` identity parsed from HTTPS or SSH Git URLs.
///
/// Treats `https://github.com/org/app`, `https://github.com/org/app.git`,
/// `git@github.com:org/app.git`, and `ssh://git@github.com/org/app.git` as the
/// same repository key while allowing the original URL to be preserved.
class GitRepoIdentity {
  const GitRepoIdentity({
    required this.host,
    required this.owner,
    required this.repo,
  });

  final String host;
  final String owner;
  final String repo;

  /// Case-insensitive stable catalog key: `host/owner/repo`.
  String get canonicalKey =>
      '${host.toLowerCase()}/${owner.toLowerCase()}/${repo.toLowerCase()}';

  String get fullName => '$owner/$repo';

  String get webUrl => 'https://$host/$owner/$repo';

  /// Parses an SSH, SCP-like, or HTTP(S) Git remote URL. Returns `null` when
  /// [rawUrl] does not carry a valid host/owner/repo tuple.
  static GitRepoIdentity? tryParse(String? rawUrl) {
    final trimmed = rawUrl?.trim() ?? '';
    if (trimmed.isEmpty) return null;

    // SCP-like SSH: git@github.com:owner/repo.git
    final scpMatch = RegExp(
      r'^(?:[^@\s/]+@)?([^:/\s]+):(.+)$',
    ).firstMatch(trimmed);
    if (scpMatch != null && !trimmed.contains('://')) {
      final host = scpMatch.group(1)!.trim();
      final pathPart = scpMatch.group(2)!.trim();
      return _fromHostAndPath(host, pathPart);
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return null;
    return _fromHostAndPath(uri.host, uri.path);
  }

  static GitRepoIdentity? _fromHostAndPath(String host, String rawPath) {
    var cleaned = rawPath.trim();
    while (cleaned.startsWith('/')) {
      cleaned = cleaned.substring(1);
    }
    while (cleaned.endsWith('/')) {
      cleaned = cleaned.substring(0, cleaned.length - 1);
    }
    if (cleaned.toLowerCase().endsWith('.git')) {
      cleaned = cleaned.substring(0, cleaned.length - 4);
    }
    final segments = cleaned
        .split('/')
        .where((s) => s.trim().isNotEmpty)
        .toList();
    if (segments.length < 2) return null;
    final owner = segments[segments.length - 2];
    final repo = segments.last;
    if (host.isEmpty || owner.isEmpty || repo.isEmpty) return null;
    return GitRepoIdentity(host: host.toLowerCase(), owner: owner, repo: repo);
  }

  static String? canonicalKeyOf(String? rawUrl) =>
      tryParse(rawUrl)?.canonicalKey;

  static bool sameRepository(String? a, String? b) {
    final keyA = canonicalKeyOf(a);
    final keyB = canonicalKeyOf(b);
    return keyA != null && keyA == keyB;
  }
}

/// One repository entry stored in AMC's dedicated Git Manager catalog.
class GitRepoEntry {
  const GitRepoEntry({
    required this.key,
    required this.name,
    required this.group,
    required this.remoteUrl,
    this.suggestedRelativePath,
    this.localPath,
    this.maintenanceStatus = GitMaintenanceStatus.unknown,
    this.deploymentStatus = GitDeploymentStatus.unknown,
    this.notes = '',
    this.lastPausedCleanupAt,
    this.lastFreedBytes = 0,
    this.lastRestoreCommands = const [],
  });

  /// Canonical `host/owner/repo` key (lowercased).
  final String key;

  /// Human-readable project name (e.g. `eMed Plus`, `FizaHUB Mini App`).
  final String name;
  final GitRepoGroup group;

  /// Original URL as configured/imported (preserved even when matching SSH/HTTPS).
  final String remoteUrl;

  /// Relative directory hint under `~/Work/source` (e.g. `flutter/emed_plus_new`).
  final String? suggestedRelativePath;

  /// Absolute path to the linked local checkout on this machine, or `null`.
  final String? localPath;

  final GitMaintenanceStatus maintenanceStatus;
  final GitDeploymentStatus deploymentStatus;
  final String notes;
  final DateTime? lastPausedCleanupAt;
  final int lastFreedBytes;
  final List<String> lastRestoreCommands;

  GitRepoIdentity? get identity => GitRepoIdentity.tryParse(remoteUrl);
  String get owner => identity?.owner ?? '';
  String get repoName => identity?.repo ?? name;
  String get host => identity?.host ?? 'github.com';
  String get githubWebUrl => identity?.webUrl ?? remoteUrl;
  bool get hasRemoteUrl => remoteUrl.trim().isNotEmpty;
  bool get hasWebUrl =>
      identity != null ||
      remoteUrl.startsWith('https://') ||
      remoteUrl.startsWith('http://');
  bool get hasLocalPath => localPath != null && localPath!.trim().isNotEmpty;
  bool get isDeployed => deploymentStatus == GitDeploymentStatus.deployed;
  bool get isPaused => maintenanceStatus == GitMaintenanceStatus.paused;

  /// Generates a stable catalog key for a repository: canonical
  /// `host/owner/repo` when [remoteUrl] parses cleanly, or a normalized
  /// `local/<path>` key for local-only Git repositories without a remote yet.
  static String buildCatalogKey({
    String remoteUrl = '',
    String? localPath,
    String fallback = '',
  }) {
    final canonical = GitRepoIdentity.canonicalKeyOf(remoteUrl);
    if (canonical != null) return canonical;
    final cleanLocal = localPath?.trim() ?? '';
    if (cleanLocal.isNotEmpty) {
      final normalized = cleanLocal.replaceAll(r'\', '/').toLowerCase();
      return 'local/$normalized';
    }
    return fallback.trim().toLowerCase();
  }

  GitRepoEntry copyWith({
    String? key,
    String? name,
    GitRepoGroup? group,
    String? remoteUrl,
    String? suggestedRelativePath,
    bool clearSuggestedRelativePath = false,
    String? localPath,
    bool clearLocalPath = false,
    GitMaintenanceStatus? maintenanceStatus,
    GitDeploymentStatus? deploymentStatus,
    String? notes,
    DateTime? lastPausedCleanupAt,
    bool clearLastPausedCleanupAt = false,
    int? lastFreedBytes,
    List<String>? lastRestoreCommands,
  }) {
    return GitRepoEntry(
      key: key ?? this.key,
      name: name ?? this.name,
      group: group ?? this.group,
      remoteUrl: remoteUrl ?? this.remoteUrl,
      suggestedRelativePath: clearSuggestedRelativePath
          ? null
          : suggestedRelativePath ?? this.suggestedRelativePath,
      localPath: clearLocalPath ? null : localPath ?? this.localPath,
      maintenanceStatus: maintenanceStatus ?? this.maintenanceStatus,
      deploymentStatus: deploymentStatus ?? this.deploymentStatus,
      notes: notes ?? this.notes,
      lastPausedCleanupAt: clearLastPausedCleanupAt
          ? null
          : lastPausedCleanupAt ?? this.lastPausedCleanupAt,
      lastFreedBytes: lastFreedBytes ?? this.lastFreedBytes,
      lastRestoreCommands: lastRestoreCommands ?? this.lastRestoreCommands,
    );
  }

  Map<String, Object?> toJson() => {
    'key': key,
    'name': name,
    'group': group.id,
    'remoteUrl': remoteUrl,
    if (suggestedRelativePath != null)
      'suggestedRelativePath': suggestedRelativePath,
    if (localPath != null) 'localPath': localPath,
    'maintenanceStatus': maintenanceStatus.id,
    'deploymentStatus': deploymentStatus.id,
    'notes': notes,
    if (lastPausedCleanupAt != null)
      'lastPausedCleanupAt': lastPausedCleanupAt!.toIso8601String(),
    'lastFreedBytes': lastFreedBytes,
    'lastRestoreCommands': lastRestoreCommands,
  };

  factory GitRepoEntry.fromJson(Map<String, Object?> json) {
    final remoteUrl = (json['remoteUrl'] as String? ?? '').trim();
    final key =
        (json['key'] as String?)?.trim().toLowerCase() ??
        GitRepoIdentity.canonicalKeyOf(remoteUrl) ??
        remoteUrl.toLowerCase();
    return GitRepoEntry(
      key: key,
      name: (json['name'] as String? ?? '').trim(),
      group: GitRepoGroup.fromId(json['group'] as String?),
      remoteUrl: remoteUrl,
      suggestedRelativePath: (json['suggestedRelativePath'] as String?)?.trim(),
      localPath: (json['localPath'] as String?)?.trim(),
      maintenanceStatus: GitMaintenanceStatus.fromId(
        json['maintenanceStatus'] as String?,
      ),
      deploymentStatus: GitDeploymentStatus.fromId(
        json['deploymentStatus'] as String?,
      ),
      notes: (json['notes'] as String?) ?? '',
      lastPausedCleanupAt: json['lastPausedCleanupAt'] is String
          ? DateTime.tryParse(json['lastPausedCleanupAt'] as String)
          : null,
      lastFreedBytes: (json['lastFreedBytes'] as num?)?.toInt() ?? 0,
      lastRestoreCommands: (json['lastRestoreCommands'] as List? ?? const [])
          .whereType<String>()
          .toList(growable: false),
    );
  }

  static String encodeList(List<GitRepoEntry> entries) =>
      jsonEncode(entries.map((e) => e.toJson()).toList(growable: false));

  static List<GitRepoEntry> decodeList(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map>()
        .map((m) => GitRepoEntry.fromJson(Map<String, Object?>.from(m)))
        .where((e) => e.key.isNotEmpty)
        .toList(growable: false);
  }
}
