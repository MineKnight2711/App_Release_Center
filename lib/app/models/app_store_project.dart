import 'package:app_management_center/app/models/app_store_credentials.dart';
import 'package:path/path.dart' as p;

class AppStoreProject {
  const AppStoreProject({
    required this.id,
    required this.path,
    required this.displayName,
    required this.bundleId,
    this.platform = 'ios',
    this.hasSavedP8PrivateKey = false,
    this.hasSavedKeyId = false,
    this.hasSavedIssuerId = false,
    this.hasSavedTeamId = false,
    this.inHouse = false,
    this.sharedCredentialsProjectId,
  });

  final String id;
  final String path;
  final String displayName;
  final String bundleId;
  final String platform;
  final bool hasSavedP8PrivateKey;
  final bool hasSavedKeyId;
  final bool hasSavedIssuerId;
  final bool hasSavedTeamId;
  final bool inHouse;

  /// Optional ID of another [AppStoreProject] in the same Apple Developer
  /// organization whose saved `.p8` credentials this project shares live.
  final String? sharedCredentialsProjectId;

  String get name {
    final trimmed = displayName.trim();
    return trimmed.isEmpty ? p.basename(path) : trimmed;
  }

  bool get hasSavedRequiredCredentials {
    return hasSavedP8PrivateKey && hasSavedKeyId && hasSavedIssuerId;
  }

  bool get usesSharedCredentials {
    final shared = sharedCredentialsProjectId?.trim();
    return shared != null && shared.isNotEmpty && shared != id;
  }

  AppStoreProject copyWith({
    String? id,
    String? path,
    String? displayName,
    String? bundleId,
    String? platform,
    bool? hasSavedP8PrivateKey,
    bool? hasSavedKeyId,
    bool? hasSavedIssuerId,
    bool? hasSavedTeamId,
    bool? inHouse,
    String? sharedCredentialsProjectId,
    bool clearSharedCredentialsProjectId = false,
  }) {
    final nextSharedId = clearSharedCredentialsProjectId
        ? null
        : (sharedCredentialsProjectId ?? this.sharedCredentialsProjectId);
    final normalizedSharedId = nextSharedId?.trim();
    return AppStoreProject(
      id: id ?? this.id,
      path: path ?? this.path,
      displayName: displayName ?? this.displayName,
      bundleId: bundleId ?? this.bundleId,
      platform: platform ?? this.platform,
      hasSavedP8PrivateKey: hasSavedP8PrivateKey ?? this.hasSavedP8PrivateKey,
      hasSavedKeyId: hasSavedKeyId ?? this.hasSavedKeyId,
      hasSavedIssuerId: hasSavedIssuerId ?? this.hasSavedIssuerId,
      hasSavedTeamId: hasSavedTeamId ?? this.hasSavedTeamId,
      inHouse: inHouse ?? this.inHouse,
      sharedCredentialsProjectId:
          normalizedSharedId == null || normalizedSharedId.isEmpty
          ? null
          : normalizedSharedId,
    );
  }

  AppStoreProject withCredentialMetadata(AppStoreCredentialMetadata metadata) {
    return copyWith(
      hasSavedP8PrivateKey: metadata.hasP8PrivateKey,
      hasSavedKeyId: metadata.hasKeyId,
      hasSavedIssuerId: metadata.hasIssuerId,
      hasSavedTeamId: metadata.hasTeamId,
      inHouse: metadata.inHouse,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'path': path,
      'displayName': displayName,
      'bundleId': bundleId,
      'platform': platform,
      'hasSavedP8PrivateKey': hasSavedP8PrivateKey,
      'hasSavedKeyId': hasSavedKeyId,
      'hasSavedIssuerId': hasSavedIssuerId,
      'hasSavedTeamId': hasSavedTeamId,
      'inHouse': inHouse,
      if (usesSharedCredentials)
        'sharedCredentialsProjectId': sharedCredentialsProjectId!.trim(),
    };
  }

  factory AppStoreProject.fromJson(Map<String, Object?> json) {
    final rawShared = (json['sharedCredentialsProjectId'] as String?)?.trim();
    return AppStoreProject(
      id: (json['id'] as String?) ?? '',
      path: (json['path'] as String?) ?? '',
      displayName: (json['displayName'] as String?) ?? '',
      bundleId: (json['bundleId'] as String?) ?? '',
      platform: (json['platform'] as String?) ?? 'ios',
      hasSavedP8PrivateKey: (json['hasSavedP8PrivateKey'] as bool?) ?? false,
      hasSavedKeyId: (json['hasSavedKeyId'] as bool?) ?? false,
      hasSavedIssuerId: (json['hasSavedIssuerId'] as bool?) ?? false,
      hasSavedTeamId: (json['hasSavedTeamId'] as bool?) ?? false,
      inHouse: (json['inHouse'] as bool?) ?? false,
      sharedCredentialsProjectId: rawShared == null || rawShared.isEmpty
          ? null
          : rawShared,
    );
  }
}

/// Resolves the canonical credential owner project ID for [projectId],
/// following [AppStoreProject.sharedCredentialsProjectId] safely with cycle
/// protection and dangling-link fallback.
String resolveAppStoreCredentialOwnerId(
  String projectId,
  Iterable<AppStoreProject> projects,
) {
  final byId = <String, AppStoreProject>{
    for (final project in projects) project.id: project,
  };
  var currentId = projectId;
  final visited = <String>{currentId};

  while (true) {
    final current = byId[currentId];
    final nextId = current?.sharedCredentialsProjectId?.trim();
    if (nextId == null || nextId.isEmpty) return currentId;
    if (!byId.containsKey(nextId) || !visited.add(nextId)) {
      return currentId;
    }
    currentId = nextId;
  }
}
