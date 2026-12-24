import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../disk_cleaner/models/cleaner_item.dart';
import '../models/auto_clean_rule.dart';
import '../models/mobile_app_info.dart';
import '../models/mobile_device.dart';
import '../models/mobile_file_entry.dart';
import '../models/photo_triage.dart';
import '../services/android_adb_backend.dart';
import '../services/media_preview_service.dart';
import '../services/mobile_cleaner_backend.dart';
import '../services/mobile_cleaner_settings_store.dart';
import '../services/photo_duplicate_detector.dart';

/// The three functional sub-tabs inside the Mobile Cleaner pane.
enum MobileCleanerSubTab {
  autoClean('Dọn tự động & Rác'),
  apps('Ứng dụng & Hệ thống'),
  mediaFiles('Ảnh, Video & File lớn');

  const MobileCleanerSubTab(this.label);

  final String label;
}

/// Owns one mobile storage cleaning session (devices, scans, 1-click auto
/// clean, app & system app uninstall/restore, categorized media/large files,
/// backup-before-delete, previews, and logs).
class MobileCleanerController extends ChangeNotifier {
  MobileCleanerController({
    MobileCleanerBackend? backend,
    MediaPreviewService? previewService,
    PhotoDuplicateDetector? duplicateDetector,
    MobileCleanerSettingsStore? settingsStore,
  }) : backend = backend ?? AndroidAdbBackend(),
       _settingsStore = settingsStore ?? MobileCleanerSettingsStore() {
    this.previewService =
        previewService ?? MediaPreviewService(backend: this.backend);
    this.duplicateDetector =
        duplicateDetector ??
        PhotoDuplicateDetector(
          backend: this.backend,
          previewService: this.previewService,
        );
  }

  final MobileCleanerBackend backend;
  late final MediaPreviewService previewService;
  late final PhotoDuplicateDetector duplicateDetector;
  final MobileCleanerSettingsStore _settingsStore;

  bool toolchainAvailable = true;
  String? toolchainPath;
  String toolchainHint = '';

  List<MobileDevice> devices = const [];
  String? selectedDeviceId;

  DeviceStorageUsage storage = DeviceStorageUsage.empty;
  int? startFreeBytes;

  bool busy = false;
  String phaseText = '';
  DateTime? scannedAt;
  String? lastError;

  MobileCleanerSettings settings = const MobileCleanerSettings();
  MobileCleanerSubTab activeSubTab = MobileCleanerSubTab.autoClean;

  // Apps state
  List<MobileAppInfo> apps = const [];
  MobileAppFilter appFilter = MobileAppFilter.all;
  MobileAppSort appSort = MobileAppSort.sizeDesc;
  String appSearch = '';
  final Set<String> selectedAppPackages = {};

  // Files & Media state
  List<MobileFileEntry> files = const [];
  List<String> emptyDirs = const [];
  MobileMediaViewTab mediaTab = MobileMediaViewTab.images;
  MobileMediaSource? mediaSourceFilter;
  PhotoSubFilter photoSubFilter = PhotoSubFilter.all;
  MobileFileSort fileSort = MobileFileSort.sizeDesc;
  String fileSearch = '';
  bool mediaGridView = true;
  String currentBrowseDir = androidStorageRoot;
  final Set<String> selectedFilePaths = {};

  // Duplicate photos & quick triage state
  DuplicateScanOptions duplicateOptions = const DuplicateScanOptions();
  List<DuplicatePhotoGroup> duplicateGroups = const [];
  bool duplicatesScanned = false;
  bool quickDeleteSkipConfirm = false;

  /// Junk files manually unchecked by the user inside the Auto Clean tab.
  final Set<String> excludedAutoFilePaths = {};

  final List<String> logLines = [];

  bool _disposed = false;
  bool _loaded = false;

  // --------------------------------------------------------------- getters

  MobileDevice? get selectedDevice {
    final id = selectedDeviceId;
    if (id == null) return null;
    for (final d in devices) {
      if (d.id == id) return d;
    }
    return null;
  }

  bool get hasReadyDevice => selectedDevice?.isReady == true;

  bool get hasScanned => scannedAt != null;

  int get gainedFreeBytes {
    if (startFreeBytes == null || !storage.hasData) return 0;
    final diff = storage.free - startFreeBytes!;
    return diff > 0 ? diff : 0;
  }

  // ----------------------------------------------------------- auto clean

  List<AutoCleanGroup> get autoCleanGroups {
    final totalAppCache = apps.fold<int>(0, (sum, a) => sum + a.cacheBytes);
    final byRule = <AutoCleanRuleKind, List<MobileFileEntry>>{};
    for (final file in files) {
      final kind = file.junkRuleKind;
      if (kind == null) continue;
      (byRule[kind] ??= []).add(file);
    }

    final groups = <AutoCleanGroup>[];
    for (final kind in AutoCleanRuleKind.values) {
      final enabled = settings.enabledAutoRules.contains(kind);
      if (kind == AutoCleanRuleKind.trimAppCaches) {
        groups.add(
          AutoCleanGroup(
            kind: kind,
            estimatedBytes: totalAppCache,
            enabled: enabled,
            safety: CleanerSafety.safe,
          ),
        );
      } else if (kind == AutoCleanRuleKind.emptyDirs) {
        groups.add(
          AutoCleanGroup(
            kind: kind,
            emptyDirs: emptyDirs,
            estimatedBytes: 0,
            enabled: enabled,
            safety: CleanerSafety.safe,
          ),
        );
      } else {
        final list = [...(byRule[kind] ?? const <MobileFileEntry>[])]
          ..sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
        final activeBytes = list
            .where((f) => !excludedAutoFilePaths.contains(f.path))
            .fold<int>(0, (sum, f) => sum + f.sizeBytes);
        groups.add(
          AutoCleanGroup(
            kind: kind,
            files: list,
            estimatedBytes: activeBytes,
            enabled: enabled,
            safety: CleanerSafety.safe,
          ),
        );
      }
    }
    return groups;
  }

  int get autoCleanEstimatedBytes => autoCleanGroups
      .where((g) => g.enabled)
      .fold<int>(0, (sum, g) => sum + g.estimatedBytes);

  int get autoCleanActionableCount => autoCleanGroups
      .where((g) => g.enabled)
      .fold<int>(0, (sum, g) {
        if (g.kind == AutoCleanRuleKind.trimAppCaches) return sum + 1;
        if (g.kind == AutoCleanRuleKind.emptyDirs) {
          return sum + g.emptyDirs.length;
        }
        return sum +
            g.files
                .where((f) => !excludedAutoFilePaths.contains(f.path))
                .length;
      });

