import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/git_repo_entry.dart';
import 'git_catalog_seed.dart';

/// Persists AMC's Git Manager repository catalog completely separately from
/// `ProjectStoreService`'s max-8 recent project list.
///
/// Entries are keyed canonically by `host/owner/repo` so SSH/HTTPS/`.git`
/// variations always merge onto the same record while preserving the original
/// URL, edited maintenance/deployment labels, and linked local paths.
class GitCatalogStore {
  GitCatalogStore({
    SharedPreferences? preferences,
    String? sourceRoot,
    Future<String?> Function(String path)? readRemoteOrigin,
  }) : _preferences = preferences,
       _sourceRoot = sourceRoot,
       _readRemoteOrigin = readRemoteOrigin;

  static const catalogPrefKey = 'git_manager_catalog_v1';
  static const catalogSeededPrefKey = 'git_manager_catalog_seeded_v1';

  SharedPreferences? _preferences;
  final String? _sourceRoot;
  final Future<String?> Function(String path)? _readRemoteOrigin;

  Future<SharedPreferences> _prefs() async =>
      _preferences ??= await SharedPreferences.getInstance();

  String get defaultSourceRoot {
    if (_sourceRoot != null && _sourceRoot.isNotEmpty) return _sourceRoot;
    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';
    return home.isEmpty ? '' : p.join(home, 'Work', 'source');
  }

  /// Loads stored catalog entries. On the very first run, imports the 21-repo
  /// seed catalog automatically (and verifies suggested local directories if
  /// not running inside an ungranted sandbox).
  Future<List<GitRepoEntry>> load({bool autoDiscoverLocal = true}) async {
    final prefs = await _prefs();
    final raw = prefs.getString(catalogPrefKey);
    if (raw != null && raw.trim().isNotEmpty) {
      final stored = GitRepoEntry.decodeList(raw);
      if (stored.isNotEmpty || prefs.getBool(catalogSeededPrefKey) == true) {
        return stored;
      }
    }
    return importEntries(
      GitCatalogSeed.entries(),
      autoDiscoverLocal: autoDiscoverLocal,
    );
  }

  Future<void> save(List<GitRepoEntry> entries) async {
    final prefs = await _prefs();
    await prefs.setString(catalogPrefKey, GitRepoEntry.encodeList(entries));
    await prefs.setBool(catalogSeededPrefKey, true);
  }

  /// Idempotently merges [incoming] into the stored catalog keyed by
  /// `host/owner/repo`.
  ///
  /// - Re-importing the 21-repo list always keeps 21 unique records.
  /// - Existing `localPath`, `maintenanceStatus`, `deploymentStatus`, `notes`,
  ///   and cleanup history edited by the user are ALWAYS preserved.
  /// - When [autoDiscoverLocal] is true and a repo has no linked `localPath`,
  ///   checks `<defaultSourceRoot>/<suggestedRelativePath>` and verifies its
  ///   `remote.origin.url` matches the same canonical repository before linking.
  Future<List<GitRepoEntry>> importEntries(
    List<GitRepoEntry> incoming, {
    bool autoDiscoverLocal = true,
  }) async {
    final prefs = await _prefs();
    final raw = prefs.getString(catalogPrefKey);
    final existing = (raw != null && raw.trim().isNotEmpty)
        ? GitRepoEntry.decodeList(raw)
        : const <GitRepoEntry>[];

    final byKey = <String, GitRepoEntry>{
      for (final entry in existing) entry.key: entry,
    };
    final orderedKeys = <String>[for (final entry in existing) entry.key];

    for (final seed in incoming) {
      final canonicalKey =
          GitRepoIdentity.canonicalKeyOf(seed.remoteUrl) ??
          seed.key.toLowerCase();
      final current = byKey[canonicalKey];
      if (current == null) {
        var entry = seed.copyWith(key: canonicalKey);
        if (autoDiscoverLocal && !entry.hasLocalPath) {
          final matched = await _tryMatchSuggestedLocal(entry);
          if (matched != null) {
            entry = entry.copyWith(localPath: matched);
          }
        }
        byKey[canonicalKey] = entry;
        orderedKeys.add(canonicalKey);
      } else {
        // Preserve user edits, original URL, linked path, and statuses.
        var merged = current.copyWith(
          suggestedRelativePath:
              current.suggestedRelativePath ?? seed.suggestedRelativePath,
          deploymentStatus:
              current.deploymentStatus == GitDeploymentStatus.unknown
              ? seed.deploymentStatus
              : current.deploymentStatus,
          notes: current.notes.isEmpty ? seed.notes : current.notes,
        );
        if (autoDiscoverLocal && !merged.hasLocalPath) {
          final matched = await _tryMatchSuggestedLocal(merged);
          if (matched != null) {
            merged = merged.copyWith(localPath: matched);
          }
        }
        byKey[canonicalKey] = merged;
      }
    }

    final result = [for (final key in orderedKeys) byKey[key]!];
    await save(result);
    return result;
  }

