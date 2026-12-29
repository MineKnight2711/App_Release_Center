/// Supported rule groups for a Flutter/Android migration profile.
enum MigrationRuleGroupId {
  gradleAndroid,
  pubspecConstraints,
  dartMaterialCupertinoL10n,
}

/// Selectable verification steps that can run per project after migration.
enum MigrationVerificationStep {
  pubGet,
  genL10n,
  dartFixDryRun,
  dartFixApply,
  analyze,
  widgetTest,
  buildApkDebug,
}

/// Declarative definition of one Flutter + Android migration target milestone.
///
/// Adding future milestones (e.g., Flutter 3.52.x) only requires adding a new
/// [MigrationProfile] to [MigrationProfileRegistry.profiles]; the UI, batch
/// scanner, diff viewer, applier, and verifier all read dynamically from it.
class MigrationProfile {
  const MigrationProfile({
    required this.id,
    required this.displayName,
    required this.description,
    required this.flutterVersion,
    required this.flutterChannel,
    required this.dartVersion,
    required this.jdkMajor,
    required this.gradleVersion,
    required this.agpVersion,
    required this.kgpVersion,
    required this.defaultCompileSdk,
    required this.minSupportedMinSdk,
    required this.recommendedNdkVersion,
    required this.pubspecSdkConstraint,
    required this.pubspecFlutterConstraint,
    required this.materialUiConstraint,
    required this.cupertinoUiConstraint,
    required this.ruleGroups,
    required this.defaultVerificationSteps,
    this.enableAgp9LegacyCompatFlags = true,
  });

  final String id;
  final String displayName;
  final String description;
  final String flutterVersion;
  final String flutterChannel;
  final String dartVersion;
  final int jdkMajor;
  final String gradleVersion;
  final String agpVersion;
  final String kgpVersion;
  final int defaultCompileSdk;
  final int minSupportedMinSdk;
  final String recommendedNdkVersion;
  final String pubspecSdkConstraint;
  final String pubspecFlutterConstraint;
  final String materialUiConstraint;
  final String cupertinoUiConstraint;
  final List<MigrationRuleGroupId> ruleGroups;
  final List<MigrationVerificationStep> defaultVerificationSteps;
  final bool enableAgp9LegacyCompatFlags;

  /// Short single-line summary of target toolchain versions.
  String get toolchainSummary =>
      'Flutter $flutterVersion · Dart $dartVersion · JDK $jdkMajor · '
      'Gradle $gradleVersion · AGP $agpVersion · KGP $kgpVersion';
}

/// Central registry of migration profiles shipped with AMC Desktop.
abstract final class MigrationProfileRegistry {
  static const flutter3503 = MigrationProfile(
    id: 'flutter_3_50_3',
    displayName: 'Flutter 3.50.3',
    description:
        'Dart 3.14.3 · JDK 21 · Gradle 9.5.0 · AGP 9.3.1 · KGP 2.4.20 · '
        'Tách material_ui / cupertino_ui & localization',
    flutterVersion: '3.50.3',
    flutterChannel: 'stable',
    dartVersion: '3.14.3',
    jdkMajor: 21,
    gradleVersion: '9.5.0',
    agpVersion: '9.3.1',
    kgpVersion: '2.4.20',
    defaultCompileSdk: 36,
    minSupportedMinSdk: 24,
    recommendedNdkVersion: '28.2.13676358',
    pubspecSdkConstraint: '^3.14.3',
    pubspecFlutterConstraint: '>=3.50.3',
    materialUiConstraint: '^1.1.0',
    cupertinoUiConstraint: '^1.1.1',
    ruleGroups: [
      MigrationRuleGroupId.gradleAndroid,
      MigrationRuleGroupId.pubspecConstraints,
      MigrationRuleGroupId.dartMaterialCupertinoL10n,
    ],
    defaultVerificationSteps: [
      MigrationVerificationStep.pubGet,
      MigrationVerificationStep.genL10n,
      MigrationVerificationStep.dartFixDryRun,
      MigrationVerificationStep.analyze,
      MigrationVerificationStep.widgetTest,
      MigrationVerificationStep.buildApkDebug,
    ],
  );

  static const List<MigrationProfile> profiles = [flutter3503];

  static MigrationProfile byId(String id) {
    for (final profile in profiles) {
      if (profile.id == id) return profile;
    }
    return profiles.first;
  }
}