  // --------------------------------------------------------------- apps

  int countForAppFilter(MobileAppFilter filter) =>
      apps.where((app) => _matchesAppFilter(app, filter)).length;

  List<MobileAppInfo> get filteredApps {
    final q = appSearch.trim().toLowerCase();
    final list = apps.where((app) {
      if (!_matchesAppFilter(app, appFilter)) return false;
      if (q.isEmpty) return true;
      return app.displayName.toLowerCase().contains(q) ||
          app.packageName.toLowerCase().contains(q) ||
          app.vendorGroup.toLowerCase().contains(q);
    }).toList();

    switch (appSort) {
      case MobileAppSort.sizeDesc:
        list.sort((a, b) {
          final cmp = b.totalBytes.compareTo(a.totalBytes);
          return cmp != 0 ? cmp : a.displayName.compareTo(b.displayName);
        });
      case MobileAppSort.nameAsc:
        list.sort(
          (a, b) => a.displayName.toLowerCase().compareTo(
            b.displayName.toLowerCase(),
          ),
        );
      case MobileAppSort.safetyAsc:
        list.sort((a, b) {
          final cmp = a.safety.index.compareTo(b.safety.index);
          return cmp != 0 ? cmp : b.totalBytes.compareTo(a.totalBytes);
        });
    }
    return list;
  }

  List<MobileAppInfo> get selectedApps => apps
      .where(
        (a) => selectedAppPackages.contains(a.packageName) && a.canSelectForRemoval,
      )
      .toList();

  int get selectedAppsSize =>
      selectedApps.fold<int>(0, (sum, a) => sum + a.totalBytes);

  bool _matchesAppFilter(MobileAppInfo app, MobileAppFilter filter) {
    return switch (filter) {
      MobileAppFilter.all => !app.isUninstalledForUser,
      MobileAppFilter.user =>
        !app.isSystem && !app.isDisabled && !app.isUninstalledForUser,
      MobileAppFilter.system =>
        app.isSystem && !app.isUninstalledForUser,
      MobileAppFilter.safeSystem =>
        app.isSystem &&
            !app.isUninstalledForUser &&
            !app.isDisabled &&
            app.safety == SystemAppSafety.safe,
      MobileAppFilter.disabled => app.isDisabled && !app.isUninstalledForUser,
      MobileAppFilter.uninstalledSystem => app.isUninstalledForUser,
    };
  }

  // --------------------------------------------------------- media & files

  List<MobileFileEntry> get allImages =>
      files.where((f) => f.category == MobileFileCategory.image).toList();

  Map<String, PhotoMarkKind> get currentPhotoMarks {
    final id = selectedDeviceId;
    if (id == null) return const {};
    return settings.photoMarksByDevice[id] ?? const {};
  }

  PhotoMarkKind? photoMarkOf(String path) => currentPhotoMarks[path];

  List<MobileFileEntry> get markedDeletePhotos => allImages
      .where((f) => photoMarkOf(f.path) == PhotoMarkKind.markedDelete)
      .toList();

  int get markedDeletePhotosSize =>
      markedDeletePhotos.fold<int>(0, (sum, f) => sum + f.sizeBytes);

  int countForPhotoSubFilter(PhotoSubFilter filter) {
    final images = allImages;
    return switch (filter) {
      PhotoSubFilter.all => images.length,
      PhotoSubFilter.markedDelete =>
        images
            .where((f) => photoMarkOf(f.path) == PhotoMarkKind.markedDelete)
            .length,
      PhotoSubFilter.keep =>
        images.where((f) => photoMarkOf(f.path) == PhotoMarkKind.keep).length,
      PhotoSubFilter.review =>
        images.where((f) => photoMarkOf(f.path) == PhotoMarkKind.review).length,
      PhotoSubFilter.unmarked =>
        images.where((f) => photoMarkOf(f.path) == null).length,
    };
  }

  int get duplicateExtraCount =>
      duplicateGroups.fold<int>(0, (sum, g) => sum + g.extraCopies.length);

  int get duplicateReclaimableBytes =>
      duplicateGroups.fold<int>(0, (sum, g) => sum + g.reclaimableBytes);

  int countForMediaTab(MobileMediaViewTab tab) {
    if (tab == MobileMediaViewTab.browser) return files.length;
    if (tab == MobileMediaViewTab.duplicates) return duplicateExtraCount;
    return files.where((f) => _matchesMediaTab(f, tab)).length;
  }

  int bytesForMediaTab(MobileMediaViewTab tab) {
    if (tab == MobileMediaViewTab.browser) {
      return files.fold<int>(0, (sum, f) => sum + f.sizeBytes);
    }
    if (tab == MobileMediaViewTab.duplicates) return duplicateReclaimableBytes;
    return files
        .where((f) => _matchesMediaTab(f, tab))
        .fold<int>(0, (sum, f) => sum + f.sizeBytes);
  }

  List<MobileFileEntry> get filteredMediaFiles {
    final q = fileSearch.trim().toLowerCase();
    final Iterable<MobileFileEntry> base;
    if (mediaTab == MobileMediaViewTab.browser) {
      base = files.where((f) => f.parentDir == currentBrowseDir);
    } else if (mediaTab == MobileMediaViewTab.duplicates) {
      base = [for (final g in duplicateGroups) ...g.entries];
    } else {
      base = files.where((f) {
        if (!_matchesMediaTab(f, mediaTab)) return false;
        if (mediaSourceFilter != null && f.source != mediaSourceFilter) {
          return false;
        }
        if (mediaTab == MobileMediaViewTab.images &&
            !_matchesPhotoSubFilter(f, photoSubFilter)) {
          return false;
        }
        return true;
      });
    }

    final list = base.where((f) {
      if (q.isEmpty) return true;
      return f.name.toLowerCase().contains(q) ||
          f.relativePath.toLowerCase().contains(q);
    }).toList();

    switch (fileSort) {
      case MobileFileSort.sizeDesc:
        list.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
      case MobileFileSort.modifiedDesc:
        list.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
      case MobileFileSort.nameAsc:
        list.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
    }
    return list;
  }

  bool _matchesPhotoSubFilter(MobileFileEntry file, PhotoSubFilter filter) {
    final mark = photoMarkOf(file.path);
    return switch (filter) {
      PhotoSubFilter.all => true,
      PhotoSubFilter.markedDelete => mark == PhotoMarkKind.markedDelete,
      PhotoSubFilter.keep => mark == PhotoMarkKind.keep,
      PhotoSubFilter.review => mark == PhotoMarkKind.review,
      PhotoSubFilter.unmarked => mark == null,
    };
  }