  Future<List<GitRepoEntry>> upsert(
    GitRepoEntry entry, {
    String? replaceKey,
  }) async {
    final entries = await load(autoDiscoverLocal: false);
    final canonicalKey =
        GitRepoIdentity.canonicalKeyOf(entry.remoteUrl) ??
        entry.key.toLowerCase();
    final normalized = entry.copyWith(key: canonicalKey);
    final oldKey = replaceKey?.trim().toLowerCase();
    final existingIndex = entries.indexWhere((e) => e.key == canonicalKey);
    final replaceIndex = oldKey != null && oldKey != canonicalKey
        ? entries.indexWhere((e) => e.key == oldKey)
        : -1;
    final next = [...entries];
    if (existingIndex >= 0) {
      next[existingIndex] = normalized;
      if (replaceIndex >= 0) {
        next.removeAt(replaceIndex);
      }
    } else if (replaceIndex >= 0) {
      next[replaceIndex] = normalized;
    } else {
      next.add(normalized);
    }
    await save(next);
    return next;
  }

  /// Removes a repository from the Git Manager catalog (does not touch files
  /// on disk).
  Future<List<GitRepoEntry>> remove(String key) async {
    final entries = await load(autoDiscoverLocal: false);
    final normalizedKey = key.trim().toLowerCase();
    final next = entries
        .where((e) => e.key.toLowerCase() != normalizedKey)
        .toList(growable: false);
    await save(next);
    return next;
  }

  /// Resolves the suggested path under `~/Work/source` without linking.
  String? suggestedAbsolutePath(GitRepoEntry entry) {
    final rel = entry.suggestedRelativePath?.trim() ?? '';
    final root = defaultSourceRoot;
    if (rel.isEmpty || root.isEmpty) return null;
    return p.normalize(p.join(root, rel));
  }

  Future<String?> _tryMatchSuggestedLocal(GitRepoEntry entry) async {
    final candidate = suggestedAbsolutePath(entry);
    if (candidate == null) return null;
    try {
      if (!Directory(candidate).existsSync()) return null;
      final remote = await _readOrigin(candidate);
      if (remote == null) return null;
      if (GitRepoIdentity.sameRepository(remote, entry.remoteUrl)) {
        return candidate;
      }
    } catch (_) {
      // Sandboxed or inaccessible directory: keep unlinked so user can link explicitly.
    }
    return null;
  }

  Future<String?> _readOrigin(String dirPath) async {
    if (_readRemoteOrigin != null) {
      return _readRemoteOrigin(dirPath);
    }
    return readOriginUrlFromDir(dirPath);
  }

  /// Lightweight `.git/config` read that works without spawning a process and
  /// stays compatible with sandboxed environments when read access is granted.
  static Future<String?> readOriginUrlFromDir(String dirPath) async =>
      readOriginUrlFromDirSync(dirPath);

  /// Synchronous variant of [readOriginUrlFromDir] for reading small
  /// `.git/config` files cleanly without spawning subprocesses.
  static String? readOriginUrlFromDirSync(String dirPath) {
    final gitPointer = p.join(dirPath, '.git');
    File? configFile;
    if (Directory(gitPointer).existsSync()) {
      configFile = File(p.join(gitPointer, 'config'));
    } else if (File(gitPointer).existsSync()) {
      final text = File(gitPointer).readAsStringSync();
      final match = RegExp(r'^gitdir:\s*(.+)$', multiLine: true).firstMatch(text);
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
    final content = configFile.readAsStringSync();
    return parseOriginUrlFromGitConfig(content);
  }

  /// Parses `[remote "origin"] url = ...` from a `.git/config` file.
  static String? parseOriginUrlFromGitConfig(String configText) {
    var inOrigin = false;
    for (final rawLine in configText.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) {
        continue;
      }
      if (line.startsWith('[') && line.endsWith(']')) {
        inOrigin = RegExp(
          r'^\[\s*remote\s+"origin"\s*\]$',
          caseSensitive: false,
        ).hasMatch(line);
        continue;
      }
      if (inOrigin) {
        final eq = line.indexOf('=');
        if (eq > 0 && line.substring(0, eq).trim().toLowerCase() == 'url') {
          return line.substring(eq + 1).trim();
        }
      }
    }
    return null;
  }
}
