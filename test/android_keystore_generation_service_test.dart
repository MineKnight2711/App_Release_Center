import 'dart:io';

import 'package:app_management_center/app/services/android_keystore_generation_service.dart';
import 'package:app_management_center/app/services/java_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('AndroidKeystoreGenerationService', () {
    late Directory tempDir;
    late Directory project;
    late _RecordingKeytoolRunner runner;
    late AndroidKeystoreGenerationService service;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('arc_jks_');
      project = _createFlutterAndroidProject(tempDir);
      runner = _RecordingKeytoolRunner();
      service = AndroidKeystoreGenerationService(
        commandRunner: runner,
        passwordGenerator: () => 'fixed-secret-password',
      );
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('generates a release JKS and writes signing config files', () async {
      final result = await service.generate(
        projectPath: project.path,
        distinguishedName: 'CN=Demo',
      );

      expect(runner.calls, hasLength(1));
      final call = runner.calls.single;
      expect(call.executable, 'keytool');
      final stagedKey = _argumentAfter(call.arguments, '-keystore');
      expect(stagedKey, isNot(result.keystorePath));
      expect(
        File(stagedKey).parent.parent.path,
        File(result.keystorePath).parent.path,
      );
      expect(
        call.arguments,
        containsAllInOrder([
          '-genkeypair',
          '-v',
          '-keystore',
          stagedKey,
          '-storetype',
          'JKS',
          '-keyalg',
          'RSA',
          '-keysize',
          '2048',
          '-validity',
          '10000',
          '-alias',
          'release',
        ]),
      );
      expect(
        _argumentAfter(call.arguments, '-storepass'),
        result.storePassword,
      );
      expect(_argumentAfter(call.arguments, '-keypass'), result.keyPassword);
      expect(_argumentAfter(call.arguments, '-dname'), 'CN=Demo');

      expect(File(result.keystorePath).existsSync(), isTrue);
      expect(result.keyAlias, 'release');
      expect(result.storePassword, isNotEmpty);
      expect(result.keyPassword, result.storePassword);

      final envProperties = File(result.envPropertiesPath).readAsStringSync();
      expect(envProperties, contains('KEY_ALIAS=release'));
      expect(
        envProperties,
        contains('ANDROID_JKS_PATH=fastlane/keys/release.jks'),
      );
      expect(envProperties, contains('STORE_PASSWORD=fixed-secret-password'));
      expect(envProperties, contains('KEY_PASSWORD=fixed-secret-password'));

      final keyProperties = File(result.keyPropertiesPath).readAsStringSync();
      expect(keyProperties, contains('keyAlias=release'));
      expect(keyProperties, contains('storeFile=../fastlane/keys/release.jks'));
      expect(keyProperties, contains('storePassword=fixed-secret-password'));
      expect(keyProperties, contains('keyPassword=fixed-secret-password'));
    });

    test(
      'does not overwrite an existing JKS unless force is enabled',
      () async {
        final existing =
            File(
                p.join(
                  project.path,
                  'android',
                  'fastlane',
                  'keys',
                  'release.jks',
                ),
              )
              ..createSync(recursive: true)
              ..writeAsStringSync('existing');

        await expectLater(
          service.generate(projectPath: project.path),
          throwsA(
            isA<AndroidKeystoreGenerationException>().having(
              (error) => error.message,
              'message',
              contains('đã tồn tại'),
            ),
          ),
        );

        expect(existing.readAsStringSync(), 'existing');
        expect(runner.calls, isEmpty);
      },
    );

    test('uses a manual password instead of generating one', () async {
      final result = await service.generate(
        projectPath: project.path,
        storePassword: 'manual-pass',
      );

      expect(
        _argumentAfter(runner.calls.single.arguments, '-storepass'),
        'manual-pass',
      );
      expect(
        _argumentAfter(runner.calls.single.arguments, '-keypass'),
        'manual-pass',
      );
      expect(result.storePassword, 'manual-pass');
      expect(result.keyPassword, 'manual-pass');
      expect(
        File(result.envPropertiesPath).readAsStringSync(),
        contains('STORE_PASSWORD=manual-pass'),
      );
    });

    test('rejects manual passwords shorter than keytool accepts', () async {
      await expectLater(
        service.generate(projectPath: project.path, storePassword: 'short'),
        throwsA(
          isA<AndroidKeystoreGenerationException>().having(
            (error) => error.message,
            'message',
            contains('từ 6 ký tự'),
          ),
        ),
      );

      expect(runner.calls, isEmpty);
    });

    test(
      'preserves unrelated properties while updating signing keys',
      () async {
        File(p.join(project.path, 'android', 'env.properties'))
          ..createSync(recursive: true)
          ..writeAsStringSync('PLAY_TRACK=internal\nKEY_ALIAS=old\n');
        File(p.join(project.path, 'android', 'key.properties'))
          ..createSync(recursive: true)
          ..writeAsStringSync('custom=value\nstoreFile=old.jks\n');

        await service.generate(projectPath: project.path);

        final envProperties = File(
          p.join(project.path, 'android', 'env.properties'),
        ).readAsStringSync();
        expect(envProperties, contains('PLAY_TRACK=internal'));
        expect(envProperties, contains('KEY_ALIAS=release'));
        expect(envProperties, contains('STORE_PASSWORD=fixed-secret-password'));

        final keyProperties = File(
          p.join(project.path, 'android', 'key.properties'),
        ).readAsStringSync();
        expect(keyProperties, contains('custom=value'));
        expect(
          keyProperties,
          contains('storeFile=../fastlane/keys/release.jks'),
        );
        expect(keyProperties, contains('keyPassword=fixed-secret-password'));
      },
    );

    test('force recreate replaces the existing JKS', () async {
      final existing =
          File(
              p.join(
                project.path,
                'android',
                'fastlane',
                'keys',
                'release.jks',
              ),
            )
            ..createSync(recursive: true)
            ..writeAsStringSync('existing');

      await service.generate(projectPath: project.path, forceRecreate: true);

      expect(existing.readAsStringSync(), 'generated');
      expect(runner.calls, hasLength(1));
    });

    test(
      'failed recreation preserves the existing JKS and signing config',
      () async {
        final android = p.join(project.path, 'android');
        final key = File(p.join(android, 'fastlane', 'keys', 'release.jks'))
          ..createSync(recursive: true)
          ..writeAsStringSync('existing key');
        final env = File(p.join(android, 'env.properties'))
          ..writeAsStringSync('STORE_PASSWORD=existing-config\n');
        runner.result = const AndroidKeystoreCommandResult(
          exitCode: 1,
          stderr: 'Unable to locate a Java Runtime.',
        );

        await expectLater(
          service.generate(projectPath: project.path, forceRecreate: true),
          throwsA(isA<AndroidKeystoreGenerationException>()),
        );

        expect(key.readAsStringSync(), 'existing key');
        expect(env.readAsStringSync(), 'STORE_PASSWORD=existing-config\n');
        final stagedKey = _argumentAfter(
          runner.calls.single.arguments,
          '-keystore',
        );
        expect(File(stagedKey).parent.existsSync(), isFalse);
      },
    );

    test('Java tool lookup honors JAVA_HOME for keytool', () {
      final jdk = Directory(p.join(tempDir.path, 'Configured JDK'));
      final bin = Directory(p.join(jdk.path, 'bin'))
        ..createSync(recursive: true);
      final extension = Platform.isWindows ? '.exe' : '';
      File(p.join(bin.path, 'java$extension')).createSync();
      final keytool = File(p.join(bin.path, 'keytool$extension'))..createSync();

      final tools = JavaTools.locate(environment: {'JAVA_HOME': jdk.path});

      expect(tools.keytool, keytool.path);
    });
  });
}

