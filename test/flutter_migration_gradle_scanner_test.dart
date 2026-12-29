import 'dart:io';

import 'package:app_management_center/app/modules/flutter_migration/models/migration_models.dart';
import 'package:app_management_center/app/modules/flutter_migration/models/migration_profile.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/migration_project_scanner.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/migration_workspace_applier.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  const scanner = MigrationProjectScanner();
  const profile = MigrationProfileRegistry.flutter3503;

  late Directory tempRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('amc_mig_gradle_test_');
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  File writeProjectFile(Directory root, String rel, String content) {
    final file = File(p.joinAll([root.path, ...rel.split('/')]));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
    return file;
  }

  test('migrates Kotlin DSL project with compileSdk 37 (Tom 360 shape) and stays idempotent on rescan', () async {
    final project = Directory(p.join(tempRoot.path, 'tom360_copy'))..createSync();
    final backupRoot = Directory(p.join(tempRoot.path, 'amc_storage'));

    writeProjectFile(project, 'pubspec.yaml', '''
name: farm_voice_demo
environment:
  sdk: ^3.11.4
  flutter: '>=3.44.0'
dependencies:
  flutter:
    sdk: flutter
''');
    writeProjectFile(
      project,
      'android/gradle/wrapper/gradle-wrapper.properties',
      '''
distributionBase=GRADLE_USER_HOME
distributionUrl=https\\://services.gradle.org/distributions/gradle-9.1.0-bin.zip
''',
    );
    writeProjectFile(project, 'android/settings.gradle.kts', '''
plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.0.1" apply false
    id("org.jetbrains.kotlin.android") version "2.3.20" apply false
}
include(":app")
''');
    writeProjectFile(project, 'android/gradle.properties', '''
org.gradle.jvmargs=-Xmx8G
android.useAndroidX=true
''');
    writeProjectFile(project, 'android/app/build.gradle.kts', '''
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "vn.escovietnam.tom360"
    compileSdk = 37

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
    }
}

flutter {
    source = "../.."
}
''');

    final scan1 = await scanner.scanProject(
      projectPath: project.path,
      profile: profile,
    );

    expect(scan1.currentGradleVersion, '9.1.0');
    expect(scan1.currentAgpVersion, '9.0.1');
    expect(scan1.currentKgpVersion, '2.3.20');
    expect(scan1.appCompileSdk, 37);
    expect(scan1.requiredAndroidApiLevels(36), containsAll([36, 37]));
    expect(scan1.appMinSdk, '24');
    expect(scan1.appTargetSdk, 'flutter.targetSdkVersion');
    expect(scan1.appJvmTarget, '17');
    expect(scan1.hasBlockingConflicts, isFalse);

    final changes = scanner.composeEffectiveChanges(
      inspection: scan1,
      profile: profile,
      enabledGroupIds: {for (final g in scan1.patchGroups) g.id},
    );
    final changedPaths = changes.map((c) => c.relativePath).toSet();
    expect(
      changedPaths,
      containsAll([
        'android/gradle/wrapper/gradle-wrapper.properties',
        'android/settings.gradle.kts',
        'android/gradle.properties',
        'android/app/build.gradle.kts',
        'pubspec.yaml',
      ]),
    );

    final applier = MigrationWorkspaceApplier(storageRoot: backupRoot);
    final applied = await applier.applyChanges(
      projectPath: project.path,
      projectName: 'tom360_copy',
      changes: changes,
    );
    expect(applied.succeeded, isTrue);

    // Check applied contents preserve confirmed compileSdk 37, minSdk 24, targetSdk & JVM 17
    final wrapperAfter = File(
      p.join(project.path, 'android/gradle/wrapper/gradle-wrapper.properties'),
    ).readAsStringSync();
    expect(wrapperAfter, contains('gradle-9.5.0-bin.zip'));

    final settingsAfter = File(
      p.join(project.path, 'android/settings.gradle.kts'),
    ).readAsStringSync();
    expect(settingsAfter, contains('version "9.3.1"'));
    expect(settingsAfter, contains('version "2.4.20"'));

    final propsAfter = File(
      p.join(project.path, 'android/gradle.properties'),
    ).readAsStringSync();
    expect(propsAfter, contains('android.newDsl=false'));
    expect(propsAfter, contains('android.builtInKotlin=false'));

    final appGradleAfter = File(
      p.join(project.path, 'android/app/build.gradle.kts'),
    ).readAsStringSync();
    expect(appGradleAfter, contains('compileSdk = 37'));
    expect(appGradleAfter, contains('minSdk = 24'));
    expect(appGradleAfter, contains('targetSdk = flutter.targetSdkVersion'));
    expect(appGradleAfter, contains('jvmTarget.set(JvmTarget.JVM_17)'));
    expect(appGradleAfter, isNot(contains('kotlinOptions')));

    // Second scan after apply must find 0 remaining automated changes (idempotent!)
    final scan2 = await scanner.scanProject(
      projectPath: project.path,
      profile: profile,
    );
    expect(scan2.allFileChanges, isEmpty);
    expect(scan2.isUpToDate, isTrue);
  });

  test('migrates Groovy DSL app + internal Android plugin while preserving JVM 11, minSdk, and CRLF', () async {
    final project = Directory(p.join(tempRoot.path, 'groovy_with_plugin'))
      ..createSync();

    writeProjectFile(
      project,
      'pubspec.yaml',
      'name: groovy_app\r\nenvironment:\r\n  sdk: ">=3.4.3 <4.0.0"\r\ndependencies:\r\n  flutter:\r\n    sdk: flutter\r\n  my_internal_sdk:\r\n    path: plugins/my_internal_sdk\r\n',
    );
    writeProjectFile(
      project,
      'android/gradle/wrapper/gradle-wrapper.properties',
      'distributionUrl=https\\://services.gradle.org/distributions/gradle-8.14-all.zip\r\n',
    );
    writeProjectFile(
      project,
      'android/settings.gradle',
      "plugins {\r\n    id 'com.android.application' version '8.11.1' apply false\r\n    id 'org.jetbrains.kotlin.android' version '2.2.20' apply false\r\n}\r\n",
    );
    writeProjectFile(
      project,
      'android/app/build.gradle',
      "android {\r\n    compileSdk = flutter.compileSdkVersion\r\n    defaultConfig {\r\n        minSdk = 24\r\n        targetSdk = 35\r\n    }\r\n}\r\n",
    );
    writeProjectFile(
      project,
      'plugins/my_internal_sdk/pubspec.yaml',
      'name: my_internal_sdk\r\nenvironment:\r\n  sdk: ^3.8.0\r\ndependencies:\r\n  flutter:\r\n    sdk: flutter\r\n',
    );
    writeProjectFile(
      project,
      'plugins/my_internal_sdk/android/build.gradle',
      "buildscript {\r\n    ext.kotlin_version = '2.2.20'\r\n    dependencies {\r\n        classpath(\"com.android.tools.build:gradle:8.13.0\")\r\n        classpath(\"org.jetbrains.kotlin:kotlin-gradle-plugin:\$kotlin_version\")\r\n    }\r\n}\r\napply plugin: 'com.android.library'\r\napply plugin: 'kotlin-android'\r\nandroid {\r\n    compileSdk = 36\r\n    compileOptions {\r\n        sourceCompatibility = JavaVersion.VERSION_11\r\n        targetCompatibility = JavaVersion.VERSION_11\r\n    }\r\n    kotlinOptions {\r\n        jvmTarget = JavaVersion.VERSION_11\r\n    }\r\n    defaultConfig {\r\n        minSdk = 23\r\n    }\r\n}\r\n",
    );

    final scan = await scanner.scanProject(
      projectPath: project.path,
      profile: profile,
    );

    expect(scan.internalPlugins, hasLength(1));
    expect(scan.internalPlugins.single.relativePath, 'plugins/my_internal_sdk');
    expect(scan.internalPlugins.single.jvmTarget, '11');
    expect(scan.internalPlugins.single.minSdk, 23);

    // Must warn about minSdk=23 without silently modifying it!
    expect(
      scan.reviewItems.any(
        (r) =>
            r.category == MigrationReviewCategory.minSdkBelowFloor &&
            r.relativePath == 'plugins/my_internal_sdk/android/build.gradle',
      ),
      isTrue,
    );

    final changes = scanner.composeEffectiveChanges(
      inspection: scan,
      profile: profile,
      enabledGroupIds: {for (final g in scan.patchGroups) g.id},
    );

    // Every CRLF file MUST keep CRLF in finalDiskContent!
    for (final change in changes) {
      if (change.existedBefore) {
        expect(change.usesCrlf, isTrue, reason: '${change.relativePath} was CRLF');
        expect(change.finalDiskContent, contains('\r\n'));
      }
    }

    final pluginChange = changes.firstWhere(
      (c) => c.relativePath == 'plugins/my_internal_sdk/android/build.gradle',
    );
    expect(pluginChange.proposedContent, contains("ext.kotlin_version = '2.4.20'"));
    expect(pluginChange.proposedContent, contains('com.android.tools.build:gradle:9.3.1'));
    expect(pluginChange.proposedContent, contains('JvmTarget.JVM_11'));
    expect(pluginChange.proposedContent, contains('minSdk = 23'));
  });

  test('reports uncertain Gradle configs & blocking SDK/JDK project conflicts without guessing', () async {
    final project = Directory(p.join(tempRoot.path, 'uncertain_conflict'))
      ..createSync();

    writeProjectFile(project, 'pubspec.yaml', '''
name: uncertain_app
environment:
  sdk: ^3.14.3
dependencies:
  flutter:
    sdk: flutter
''');
    writeProjectFile(
      project,
      'android/gradle/wrapper/gradle-wrapper.properties',
      'distributionUrl=https://mirror.internal.corp/gradle-custom.zip\n',
    );
    writeProjectFile(project, 'android/settings.gradle.kts', '''
plugins {
    id("com.android.application") version agpVersion apply false
}
''');
    writeProjectFile(project, 'android/gradle.properties', '''
org.gradle.java.home=/Library/Java/JavaVirtualMachines/temurin-17.jdk/Contents/Home
''');
    writeProjectFile(
      project,
      'android/gradle/gradle-daemon-jvm.properties',
      'toolchainVersion=17\n',
    );
    writeProjectFile(project, '.fvmrc', '{"flutter": "3.44.0"}\n');
    writeProjectFile(project, 'android/app/build.gradle.kts', '''
android {
    compileSdk = rootProject.ext["myCompileSdk"] as Int
    kotlinOptions {
        jvmTarget = "17"
        freeCompilerArgs += listOf("-Xopt-in=kotlin.RequiresOptIn")
    }
}
''');

    final scan = await scanner.scanProject(
      projectPath: project.path,
      profile: profile,
    );

    expect(scan.hasBlockingConflicts, isTrue);
    expect(scan.conflicts.map((c) => c.settingName), containsAll([
      'org.gradle.java.home',
      'toolchainVersion',
      'flutter',
    ]));

    // Must surface uncertain Gradle wrapper, dynamic AGP, dynamic compileSdk, complex kotlinOptions
    final reviewPaths = scan.reviewItems.map((r) => r.relativePath).toSet();
    expect(
      reviewPaths,
      containsAll([
        'android/gradle/wrapper/gradle-wrapper.properties',
        'android/settings.gradle.kts',
        'android/app/build.gradle.kts',
      ]),
    );
  });
}
