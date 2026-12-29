import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/migration_models.dart';
import '../models/migration_profile.dart';
import 'migration_process_runner.dart';
import 'resumable_archive_downloader.dart';
import 'toolchain_catalog_client.dart';

class ToolchainIsolationException implements Exception {
  const ToolchainIsolationException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AndroidLicenseRequiredException implements Exception {
  const AndroidLicenseRequiredException(this.pendingLicenses);

  final List<AndroidLicenseAgreement> pendingLicenses;

  @override
  String toString() =>
      'Cần đọc và chấp nhận ${pendingLicenses.length} license Android SDK trước khi cài.';
}

/// Resolved isolated Flutter configuration path & child-process environment.
class IsolatedFlutterConfigPlan {
  const IsolatedFlutterConfigPlan({
    required this.settingsFilePath,
    required this.environmentOverrides,
    required this.usesIsolatedHome,
  });

  final String settingsFilePath;
  final Map<String, String> environmentOverrides;
  final bool usesIsolatedHome;
}

/// Manages AMC's side-by-side Flutter, JDK, and Android SDK toolchains,
/// verifies checksums and publisher catalogs, handles user-approved Android
/// licenses, and constructs strictly isolated child-process environments.
class ManagedToolchainService {
  ManagedToolchainService({
    Directory? rootDirectory,
    MigrationProcessRunner? processRunner,
    ToolchainCatalogClient? catalogClient,
    ResumableArchiveDownloader? downloader,
    HostPlatformArch? host,
    Map<String, String>? hostEnvironment,
    DateTime Function()? now,
  }) : _rootOverride = rootDirectory,
       _runner = processRunner ?? const IoMigrationProcessRunner(),
       _catalog = catalogClient ?? ToolchainCatalogClient(),
       _downloader =
           downloader ??
           ResumableArchiveDownloader(
             processRunner: processRunner,
             host: host,
           ),
       _host = host ?? HostPlatformArch.detect(),
       _hostEnvironment = hostEnvironment,
       _now = now ?? DateTime.now;

  final Directory? _rootOverride;
  final MigrationProcessRunner _runner;
  final ToolchainCatalogClient _catalog;
  final ResumableArchiveDownloader _downloader;
  final HostPlatformArch _host;
  final Map<String, String>? _hostEnvironment;
  final DateTime Function() _now;

  Directory? _cachedRoot;

  Map<String, String> get _env => _hostEnvironment ?? Platform.environment;