Directory _createFlutterAndroidProject(Directory parent) {
  final project = Directory(p.join(parent.path, 'demo'))..createSync();
  File(p.join(project.path, 'pubspec.yaml')).writeAsStringSync('name: demo\n');
  Directory(p.join(project.path, 'android')).createSync();
  return project;
}

String _argumentAfter(List<String> arguments, String key) {
  final index = arguments.indexOf(key);
  expect(index, greaterThanOrEqualTo(0));
  expect(index + 1, lessThan(arguments.length));
  return arguments[index + 1];
}

class _RecordingKeytoolRunner implements AndroidKeystoreCommandRunner {
  final calls = <_CommandCall>[];
  AndroidKeystoreCommandResult result = const AndroidKeystoreCommandResult(
    exitCode: 0,
  );

  @override
  Future<AndroidKeystoreCommandResult> run({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
  }) async {
    calls.add(
      _CommandCall(
        executable: executable,
        arguments: List.unmodifiable(arguments),
        workingDirectory: workingDirectory,
      ),
    );

    final keystorePath = _argumentAfter(arguments, '-keystore');
    File(keystorePath)
      ..createSync(recursive: true)
      ..writeAsStringSync('generated');
    return result;
  }
}

class _CommandCall {
  const _CommandCall({
    required this.executable,
    required this.arguments,
    required this.workingDirectory,
  });

  final String executable;
  final List<String> arguments;
  final String workingDirectory;
}