  /// Immediate child folders of [currentBrowseDir] with aggregated counts and
  /// sizes computed instantaneously from [files].
  List<MobileFolderSummary> get currentSubfolders {
    final prefix = '$currentBrowseDir/';
    final counts = <String, int>{};
    final totals = <String, int>{};
    final q = fileSearch.trim().toLowerCase();

    for (final file in files) {
      if (!file.path.startsWith(prefix)) continue;
      final rest = file.path.substring(prefix.length);
      final slash = rest.indexOf('/');
      if (slash <= 0) continue;
      final childName = rest.substring(0, slash);
      if (q.isNotEmpty && !childName.toLowerCase().contains(q)) continue;
      final childPath = '$currentBrowseDir/$childName';
      counts[childPath] = (counts[childPath] ?? 0) + 1;
      totals[childPath] = (totals[childPath] ?? 0) + file.sizeBytes;
    }

    final list = [
      for (final entry in counts.entries)
        MobileFolderSummary(
          path: entry.key,
          name: p.posix.basename(entry.key),
          fileCount: entry.value,
          totalBytes: totals[entry.key] ?? 0,
        ),
    ];
    list.sort((a, b) => b.totalBytes.compareTo(a.totalBytes));
    return list;
  }

  List<MobileFileEntry> get selectedFiles =>
      files.where((f) => selectedFilePaths.contains(f.path)).toList();

  int get selectedFilesSize =>
      selectedFiles.fold<int>(0, (sum, f) => sum + f.sizeBytes);

  bool _matchesMediaTab(MobileFileEntry file, MobileMediaViewTab tab) {
    return switch (tab) {
      MobileMediaViewTab.images => file.category == MobileFileCategory.image,
      MobileMediaViewTab.duplicates =>
        duplicateGroups.any((g) => g.entries.any((e) => e.path == file.path)),
      MobileMediaViewTab.videos => file.category == MobileFileCategory.video,
      MobileMediaViewTab.largeFiles =>
        file.sizeBytes >= settings.largeFileMinBytes,
      MobileMediaViewTab.apks => file.category == MobileFileCategory.apk,
      MobileMediaViewTab.documents =>
        file.category == MobileFileCategory.document,
      MobileMediaViewTab.audio => file.category == MobileFileCategory.audio,
      MobileMediaViewTab.archives =>
        file.category == MobileFileCategory.archive,
      MobileMediaViewTab.browser => true,
    };
  }

