import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../models/migration_models.dart';
import '../models/migration_profile.dart';

/// Host OS and CPU architecture used to select official SDK archives.
enum MigrationHostOs { macos, windows, linux }

enum MigrationCpuArch { arm64, x64 }

class HostPlatformArch {
  const HostPlatformArch({required this.os, required this.arch});

  final MigrationHostOs os;
  final MigrationCpuArch arch;

  bool get isWindows => os == MigrationHostOs.windows;
  bool get isMacOS => os == MigrationHostOs.macos;

  String get flutterManifestName => switch (os) {
    MigrationHostOs.macos => 'releases_macos.json',
    MigrationHostOs.windows => 'releases_windows.json',
    MigrationHostOs.linux => 'releases_linux.json',
  };

  String get flutterDartSdkArch => arch == MigrationCpuArch.arm64 ? 'arm64' : 'x64';

  String get adoptiumOs => switch (os) {
    MigrationHostOs.macos => 'mac',
    MigrationHostOs.windows => 'windows',
    MigrationHostOs.linux => 'linux',
  };

  String get adoptiumArch => arch == MigrationCpuArch.arm64 ? 'aarch64' : 'x64';

  String get androidHostOs => switch (os) {
    MigrationHostOs.macos => 'macosx',
    MigrationHostOs.windows => 'windows',
    MigrationHostOs.linux => 'linux',
  };

  String get label => '${os.name}/${arch.name}';

  static HostPlatformArch detect({
    bool? isMacOS,
    bool? isWindows,
    String? platformVersion,
    Map<String, String>? environment,
  }) {
    final mac = isMacOS ?? Platform.isMacOS;
    final win = isWindows ?? Platform.isWindows;
    final os = mac
        ? MigrationHostOs.macos
        : win
        ? MigrationHostOs.windows
        : MigrationHostOs.linux;

    final version = (platformVersion ?? Platform.version).toLowerCase();
    final env = environment ?? Platform.environment;
    final procArch =
        (env['PROCESSOR_ARCHITEW6432'] ?? env['PROCESSOR_ARCHITECTURE'] ?? '')
            .toLowerCase();

    final isArm64 =
        version.contains('arm64') ||
        version.contains('aarch64') ||
        procArch.contains('arm64') ||
        procArch.contains('aarch64');

    return HostPlatformArch(
      os: os,
      arch: isArm64 ? MigrationCpuArch.arm64 : MigrationCpuArch.x64,
    );
  }
}

enum ChecksumAlgorithm { sha256, sha1 }

/// Download metadata + publisher checksum for one archive (Flutter, JDK, Android cmdline-tools).
class ToolchainArchiveDescriptor {
  const ToolchainArchiveDescriptor({
    required this.id,
    required this.label,
    required this.version,
    required this.downloadUrl,
    required this.checksum,
    required this.checksumAlgorithm,
    required this.fileName,
    this.sizeBytes = 0,
  });

  final String id;
  final String label;
  final String version;
  final Uri downloadUrl;
  final String checksum;
  final ChecksumAlgorithm checksumAlgorithm;
  final String fileName;
  final int sizeBytes;
}

class AndroidCatalogPackage {
  const AndroidCatalogPackage({
    required this.packageId,
    required this.displayName,
    required this.revision,
    this.licenseId = '',
    this.downloadUrl,
    this.checksum = '',
    this.checksumAlgorithm = ChecksumAlgorithm.sha256,
    this.sizeBytes = 0,
  });

  final String packageId;
  final String displayName;
  final String revision;
  final String licenseId;
  final Uri? downloadUrl;
  final String checksum;
  final ChecksumAlgorithm checksumAlgorithm;
  final int sizeBytes;
}

class AndroidRepositoryCatalog {
  const AndroidRepositoryCatalog({
    required this.cmdlineToolsArchive,
    required this.packages,
    required this.licenses,
  });

  final ToolchainArchiveDescriptor cmdlineToolsArchive;
  final Map<String, AndroidCatalogPackage> packages;
  final Map<String, AndroidLicenseAgreement> licenses;

