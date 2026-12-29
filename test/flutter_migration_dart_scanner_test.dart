import 'dart:convert';
import 'dart:io';

import 'package:app_management_center/app/modules/flutter_migration/models/migration_models.dart';
import 'package:app_management_center/app/modules/flutter_migration/models/migration_profile.dart';
import 'package:app_management_center/app/modules/flutter_migration/services/migration_project_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  const scanner = MigrationProjectScanner();
  const profile = MigrationProfileRegistry.flutter3503;

  late Directory tempRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('amc_mig_dart_test_');
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  void writeFile(Directory root, String rel, String content) {
    final f = File(p.joinAll([root.path, ...rel.split('/')]));
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(content);
  }

  void writeUpToDateAndroid(Directory project) {
    writeFile(
      project,
      'android/gradle/wrapper/gradle-wrapper.properties',
      'distributionUrl=https\\://services.gradle.org/distributions/gradle-9.5.0-bin.zip\n',
    );
    writeFile(project, 'android/settings.gradle.kts', '''
plugins {
    id("com.android.application") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}
''');
    writeFile(project, 'android/gradle.properties', '''
android.newDsl=false
android.builtInKotlin=false
''');
    writeFile(project, 'android/app/build.gradle.kts', '''
android {
    compileSdk = 36
}
''');
  }

  test('atomically groups Material/Cupertino import/export, direct deps, non-English l10n & preserves custom delegates', () async {
    final project = Directory(p.join(tempRoot.path, 'l10n_app'))..createSync();
    writeUpToDateAndroid(project);

    writeFile(project, 'pubspec.yaml', '''
name: l10n_app
environment:
  sdk: ^3.11.4
dependencies:
  flutter:
    sdk: flutter
  flutter_localizations:
    sdk: flutter
flutter:
  generate: true
''');
    writeFile(project, 'l10n.yaml', '''
arb-dir: lib/l10n
output-dir: lib/l10n/generated
''');
    // Generated l10n file MUST NOT be hand-patched!
    writeFile(project, 'lib/l10n/generated/app_localizations.dart', '''
// GENERATED CODE - flutter gen-l10n
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/material.dart';
''');
    // Barrel file with both import & export (Tom 360 pattern!)
    writeFile(project, 'lib/shared/ui.dart', '''
import 'package:flutter/material.dart';
export 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
''');
    // File with non-English locales, custom app delegate, GlobalMaterialLocalizations + GlobalWidgetsLocalizations
    writeFile(project, 'lib/main.dart', '''
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi'), Locale('ja'), Locale('en')],
      localizationsDelegates: const [
        CustomAppDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: const SizedBox.shrink(),
    );
  }
}
''');
    // File importing barrel `shared/ui.dart` + GlobalMaterialLocalizations must NOT get redundant material_ui import!
    writeFile(project, 'lib/features/worker/worker.dart', '''
import 'package:flutter_localizations/flutter_localizations.dart';
import '../../shared/ui.dart';

Widget buildBarrelWorker() => MaterialApp(
  locale: const Locale('vi'),
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
);
''');

    final scan = await scanner.scanProject(
      projectPath: project.path,
      profile: profile,
    );

    expect(scan.usesGenL10n, isTrue);
    expect(scan.hasMaterialImports, isTrue);
    expect(scan.hasCupertinoImports, isTrue);

    final dartGroup = scan.patchGroups.firstWhere(
      (g) => g.ruleGroup == MigrationRuleGroupId.dartMaterialCupertinoL10n,
    );
    final groupPaths = dartGroup.changes.map((c) => c.relativePath).toSet();

    // Must include pubspec.yaml + Dart files, and EXCLUDE generated l10n file!
    expect(
      groupPaths,
      containsAll([
        'pubspec.yaml',
        'lib/shared/ui.dart',
        'lib/main.dart',
        'lib/features/worker/worker.dart',
      ]),
    );
    expect(groupPaths, isNot(contains('lib/l10n/generated/app_localizations.dart')));

    final uiChange = dartGroup.changes.firstWhere(
      (c) => c.relativePath == 'lib/shared/ui.dart',
    );
    expect(uiChange.proposedContent, contains("import 'package:material_ui/material_ui.dart';"));
    expect(uiChange.proposedContent, contains("export 'package:material_ui/material_ui.dart';"));
    expect(
      uiChange.proposedContent,
      contains("import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;"),
    );

    // main.dart keeps GlobalWidgetsLocalizations narrowed + preserves custom delegate order & locales!
    final mainChange = dartGroup.changes.firstWhere(
      (c) => c.relativePath == 'lib/main.dart',
    );
    expect(mainChange.proposedContent, contains("import 'package:material_ui/material_ui.dart';"));
    expect(
      mainChange.proposedContent,
      contains(
        "import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;",
      ),
    );
    expect(mainChange.proposedContent, contains("supportedLocales: const [Locale('vi'), Locale('ja'), Locale('en')],"));
    expect(
      mainChange.proposedContent.indexOf('CustomAppDelegate()'),
      lessThan(mainChange.proposedContent.indexOf('GlobalMaterialLocalizations.delegate')),
    );

    // Barrel importer removes redundant flutter_localizations WITHOUT adding redundant material_ui import!
    final workerChange = dartGroup.changes.firstWhere(
      (c) => c.relativePath == 'lib/features/worker/worker.dart',
    );
    expect(workerChange.proposedContent, isNot(contains('flutter_localizations')));
    expect(workerChange.proposedContent, isNot(contains('package:material_ui/material_ui.dart')));
    expect(workerChange.proposedContent, contains("import '../../shared/ui.dart';"));

    // Merging pubspecConstraints + dartMaterialCupertinoL10n yields ONE clean pubspec.yaml diff!
    final mergedAll = scanner.composeEffectiveChanges(
      inspection: scan,
      profile: profile,
      enabledGroupIds: {for (final g in scan.patchGroups) g.id},
    );
    final pubspecAll = mergedAll.singleWhere((c) => c.relativePath == 'pubspec.yaml');
    expect(pubspecAll.proposedContent, contains('sdk: ^3.14.3'));
    expect(pubspecAll.proposedContent, contains('material_ui: ^1.1.0'));
    expect(pubspecAll.proposedContent, contains('cupertino_ui: ^1.1.1'));

    // Disabling dartMaterialCupertinoL10n keeps ONLY sdk constraint in pubspec.yaml!
    final mergedEnvOnly = scanner.composeEffectiveChanges(
      inspection: scan,
      profile: profile,
      enabledGroupIds: {'pubspec_constraints'},
    );
    final pubspecEnvOnly = mergedEnvOnly.singleWhere((c) => c.relativePath == 'pubspec.yaml');
    expect(pubspecEnvOnly.proposedContent, contains('sdk: ^3.14.3'));
    expect(pubspecEnvOnly.proposedContent, isNot(contains('material_ui:')));
  });

  test('detects mixed old/new Material imports and third-party dependencies still using legacy Material', () async {
    final project = Directory(p.join(tempRoot.path, 'mixed_third_party'))
      ..createSync();
    writeUpToDateAndroid(project);

    // Fake external pub-cache dependency that still imports legacy package:flutter/material.dart
    final fakePkgDir = Directory(p.join(tempRoot.path, 'pub_cache', 'legacy_ui_pkg'))
      ..createSync(recursive: true);
    writeFile(fakePkgDir, 'lib/legacy_ui_pkg.dart', '''
import 'package:flutter/material.dart';
class LegacyCard extends StatelessWidget {
  const LegacyCard({super.key});
  @override
  Widget build(BuildContext context) => const Card();
}
''');

    writeFile(project, 'pubspec.yaml', '''
name: mixed_app
environment:
  sdk: ^3.14.3
dependencies:
  flutter:
    sdk: flutter
  legacy_ui_pkg: ^1.0.0
''');
    writeFile(
      project,
      '.dart_tool/package_config.json',
      jsonEncode({
        'configVersion': 2,
        'packages': [
          {
            'name': 'legacy_ui_pkg',
            'rootUri': Uri.directory(fakePkgDir.path).toString(),
            'packageUri': 'lib/',
          },
        ],
      }),
    );
    writeFile(project, 'lib/mixed_file.dart', '''
import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart' as mui;
''');
    writeFile(project, 'lib/screen_with_third_party.dart', '''
import 'package:flutter/material.dart';
import 'package:legacy_ui_pkg/legacy_ui_pkg.dart';
''');

    final scan = await scanner.scanProject(
      projectPath: project.path,
      profile: profile,
    );

    // Mixed file must be flagged and NOT blindly rewritten.
    expect(
      scan.reviewItems.any(
        (r) =>
            r.category == MigrationReviewCategory.mixedMaterialOrCupertino &&
            r.relativePath == 'lib/mixed_file.dart',
      ),
      isTrue,
    );
    expect(
      scan.allFileChanges.any((c) => c.relativePath == 'lib/mixed_file.dart'),
      isFalse,
    );

    // File using legacy_ui_pkg must be flagged with dependencyName & line number!
    final thirdPartyReview = scan.reviewItems.firstWhere(
      (r) =>
          r.category == MigrationReviewCategory.thirdPartyLegacyMaterial &&
          r.relativePath == 'lib/screen_with_third_party.dart',
    );
    expect(thirdPartyReview.dependencyName, 'legacy_ui_pkg');
    expect(thirdPartyReview.line, 2);
  });
}
