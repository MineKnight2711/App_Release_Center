import 'dart:io';

import 'package:app_management_center/app/models/release_fastlane_lane.dart';
import 'package:app_management_center/app/models/release_script.dart';
import 'package:path/path.dart' as p;

class ReleaseProject {
  const ReleaseProject({
    required this.path,
    required this.scripts,
    required this.fastlaneLanes,
    required this.hasLegacyDistributionPrompt,
    required this.hasPlayReleaseTools,
    this.pubspecVersion,
  });

  final String path;
  final List<ReleaseScript> scripts;
  final List<ReleaseFastlaneLane> fastlaneLanes;

  /// Legacy `auto/deploy.sh` scripts prompt for an app distribution step
  /// before the Play upload; the app always answers "no" to keep the
  /// positional arguments aligned.
  final bool hasLegacyDistributionPrompt;
  final bool hasPlayReleaseTools;
  final String? pubspecVersion;

  String get name => p.basename(path);
  Directory get directory => Directory(path);
  Directory get autoDirectory => Directory(p.join(path, 'auto'));
  Directory get androidDirectory => Directory(p.join(path, 'android'));
  Directory get iosDirectory => Directory(p.join(path, 'ios'));
  bool get hasIosDirectory => iosDirectory.existsSync();

  ReleaseScript? get imageValidator {
    return scriptByName('check_play_images.dart');
  }

  ReleaseScript? scriptByName(String fileName) {
    for (final script in scripts) {
      if (script.fileName == fileName) return script;
    }
    return null;
  }
}