  /// Resolves exact official catalog package IDs needed for [compileSdkLevels].
  List<String> resolveRequiredPackageIds(
    Set<int> compileSdkLevels, {
    bool requiresNdk = false,
    String? recommendedNdkVersion,
  }) {
    final ids = <String>[];
    if (packages.containsKey('platform-tools')) {
      ids.add('platform-tools');
    } else {
      ids.add('platform-tools');
    }

    final sortedApis = compileSdkLevels.toList()..sort();
    for (final api in sortedApis) {
      final platformId = 'platforms;android-$api';
      if (packages.containsKey(platformId)) {
        ids.add(platformId);
      } else {
        ids.add(platformId);
      }
      final buildToolsId = latestBuildToolsForApi(api);
      if (buildToolsId != null && !ids.contains(buildToolsId)) {
        ids.add(buildToolsId);
      }
    }

    if (requiresNdk &&
        recommendedNdkVersion != null &&
        recommendedNdkVersion.isNotEmpty) {
      final ndkId = 'ndk;$recommendedNdkVersion';
      if (packages.containsKey(ndkId)) {
        ids.add(ndkId);
      }
    }
    return ids;
  }

  /// Picks the highest stable `build-tools;<api>.*` available in the Android catalog.
  String? latestBuildToolsForApi(int apiLevel) {
    final matching = <({String id, List<int> parts})>[];
    final allStable = <({String id, List<int> parts})>[];

    for (final id in packages.keys) {
      if (!id.startsWith('build-tools;')) continue;
      final ver = id.substring('build-tools;'.length);
      if (ver.contains('-rc') || ver.contains('rc')) continue;
      final parsed = _parseNumericParts(ver);
      if (parsed.isEmpty) continue;
      allStable.add((id: id, parts: parsed));
      if (parsed.first == apiLevel) {
        matching.add((id: id, parts: parsed));
      }
    }

    final pool = matching.isNotEmpty ? matching : allStable;
    if (pool.isEmpty) return 'build-tools;$apiLevel.0.0';
    pool.sort((a, b) => _compareVersionParts(b.parts, a.parts));
    return pool.first.id;
  }

  /// Returns all unique [AndroidLicenseAgreement]s required by [packageIds].
  List<AndroidLicenseAgreement> licensesForPackages(List<String> packageIds) {
    final packagesByLicense = <String, List<String>>{};
    for (final id in packageIds) {
      final pkg = packages[id];
      final licId = pkg?.licenseId ?? '';
      if (licId.isEmpty) continue;
      packagesByLicense.putIfAbsent(licId, () => []).add(id);
    }
    // Also include cmdline-tools license if present.
    for (final pkg in packages.values) {
      if (pkg.packageId.startsWith('cmdline-tools;') &&
          pkg.licenseId.isNotEmpty) {
        packagesByLicense
            .putIfAbsent(pkg.licenseId, () => [])
            .add(pkg.packageId);
        break;
      }
    }

    final result = <AndroidLicenseAgreement>[];
    for (final entry in packagesByLicense.entries) {
      final base = licenses[entry.key];
      if (base == null) continue;
      result.add(
        AndroidLicenseAgreement(
          id: base.id,
          title: base.title,
          body: base.body,
          packageIds: entry.value.toSet().toList()..sort(),
        ),
      );
    }
    return result;
  }

  static List<int> _parseNumericParts(String version) {
    final parts = <int>[];
    for (final seg in version.split('.')) {
      final value = int.tryParse(seg);
      if (value == null) return const [];
      parts.add(value);
    }
    return parts;
  }

  static int _compareVersionParts(List<int> a, List<int> b) {
    final len = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < len; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av != bv) return av.compareTo(bv);
    }
    return 0;
  }
}

