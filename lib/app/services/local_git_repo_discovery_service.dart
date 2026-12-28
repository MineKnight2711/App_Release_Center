import 'dart:io';

import 'package:app_management_center/app/models/app_store_project.dart';
import 'package:app_management_center/app/models/ch_play_project.dart';
import 'package:app_management_center/app/modules/git_manager/models/git_repo_entry.dart';
import 'package:app_management_center/app/modules/git_manager/services/git_catalog_store.dart';
import 'package:path/path.dart' as p;

/// A local or catalog Git repository that can be linked into AMC's Release
/// workspace and onboarded through the Store Setup Wizard (CH Play keystore +
/// App Store `.p8`).
class LinkableGitRepoCandidate {
  const LinkableGitRepoCandidate({
    required this.id,
    required this.name,
    this.localPath,
    this.remoteUrl = '',
    this.group,
    this.catalogEntry,
    this.hasPubspec = false,
    this.hasAndroid = false,
    this.hasIos = false,
    this.hasChPlayConfigured = false,
    this.hasAppStoreConfigured = false,
  });

  final String id;
  final String name;
  final String? localPath;
  final String remoteUrl;
  final GitRepoGroup? group;
  final GitRepoEntry? catalogEntry;
  final bool hasPubspec;
  final bool hasAndroid;
  final bool hasIos;
  final bool hasChPlayConfigured;
  final bool hasAppStoreConfigured;

  bool get hasLocalPath =>
      localPath != null && localPath!.trim().isNotEmpty;

  bool get hasAnyStoreConfigured =>
      hasChPlayConfigured || hasAppStoreConfigured;

  /// True when all detected mobile platforms already have a store entry.
  bool get isFullyConfigured {
    if (!hasLocalPath) return false;
    if (hasAndroid && !hasChPlayConfigured) return false;
    if (hasIos && !hasAppStoreConfigured) return false;
    return hasAnyStoreConfigured;
  }

  String get displayRemote =>
      GitRepoIdentity.tryParse(remoteUrl)?.fullName ?? remoteUrl;
}

/// Discovers Git repositories available on the machine by combining AMC's
/// [GitCatalogStore] with a fast, shallow filesystem scan of known source roots
/// (no subprocess spawning).
class LocalGitRepoDiscoveryService {
  const LocalGitRepoDiscoveryService();

  static const _ignoredDirNames = <String>{
    '.git',
    '.dart_tool',
    '.gradle',
    '.idea',
    '.vscode',
    '.symlinks',
    'build',
    'node_modules',
    'Pods',
    'DerivedData',
    'ios',
    'android',
    'macos',
    'windows',
    'linux',
    'web',
    'lib',
    'test',
  };

