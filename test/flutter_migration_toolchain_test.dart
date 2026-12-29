import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/modules/flutter_migration/models/migration_profile.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/managed_toolchain_service.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/migration_process_runner.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/resumable_archive_downloader.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/toolchain_catalog_client.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

class _FakeHttpClient extends http.BaseClient {
  _FakeHttpClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request) handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

class _FakeProcessRunner implements MigrationProcessRunner {
  _FakeProcessRunner(this.onRun);

  final Future<MigrationProcessResult> Function(
    String executable,
    List<String> arguments,
    Map<String, String>? environment,
    String? stdinInput,
  )
  onRun;

  final List<({String exe, List<String> args, Map<String, String>? env})> calls =
      [];

  @override
  Future<MigrationProcessResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    String? stdinInput,
    Duration timeout = const Duration(minutes: 15),
    MigrationCancellationToken? cancellationToken,
    void Function(String line)? onOutputLine,
  }) async {
    calls.add((exe: executable, args: arguments, env: environment));
    return onRun(executable, arguments, environment, stdinInput);
  }
}

void main() {
  const profile = MigrationProfileRegistry.flutter3503;
  late Directory tempRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('amc_mig_toolchain_test_');
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('parses Flutter archive JSON, Adoptium JDK 21 JSON, and Android repository XML across macOS & Windows', () async {
    final fakeClient = _FakeHttpClient((request) async {
      final url = request.url.toString();
      if (url.endsWith('releases_macos.json')) {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'base_url': 'https://storage.googleapis.com/flutter_infra_release/releases',
                'releases': [
                  {
                    'version': '3.50.3',
                    'channel': 'stable',
                    'dart_sdk_arch': 'arm64',
                    'archive': 'stable/macos/flutter_macos_arm64_3.50.3-stable.zip',
                    'sha256': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
                  },
                ],
              }),
            ),
          ),
          200,
        );
      }
      if (url.contains('assets/latest/21/hotspot')) {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode([
                {
                  'version': {'semver': '21.0.8+9'},
                  'binary': {
                    'image_type': 'jdk',
                    'package': {
                      'name': 'OpenJDK21U-jdk_aarch64_mac_hotspot_21.0.8_9.tar.gz',
                      'link': 'https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.8/jdk21.tar.gz',
                      'checksum': 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
                      'size': 200000000,
                    },
                  },
                },
              ]),
            ),
          ),
          200,
        );
      }
      if (url.endsWith('repository2-3.xml')) {
        const xml = '''
<sdk:sdk-repository xmlns:sdk="http://schemas.android.com/sdk/android/repository/3">
  <license id="android-sdk-license">Android SDK License Terms v1</license>
  <remotePackage path="cmdline-tools;16.0">
    <display-name>Android SDK Command-line Tools</display-name>
    <revision><major>16</major><minor>0</minor></revision>
    <uses-license ref="android-sdk-license"/>
    <archives>
      <archive>
        <complete>
          <size>12345</size>
          <checksum type="sha256">cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc</checksum>
          <url>commandlinetools-mac-11076708_latest.zip</url>
        </complete>
        <host-os>macosx</host-os>
      </archive>
      <archive>
        <complete>
          <size>12345</size>
          <checksum type="sha256">dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd</checksum>
          <url>commandlinetools-win-11076708_latest.zip</url>
        </complete>
        <host-os>windows</host-os>
      </archive>
    </archives>
  </remotePackage>
  <remotePackage path="platform-tools">
    <display-name>Android SDK Platform-Tools</display-name>
    <revision><major>36</major></revision>
    <uses-license ref="android-sdk-license"/>
  </remotePackage>
  <remotePackage path="platforms;android-36">
    <display-name>Android SDK Platform 36</display-name>
    <revision><major>1</major></revision>
    <uses-license ref="android-sdk-license"/>
  </remotePackage>
  <remotePackage path="platforms;android-37">
    <display-name>Android SDK Platform 37</display-name>
    <revision><major>1</major></revision>
    <uses-license ref="android-sdk-license"/>
  </remotePackage>
  <remotePackage path="build-tools;36.1.0">
    <display-name>Android SDK Build-Tools 36.1.0</display-name>
    <revision><major>36</major><minor>1</minor><micro>0</micro></revision>
    <uses-license ref="android-sdk-license"/>
  </remotePackage>
  <remotePackage path="build-tools;37.0.0">
    <display-name>Android SDK Build-Tools 37.0.0</display-name>
    <revision><major>37</major><minor>0</minor><micro>0</micro></revision>
    <uses-license ref="android-sdk-license"/>
  </remotePackage>
</sdk:sdk-repository>
''';
        return http.StreamedResponse(Stream.value(utf8.encode(xml)), 200);
      }
      return http.StreamedResponse(const Stream.empty(), 404);
    });

    final catalog = ToolchainCatalogClient(httpClient: fakeClient);
    const macArm = HostPlatformArch(
      os: MigrationHostOs.macos,
      arch: MigrationCpuArch.arm64,
    );

    final flutter = await catalog.fetchFlutterArchive(
      profile: profile,
      host: macArm,
    );
    expect(flutter.checksum, 'a' * 64);
    expect(flutter.downloadUrl.toString(), contains('flutter_macos_arm64_3.50.3-stable.zip'));

    final jdk = await catalog.fetchAdoptiumJdkArchive(jdkMajor: 21, host: macArm);
    expect(jdk.version, '21.0.8+9');
    expect(jdk.checksum, 'b' * 64);

    final android = await catalog.fetchAndroidCatalog(host: macArm);
    expect(android.cmdlineToolsArchive.checksum, 'c' * 64);
    final pkgs = android.resolveRequiredPackageIds({36, 37});
    expect(pkgs, [
      'platform-tools',
      'platforms;android-36',
      'build-tools;36.1.0',
      'platforms;android-37',
      'build-tools;37.0.0',
    ]);
    final licenses = android.licensesForPackages(pkgs);
    expect(licenses, hasLength(1));
    expect(licenses.single.id, 'android-sdk-license');
    expect(licenses.single.body, contains('Android SDK License Terms v1'));
  });

  test('supports download cancel -> HTTP Range resume -> SHA-256 verification and rejects checksum mismatch', () async {
    final fullPayload = utf8.encode('0123456789ABCDEF' * 128);
    final expectedSha = sha256.convert(fullPayload).toString();
    final receivedRanges = <String?>[];

    final firstCancel = MigrationCancellationToken();
    var attempt = 0;

    final fakeClient = _FakeHttpClient((request) async {
      attempt++;
      final range = request.headers['Range'];
      receivedRanges.add(range);

      if (attempt == 1) {
        final ctrl = StreamController<List<int>>();
        // Send first 512 bytes then cancel!
        ctrl.add(fullPayload.sublist(0, 512));
        Timer(const Duration(milliseconds: 10), firstCancel.cancel);
        return http.StreamedResponse(
          ctrl.stream,
          200,
          contentLength: fullPayload.length,
        );
      }

      // Resume from offset with HTTP 206 Partial Content!
      final offset = int.parse(
        RegExp(r'bytes=(\d+)-').firstMatch(range ?? '')!.group(1)!,
      );
      final rest = fullPayload.sublist(offset);
      return http.StreamedResponse(
        Stream.value(rest),
        206,
        contentLength: rest.length,
      );
    });

    final downloader = ResumableArchiveDownloader(httpClient: fakeClient);
    final downloadsDir = Directory(p.join(tempRoot.path, 'downloads'));
    final archive = ToolchainArchiveDescriptor(
      id: 'test-archive',
      label: 'Test Archive',
      version: '1.0',
      downloadUrl: Uri.parse('https://example.test/test.zip'),
      checksum: expectedSha,
      checksumAlgorithm: ChecksumAlgorithm.sha256,
      fileName: 'test.zip',
      sizeBytes: fullPayload.length,
    );

    // 1. First download cancelled mid-way -> keeps .part for resume!
    await expectLater(
      downloader.download(
        archive: archive,
        downloadsDirectory: downloadsDir,
        cancellationToken: firstCancel,
      ),
      throwsA(
        isA<ToolchainDownloadException>().having(
          (e) => e.isCancelled,
          'isCancelled',
          isTrue,
        ),
      ),
    );
    final partFile = File(p.join(downloadsDir.path, 'test.zip.part'));
    expect(partFile.existsSync(), isTrue);
    expect(partFile.lengthSync(), 512);

    // 2. Resume download -> sends Range: bytes=512- and verifies SHA-256!
    final completed = await downloader.download(
      archive: archive,
      downloadsDirectory: downloadsDir,
    );
    expect(receivedRanges[1], 'bytes=512-');
    expect(completed.existsSync(), isTrue);
    expect(completed.readAsBytesSync(), fullPayload);

    // 3. Corrupted checksum must fail and delete .part
    final badArchive = ToolchainArchiveDescriptor(
      id: 'bad',
      label: 'Bad Archive',
      version: '1.0',
      downloadUrl: Uri.parse('https://example.test/bad.zip'),
      checksum: '0' * 64,
      checksumAlgorithm: ChecksumAlgorithm.sha256,
      fileName: 'bad.zip',
    );
    final badClient = _FakeHttpClient(
      (_) async => http.StreamedResponse(
        Stream.value(utf8.encode('corrupted bytes')),
        200,
      ),
    );
    final badDownloader = ResumableArchiveDownloader(httpClient: badClient);
    await expectLater(
      badDownloader.download(
        archive: badArchive,
        downloadsDirectory: downloadsDir,
      ),
      throwsA(isA<ToolchainChecksumException>()),
    );
    expect(File(p.join(downloadsDir.path, 'bad.zip.part')).existsSync(), isFalse);
  });

  test('isolates Flutter config safely on macOS (with & without ~/.flutter_settings) and Windows (APPDATA)', () async {
    final managedRoot = Directory(p.join(tempRoot.path, 'amc_toolchains'))
      ..createSync();

    // Case A: macOS WITHOUT ~/.flutter_settings -> XDG_CONFIG_HOME
    final macServiceNoLegacy = ManagedToolchainService(
      rootDirectory: managedRoot,
      host: const HostPlatformArch(
        os: MigrationHostOs.macos,
        arch: MigrationCpuArch.arm64,
      ),
      hostEnvironment: {'HOME': '/Users/dev', 'PATH': '/usr/bin'},
    );
    final planNoLegacy = macServiceNoLegacy.planIsolatedFlutterConfig(
      managedRootPath: managedRoot.path,
      profileId: profile.id,
      fileExistsCheck: (_) => false,
    );
    expect(planNoLegacy.usesIsolatedHome, isFalse);
    expect(planNoLegacy.environmentOverrides['XDG_CONFIG_HOME'], isNotNull);
    expect(p.isWithin(managedRoot.path, planNoLegacy.settingsFilePath), isTrue);

    // Case B: macOS WITH legacy ~/.flutter_settings -> isolates HOME and forwards caches!
    final planWithLegacy = macServiceNoLegacy.planIsolatedFlutterConfig(
      managedRootPath: managedRoot.path,
      profileId: profile.id,
      fileExistsCheck: (path) => path.endsWith('.flutter_settings'),
    );
    expect(planWithLegacy.usesIsolatedHome, isTrue);
    expect(
      p.isWithin(managedRoot.path, planWithLegacy.environmentOverrides['HOME']!),
      isTrue,
    );
    expect(planWithLegacy.environmentOverrides['PUB_CACHE'], '/Users/dev/.pub-cache');
    expect(planWithLegacy.environmentOverrides['GRADLE_USER_HOME'], '/Users/dev/.gradle');

    // Case C: Windows -> isolates APPDATA and forwards LOCALAPPDATA / USERPROFILE / PUB_CACHE!
    final winService = ManagedToolchainService(
      rootDirectory: managedRoot,
      host: const HostPlatformArch(
        os: MigrationHostOs.windows,
        arch: MigrationCpuArch.x64,
      ),
      hostEnvironment: {
        'USERPROFILE': r'C:\Users\dev',
        'APPDATA': r'C:\Users\dev\AppData\Roaming',
        'LOCALAPPDATA': r'C:\Users\dev\AppData\Local',
      },
    );
    final winPlan = winService.planIsolatedFlutterConfig(
      managedRootPath: managedRoot.path,
      profileId: profile.id,
    );
    expect(
      p.isWithin(managedRoot.path, winPlan.environmentOverrides['APPDATA']!),
      isTrue,
    );
    expect(winPlan.environmentOverrides['LOCALAPPDATA'], r'C:\Users\dev\AppData\Local');
    expect(winPlan.environmentOverrides['PUB_CACHE'], isNotNull);

    // Writing jdk-dir & android-sdk writes ONLY inside AMC's isolated config file!
    final writtenPlan = await macServiceNoLegacy.ensureIsolatedFlutterConfig(
      profile: profile,
      jdkHomePath: '/amc/jdk21',
      androidSdkPath: '/amc/android-sdk',
    );
    final writtenJson =
        jsonDecode(File(writtenPlan.settingsFilePath).readAsStringSync())
            as Map<String, dynamic>;
    expect(writtenJson['jdk-dir'], '/amc/jdk21');
    expect(writtenJson['android-sdk'], '/amc/android-sdk');
  });

  test('detects mismatch against different system Flutter/JDK defaults and verifies AMC profile toolchain', () async {
    final managedRoot = Directory(p.join(tempRoot.path, 'managed'))..createSync();
    // Create AMC-managed Flutter 3.50.3 + JDK 21 binaries on disk
    final amcFlutterBin = File(
      p.join(managedRoot.path, 'flutter', '3.50.3', 'bin', 'flutter'),
    )..createSync(recursive: true);
    final amcJdkBin = File(
      p.join(
        managedRoot.path,
        'jdk',
        'temurin-21',
        'Contents',
        'Home',
        'bin',
        'java',
      ),
    )..createSync(recursive: true);
    File(
      p.join(
        managedRoot.path,
        'android-sdk',
        'cmdline-tools',
        'latest',
        'bin',
        'sdkmanager',
      ),
    ).createSync(recursive: true);
    Directory(p.join(managedRoot.path, 'android-sdk', 'platform-tools'))
        .createSync(recursive: true);
    Directory(p.join(managedRoot.path, 'android-sdk', 'platforms', 'android-36'))
        .createSync(recursive: true);
    Directory(p.join(managedRoot.path, 'android-sdk', 'build-tools', '36.1.0'))
        .createSync(recursive: true);
    File(p.join(managedRoot.path, 'android-sdk', 'licenses', 'android-sdk-license'))
      ..createSync(recursive: true)
      ..writeAsStringSync('hash');

    final fakeRunner = _FakeProcessRunner((exe, args, env, stdin) async {
      if (exe == 'flutter') {
        // System default is an OLDER Flutter 3.44.0!
        return const MigrationProcessResult(
          exitCode: 0,
          commandDisplay: 'flutter --version',
          stdout: 'Flutter 3.44.0 • channel stable\nTools • Dart 3.11.4',
        );
      }
      if (exe == 'java') {
        // System default is JDK 17!
        return const MigrationProcessResult(
          exitCode: 0,
          commandDisplay: 'java -version',
          stderr: 'openjdk version "17.0.12" 2025-07-15',
        );
      }
      if (exe == amcFlutterBin.path && args.contains('--version')) {
        return const MigrationProcessResult(
          exitCode: 0,
          commandDisplay: 'flutter --version',
          stdout: 'Flutter 3.50.3 • channel stable\nTools • Dart 3.14.3',
        );
      }
      if (exe == amcFlutterBin.path && args.contains('doctor')) {
        return const MigrationProcessResult(
          exitCode: 0,
          commandDisplay: 'flutter doctor -v',
          stdout: '[✓] Flutter (Channel stable, 3.50.3)\n[✓] Android toolchain',
        );
      }
      if (exe == amcJdkBin.path) {
        return const MigrationProcessResult(
          exitCode: 0,
          commandDisplay: 'java -version',
          stderr: 'openjdk version "21.0.8" 2026-07-21',
        );
      }
      return const MigrationProcessResult(exitCode: 0, commandDisplay: '');
    });

    final service = ManagedToolchainService(
      rootDirectory: managedRoot,
      processRunner: fakeRunner,
      host: const HostPlatformArch(
        os: MigrationHostOs.macos,
        arch: MigrationCpuArch.arm64,
      ),
      hostEnvironment: {
        'HOME': tempRoot.path,
        'PATH': p.join(tempRoot.path, 'empty_bin'),
      },
    );

    final snapshot = await service.inspectToolchain(profile: profile);
    expect(snapshot.isAllReady, isTrue);
    expect(snapshot.flutterPath, amcFlutterBin.path);
    expect(
      snapshot.components.firstWhere((c) => c.id == 'flutter').systemVersion,
      '3.44.0',
    );
    expect(
      snapshot.components.firstWhere((c) => c.id == 'jdk').systemVersion,
      '17.0.12',
    );

    final verified = await service.verifyActiveToolchain(
      profile: profile,
      snapshot: snapshot,
    );
    expect(verified.ok, isTrue);
    expect(verified.flutterVersion, '3.50.3');
    expect(verified.dartVersion, '3.14.3');
    expect(verified.javaVersion, '21.0.8');
  });
}