class ToolchainCatalogException implements Exception {
  const ToolchainCatalogException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Queries official publisher release catalogs (Flutter SDK archive, Adoptium
/// Temurin API, and Google Android SDK Repository XML) with checksum metadata.
class ToolchainCatalogClient {
  ToolchainCatalogClient({
    http.Client? httpClient,
    Uri? flutterReleasesBaseUri,
    Uri? adoptiumApiBaseUri,
    Uri? androidRepositoryXmlUri,
  }) : _http = httpClient ?? http.Client(),
       _ownsClient = httpClient == null,
       _flutterReleasesBaseUri =
           flutterReleasesBaseUri ??
           Uri.parse(
             'https://storage.googleapis.com/flutter_infra_release/releases/',
           ),
       _adoptiumApiBaseUri =
           adoptiumApiBaseUri ?? Uri.parse('https://api.adoptium.net/v3/'),
       _androidRepositoryXmlUri =
           androidRepositoryXmlUri ??
           Uri.parse(
             'https://dl.google.com/android/repository/repository2-3.xml',
           );

  final http.Client _http;
  final bool _ownsClient;
  final Uri _flutterReleasesBaseUri;
  final Uri _adoptiumApiBaseUri;
  final Uri _androidRepositoryXmlUri;

  void close() {
    if (_ownsClient) _http.close();
  }

  Future<ToolchainArchiveDescriptor> fetchFlutterArchive({
    required MigrationProfile profile,
    required HostPlatformArch host,
  }) async {
    final manifestUri = _flutterReleasesBaseUri.resolve(
      host.flutterManifestName,
    );
    final response = await _getWithTimeout(manifestUri);
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const ToolchainCatalogException(
        'Dữ liệu catalog Flutter SDK archive không hợp lệ.',
      );
    }

    final baseUrl = (decoded['base_url']?.toString() ?? '').trim();
    final releases = decoded['releases'];
    if (baseUrl.isEmpty || releases is! List) {
      throw const ToolchainCatalogException(
        'Catalog Flutter SDK thiếu base_url hoặc danh sách releases.',
      );
    }

    Map<String, dynamic>? exactMatch;
    Map<String, dynamic>? fallbackMatch;
    for (final raw in releases) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final version = map['version']?.toString().trim() ?? '';
      final channel = map['channel']?.toString().trim() ?? '';
      if (version != profile.flutterVersion ||
          channel != profile.flutterChannel) {
        continue;
      }
      final arch = map['dart_sdk_arch']?.toString().trim().toLowerCase() ?? '';
      if (arch == host.flutterDartSdkArch) {
        exactMatch = map;
        break;
      }
      if (arch.isEmpty && host.arch == MigrationCpuArch.x64) {
        fallbackMatch ??= map;
      }
    }

    final match = exactMatch ?? fallbackMatch;
    if (match == null) {
      throw ToolchainCatalogException(
        'Không tìm thấy Flutter ${profile.flutterVersion} (${profile.flutterChannel}, '
        '${host.label}) trong Flutter SDK archive.',
      );
    }

    final archivePath = match['archive']?.toString().trim() ?? '';
    final sha256Hex = match['sha256']?.toString().trim().toLowerCase() ?? '';
    if (archivePath.isEmpty || sha256Hex.isEmpty) {
      throw ToolchainCatalogException(
        'Bản phát hành Flutter ${profile.flutterVersion} thiếu đường dẫn archive hoặc SHA-256 từ nhà phát hành.',
      );
    }

    final normalizedBase = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    final downloadUri = Uri.parse(normalizedBase).resolve(archivePath);
    final fileName = downloadUri.pathSegments.isEmpty
        ? 'flutter_${profile.flutterVersion}.zip'
        : downloadUri.pathSegments.last;

    return ToolchainArchiveDescriptor(
      id: 'flutter-${profile.flutterVersion}',
      label: 'Flutter SDK ${profile.flutterVersion}',
      version: profile.flutterVersion,
      downloadUrl: downloadUri,
      checksum: sha256Hex,
      checksumAlgorithm: ChecksumAlgorithm.sha256,
      fileName: fileName,
    );
  }

  Future<ToolchainArchiveDescriptor> fetchAdoptiumJdkArchive({
    required int jdkMajor,
    required HostPlatformArch host,
  }) async {
    final uri = _adoptiumApiBaseUri
        .resolve('assets/latest/$jdkMajor/hotspot')
        .replace(
          queryParameters: {
            'architecture': host.adoptiumArch,
            'image_type': 'jdk',
            'os': host.adoptiumOs,
            'vendor': 'eclipse',
          },
        );
    final response = await _getWithTimeout(uri);
    final decoded = jsonDecode(response.body);
    if (decoded is! List || decoded.isEmpty) {
      throw ToolchainCatalogException(
        'Không tìm thấy JDK $jdkMajor (${host.label}) từ Adoptium API.',
      );
    }

    for (final raw in decoded) {
      if (raw is! Map) continue;
      final asset = Map<String, dynamic>.from(raw);
      final binary = asset['binary'];
      if (binary is! Map) continue;
      if (binary['image_type']?.toString().toLowerCase() != 'jdk') continue;
      final pkg = binary['package'];
      if (pkg is! Map) continue;

      final link = pkg['link']?.toString().trim() ?? '';
      final checksum = pkg['checksum']?.toString().trim().toLowerCase() ?? '';
      final name = pkg['name']?.toString().trim() ?? '';
      final size = (pkg['size'] as num?)?.toInt() ?? 0;
      final versionObj = asset['version'];
      final semver = versionObj is Map
          ? (versionObj['semver']?.toString().trim() ?? '$jdkMajor')
          : '$jdkMajor';

      if (link.isEmpty || checksum.isEmpty) continue;
      final downloadUri = Uri.parse(link);
      return ToolchainArchiveDescriptor(
        id: 'jdk-$jdkMajor',
        label: 'Adoptium Temurin JDK $jdkMajor ($semver)',
        version: semver,
        downloadUrl: downloadUri,
        checksum: checksum,
        checksumAlgorithm: ChecksumAlgorithm.sha256,
        fileName: name.isNotEmpty
            ? name
            : (downloadUri.pathSegments.isEmpty
                  ? 'temurin-jdk-$jdkMajor.archive'
                  : downloadUri.pathSegments.last),
        sizeBytes: size,
      );
    }

    throw ToolchainCatalogException(
      'Adoptium API không trả về gói JDK $jdkMajor hợp lệ kèm SHA-256 cho ${host.label}.',
    );
  }