  // ------------------------------------------------------- lifecycle/init

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    settings = await _settingsStore.load();
    toolchainAvailable = await backend.isToolchainAvailable();
    toolchainPath = backend.resolvedToolchainPath;
    toolchainHint = backend.toolchainInstallHint;
    _notify();
    if (toolchainAvailable) {
      await refreshDevices();
    }
  }

  Future<void> refreshDevices() async {
    if (busy) return;
    lastError = null;
    toolchainAvailable = await backend.isToolchainAvailable();
    toolchainPath = backend.resolvedToolchainPath;
    toolchainHint = backend.toolchainInstallHint;
    if (!toolchainAvailable) {
      devices = const [];
      selectedDeviceId = null;
      _notify();
      return;
    }

    busy = true;
    phaseText = 'Đang tìm thiết bị Android (USB / Wi-Fi) …';
    _notify();
    try {
      final found = await backend.listDevices();
      if (_disposed) return;
      devices = found;
      if (selectedDeviceId == null ||
          !devices.any((d) => d.id == selectedDeviceId)) {
        final firstReady = devices.where((d) => d.isReady).firstOrNull;
        selectedDeviceId = firstReady?.id ?? devices.firstOrNull?.id;
        _resetScanData();
      }
      _log('Tìm thấy ${devices.length} thiết bị Android.');
      if (selectedDevice?.isReady == true) {
        storage = await backend.storageUsage(selectedDevice!.id);
        startFreeBytes ??= storage.free;
        storage = storage.withSegments(_computeSegments());
      }
    } catch (e) {
      lastError = e.toString();
      _log('✗ Lỗi tìm thiết bị: $e');
    } finally {
      busy = false;
      phaseText = '';
      _notify();
    }
  }

  Future<void> selectDevice(String? deviceId) async {
    if (busy || deviceId == selectedDeviceId) return;
    selectedDeviceId = deviceId;
    _resetScanData();
    startFreeBytes = null;
    _notify();
    if (selectedDevice?.isReady == true) {
      try {
        storage = await backend.storageUsage(selectedDevice!.id);
        startFreeBytes = storage.free;
        _notify();
      } catch (e) {
        _log('✗ Không đọc được bộ nhớ thiết bị: $e');
      }
    }
  }

  void _resetScanData() {
    apps = const [];
    files = const [];
    emptyDirs = const [];
    duplicateGroups = const [];
    duplicatesScanned = false;
    selectedAppPackages.clear();
    selectedFilePaths.clear();
    excludedAutoFilePaths.clear();
    scannedAt = null;
    storage = DeviceStorageUsage.empty;
    currentBrowseDir = androidStorageRoot;
  }

  // --------------------------------------------------------- wireless ADB

  Future<String> pairWireless(String hostPort, String pairingCode) async {
    final msg = await backend.pairWireless(hostPort, pairingCode);
    _log('✓ Ghép đôi Wi-Fi ($hostPort): $msg');
    return msg;
  }

  Future<String> connectWireless(String hostPort) async {
    final msg = await backend.connectWireless(hostPort);
    _log('✓ Kết nối ADB Wi-Fi ($hostPort): $msg');
    await _rememberWifiHost(hostPort.trim());
    await refreshDevices();
    if (devices.any((d) => d.id == hostPort.trim())) {
      await selectDevice(hostPort.trim());
    }
    return msg;
  }

  Future<String> switchUsbToWifi({int port = 5555}) async {
    final device = selectedDevice;
    if (device == null || !device.isReady) {
      throw const MobileCleanerException(
        'Hãy cắm và chọn 1 điện thoại Android qua USB trước.',
      );
    }
    final endpoint = await backend.enableTcpIpAndConnect(device.id, port: port);
    _log('✓ Đã chuyển sang ADB Wi-Fi: $endpoint (có thể rút cáp USB).');
    await _rememberWifiHost(endpoint);
    await refreshDevices();
    if (devices.any((d) => d.id == endpoint)) {
      await selectDevice(endpoint);
    }
    return endpoint;
  }

  Future<void> disconnectWireless(String hostPort) async {
    await backend.disconnectWireless(hostPort);
    _log('Đã ngắt kết nối ADB Wi-Fi: $hostPort');
    await refreshDevices();
  }

  Future<void> _rememberWifiHost(String hostPort) async {
    if (hostPort.isEmpty) return;
    final next = [
      hostPort,
      ...settings.recentWifiHosts.where((h) => h != hostPort),
    ].take(6).toList();
    settings = settings.copyWith(recentWifiHosts: next);
    await _settingsStore.save(settings);
    _notify();
  }

  // ----------------------------------------------------------------- scan

  Future<void> scanDevice() async {
    final device = selectedDevice;
    if (busy || device == null || !device.isReady) return;
    busy = true;
    lastError = null;
    selectedAppPackages.clear();
    selectedFilePaths.clear();
    excludedAutoFilePaths.clear();
    phaseText = 'Đọc dung lượng bộ nhớ …';
    _notify();

    final started = DateTime.now();
    _log('Bắt đầu quét thiết bị ${device.displayName} (${device.id}) …');
    try {
      final rawStorage = await backend.storageUsage(device.id);
      if (_disposed) return;
      storage = rawStorage;
      startFreeBytes ??= rawStorage.free;
      _notify();

      final scannedApps = await backend.listApps(
        device.id,
        onPhase: (p) {
          phaseText = p;
          _notify();
        },
      );
      if (_disposed) return;
      apps = scannedApps;
      _notify();

      final scanResult = await backend.scanStorage(
        device.id,
        isCancelled: () => _disposed,
        onPhase: (p) {
          phaseText = p;
          _notify();
        },
      );
      if (_disposed) return;
      files = scanResult.files;
      emptyDirs = scanResult.emptyDirs;
      duplicateGroups = const [];
      duplicatesScanned = false;
      scannedAt = DateTime.now();
      storage = storage.withSegments(_computeSegments());

      final elapsed = scannedAt!.difference(started).inSeconds;
      _log(
        'Quét xong trong ${elapsed}s: ${apps.length} ứng dụng, '
        '${files.length} tệp tin, ${emptyDirs.length} thư mục rỗng — '
        'có thể dọn tự động ~${formatBytes(autoCleanEstimatedBytes)}.',
      );
    } catch (e) {
      lastError = e.toString();
      _log('✗ Lỗi quét thiết bị: $e');
    } finally {
      busy = false;
      phaseText = '';
      _notify();
    }
  }

  // -------------------------------------------------------- UI navigation

  void setSubTab(MobileCleanerSubTab tab) {
    if (activeSubTab == tab) return;
    activeSubTab = tab;
    _notify();
  }

  void setAppFilter(MobileAppFilter filter) {
    appFilter = filter;
    _notify();
  }

  void setAppSort(MobileAppSort sort) {
    appSort = sort;
    _notify();
  }

  void setAppSearch(String query) {
    appSearch = query;
    _notify();
  }

  void setMediaTab(MobileMediaViewTab tab) {
    mediaTab = tab;
    if (tab != MobileMediaViewTab.images && tab != MobileMediaViewTab.videos) {
      mediaSourceFilter = null;
    }
    _notify();
  }

  void setMediaSourceFilter(MobileMediaSource? source) {
    mediaSourceFilter = source;
    _notify();
  }

  void setPhotoSubFilter(PhotoSubFilter filter) {
    photoSubFilter = filter;
    _notify();
  }

  void setQuickDeleteSkipConfirm(bool value) {
    quickDeleteSkipConfirm = value;
    _notify();
  }

  void setFileSort(MobileFileSort sort) {
    fileSort = sort;
    _notify();
  }

  void setFileSearch(String query) {
    fileSearch = query;
    _notify();
  }

  void setMediaGridView(bool grid) {
    mediaGridView = grid;
    _notify();
  }

  void openFolder(String path) {
    currentBrowseDir = path;
    _notify();
  }

  void navigateUpFolder() {
    if (currentBrowseDir == androidStorageRoot) return;
    final parent = p.posix.dirname(currentBrowseDir);
    currentBrowseDir =
        parent.startsWith(androidStorageRoot) ? parent : androidStorageRoot;
    _notify();
  }

  Future<void> setLargeFileMinBytes(int bytes) async {
    settings = settings.copyWith(largeFileMinBytes: bytes);
    await _settingsStore.save(settings);
    _notify();
  }

  // --------------------------------------------------------- auto clean

  Future<void> toggleAutoRule(AutoCleanRuleKind kind, bool enabled) async {
    final next = {...settings.enabledAutoRules};
    if (enabled) {
      next.add(kind);
    } else {
      next.remove(kind);
    }
    settings = settings.copyWith(enabledAutoRules: next);
    await _settingsStore.save(settings);
    _notify();
  }

  void toggleAutoFileIncluded(String path, bool include) {
    if (include) {
      excludedAutoFilePaths.remove(path);
    } else {
      excludedAutoFilePaths.add(path);
    }
    _notify();
  }

  /// Runs all enabled safe rules in one click: trims app caches, removes
  /// thumbnails/trash/temp/app-cache/leftover APKs, and deletes empty dirs.
  Future<MobileBatchResult> runAutoClean() async {
    final device = selectedDevice;
    if (busy || device == null || !device.isReady) {
      return const MobileBatchResult();
    }
    final groups = autoCleanGroups.where((g) => g.enabled).toList();
    if (groups.isEmpty) return const MobileBatchResult();

    busy = true;
    lastError = null;
    _notify();

    final beforeFree = storage.free;
    var succeeded = 0;
    var failed = 0;
    final errors = <String>[];
    final removedFilePaths = <String>{};
    final removedDirs = <String>{};

    _log('Bắt đầu dọn tự động (${groups.length} quy tắc an toàn) …');
    try {
      for (final group in groups) {
        if (_disposed) break;
        phaseText = 'Đang dọn: ${group.kind.title}';
        _notify();

        if (group.kind == AutoCleanRuleKind.trimAppCaches) {
          try {
            final gained = await backend.trimAllAppCaches(device.id);
            succeeded++;
            _log(
              '✓ ${group.kind.title}'
              '${gained > 0 ? ' — giải phóng ~${formatBytes(gained)}' : ''}',
            );
          } catch (e) {
            failed++;
            errors.add(e.toString());
            _log('✗ ${group.kind.title}: $e');
          }
          continue;
        }

        if (group.kind == AutoCleanRuleKind.emptyDirs) {
          if (group.emptyDirs.isEmpty) continue;
          final res = await backend.deleteEmptyDirectories(
            device.id,
            group.emptyDirs,
          );
          removedDirs.addAll(res.deleted);
          succeeded += res.deleted.length;
          failed += res.errors.length;
          errors.addAll(res.errors);
          _log('✓ Đã xoá ${res.deleted.length} thư mục rỗng.');
          continue;
        }

        final targets = group.files
            .where((f) => !excludedAutoFilePaths.contains(f.path))
            .toList();
        if (targets.isEmpty) continue;
        final res = await backend.deleteRemotePaths(
          device.id,
          targets.map((f) => f.path).toList(),
          notifyMediaStore: false,
        );
        removedFilePaths.addAll(res.deleted);
        succeeded += res.deleted.length;
        failed += res.errors.length;
        errors.addAll(res.errors);
        final freedInGroup = targets
            .where((f) => res.deleted.contains(f.path))
            .fold<int>(0, (sum, f) => sum + f.sizeBytes);
        _log(
          '✓ ${group.kind.title}: xoá ${res.deleted.length} tệp '
          '(~${formatBytes(freedInGroup)}).',
        );
      }

      if (removedFilePaths.isNotEmpty) {
        files = files
            .where((f) => !removedFilePaths.contains(f.path))
            .toList();
        selectedFilePaths.removeAll(removedFilePaths);
        excludedAutoFilePaths.removeAll(removedFilePaths);
      }
      if (removedDirs.isNotEmpty) {
        emptyDirs = emptyDirs.where((d) => !removedDirs.contains(d)).toList();
      }
      await _refreshStorageInternal(device.id);
    } finally {
      busy = false;
      phaseText = '';
      _notify();
    }

    final gained = storage.free - beforeFree;
    final freed = gained > 0 ? gained : 0;
    _log(
      'Hoàn tất dọn tự động: $succeeded mục thành công'
      '${failed > 0 ? ', $failed lỗi' : ''}. '
      'Bộ nhớ trống tăng thêm ${formatBytes(freed)} '
      '(hiện trống ${formatBytes(storage.free)}).',
    );
    return MobileBatchResult(
      succeeded: succeeded,
      failed: failed,
      freedBytes: freed,
      errors: errors,
    );
  }

  // --------------------------------------------------------- app actions

  void toggleAppSelected(MobileAppInfo app, bool on) {
    if (on && app.canSelectForRemoval) {
      selectedAppPackages.add(app.packageName);
    } else {
      selectedAppPackages.remove(app.packageName);
    }
    _notify();
  }

  void selectSafeSystemApps() {
    for (final app in apps) {
      if (app.isSystem &&
          app.safety == SystemAppSafety.safe &&
          app.canSelectForRemoval) {
        selectedAppPackages.add(app.packageName);
      }
    }
    _notify();
  }

  void clearAppSelection() {
    selectedAppPackages.clear();
    _notify();
  }

  Future<MobileBatchResult> uninstallApps(
    List<MobileAppInfo> targets, {
    bool backupApkFirst = false,
    String? backupDir,
  }) async {
    final device = selectedDevice;
    if (busy || device == null || !device.isReady || targets.isEmpty) {
      return const MobileBatchResult();
    }
    busy = true;
    lastError = null;
    _notify();

    var succeeded = 0;
    var failed = 0;
    var skipped = 0;
    final errors = <String>[];
    final beforeFree = storage.free;

    try {
      if (backupApkFirst && backupDir != null) {
        await _rememberBackupDir(backupDir);
      }
      final backupSessionDir = (backupApkFirst && backupDir != null)
          ? p.join(backupDir, '${_safeBackupFolderName(device)}_APKs')
          : null;

      for (final app in targets) {
        if (_disposed) break;
        if (app.isLocked) {
          skipped++;
          _log('⚠ Bỏ qua gói lõi hệ thống bị khoá: ${app.packageName}');
          continue;
        }
        phaseText = 'Đang gỡ: ${app.displayName} (${app.packageName})';
        _notify();

        if (backupSessionDir != null) {
          try {
            await backend.backupAppApks(
              device.id,
              app.packageName,
              backupSessionDir,
            );
            _log('✓ Đã sao lưu APK: ${app.packageName}');
          } catch (e) {
            skipped++;
            errors.add('Bỏ qua gỡ ${app.packageName} vì sao lưu APK lỗi: $e');
            _log('✗ Sao lưu APK lỗi, bỏ qua gỡ ${app.packageName}: $e');
            continue;
          }
        }

        try {
          await backend.uninstallApp(device.id, app);
          succeeded++;
          selectedAppPackages.remove(app.packageName);
          if (app.isSystem) {
            // System apps uninstalled for user 0 remain restorable.
            apps = [
              for (final existing in apps)
                if (existing.packageName == app.packageName)
                  existing.copyWith(
                    isUninstalledForUser: true,
                    isDisabled: false,
                  )
                else
                  existing,
            ];
            _log(
              '✓ Đã gỡ ứng dụng hệ thống ${app.displayName} (${app.packageName}) '
              '— có thể khôi phục trong mục Đã gỡ.',
            );
          } else {
            apps = apps
                .where((a) => a.packageName != app.packageName)
                .toList();
            _log('✓ Đã gỡ cài đặt ${app.displayName} (${app.packageName}).');
          }
        } catch (e) {
          failed++;
          errors.add(e.toString());
          _log('✗ Gỡ ${app.packageName} lỗi: $e');
        }
        _notify();
      }
      await _refreshStorageInternal(device.id);
    } finally {
      busy = false;
      phaseText = '';
      _notify();
    }

    final gained = storage.free - beforeFree;
    return MobileBatchResult(
      succeeded: succeeded,
      failed: failed,
      skipped: skipped,
      freedBytes: gained > 0 ? gained : 0,
      errors: errors,
    );
  }

  Future<MobileBatchResult> disableApps(List<MobileAppInfo> targets) async {
    final device = selectedDevice;
    if (busy || device == null || !device.isReady || targets.isEmpty) {
      return const MobileBatchResult();
    }
    busy = true;
    _notify();

    var succeeded = 0;
    var failed = 0;
    var skipped = 0;
    final errors = <String>[];
    try {
      for (final app in targets) {
        if (_disposed) break;
        if (app.isLocked) {
          skipped++;
          continue;
        }
        phaseText = 'Đang tắt: ${app.displayName}';
        _notify();
        try {
          await backend.disableApp(device.id, app);
          succeeded++;
          selectedAppPackages.remove(app.packageName);
          apps = [
            for (final existing in apps)
              if (existing.packageName == app.packageName)
                existing.copyWith(isDisabled: true)
              else
                existing,
          ];
          _log('✓ Đã tắt ứng dụng ${app.displayName} (${app.packageName}).');
        } catch (e) {
          failed++;
          errors.add(e.toString());
          _log('✗ Tắt ${app.packageName} lỗi: $e');
        }
        _notify();
      }
    } finally {
      busy = false;
      phaseText = '';
      _notify();
    }
    return MobileBatchResult(
      succeeded: succeeded,
      failed: failed,
      skipped: skipped,
      errors: errors,
    );
  }

  Future<bool> restoreApp(MobileAppInfo app) async {
    final device = selectedDevice;
    if (busy || device == null || !device.isReady) return false;
    busy = true;
    phaseText = 'Đang khôi phục: ${app.displayName}';
    _notify();
    try {
      await backend.restoreApp(device.id, app);
      apps = [
        for (final existing in apps)
          if (existing.packageName == app.packageName)
            existing.copyWith(isUninstalledForUser: false, isDisabled: false)
          else
            existing,
      ];
      _log('✓ Đã khôi phục ${app.displayName} (${app.packageName}).');
      return true;
    } catch (e) {
      _log('✗ Khôi phục ${app.packageName} lỗi: $e');
      return false;
    } finally {
      busy = false;
      phaseText = '';
      _notify();
    }
  }

  Future<bool> clearAppData(MobileAppInfo app) async {
    final device = selectedDevice;
    if (busy || device == null || !device.isReady || app.isLocked) return false;
    busy = true;
    phaseText = 'Xoá dữ liệu & cache: ${app.displayName}';
    _notify();
    try {
      await backend.clearAppData(device.id, app);
      apps = [
        for (final existing in apps)
          if (existing.packageName == app.packageName)
            existing.copyWith(dataBytes: 0, cacheBytes: 0)
          else
            existing,
      ];
      await _refreshStorageInternal(device.id);
      _log('✓ Đã xoá dữ liệu & cache của ${app.displayName}.');
      return true;
    } catch (e) {
      _log('✗ Xoá dữ liệu ${app.packageName} lỗi: $e');
      return false;
    } finally {
      busy = false;
      phaseText = '';
      _notify();
    }
  }

  Future<List<String>> backupAppApk(MobileAppInfo app, String destDir) async {
    final device = selectedDevice;
    if (busy || device == null || !device.isReady) return const [];
    busy = true;
    phaseText = 'Đang sao lưu APK: ${app.displayName}';
    _notify();
    try {
      await _rememberBackupDir(destDir);
      final written = await backend.backupAppApks(
        device.id,
        app.packageName,
        p.join(destDir, '${_safeBackupFolderName(device)}_APKs'),
      );
      _log('✓ Đã sao lưu ${written.length} file APK của ${app.packageName}.');
      return written;
    } catch (e) {
      _log('✗ Sao lưu APK ${app.packageName} lỗi: $e');
      return const [];
    } finally {
      busy = false;
      phaseText = '';
      _notify();
    }
  }

  // ---------------------------------------------------- file/media actions

  void toggleFileSelected(MobileFileEntry entry, bool on) {
    if (on) {
      selectedFilePaths.add(entry.path);
    } else {
      selectedFilePaths.remove(entry.path);
    }
    _notify();
  }

  /// Selects every file in the current filter, automatically skipping photos
  /// explicitly marked [PhotoMarkKind.keep] so protected memories stay safe.
  void selectAllFilteredFiles() {
    for (final file in filteredMediaFiles) {
      if (photoMarkOf(file.path) == PhotoMarkKind.keep) continue;
      selectedFilePaths.add(file.path);
    }
    _notify();
  }

  void clearFileSelection() {
    selectedFilePaths.clear();
    _notify();
  }

  // ------------------------------------------ photo marking & duplicates

  Future<void> setPhotoMark(String path, PhotoMarkKind? mark) async {
    final deviceId = selectedDeviceId;
    if (deviceId == null) return;
    final byDevice = {
      for (final e in settings.photoMarksByDevice.entries)
        e.key: Map<String, PhotoMarkKind>.from(e.value),
    };
    final deviceMarks = byDevice.putIfAbsent(deviceId, () => {});
    if (mark == null) {
      deviceMarks.remove(path);
    } else {
      deviceMarks[path] = mark;
      if (mark == PhotoMarkKind.keep) {
        selectedFilePaths.remove(path);
      }
    }
    if (deviceMarks.isEmpty) {
      byDevice.remove(deviceId);
    }
    settings = settings.copyWith(photoMarksByDevice: byDevice);
    if (mark == PhotoMarkKind.keep && duplicateGroups.isNotEmpty) {
      duplicateGroups = [
        for (final g in duplicateGroups)
          if (g.entries.any((e) => e.path == path))
            g.copyWith(recommendedKeepPath: path)
          else
            g,
      ];
    }
    _notify();
    await _settingsStore.save(settings);
  }

  Future<void> togglePhotoMark(String path, PhotoMarkKind mark) {
    final current = photoMarkOf(path);
    return setPhotoMark(path, current == mark ? null : mark);
  }

  Future<void> clearPhotoMarks({PhotoMarkKind? onlyKind}) async {
    final deviceId = selectedDeviceId;
    if (deviceId == null) return;
    final existing = settings.photoMarksByDevice[deviceId];
    if (existing == null || existing.isEmpty) return;

    final byDevice = {
      for (final e in settings.photoMarksByDevice.entries)
        e.key: Map<String, PhotoMarkKind>.from(e.value),
    };
    if (onlyKind == null) {
      byDevice.remove(deviceId);
    } else {
      byDevice[deviceId]?.removeWhere((_, kind) => kind == onlyKind);
      if (byDevice[deviceId]?.isEmpty == true) {
        byDevice.remove(deviceId);
      }
    }
    settings = settings.copyWith(photoMarksByDevice: byDevice);
    _notify();
    await _settingsStore.save(settings);
  }

  void updateDuplicateOptions(DuplicateScanOptions next) {
    duplicateOptions = next;
    _notify();
  }

  Future<void> scanDuplicatePhotos() async {
    final device = selectedDevice;
    if (busy || device == null || !device.isReady) return;
    final images = allImages;
    if (images.length < 2) {
      duplicateGroups = const [];
      duplicatesScanned = true;
      _log('Không đủ ảnh để so sánh ảnh trùng (cần ít nhất 2 ảnh).');
      _notify();
      return;
    }

    busy = true;
    lastError = null;
    phaseText = 'Đang tìm ảnh trùng trong ${images.length} hình ảnh …';
    _notify();

    try {
      final groups = await duplicateDetector.detect(
        deviceId: device.id,
        images: images,
        marks: currentPhotoMarks,
        options: duplicateOptions,
        isCancelled: () => _disposed,
        onPhase: (p) {
          phaseText = p;
          _notify();
        },
      );
      if (_disposed) return;
      duplicateGroups = groups;
      duplicatesScanned = true;
      _log(
        groups.isEmpty
            ? 'Không phát hiện ảnh trùng nào theo tiêu chí đang bật.'
            : 'Phát hiện ${groups.length} nhóm ảnh trùng '
                  '($duplicateExtraCount bản thừa · có thể giải phóng '
                  '~${formatBytes(duplicateReclaimableBytes)}).',
      );
    } catch (e) {
      lastError = e.toString();
      _log('✗ Lỗi tìm ảnh trùng: $e');
    } finally {
      busy = false;
      phaseText = '';
      _notify();
    }
  }

  /// Overrides which copy inside [groupId] should be kept.
  void setDuplicateGroupKeep(String groupId, String keepPath) {
    duplicateGroups = [
      for (final g in duplicateGroups)
        if (g.id == groupId && g.entries.any((e) => e.path == keepPath))
          g.copyWith(recommendedKeepPath: keepPath)
        else
          g,
    ];
    selectedFilePaths.remove(keepPath);
    _notify();
  }

  /// Marks and selects all extra duplicate copies across every detected group
  /// while preserving the recommended keep copy and any user-marked `keep`
  /// photos.
  Future<int> markDuplicateExtrasForDelete() async {
    final deviceId = selectedDeviceId;
    if (deviceId == null || duplicateGroups.isEmpty) return 0;

    final byDevice = {
      for (final e in settings.photoMarksByDevice.entries)
        e.key: Map<String, PhotoMarkKind>.from(e.value),
    };
    final deviceMarks = byDevice.putIfAbsent(deviceId, () => {});
    var marked = 0;

    for (final group in duplicateGroups) {
      selectedFilePaths.remove(group.recommendedKeepPath);
      for (final extra in group.extraCopies) {
        if (deviceMarks[extra.path] == PhotoMarkKind.keep) continue;
        deviceMarks[extra.path] = PhotoMarkKind.markedDelete;
        selectedFilePaths.add(extra.path);
        marked++;
      }
    }

    settings = settings.copyWith(photoMarksByDevice: byDevice);
    _log(
      'Đã chọn & đánh dấu xoá $marked bản ảnh trùng '
      '(giữ nguyên bản tốt nhất và ảnh đã đánh dấu Giữ lại).',
    );
    _notify();
    await _settingsStore.save(settings);
    return marked;
  }

  /// Fast single-photo delete used inside Quick Photo Triage mode.
  Future<bool> quickDeleteSinglePhoto(MobileFileEntry entry) async {
    final res = await deleteFiles([entry]);
    return res.succeeded > 0;
  }

  Future<void> _pruneDeletedPathsFromTriage(Set<String> deletedSet) async {
    if (deletedSet.isEmpty) return;
    final deviceId = selectedDeviceId;
    if (deviceId != null) {
      final existing = settings.photoMarksByDevice[deviceId];
      if (existing != null && existing.keys.any(deletedSet.contains)) {
        final byDevice = {
          for (final e in settings.photoMarksByDevice.entries)
            e.key: Map<String, PhotoMarkKind>.from(e.value),
        };
        byDevice[deviceId]?.removeWhere((k, _) => deletedSet.contains(k));
        if (byDevice[deviceId]?.isEmpty == true) {
          byDevice.remove(deviceId);
        }
        settings = settings.copyWith(photoMarksByDevice: byDevice);
        await _settingsStore.save(settings);
      }
    }
    if (duplicateGroups.isNotEmpty) {
      final marks = currentPhotoMarks;
      final nextGroups = <DuplicatePhotoGroup>[];
      for (final g in duplicateGroups) {
        final remaining = g.entries
            .where((e) => !deletedSet.contains(e.path))
            .toList();
        if (remaining.length < 2) continue;
        final keepStillThere = remaining.any(
          (e) => e.path == g.recommendedKeepPath,
        );
        nextGroups.add(
          g.copyWith(
            entries: remaining,
            recommendedKeepPath: keepStillThere
                ? g.recommendedKeepPath
                : PhotoDuplicateDetector.pickRecommendedKeep(remaining, marks),
          ),
        );
      }
      duplicateGroups = nextGroups;
    }
  }

  Future<MobileBatchResult> backupFiles(
    List<MobileFileEntry> targets,
    String destDir,
  ) async {
    final device = selectedDevice;
    if (busy || device == null || !device.isReady || targets.isEmpty) {
      return const MobileBatchResult();
    }
    busy = true;
    _notify();
    try {
      return await _backupFilesInternal(device, targets, destDir);
    } finally {
      busy = false;
      phaseText = '';
      _notify();
    }
  }

  /// Deletes [targets] from the device.
  ///
  /// When [backupFirst] is true, EVERY file is backed up and verified on local
  /// disk before deletion. Any file that fails backup is skipped and NEVER
  /// deleted from the device.
  Future<MobileBatchResult> deleteFiles(
    List<MobileFileEntry> targets, {
    bool backupFirst = false,
    String? backupDir,
  }) async {
    final device = selectedDevice;
    if (busy || device == null || !device.isReady || targets.isEmpty) {
      return const MobileBatchResult();
    }
    if (backupFirst && (backupDir == null || backupDir.trim().isEmpty)) {
      throw const MobileCleanerException(
        'Vui lòng chọn thư mục sao lưu trên máy tính trước khi xoá.',
      );
    }

    busy = true;
    lastError = null;
    _notify();

    final beforeFree = storage.free;
    var skipped = 0;
    final errors = <String>[];
    final toDelete = <MobileFileEntry>[];

    try {
      if (backupFirst) {
        final sessionFolder = p.join(
          backupDir!,
          _safeBackupFolderName(device),
        );
        await _rememberBackupDir(backupDir);
        _log(
          'Sao lưu ${targets.length} tệp về $sessionFolder trước khi xoá …',
        );
        for (var i = 0; i < targets.length; i++) {
          if (_disposed) break;
          final entry = targets[i];
          phaseText =
              'Sao lưu (${i + 1}/${targets.length}): ${entry.name}';
          _notify();
          try {
            final localPath = _localBackupPath(sessionFolder, entry);
            await backend.pullFile(device.id, entry.path, localPath);
            final localFile = File(localPath);
            final ok =
                localFile.existsSync() &&
                (entry.sizeBytes == 0 || localFile.lengthSync() > 0);
            if (!ok) {
              throw const MobileCleanerException(
                'Tệp sao lưu không tồn tại hoặc rỗng sau khi kéo.',
              );
            }
            toDelete.add(entry);
          } catch (e) {
            skipped++;
            errors.add('Giữ nguyên ${entry.name} vì sao lưu lỗi: $e');
            _log('✗ Sao lưu lỗi, KHÔNG xoá ${entry.name}: $e');
          }
        }
      } else {
        toDelete.addAll(targets);
      }

      if (toDelete.isEmpty || _disposed) {
        return MobileBatchResult(
          succeeded: 0,
          failed: 0,
          skipped: skipped,
          errors: errors,
        );
      }

      phaseText = 'Đang xoá ${toDelete.length} tệp trên điện thoại …';
      _notify();

      final hasMedia = toDelete.any(
        (e) =>
            e.category == MobileFileCategory.image ||
            e.category == MobileFileCategory.video ||
            e.category == MobileFileCategory.audio,
      );
      final res = await backend.deleteRemotePaths(
        device.id,
        toDelete.map((e) => e.path).toList(),
        notifyMediaStore: hasMedia,
      );

      final deletedSet = res.deleted.toSet();
      files = files.where((f) => !deletedSet.contains(f.path)).toList();
      selectedFilePaths.removeAll(deletedSet);
      excludedAutoFilePaths.removeAll(deletedSet);
      await _pruneDeletedPathsFromTriage(deletedSet);
      errors.addAll(res.errors);

      await _refreshStorageInternal(device.id);

      final estimatedFreed = toDelete
          .where((e) => deletedSet.contains(e.path))
          .fold<int>(0, (sum, e) => sum + e.sizeBytes);
      final actualGain = storage.free - beforeFree;
      final freed = actualGain > 0 ? actualGain : estimatedFreed;

      _log(
        '✓ Đã xoá ${res.deleted.length} tệp (~${formatBytes(freed)})'
        '${skipped > 0 ? ', bỏ qua $skipped tệp do sao lưu lỗi' : ''}'
        '${res.errors.isNotEmpty ? ', ${res.errors.length} lỗi' : ''}.',
      );
      return MobileBatchResult(
        succeeded: res.deleted.length,
        failed: res.errors.length,
        skipped: skipped,
        freedBytes: freed,
        errors: errors,
      );
    } finally {
      busy = false;
      phaseText = '';
      _notify();
    }
  }

  Future<MobileBatchResult> _backupFilesInternal(
    MobileDevice device,
    List<MobileFileEntry> targets,
    String destDir,
  ) async {
    await _rememberBackupDir(destDir);
    final sessionFolder = p.join(destDir, _safeBackupFolderName(device));
    var succeeded = 0;
    var failed = 0;
    final errors = <String>[];

    _log('Bắt đầu sao lưu ${targets.length} tệp về $sessionFolder …');
    for (var i = 0; i < targets.length; i++) {
      if (_disposed) break;
      final entry = targets[i];
      phaseText = 'Sao lưu (${i + 1}/${targets.length}): ${entry.name}';
      _notify();
      try {
        final localPath = _localBackupPath(sessionFolder, entry);
        await backend.pullFile(device.id, entry.path, localPath);
        succeeded++;
      } catch (e) {
        failed++;
        errors.add('${entry.name}: $e');
        _log('✗ Sao lưu ${entry.name} lỗi: $e');
      }
    }
    _log(
      '✓ Sao lưu xong: $succeeded/${targets.length} tệp vào $sessionFolder.',
    );
    return MobileBatchResult(
      succeeded: succeeded,
      failed: failed,
      errors: errors,
    );
  }

  Future<void> _rememberBackupDir(String dir) async {
    settings = settings.copyWith(lastBackupDir: dir);
    await _settingsStore.save(settings);
  }

  String _safeBackupFolderName(MobileDevice device) {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}';
    final cleanName = device.displayName
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return '${cleanName.isEmpty ? 'Android' : cleanName}_$stamp';
  }

  String _localBackupPath(String sessionFolder, MobileFileEntry entry) {
    final relParts = entry.relativePath
        .split('/')
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .toList();
    return p.joinAll([sessionFolder, ...relParts]);
  }

  // ------------------------------------------------------------- storage

  Future<void> _refreshStorageInternal(String deviceId) async {
    try {
      final latest = await backend.storageUsage(deviceId);
      if (_disposed) return;
      storage = latest.withSegments(_computeSegments(overrideUsage: latest));
    } catch (_) {
      storage = storage.withSegments(_computeSegments());
    }
  }

  List<StorageBreakdownSegment> _computeSegments({
    DeviceStorageUsage? overrideUsage,
  }) {
    final usage = overrideUsage ?? storage;
    if (!usage.hasData) return const [];

    var images = 0;
    var videos = 0;
    var docsAudio = 0;
    var apksArchives = 0;
    var junk = 0;

    for (final f in files) {
      switch (f.category) {
        case MobileFileCategory.image:
          images += f.sizeBytes;
        case MobileFileCategory.video:
          videos += f.sizeBytes;
        case MobileFileCategory.document || MobileFileCategory.audio:
          docsAudio += f.sizeBytes;
        case MobileFileCategory.apk || MobileFileCategory.archive:
          apksArchives += f.sizeBytes;
        case MobileFileCategory.junk:
          junk += f.sizeBytes;
        case MobileFileCategory.other:
          break;
      }
    }

    final appsTotal = apps
        .where((a) => !a.isUninstalledForUser)
        .fold<int>(0, (sum, a) => sum + a.totalBytes);
    final accounted = images + videos + appsTotal + docsAudio + apksArchives + junk;
    final other = usage.used > accounted ? usage.used - accounted : 0;

    return [
      if (images > 0)
        StorageBreakdownSegment(kind: StorageSegmentKind.images, bytes: images),
      if (videos > 0)
        StorageBreakdownSegment(kind: StorageSegmentKind.videos, bytes: videos),
      if (appsTotal > 0)
        StorageBreakdownSegment(
          kind: StorageSegmentKind.apps,
          bytes: appsTotal,
        ),
      if (docsAudio > 0)
        StorageBreakdownSegment(
          kind: StorageSegmentKind.documentsAudio,
          bytes: docsAudio,
        ),
      if (apksArchives > 0)
        StorageBreakdownSegment(
          kind: StorageSegmentKind.apksArchives,
          bytes: apksArchives,
        ),
      if (junk > 0)
        StorageBreakdownSegment(kind: StorageSegmentKind.junk, bytes: junk),
      if (other > 0)
        StorageBreakdownSegment(kind: StorageSegmentKind.other, bytes: other),
      if (usage.free > 0)
        StorageBreakdownSegment(
          kind: StorageSegmentKind.free,
          bytes: usage.free,
        ),
    ];
  }

  // ------------------------------------------------------------- plumbing

  void _log(String message) {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    logLines.add(
      '${two(now.hour)}:${two(now.minute)}:${two(now.second)}  $message',
    );
    if (logLines.length > 500) {
      logLines.removeRange(0, logLines.length - 500);
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(previewService.dispose());
    super.dispose();
  }
}