  Future<Directory> resolveRootDirectory() async {
    if (_rootOverride != null) {
      await _rootOverride.create(recursive: true);
      return _rootOverride;
    }
    if (_cachedRoot != null) return _cachedRoot!;
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'flutter_migration', 'toolchains'));
    await dir.create(recursive: true);
    _cachedRoot = dir;
    return dir;
  }

  /// Computes the exact Flutter config file path and env overrides matching
  /// Flutter 3.50.3's `Config._configPath` rules, without touching the user's
  /// global `~/.flutter_settings` or `%APPDATA%\.flutter_settings`.
  IsolatedFlutterConfigPlan planIsolatedFlutterConfig({
    required String managedRootPath,
    required String profileId,
    bool Function(String path)? fileExistsCheck,
  }) {
    final exists = fileExistsCheck ?? ((path) => File(path).existsSync());
    final profileConfigRoot = p.normalize(
      p.join(managedRootPath, 'config', profileId),
    );
    final overrides = <String, String>{};

    if (_host.isWindows) {
      final isolatedAppData = p.join(profileConfigRoot, 'appdata');
      final settingsFile = p.join(isolatedAppData, '.flutter_settings');
      final realUserProfile = _env['USERPROFILE'] ?? '';
      final realLocalAppData = _env['LOCALAPPDATA'] ?? '';

      overrides['APPDATA'] = isolatedAppData;
      if (realLocalAppData.isNotEmpty) {
        overrides['LOCALAPPDATA'] = realLocalAppData;
      }
      if (realUserProfile.isNotEmpty) {
        overrides['USERPROFILE'] = realUserProfile;
        overrides['GRADLE_USER_HOME'] =
            _env['GRADLE_USER_HOME'] ?? p.join(realUserProfile, '.gradle');
        overrides['ANDROID_USER_HOME'] =
            _env['ANDROID_USER_HOME'] ?? p.join(realUserProfile, '.android');
      }
      if (_env['PUB_CACHE'] != null && _env['PUB_CACHE']!.isNotEmpty) {
        overrides['PUB_CACHE'] = _env['PUB_CACHE']!;
      } else if (realLocalAppData.isNotEmpty) {
        overrides['PUB_CACHE'] = p.join(realLocalAppData, 'Pub', 'Cache');
      }

      return IsolatedFlutterConfigPlan(
        settingsFilePath: settingsFile,
        environmentOverrides: overrides,
        usesIsolatedHome: false,
      );
    }

    // macOS / Linux: Flutter checks `$HOME/.flutter_settings` BEFORE `$XDG_CONFIG_HOME`!
    final realHome = _env['HOME'] ?? '';
    final legacyHomeSettings =
        realHome.isEmpty ? '' : p.join(realHome, '.flutter_settings');
    final hasLegacyHomeSettings =
        legacyHomeSettings.isNotEmpty && exists(legacyHomeSettings);

    if (hasLegacyHomeSettings) {
      final isolatedHome = p.join(profileConfigRoot, 'home');
      final settingsFile = p.join(isolatedHome, '.flutter_settings');
      overrides['HOME'] = isolatedHome;
      overrides['XDG_CONFIG_HOME'] = p.join(profileConfigRoot, 'xdg');
      if (realHome.isNotEmpty) {
        overrides['PUB_CACHE'] =
            _env['PUB_CACHE'] ?? p.join(realHome, '.pub-cache');
        overrides['GRADLE_USER_HOME'] =
            _env['GRADLE_USER_HOME'] ?? p.join(realHome, '.gradle');
        overrides['ANDROID_USER_HOME'] =
            _env['ANDROID_USER_HOME'] ?? p.join(realHome, '.android');
        final realGitConfig = p.join(realHome, '.gitconfig');
        if (exists(realGitConfig)) {
          overrides['GIT_CONFIG_GLOBAL'] = realGitConfig;
        }
      }
      return IsolatedFlutterConfigPlan(
        settingsFilePath: settingsFile,
        environmentOverrides: overrides,
        usesIsolatedHome: true,
      );
    }

    // No `$HOME/.flutter_settings` exists → XDG_CONFIG_HOME takes effect cleanly.
    final xdgDir = p.join(profileConfigRoot, 'xdg');
    final settingsFile = p.join(xdgDir, 'settings');
    overrides['XDG_CONFIG_HOME'] = xdgDir;
    return IsolatedFlutterConfigPlan(
      settingsFilePath: settingsFile,
      environmentOverrides: overrides,
      usesIsolatedHome: false,
    );
  }

  /// Verifies that the planned Flutter settings path is strictly inside AMC's
  /// managed toolchain root before writing `jdk-dir` and `android-sdk`.
  Future<IsolatedFlutterConfigPlan> ensureIsolatedFlutterConfig({
    required MigrationProfile profile,
    required String? jdkHomePath,
    required String? androidSdkPath,
  }) async {
    final root = await resolveRootDirectory();
    final plan = planIsolatedFlutterConfig(
      managedRootPath: root.path,
      profileId: profile.id,
    );

    final normalizedRoot = p.normalize(p.absolute(root.path));
    final normalizedSettings = p.normalize(p.absolute(plan.settingsFilePath));
    if (!p.isWithin(normalizedRoot, normalizedSettings)) {
      throw ToolchainIsolationException(
        'Từ chối ghi cấu hình Flutter ra ngoài thư mục quản lý của AMC: '
        '$normalizedSettings (root: $normalizedRoot)',
      );
    }

    final settingsFile = File(normalizedSettings);
    await settingsFile.parent.create(recursive: true);

    final configMap = <String, Object?>{};
    if (await settingsFile.exists()) {
      try {
        final decoded = jsonDecode(await settingsFile.readAsString());
        if (decoded is Map) {
          configMap.addAll(Map<String, Object?>.from(decoded));
        }
      } catch (_) {
        // Rewrite clean JSON if corrupted.
      }
    }

    if (jdkHomePath != null && jdkHomePath.isNotEmpty) {
      configMap['jdk-dir'] = jdkHomePath;
    }
    if (androidSdkPath != null && androidSdkPath.isNotEmpty) {
      configMap['android-sdk'] = androidSdkPath;
    }

    await settingsFile.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(configMap)}\n',
      flush: true,
    );
    return plan;
  }

  /// Builds the full child-process environment so Flutter, Dart, Gradle, and
  /// sdkmanager always resolve AMC's profile toolchain before system defaults.
  Future<({Map<String, String> environment, IsolatedFlutterConfigPlan config})>
  buildIsolatedEnvironment({
    required MigrationProfile profile,
    required String? flutterRootPath,
    required String? jdkHomePath,
    required String? androidSdkPath,
  }) async {
    final configPlan = await ensureIsolatedFlutterConfig(
      profile: profile,
      jdkHomePath: jdkHomePath,
      androidSdkPath: androidSdkPath,
    );

    final pathSep = _host.isWindows ? ';' : ':';
    final prependedPaths = <String>[
      if (flutterRootPath != null && flutterRootPath.isNotEmpty) ...[
        p.join(flutterRootPath, 'bin'),
        p.join(flutterRootPath, 'bin', 'cache', 'dart-sdk', 'bin'),
      ],
      if (jdkHomePath != null && jdkHomePath.isNotEmpty)
        p.join(jdkHomePath, 'bin'),
      if (androidSdkPath != null && androidSdkPath.isNotEmpty) ...[
        p.join(androidSdkPath, 'cmdline-tools', 'latest', 'bin'),
        p.join(androidSdkPath, 'platform-tools'),
      ],
    ];

    final existingPath = _env['PATH'] ?? _env['Path'] ?? '';
    final combinedPath = [
      ...prependedPaths,
      if (existingPath.isNotEmpty) existingPath,
    ].join(pathSep);

    final environment = <String, String>{
      ..._env,
      ...configPlan.environmentOverrides,
      'PATH': combinedPath,
      if (_host.isWindows) 'Path': combinedPath,
      if (flutterRootPath != null && flutterRootPath.isNotEmpty)
        'FLUTTER_ROOT': flutterRootPath,
      if (jdkHomePath != null && jdkHomePath.isNotEmpty)
        'JAVA_HOME': jdkHomePath,
      if (androidSdkPath != null && androidSdkPath.isNotEmpty) ...{
        'ANDROID_HOME': androidSdkPath,
        'ANDROID_SDK_ROOT': androidSdkPath,
      },
      // Avoid interactive prompts / ANSI noise in logs.
      'CI': 'false',
      'FLUTTER_SUPPRESS_ANALYTICS': 'true',
      'NO_COLOR': '1',
    };

    return (environment: environment, config: configPlan);
  }

  /// Inspects both AMC's managed toolchain and system defaults against [profile]
  /// and the union of [requiredCompileSdks] across selected projects.
  Future<ToolchainStatusSnapshot> inspectToolchain({
    required MigrationProfile profile,
    Set<int> requiredCompileSdks = const {},
    bool requiresNdk = false,
    bool fetchRemoteCatalog = false,
  }) async {
    final root = await resolveRootDirectory();
    final apiLevels = <int>{profile.defaultCompileSdk, ...requiredCompileSdks};

    // 1. Locate AMC-managed binaries.
    final managedFlutterDir = _findFlutterRoot(
      Directory(p.join(root.path, 'flutter', profile.flutterVersion)),
    );
    final managedJdkHome = _findJdkHome(
      Directory(p.join(root.path, 'jdk', 'temurin-${profile.jdkMajor}')),
    );
    final managedAndroidSdk = Directory(p.join(root.path, 'android-sdk'));
    final managedSdkManager = _findSdkManager(managedAndroidSdk);

    // 2. Probe system defaults for transparent side-by-side comparison.
    final systemFlutterInfo = await _probeFlutterVersion(
      _host.isWindows ? 'flutter.bat' : 'flutter',
    );
    final systemJavaInfo = await _probeJavaVersion(
      _host.isWindows ? 'java.exe' : 'java',
    );

    // 3. Probe managed Flutter & JDK if present.
    final managedFlutterInfo = managedFlutterDir == null
        ? null
        : await _probeFlutterVersion(flutterExecutableIn(managedFlutterDir));
    final managedJavaInfo = managedJdkHome == null
        ? null
        : await _probeJavaVersion(javaExecutableIn(managedJdkHome));

    // Reuse managed first; reuse system ONLY if exact version matches profile.
    final flutterMatchesManaged =
        managedFlutterInfo != null &&
        managedFlutterInfo.flutterVersion == profile.flutterVersion;
    final flutterMatchesSystem =
        systemFlutterInfo != null &&
        systemFlutterInfo.flutterVersion == profile.flutterVersion;

    final effectiveFlutterRoot = flutterMatchesManaged
        ? managedFlutterDir
        : (flutterMatchesSystem ? systemFlutterInfo.sdkRoot : null);

    final jdkMatchesManaged =
        managedJavaInfo != null && managedJavaInfo.major == profile.jdkMajor;
    final jdkMatchesSystem =
        systemJavaInfo != null && systemJavaInfo.major == profile.jdkMajor;

    final effectiveJdkHome = jdkMatchesManaged
        ? managedJdkHome
        : (jdkMatchesSystem ? systemJavaInfo.javaHome : null);

    final components = <ToolchainComponentStatus>[
      ToolchainComponentStatus(
        id: 'flutter',
        label: 'Flutter SDK (${profile.flutterVersion})',
        requiredVersion: profile.flutterVersion,
        state: flutterMatchesManaged
            ? ToolchainComponentState.readyManaged
            : flutterMatchesSystem
            ? ToolchainComponentState.readySystemMatch
            : (systemFlutterInfo != null
                  ? ToolchainComponentState.versionMismatch
                  : ToolchainComponentState.missing),
        managedVersion: managedFlutterInfo?.flutterVersion,
        managedPath: managedFlutterDir,
        systemVersion: systemFlutterInfo?.flutterVersion,
        systemPath: systemFlutterInfo?.sdkRoot,
        detail: flutterMatchesManaged
            ? 'Đang dùng bản Flutter ${profile.flutterVersion} do AMC quản lý.'
            : flutterMatchesSystem
            ? 'Tái sử dụng Flutter ${profile.flutterVersion} đúng phiên bản trên máy.'
            : systemFlutterInfo != null
            ? 'Máy đang mặc định Flutter ${systemFlutterInfo.flutterVersion} — cần cài song song ${profile.flutterVersion} trong AMC.'
            : 'Chưa có Flutter ${profile.flutterVersion}.',
      ),
      ToolchainComponentStatus(
        id: 'dart',
        label: 'Dart SDK (${profile.dartVersion})',
        requiredVersion: profile.dartVersion,
        state: flutterMatchesManaged
            ? ToolchainComponentState.readyManaged
            : flutterMatchesSystem
            ? ToolchainComponentState.readySystemMatch
            : ToolchainComponentState.missing,
        managedVersion: managedFlutterInfo?.dartVersion,
        managedPath: managedFlutterDir == null
            ? null
            : dartExecutableIn(managedFlutterDir),
        systemVersion: systemFlutterInfo?.dartVersion,
        detail: 'Đi kèm bên trong gói Flutter ${profile.flutterVersion}.',
      ),
      ToolchainComponentStatus(
        id: 'jdk',
        label: 'JDK ${profile.jdkMajor} (Adoptium Temurin)',
        requiredVersion: 'JDK ${profile.jdkMajor}',
        state: jdkMatchesManaged
            ? ToolchainComponentState.readyManaged
            : jdkMatchesSystem
            ? ToolchainComponentState.readySystemMatch
            : (systemJavaInfo != null
                  ? ToolchainComponentState.versionMismatch
                  : ToolchainComponentState.missing),
        managedVersion: managedJavaInfo?.rawVersion,
        managedPath: managedJdkHome,
        systemVersion: systemJavaInfo?.rawVersion,
        systemPath: systemJavaInfo?.javaHome,
        detail: jdkMatchesManaged
            ? 'Đang dùng JDK ${managedJavaInfo.rawVersion} do AMC quản lý.'
            : jdkMatchesSystem
            ? 'Tái sử dụng JDK ${systemJavaInfo.rawVersion} đúng major ${profile.jdkMajor} trên máy.'
            : systemJavaInfo != null
            ? 'Máy đang mặc định JDK ${systemJavaInfo.rawVersion} — cần cài song song JDK ${profile.jdkMajor} trong AMC.'
            : 'Chưa có JDK ${profile.jdkMajor}.',
      ),
    ];

    // 4. Android SDK root + cmdline-tools + required packages.
    final hasManagedAndroidCmdline = managedSdkManager != null;
    final systemAndroidHome = _detectSystemAndroidSdk();
    final effectiveAndroidSdk = hasManagedAndroidCmdline
        ? managedAndroidSdk.path
        : (_hasAllAndroidPackages(
                Directory(systemAndroidHome ?? ''),
                apiLevels,
                requiresNdk: requiresNdk,
                ndkVersion: profile.recommendedNdkVersion,
              )
              ? systemAndroidHome
              : managedAndroidSdk.path);

    AndroidRepositoryCatalog? remoteCatalog;
    if (fetchRemoteCatalog) {
      try {
        remoteCatalog = await _catalog.fetchAndroidCatalog(host: _host);
      } catch (_) {
        // Offline inspection still reports local SDK state cleanly.
      }
    }

    final requiredPackages =
        remoteCatalog?.resolveRequiredPackageIds(
          apiLevels,
          requiresNdk: requiresNdk,
          recommendedNdkVersion: profile.recommendedNdkVersion,
        ) ??
        _fallbackAndroidPackages(
          apiLevels,
          requiresNdk: requiresNdk,
          ndkVersion: profile.recommendedNdkVersion,
        );

    final sdkRootDir = Directory(effectiveAndroidSdk ?? managedAndroidSdk.path);
    final isUsingSystemSdk =
        systemAndroidHome != null &&
        p.normalize(sdkRootDir.path).toLowerCase() ==
            p.normalize(systemAndroidHome).toLowerCase() &&
        !hasManagedAndroidCmdline;

    components.add(
      ToolchainComponentStatus(
        id: 'android-cmdline-tools',
        label: 'Android SDK cmdline-tools',
        requiredVersion: 'latest',
        state: hasManagedAndroidCmdline
            ? ToolchainComponentState.readyManaged
            : (_findSdkManager(sdkRootDir) != null
                  ? ToolchainComponentState.readySystemMatch
                  : ToolchainComponentState.missing),
        managedPath: managedSdkManager,
        systemPath: systemAndroidHome,
        detail: hasManagedAndroidCmdline
            ? 'Đã cài trong SDK root của AMC.'
            : _findSdkManager(sdkRootDir) != null
            ? 'Tái sử dụng cmdline-tools từ Android SDK sẵn có.'
            : 'Cần tải Android cmdline-tools vào SDK root của AMC.',
      ),
    );

    for (final pkgId in requiredPackages) {
      final installed = _isAndroidPackageInstalled(sdkRootDir, pkgId);
      components.add(
        ToolchainComponentStatus(
          id: 'android-pkg:$pkgId',
          label: 'Android SDK: $pkgId',
          requiredVersion: pkgId,
          androidPackageId: pkgId,
          state: installed
              ? (isUsingSystemSdk
                    ? ToolchainComponentState.readySystemMatch
                    : ToolchainComponentState.readyManaged)
              : ToolchainComponentState.missing,
          managedPath: installed ? sdkRootDir.path : null,
          detail: installed
              ? 'Đã có trong ${sdkRootDir.path}.'
              : 'Chưa cài trong SDK root của AMC.',
        ),
      );
    }

    final hasLicensesDir = Directory(p.join(sdkRootDir.path, 'licenses'))
        .existsSync() &&
        Directory(p.join(sdkRootDir.path, 'licenses'))
            .listSync()
            .whereType<File>()
            .isNotEmpty;

    final pendingLicenses = hasLicensesDir
        ? const <AndroidLicenseAgreement>[]
        : (remoteCatalog?.licensesForPackages(requiredPackages) ?? const []);

    components.add(
      ToolchainComponentStatus(
        id: 'android-licenses',
        label: 'Android SDK Licenses',
        requiredVersion: 'accepted',
        state: hasLicensesDir
            ? (isUsingSystemSdk
                  ? ToolchainComponentState.readySystemMatch
                  : ToolchainComponentState.readyManaged)
            : ToolchainComponentState.licenseRequired,
        detail: hasLicensesDir
            ? 'Đã chấp nhận license trong ${p.join(sdkRootDir.path, 'licenses')}.'
            : 'Cần đọc và chấp nhận license Android SDK trong luồng cài đặt.',
      ),
    );

    final configPlan = planIsolatedFlutterConfig(
      managedRootPath: root.path,
      profileId: profile.id,
    );

    return ToolchainStatusSnapshot(
      profileId: profile.id,
      checkedAt: _now(),
      managedRootPath: root.path,
      components: components,
      requiredAndroidPackages: requiredPackages,
      pendingLicenses: pendingLicenses,
      flutterPath: effectiveFlutterRoot == null
          ? null
          : flutterExecutableIn(effectiveFlutterRoot),
      dartPath: effectiveFlutterRoot == null
          ? null
          : dartExecutableIn(effectiveFlutterRoot),
      jdkHomePath: effectiveJdkHome,
      androidSdkPath: sdkRootDir.path,
      isolatedConfigPath: configPlan.settingsFilePath,
    );
  }

  /// Loads Android SDK licenses from the official Android repository catalog
  /// so the UI can present the exact license text to the user before installing.
  Future<List<AndroidLicenseAgreement>> loadRequiredAndroidLicenses({
    required MigrationProfile profile,
    required Set<int> requiredCompileSdks,
    bool requiresNdk = false,
  }) async {
    final catalog = await _catalog.fetchAndroidCatalog(host: _host);
    final apiLevels = <int>{profile.defaultCompileSdk, ...requiredCompileSdks};
    final pkgIds = catalog.resolveRequiredPackageIds(
      apiLevels,
      requiresNdk: requiresNdk,
      recommendedNdkVersion: profile.recommendedNdkVersion,
    );
    return catalog.licensesForPackages(pkgIds);
  }

  /// Installs missing Flutter, JDK 21, and Android SDK packages into AMC's
  /// isolated toolchain root. Throws [AndroidLicenseRequiredException] if
  /// Android SDK installation is needed and the user hasn't accepted licenses yet.
  Future<ToolchainStatusSnapshot> installMissingTools({
    required MigrationProfile profile,
    required Set<int> requiredCompileSdks,
    bool requiresNdk = false,
    Set<String> acceptedLicenseIds = const {},
    bool resetPartialDownloads = false,
    MigrationCancellationToken? cancellationToken,
    void Function(ToolchainInstallProgress progress)? onProgress,
    void Function(String line)? onLogLine,
  }) async {
    final root = await resolveRootDirectory();
    final downloadsDir = Directory(p.join(root.path, 'downloads'));
    final current = await inspectToolchain(
      profile: profile,
      requiredCompileSdks: requiredCompileSdks,
      requiresNdk: requiresNdk,
    );

    final needsFlutter = current.components
        .firstWhere((c) => c.id == 'flutter')
        .needsInstall;
    final needsJdk = current.components
        .firstWhere((c) => c.id == 'jdk')
        .needsInstall;
    final needsAnyAndroid = current.components.any(
      (c) =>
          (c.id == 'android-cmdline-tools' ||
              c.id.startsWith('android-pkg:') ||
              c.id == 'android-licenses') &&
          c.needsInstall,
    );

    AndroidRepositoryCatalog? androidCatalog;
    List<String> androidPackagesToInstall = const [];
    if (needsAnyAndroid) {
      onProgress?.call(
        const ToolchainInstallProgress(
          itemId: 'android-catalog',
          label: 'Android SDK Catalog',
          phase: 'catalog',
          detail: 'Đang đọc danh mục gói và license từ Android SDK Repository…',
        ),
      );
      androidCatalog = await _catalog.fetchAndroidCatalog(host: _host);
      final apiLevels = <int>{profile.defaultCompileSdk, ...requiredCompileSdks};
      androidPackagesToInstall = androidCatalog.resolveRequiredPackageIds(
        apiLevels,
        requiresNdk: requiresNdk,
        recommendedNdkVersion: profile.recommendedNdkVersion,
      );
      final licenses = androidCatalog.licensesForPackages(
        androidPackagesToInstall,
      );
      final unaccepted = licenses
          .where((l) => !acceptedLicenseIds.contains(l.id))
          .toList(growable: false);
      if (unaccepted.isNotEmpty) {
        throw AndroidLicenseRequiredException(unaccepted);
      }
    }

    // 1. Install Flutter SDK archive if missing/mismatched.
    if (needsFlutter) {
      onProgress?.call(
        ToolchainInstallProgress(
          itemId: 'flutter',
          label: 'Flutter ${profile.flutterVersion}',
          phase: 'catalog',
          detail: 'Đang tra cứu Flutter SDK archive (${_host.label})…',
        ),
      );
      final archive = await _catalog.fetchFlutterArchive(
        profile: profile,
        host: _host,
      );
      final file = await _downloader.download(
        archive: archive,
        downloadsDirectory: downloadsDir,
        resetPartial: resetPartialDownloads,
        cancellationToken: cancellationToken,
        onProgress: onProgress,
      );
      await _downloader.extract(
        archiveFile: file,
        targetDirectory: Directory(
          p.join(root.path, 'flutter', profile.flutterVersion),
        ),
        itemId: archive.id,
        label: archive.label,
        cancellationToken: cancellationToken,
        onProgress: onProgress,
      );
    }

    // 2. Install Adoptium Temurin JDK 21 if missing/mismatched.
    if (needsJdk) {
      onProgress?.call(
        ToolchainInstallProgress(
          itemId: 'jdk',
          label: 'JDK ${profile.jdkMajor}',
          phase: 'catalog',
          detail: 'Đang tra cứu Adoptium Temurin JDK ${profile.jdkMajor}…',
        ),
      );
      final archive = await _catalog.fetchAdoptiumJdkArchive(
        jdkMajor: profile.jdkMajor,
        host: _host,
      );
      final file = await _downloader.download(
        archive: archive,
        downloadsDirectory: downloadsDir,
        resetPartial: resetPartialDownloads,
        cancellationToken: cancellationToken,
        onProgress: onProgress,
      );
      await _downloader.extract(
        archiveFile: file,
        targetDirectory: Directory(
          p.join(root.path, 'jdk', 'temurin-${profile.jdkMajor}'),
        ),
        itemId: archive.id,
        label: archive.label,
        cancellationToken: cancellationToken,
        onProgress: onProgress,
      );
    }

    // 3. Install Android cmdline-tools + accept user-approved licenses + install SDK packages.
    if (needsAnyAndroid && androidCatalog != null) {
      final androidSdkDir = Directory(p.join(root.path, 'android-sdk'));
      await androidSdkDir.create(recursive: true);

      if (_findSdkManager(androidSdkDir) == null) {
        final cmdArchive = androidCatalog.cmdlineToolsArchive;
        final file = await _downloader.download(
          archive: cmdArchive,
          downloadsDirectory: downloadsDir,
          resetPartial: resetPartialDownloads,
          cancellationToken: cancellationToken,
          onProgress: onProgress,
        );
        final extractedTmp = Directory(
          p.join(androidSdkDir.path, 'cmdline-tools', '_extracted'),
        );
        await _downloader.extract(
          archiveFile: file,
          targetDirectory: extractedTmp,
          itemId: cmdArchive.id,
          label: cmdArchive.label,
          cancellationToken: cancellationToken,
          onProgress: onProgress,
        );
        await _normalizeCmdlineToolsLayout(extractedTmp, androidSdkDir);
      }

      final sdkManager = _findSdkManager(androidSdkDir);
      if (sdkManager == null) {
        throw const ToolchainDownloadException(
          'Không tìm thấy sdkmanager sau khi giải nén Android cmdline-tools.',
        );
      }

      final managedJdk =
          _findJdkHome(
            Directory(p.join(root.path, 'jdk', 'temurin-${profile.jdkMajor}')),
          ) ??
          current.jdkHomePath;
      final sdkEnv = <String, String>{
        ..._env,
        if (managedJdk != null && managedJdk.isNotEmpty) 'JAVA_HOME': managedJdk,
        'ANDROID_HOME': androidSdkDir.path,
        'ANDROID_SDK_ROOT': androidSdkDir.path,
      };

      onProgress?.call(
        const ToolchainInstallProgress(
          itemId: 'android-licenses',
          label: 'Android SDK Licenses',
          phase: 'installing',
          detail: 'Đang ghi nhận chấp nhận license Android SDK…',
        ),
      );
      final licenseResult = await _runner.run(
        sdkManager,
        ['--sdk_root=${androidSdkDir.path}', '--licenses'],
        environment: sdkEnv,
        stdinInput: '${List.filled(20, 'y').join('\n')}\n',
        cancellationToken: cancellationToken,
        onOutputLine: onLogLine,
      );
      if (licenseResult.cancelled) {
        throw const ToolchainDownloadException(
          'Đã huỷ trong bước chấp nhận license Android.',
          isCancelled: true,
        );
      }

      final missingPkgs = androidPackagesToInstall
          .where((id) => !_isAndroidPackageInstalled(androidSdkDir, id))
          .toList(growable: false);
      if (missingPkgs.isNotEmpty) {
        onProgress?.call(
          ToolchainInstallProgress(
            itemId: 'android-packages',
            label: 'Android SDK Packages (${missingPkgs.length})',
            phase: 'installing',
            detail: 'Đang cài: ${missingPkgs.join(', ')}…',
          ),
        );
        final installResult = await _runner.run(
          sdkManager,
          ['--sdk_root=${androidSdkDir.path}', ...missingPkgs],
          environment: sdkEnv,
          stdinInput: '${List.filled(20, 'y').join('\n')}\n',
          cancellationToken: cancellationToken,
          onOutputLine: onLogLine,
        );
        if (installResult.cancelled) {
          throw const ToolchainDownloadException(
            'Đã huỷ khi cài gói Android SDK.',
            isCancelled: true,
          );
        }
        if (installResult.exitCode != 0) {
          throw ToolchainDownloadException(
            'sdkmanager cài gói Android SDK lỗi (exit ${installResult.exitCode}): '
            '${installResult.combinedOutput}',
          );
        }
      }
    }

    // Re-inspect and ensure isolated Flutter config points to managed JDK & Android SDK.
    final refreshed = await inspectToolchain(
      profile: profile,
      requiredCompileSdks: requiredCompileSdks,
      requiresNdk: requiresNdk,
    );
    await ensureIsolatedFlutterConfig(
      profile: profile,
      jdkHomePath: refreshed.jdkHomePath,
      androidSdkPath: refreshed.androidSdkPath,
    );
    return refreshed;
  }

  /// Verifies the actual runtime versions via `flutter --version`,
  /// `flutter doctor -v`, and Java/Gradle JVM inside the isolated environment.
  Future<({
    bool ok,
    String flutterVersion,
    String dartVersion,
    String javaVersion,
    String summary,
    String rawOutput,
  })>
  verifyActiveToolchain({
    required MigrationProfile profile,
    required ToolchainStatusSnapshot snapshot,
    String? sampleProjectPath,
    MigrationCancellationToken? cancellationToken,
    void Function(String line)? onLogLine,
  }) async {
    final flutterExe = snapshot.flutterPath;
    final jdkHome = snapshot.jdkHomePath;
    if (flutterExe == null || flutterExe.isEmpty) {
      return (
        ok: false,
        flutterVersion: '',
        dartVersion: '',
        javaVersion: '',
        summary: 'Chưa có Flutter ${profile.flutterVersion} để xác minh.',
        rawOutput: '',
      );
    }

    final flutterRoot = p.dirname(p.dirname(flutterExe));
    final envBundle = await buildIsolatedEnvironment(
      profile: profile,
      flutterRootPath: flutterRoot,
      jdkHomePath: jdkHome,
      androidSdkPath: snapshot.androidSdkPath,
    );

    final log = StringBuffer();
    final verResult = await _runner.run(
      flutterExe,
      const ['--version'],
      environment: envBundle.environment,
      includeParentEnvironment: false,
      cancellationToken: cancellationToken,
      onOutputLine: onLogLine,
    );
    log
      ..writeln('\$ ${verResult.commandDisplay}')
      ..writeln(verResult.combinedOutput);

    final parsedFlutter = parseFlutterVersionOutput(verResult.combinedOutput);

    final doctorResult = await _runner.run(
      flutterExe,
      const ['doctor', '-v'],
      environment: envBundle.environment,
      includeParentEnvironment: false,
      cancellationToken: cancellationToken,
      onOutputLine: onLogLine,
    );
    log
      ..writeln('\$ ${doctorResult.commandDisplay}')
      ..writeln(doctorResult.combinedOutput);

    String javaVersionLabel = '';
    int? javaMajor;
    if (jdkHome != null && jdkHome.isNotEmpty) {
      final javaResult = await _runner.run(
        javaExecutableIn(jdkHome),
        const ['-version'],
        environment: envBundle.environment,
        includeParentEnvironment: false,
        cancellationToken: cancellationToken,
        onOutputLine: onLogLine,
      );
      log
        ..writeln('\$ ${javaResult.commandDisplay}')
        ..writeln(javaResult.combinedOutput);
      javaMajor = parseJavaMajorVersion(javaResult.combinedOutput);
      javaVersionLabel = parseJavaVersionString(javaResult.combinedOutput);
    }

    // Also probe Gradle JVM via gradlew --version when a sample project is provided.
    int? gradleJvmMajor;
    if (sampleProjectPath != null && sampleProjectPath.isNotEmpty) {
      final gradlew = File(
        p.join(
          sampleProjectPath,
          'android',
          _host.isWindows ? 'gradlew.bat' : 'gradlew',
        ),
      );
      if (gradlew.existsSync()) {
        final gradleRes = await _runner.run(
          gradlew.path,
          const ['--version'],
          workingDirectory: p.join(sampleProjectPath, 'android'),
          environment: envBundle.environment,
          includeParentEnvironment: false,
          cancellationToken: cancellationToken,
          onOutputLine: onLogLine,
        );
        log
          ..writeln('\$ ${gradleRes.commandDisplay}')
          ..writeln(gradleRes.combinedOutput);
        gradleJvmMajor = parseGradleJvmMajor(gradleRes.combinedOutput);
      }
    }

    final flutterOk = parsedFlutter.flutterVersion == profile.flutterVersion;
    final dartOk = parsedFlutter.dartVersion == profile.dartVersion;
    final jdkOk = javaMajor == profile.jdkMajor;
    final gradleJvmOk =
        gradleJvmMajor == null || gradleJvmMajor == profile.jdkMajor;

    final issues = <String>[];
    if (!flutterOk) {
      issues.add(
        'Flutter thực tế (${parsedFlutter.flutterVersion.isEmpty ? "không rõ" : parsedFlutter.flutterVersion}) '
        'khác profile (${profile.flutterVersion})',
      );
    }
    if (!dartOk) {
      issues.add(
        'Dart thực tế (${parsedFlutter.dartVersion.isEmpty ? "không rõ" : parsedFlutter.dartVersion}) '
        'khác profile (${profile.dartVersion})',
      );
    }
    if (!jdkOk) {
      issues.add('JDK thực tế ($javaVersionLabel) khác JDK ${profile.jdkMajor}');
    }
    if (!gradleJvmOk) {
      issues.add(
        'Gradle JVM thực tế (JDK $gradleJvmMajor) khác JDK ${profile.jdkMajor}',
      );
    }

    final ok = issues.isEmpty && verResult.exitCode == 0;
    final summary = ok
        ? 'Đã xác minh: Flutter ${parsedFlutter.flutterVersion} · '
              'Dart ${parsedFlutter.dartVersion} · JDK $javaVersionLabel · '
              'Config cô lập: ${envBundle.config.settingsFilePath}'
        : 'Sai lệch toolchain: ${issues.join('; ')}';

    return (
      ok: ok,
      flutterVersion: parsedFlutter.flutterVersion,
      dartVersion: parsedFlutter.dartVersion,
      javaVersion: javaVersionLabel,
      summary: summary,
      rawOutput: log.toString().trim(),
    );
  }

  String flutterExecutableIn(String flutterRoot) =>
      p.join(flutterRoot, 'bin', _host.isWindows ? 'flutter.bat' : 'flutter');

  String dartExecutableIn(String flutterRoot) => p.join(
    flutterRoot,
    'bin',
    'cache',
    'dart-sdk',
    'bin',
    _host.isWindows ? 'dart.exe' : 'dart',
  );

  String javaExecutableIn(String jdkHome) =>
      p.join(jdkHome, 'bin', _host.isWindows ? 'java.exe' : 'java');

  String? _findFlutterRoot(Directory dir) {
    if (!dir.existsSync()) return null;
    final direct = File(flutterExecutableIn(dir.path));
    if (direct.existsSync()) return dir.path;
    final nested = Directory(p.join(dir.path, 'flutter'));
    if (File(flutterExecutableIn(nested.path)).existsSync()) {
      return nested.path;
    }
    return null;
  }

  String? _findJdkHome(Directory dir) {
    if (!dir.existsSync()) return null;
    final candidates = <String>[
      dir.path,
      p.join(dir.path, 'Contents', 'Home'),
    ];
    for (final entity in dir.listSync()) {
      if (entity is Directory) {
        candidates.add(entity.path);
        candidates.add(p.join(entity.path, 'Contents', 'Home'));
      }
    }
    for (final candidate in candidates) {
      if (File(javaExecutableIn(candidate)).existsSync()) {
        return candidate;
      }
    }
    return null;
  }

  String? _findSdkManager(Directory sdkRoot) {
    if (!sdkRoot.existsSync()) return null;
    final exe = _host.isWindows ? 'sdkmanager.bat' : 'sdkmanager';
    final latest = File(
      p.join(sdkRoot.path, 'cmdline-tools', 'latest', 'bin', exe),
    );
    if (latest.existsSync()) return latest.path;
    final cmdlineDir = Directory(p.join(sdkRoot.path, 'cmdline-tools'));
    if (cmdlineDir.existsSync()) {
      for (final child in cmdlineDir.listSync().whereType<Directory>()) {
        final candidate = File(p.join(child.path, 'bin', exe));
        if (candidate.existsSync()) return candidate.path;
      }
    }
    return null;
  }

  Future<void> _normalizeCmdlineToolsLayout(
    Directory extractedDir,
    Directory androidSdkDir,
  ) async {
    final targetLatest = Directory(
      p.join(androidSdkDir.path, 'cmdline-tools', 'latest'),
    );
    final nested = Directory(p.join(extractedDir.path, 'cmdline-tools'));
    final source = nested.existsSync() ? nested : extractedDir;
    if (await targetLatest.exists()) {
      await targetLatest.delete(recursive: true);
    }
    await targetLatest.parent.create(recursive: true);
    await source.rename(targetLatest.path);
    if (await extractedDir.exists()) {
      await extractedDir.delete(recursive: true);
    }
  }

  String? _detectSystemAndroidSdk() {
    final candidates = [
      _env['ANDROID_HOME'],
      _env['ANDROID_SDK_ROOT'],
      if (_host.isMacOS && (_env['HOME']?.isNotEmpty ?? false))
        p.join(_env['HOME']!, 'Library', 'Android', 'sdk'),
      if (_host.isWindows && (_env['LOCALAPPDATA']?.isNotEmpty ?? false))
        p.join(_env['LOCALAPPDATA']!, 'Android', 'Sdk'),
    ];
    for (final candidate in candidates) {
      if (candidate == null || candidate.trim().isEmpty) continue;
      if (Directory(candidate).existsSync()) return candidate;
    }
    return null;
  }

  bool _hasAllAndroidPackages(
    Directory sdkRoot,
    Set<int> apiLevels, {
    required bool requiresNdk,
    required String ndkVersion,
  }) {
    if (!sdkRoot.existsSync()) return false;
    if (!_isAndroidPackageInstalled(sdkRoot, 'platform-tools')) return false;
    for (final api in apiLevels) {
      if (!_isAndroidPackageInstalled(sdkRoot, 'platforms;android-$api')) {
        return false;
      }
      final btDir = Directory(p.join(sdkRoot.path, 'build-tools'));
      if (!btDir.existsSync()) return false;
      final hasMatchingBt = btDir
          .listSync()
          .whereType<Directory>()
          .any((d) => p.basename(d.path).startsWith('$api.'));
      if (!hasMatchingBt) return false;
    }
    if (requiresNdk &&
        !_isAndroidPackageInstalled(sdkRoot, 'ndk;$ndkVersion')) {
      return false;
    }
    return true;
  }

  bool _isAndroidPackageInstalled(Directory sdkRoot, String packageId) {
    if (!sdkRoot.existsSync()) return false;
    final segments = packageId.split(';');
    final targetDir = Directory(p.joinAll([sdkRoot.path, ...segments]));
    if (targetDir.existsSync()) return true;
    // Allow any installed build-tools;<major>.* to satisfy build-tools;<major>.0.0 fallback.
    if (packageId.startsWith('build-tools;')) {
      final major = packageId.substring('build-tools;'.length).split('.').first;
      final btDir = Directory(p.join(sdkRoot.path, 'build-tools'));
      if (btDir.existsSync()) {
        return btDir
            .listSync()
            .whereType<Directory>()
            .any((d) => p.basename(d.path).startsWith('$major.'));
      }
    }
    return false;
  }

  List<String> _fallbackAndroidPackages(
    Set<int> apiLevels, {
    required bool requiresNdk,
    required String ndkVersion,
  }) {
    final sorted = apiLevels.toList()..sort();
    return [
      'platform-tools',
      for (final api in sorted) ...[
        'platforms;android-$api',
        'build-tools;$api.0.0',
      ],
      if (requiresNdk) 'ndk;$ndkVersion',
    ];
  }

  Future<({String flutterVersion, String dartVersion, String? sdkRoot})?>
  _probeFlutterVersion(String executable) async {
    final resolvedExe = _resolveExecutablePath(executable) ?? executable;
    final res = await _runner.run(
      resolvedExe,
      const ['--version'],
      timeout: const Duration(seconds: 20),
    );
    if (res.missingExecutable || res.exitCode != 0) return null;
    final parsed = parseFlutterVersionOutput(res.combinedOutput);
    if (parsed.flutterVersion.isEmpty) return null;
    String? root;
    if (p.isAbsolute(resolvedExe)) {
      root = p.dirname(p.dirname(resolvedExe));
    }
    return (
      flutterVersion: parsed.flutterVersion,
      dartVersion: parsed.dartVersion,
      sdkRoot: root,
    );
  }

  Future<({int major, String rawVersion, String? javaHome})?> _probeJavaVersion(
    String executable,
  ) async {
    final resolvedExe = _resolveExecutablePath(executable) ?? executable;
    final res = await _runner.run(
      resolvedExe,
      const ['-version'],
      timeout: const Duration(seconds: 15),
    );
    if (res.missingExecutable || res.exitCode != 0) return null;
    final major = parseJavaMajorVersion(res.combinedOutput);
    if (major == null) return null;
    final raw = parseJavaVersionString(res.combinedOutput);
    String? home;
    if (p.isAbsolute(resolvedExe)) {
      home = p.dirname(p.dirname(resolvedExe));
    } else if ((_env['JAVA_HOME'] ?? '').trim().isNotEmpty) {
      home = _env['JAVA_HOME']!.trim();
    }
    return (major: major, rawVersion: raw, javaHome: home);
  }

  /// Resolves a bare command name (e.g. `flutter`, `java`) across PATH and
  /// follows symlinks (e.g. `/opt/homebrew/bin/flutter` ->
  /// `/opt/homebrew/share/flutter/bin/flutter`) so we know its real SDK root.
  String? _resolveExecutablePath(String executable) {
    if (p.isAbsolute(executable)) {
      if (!File(executable).existsSync()) return executable;
      if (!FileSystemEntity.isLinkSync(executable)) return executable;
      try {
        return File(executable).resolveSymbolicLinksSync();
      } on FileSystemException {
        return executable;
      }
    }

    final sep = _host.isWindows ? ';' : ':';
    final rawPath = _env['PATH'] ?? _env['Path'] ?? '';
    final pathEntries = rawPath
        .split(sep)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    // Include common macOS Homebrew / standard bin directories when GUI Finder PATH is minimal.
    if (_host.isMacOS && _hostEnvironment == null) {
      for (final extra in const ['/opt/homebrew/bin', '/usr/local/bin']) {
        if (!pathEntries.contains(extra)) pathEntries.add(extra);
      }
    }

    for (final dir in pathEntries) {
      final candidate = File(p.join(dir, executable));
      if (!candidate.existsSync()) continue;
      if (!FileSystemEntity.isLinkSync(candidate.path)) return candidate.path;
      try {
        return candidate.resolveSymbolicLinksSync();
      } on FileSystemException {
        return candidate.path;
      }
    }
    return null;
  }

  static ({String flutterVersion, String dartVersion})
  parseFlutterVersionOutput(String output) {
    final flutterMatch = RegExp(
      r'Flutter\s+(\d+\.\d+\.\d+(?:-[A-Za-z0-9.]+)?)',
    ).firstMatch(output);
    final dartMatch = RegExp(
      r'Dart\s+(\d+\.\d+\.\d+(?:-[A-Za-z0-9.]+)?)',
    ).firstMatch(output);
    return (
      flutterVersion: flutterMatch?.group(1) ?? '',
      dartVersion: dartMatch?.group(1) ?? '',
    );
  }

  static String parseJavaVersionString(String output) {
    final quoted = RegExp(r'version\s+"([^"]+)"').firstMatch(output);
    if (quoted != null) return quoted.group(1)!;
    final fallback = RegExp(r'\b(\d+(?:\.\d+)+)\b').firstMatch(output);
    return fallback?.group(1) ?? '';
  }

  static int? parseJavaMajorVersion(String output) {
    final raw = parseJavaVersionString(output);
    if (raw.isEmpty) return null;
    final parts = raw.split(RegExp(r'[.+_-]'));
    if (parts.isEmpty) return null;
    if (parts.first == '1' && parts.length > 1) {
      return int.tryParse(parts[1]);
    }
    return int.tryParse(parts.first);
  }

  static int? parseGradleJvmMajor(String output) {
    final match = RegExp(r'JVM:\s*(\d+)(?:\.\d+)?').firstMatch(output);
    if (match != null) return int.tryParse(match.group(1)!);
    final launcher = RegExp(r'Launcher JVM:\s*(\d+)(?:\.\d+)?').firstMatch(output);
    if (launcher != null) return int.tryParse(launcher.group(1)!);
    return null;
  }
}