  Future<List<LinkableGitRepoCandidate>> discover({
    required GitCatalogStore catalogStore,
    Iterable<String> extraScanRoots = const [],
    Iterable<ChPlayProject> chPlayProjects = const [],
    Iterable<AppStoreProject> appStoreProjects = const [],
    bool autoDiscoverCatalogLocals = true,
  }) async {
    final chPlayPaths = {
      for (final project in chPlayProjects) _normKey(project.path),
    };
    final appStorePaths = {
      for (final project in appStoreProjects) _normKey(project.path),
    };

    final catalogEntries = await catalogStore.load(
      autoDiscoverLocal: autoDiscoverCatalogLocals,
    );

    // Scan default source root (e.g. ~/Work/source) and parent folders of
    // existing AMC projects shallowly (depth <= 2) for local `.git` repos.
    final scanRoots = <String>{};
    final defaultRoot = catalogStore.defaultSourceRoot.trim();
    if (defaultRoot.isNotEmpty) {
      scanRoots.add(p.normalize(defaultRoot));
    }
    for (final raw in extraScanRoots) {
      final trimmed = raw.trim();
      if (trimmed.isNotEmpty) {
        scanRoots.add(p.normalize(trimmed));
      }
    }

    final scannedRepos = <_ScannedGitDir>[];
    final seenLocalPaths = <String>{};
    for (final root in scanRoots) {
      _scanDirectory(
        Directory(root),
        depth: 0,
        maxDepth: 2,
        out: scannedRepos,
        seenPaths: seenLocalPaths,
      );
    }

    final scannedByCanonicalKey = <String, _ScannedGitDir>{};
    final scannedByFolderLower = <String, _ScannedGitDir>{};
    for (final scanned in scannedRepos) {
      if (scanned.canonicalKey != null) {
        scannedByCanonicalKey.putIfAbsent(scanned.canonicalKey!, () => scanned);
      }
      scannedByFolderLower.putIfAbsent(
        p.basename(scanned.path).toLowerCase(),
        () => scanned,
      );
    }

    final candidates = <LinkableGitRepoCandidate>[];
    final usedLocalPathKeys = <String>{};
    final usedCandidateIds = <String>{};

    // 1. Catalog entries first (enriched with discovered local folders when
    //    catalogEntry.localPath is empty or stale).
    for (final entry in catalogEntries) {
      String? resolvedPath;
      if (entry.hasLocalPath && Directory(entry.localPath!).existsSync()) {
        resolvedPath = p.normalize(entry.localPath!);
      } else {
        final byKey = scannedByCanonicalKey[entry.key.toLowerCase()];
        final byName = scannedByFolderLower[entry.repoName.toLowerCase()];
        final match = byKey ?? byName;
        if (match != null && Directory(match.path).existsSync()) {
          resolvedPath = p.normalize(match.path);
        }
      }

      if (resolvedPath != null) {
        usedLocalPathKeys.add(_normKey(resolvedPath));
      }

      final flags = resolvedPath == null
          ? const _ProjectPlatformFlags()
          : _inspectPlatforms(resolvedPath);
      final pathKey = resolvedPath == null ? null : _normKey(resolvedPath);

      usedCandidateIds.add(entry.key);
      candidates.add(
        LinkableGitRepoCandidate(
          id: entry.key,
          name: entry.name,
          localPath: resolvedPath,
          remoteUrl: entry.remoteUrl,
          group: entry.group,
          catalogEntry: entry,
          hasPubspec: flags.hasPubspec,
          hasAndroid: flags.hasAndroid,
          hasIos: flags.hasIos,
          hasChPlayConfigured:
              pathKey != null && chPlayPaths.contains(pathKey),
          hasAppStoreConfigured:
              pathKey != null && appStorePaths.contains(pathKey),
        ),
      );
    }

    // 2. Additional local Git repos discovered on disk (e.g. Flutter / mobile
    //    repos not listed in the 21-repo catalog, or secondary local clones).
    for (final scanned in scannedRepos) {
      final pathKey = _normKey(scanned.path);
      if (usedLocalPathKeys.contains(pathKey)) continue;
      final flags = _inspectPlatforms(scanned.path);
      if (!flags.hasPubspec && !flags.hasAndroid && !flags.hasIos) continue;

      usedLocalPathKeys.add(pathKey);
      final preferredId = scanned.canonicalKey ?? pathKey;
      final uniqueId = usedCandidateIds.add(preferredId)
          ? preferredId
          : '$preferredId::$pathKey';
      candidates.add(
        LinkableGitRepoCandidate(
          id: uniqueId,
          name: p.basename(scanned.path),
          localPath: scanned.path,
          remoteUrl: scanned.remoteUrl ?? '',
          hasPubspec: flags.hasPubspec,
          hasAndroid: flags.hasAndroid,
          hasIos: flags.hasIos,
          hasChPlayConfigured: chPlayPaths.contains(pathKey),
          hasAppStoreConfigured: appStorePaths.contains(pathKey),
        ),
      );
    }

    candidates.sort(_compareCandidates);
    return candidates;
  }

  static int _compareCandidates(
    LinkableGitRepoCandidate a,
    LinkableGitRepoCandidate b,
  ) {
    int rank(LinkableGitRepoCandidate c) {
      if (c.hasLocalPath && !c.isFullyConfigured) return 0;
      if (c.hasLocalPath && c.isFullyConfigured) return 1;
      return 2;
    }

    final rankCmp = rank(a).compareTo(rank(b));
    if (rankCmp != 0) return rankCmp;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }

  void _scanDirectory(
    Directory dir, {
    required int depth,
    required int maxDepth,
    required List<_ScannedGitDir> out,
    required Set<String> seenPaths,
  }) {
    if (!dir.existsSync()) return;
    final normalized = p.normalize(dir.path);
    final key = _normKey(normalized);

    if (_hasGitMarker(normalized)) {
      if (seenPaths.add(key)) {
        final remoteUrl = _readOriginUrlSync(normalized);
        out.add(
          _ScannedGitDir(
            path: normalized,
            remoteUrl: remoteUrl,
            canonicalKey: remoteUrl == null
                ? null
                : GitRepoIdentity.canonicalKeyOf(remoteUrl),
          ),
        );
      }
      // Do not descend inside a Git repository's internal subdirectories.
      return;
    }

    if (depth >= maxDepth) return;
    List<FileSystemEntity> children;
    try {
      children = dir.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }

    for (final entity in children) {
      if (entity is! Directory) continue;
      final base = p.basename(entity.path);
      if (base.startsWith('.') || _ignoredDirNames.contains(base)) continue;
      _scanDirectory(
        entity,
        depth: depth + 1,
        maxDepth: maxDepth,
        out: out,
        seenPaths: seenPaths,
      );
    }
  }

  static bool _hasGitMarker(String dirPath) {
    final gitPath = p.join(dirPath, '.git');
    return Directory(gitPath).existsSync() || File(gitPath).existsSync();
  }

  static String? _readOriginUrlSync(String dirPath) {
    try {
      final gitPointer = p.join(dirPath, '.git');
      File? configFile;
      if (Directory(gitPointer).existsSync()) {
        configFile = File(p.join(gitPointer, 'config'));
      } else if (File(gitPointer).existsSync()) {
        final text = File(gitPointer).readAsStringSync();
        final match = RegExp(
          r'^gitdir:\s*(.+)$',
          multiLine: true,
        ).firstMatch(text);
        if (match != null) {
          final rawGitDir = match.group(1)!.trim();
          final resolved = p.isAbsolute(rawGitDir)
              ? rawGitDir
              : p.normalize(p.join(dirPath, rawGitDir));
          final commonDirFile = File(p.join(resolved, 'commondir'));
          if (commonDirFile.existsSync()) {
            final relCommon = commonDirFile.readAsStringSync().trim();
            final commonDir = p.isAbsolute(relCommon)
                ? relCommon
                : p.normalize(p.join(resolved, relCommon));
            configFile = File(p.join(commonDir, 'config'));
          } else {
            configFile = File(p.join(resolved, 'config'));
          }
        }
      }
      if (configFile == null || !configFile.existsSync()) return null;
      return GitCatalogStore.parseOriginUrlFromGitConfig(
        configFile.readAsStringSync(),
      );
    } catch (_) {
      return null;
    }
  }

  static _ProjectPlatformFlags _inspectPlatforms(String projectPath) {
    return _ProjectPlatformFlags(
      hasPubspec: File(p.join(projectPath, 'pubspec.yaml')).existsSync(),
      hasAndroid: Directory(p.join(projectPath, 'android')).existsSync(),
      hasIos: Directory(p.join(projectPath, 'ios')).existsSync(),
    );
  }

  static String _normKey(String path) {
    final normalized = p.normalize(path);
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }
}

class _ScannedGitDir {
  const _ScannedGitDir({
    required this.path,
    this.remoteUrl,
    this.canonicalKey,
  });

  final String path;
  final String? remoteUrl;
  final String? canonicalKey;
}

class _ProjectPlatformFlags {
  const _ProjectPlatformFlags({
    this.hasPubspec = false,
    this.hasAndroid = false,
    this.hasIos = false,
  });

  final bool hasPubspec;
  final bool hasAndroid;
  final bool hasIos;
}