  Future<AndroidRepositoryCatalog> fetchAndroidCatalog({
    required HostPlatformArch host,
  }) async {
    final response = await _getWithTimeout(_androidRepositoryXmlUri);
    return parseAndroidRepositoryXml(
      response.body,
      host: host,
      baseUri: _androidRepositoryXmlUri,
    );
  }

  /// Pure XML parser separated for deterministic unit tests.
  static AndroidRepositoryCatalog parseAndroidRepositoryXml(
    String xmlText, {
    required HostPlatformArch host,
    required Uri baseUri,
  }) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(xmlText);
    } on XmlException catch (error) {
      throw ToolchainCatalogException(
        'Không đọc được catalog Android SDK XML: ${error.message}',
      );
    }

    final licenses = <String, AndroidLicenseAgreement>{};
    for (final licElem in doc.descendants.whereType<XmlElement>()) {
      if (licElem.name.local != 'license') continue;
      final id = licElem.getAttribute('id')?.trim() ?? '';
      if (id.isEmpty) continue;
      final body = licElem.innerText.trim();
      licenses[id] = AndroidLicenseAgreement(
        id: id,
        title: _prettyLicenseTitle(id),
        body: body,
        packageIds: const [],
      );
    }

    final packages = <String, AndroidCatalogPackage>{};
    ToolchainArchiveDescriptor? cmdlineLatest;
    List<int>? bestCmdlineRevision;

    for (final pkgElem in doc.descendants.whereType<XmlElement>()) {
      if (pkgElem.name.local != 'remotePackage') continue;
      final path = pkgElem.getAttribute('path')?.trim() ?? '';
      if (path.isEmpty) continue;

      final channelRef = _firstChildByLocalName(pkgElem, 'channelRef')
          ?.getAttribute('ref');
      // Prefer stable channel (channel-0) if specified.
      if (channelRef != null &&
          channelRef.isNotEmpty &&
          channelRef != 'channel-0') {
        continue;
      }

      final displayName =
          _firstChildByLocalName(pkgElem, 'display-name')?.innerText.trim() ??
          path;
      final licenseId =
          _firstChildByLocalName(pkgElem, 'uses-license')
              ?.getAttribute('ref')
              ?.trim() ??
          '';
      final revisionText = _parseRevision(
        _firstChildByLocalName(pkgElem, 'revision'),
      );

      final archiveInfo = _selectHostArchive(
        pkgElem,
        hostOs: host.androidHostOs,
        baseUri: baseUri,
      );

      packages[path] = AndroidCatalogPackage(
        packageId: path,
        displayName: displayName,
        revision: revisionText,
        licenseId: licenseId,
        downloadUrl: archiveInfo?.url,
        checksum: archiveInfo?.checksum ?? '',
        checksumAlgorithm:
            archiveInfo?.algorithm ?? ChecksumAlgorithm.sha256,
        sizeBytes: archiveInfo?.sizeBytes ?? 0,
      );

      if (path.startsWith('cmdline-tools;') && archiveInfo != null) {
        final revParts = AndroidRepositoryCatalog._parseNumericParts(
          revisionText,
        );
        final isExplicitLatest = path == 'cmdline-tools;latest';
        final isNewer =
            bestCmdlineRevision == null ||
            AndroidRepositoryCatalog._compareVersionParts(
                  revParts,
                  bestCmdlineRevision,
                ) >
                0;
        if (isExplicitLatest || (cmdlineLatest == null) || isNewer) {
          bestCmdlineRevision = revParts;
          final fileName = archiveInfo.url.pathSegments.isEmpty
              ? 'commandlinetools.zip'
              : archiveInfo.url.pathSegments.last;
          cmdlineLatest = ToolchainArchiveDescriptor(
            id: 'android-cmdline-tools',
            label: 'Android SDK Command-line Tools ($revisionText)',
            version: revisionText,
            downloadUrl: archiveInfo.url,
            checksum: archiveInfo.checksum,
            checksumAlgorithm: archiveInfo.algorithm,
            fileName: fileName,
            sizeBytes: archiveInfo.sizeBytes,
          );
        }
      }
    }

    if (cmdlineLatest == null) {
      throw ToolchainCatalogException(
        'Không tìm thấy gói Android cmdline-tools cho ${host.androidHostOs} trong catalog.',
      );
    }

    return AndroidRepositoryCatalog(
      cmdlineToolsArchive: cmdlineLatest,
      packages: packages,
      licenses: licenses,
    );
  }

  Future<http.Response> _getWithTimeout(Uri uri) async {
    try {
      final response = await _http
          .get(uri, headers: const {'Accept': 'application/json, application/xml, */*'})
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw ToolchainCatalogException(
          'Tải catalog thất bại (HTTP ${response.statusCode}): $uri',
        );
      }
      return response;
    } on ToolchainCatalogException {
      rethrow;
    } catch (error) {
      throw ToolchainCatalogException('Lỗi mạng khi đọc catalog $uri: $error');
    }
  }

  static XmlElement? _firstChildByLocalName(XmlElement parent, String local) {
    for (final child in parent.children.whereType<XmlElement>()) {
      if (child.name.local == local) return child;
    }
    return null;
  }

  static String _parseRevision(XmlElement? revElem) {
    if (revElem == null) return '';
    final major = _firstChildByLocalName(revElem, 'major')?.innerText.trim();
    final minor = _firstChildByLocalName(revElem, 'minor')?.innerText.trim();
    final micro = _firstChildByLocalName(revElem, 'micro')?.innerText.trim();
    return [major, minor, micro].whereType<String>().where((s) => s.isNotEmpty).join('.');
  }

  static ({
    Uri url,
    String checksum,
    ChecksumAlgorithm algorithm,
    int sizeBytes,
  })?
  _selectHostArchive(
    XmlElement pkgElem, {
    required String hostOs,
    required Uri baseUri,
  }) {
    final archivesElem = _firstChildByLocalName(pkgElem, 'archives');
    if (archivesElem == null) return null;

    XmlElement? matched;
    XmlElement? universal;

    for (final archive in archivesElem.children.whereType<XmlElement>()) {
      if (archive.name.local != 'archive') continue;
      final archiveHost = _firstChildByLocalName(archive, 'host-os')
          ?.innerText
          .trim()
          .toLowerCase();
      if (archiveHost == null || archiveHost.isEmpty) {
        universal ??= archive;
      } else if (archiveHost == hostOs) {
        matched = archive;
        break;
      }
    }

    final selected = matched ?? universal;
    if (selected == null) return null;
    final complete = _firstChildByLocalName(selected, 'complete');
    if (complete == null) return null;

    final rawUrl = _firstChildByLocalName(complete, 'url')?.innerText.trim() ?? '';
    if (rawUrl.isEmpty) return null;
    final sizeBytes =
        int.tryParse(
          _firstChildByLocalName(complete, 'size')?.innerText.trim() ?? '',
        ) ??
        0;

    // Prefer sha256 if published; otherwise use publisher sha1 from repository2-3.xml.
    String checksum = '';
    var algorithm = ChecksumAlgorithm.sha256;
    for (final child in complete.children.whereType<XmlElement>()) {
      if (child.name.local != 'checksum') continue;
      final type = (child.getAttribute('type') ?? 'sha1').toLowerCase();
      final value = child.innerText.trim().toLowerCase();
      if (value.isEmpty) continue;
      if (type == 'sha256' || type == 'sha-256') {
        checksum = value;
        algorithm = ChecksumAlgorithm.sha256;
        break;
      }
      if (type == 'sha1' || type == 'sha-1') {
        checksum = value;
        algorithm = ChecksumAlgorithm.sha1;
      }
    }

    if (checksum.isEmpty) return null;
    final resolvedUrl = rawUrl.startsWith('http://') || rawUrl.startsWith('https://')
        ? Uri.parse(rawUrl)
        : baseUri.resolve(rawUrl);

    return (
      url: resolvedUrl,
      checksum: checksum,
      algorithm: algorithm,
      sizeBytes: sizeBytes,
    );
  }

  static String _prettyLicenseTitle(String id) {
    return switch (id) {
      'android-sdk-license' => 'Android Software Development Kit License Agreement',
      'android-sdk-preview-license' => 'Android SDK Preview License Agreement',
      'android-googletv-license' => 'Android Google TV License',
      'intel-android-extra-license' => 'Intel Android Extra License',
      _ => id,
    };
  }
}
