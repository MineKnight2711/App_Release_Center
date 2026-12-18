import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../../models/remote_control.dart';
import '../../services/project_store_service.dart';

typedef ArfData = Map<String, dynamic>;

class ArfApp {
  ArfApp(this.path, this.name, {this.package, this.bundle});
  final String path, name;
  final String? package, bundle;
  String get id => sha256
      .convert(utf8.encode(jsonEncode([path, package, bundle])))
      .toString();
  String get platform => package == null
      ? 'ios'
      : bundle == null
      ? 'android'
      : 'both';
  bool supports(String target) =>
      target == platform ||
      (platform == 'both' && ['android', 'ios'].contains(target));

  ArfData get local => {'path': path, 'package': package, 'bundle': bundle};
  Future<XmlDocument?> _readXml(String relative) async {
    final file = File(p.join(path, relative));
    try {
      if (await file.length() > 1024 * 1024) return null;
      return XmlDocument.parse(await file.readAsString());
    } on Object {
      return null;
    }
  }

  late final _manifest = _readXml(
    'android/app/src/main/AndroidManifest.xml',
  ).then((xml) => xml?.findAllElements('application').firstOrNull);

  // Keep explicit AMC names. Older projects often use the folder basename.
  Future<String> title() async {
    if (name.trim().isNotEmpty && name != p.basename(path)) return name;
    var label = (await _manifest)?.getAttribute('android:label')?.trim() ?? '';
    if (label.startsWith('@string/')) {
      final strings = await _readXml(
        'android/app/src/main/res/values/strings.xml',
      );
      final key = label.substring(8);
      label =
          strings
              ?.findAllElements('string')
              .where((e) => e.getAttribute('name') == key)
              .firstOrNull
              ?.innerText
              .trim() ??
          '';
    }
    bool valid(String text) =>
        text.isNotEmpty && !text.contains(r'$') && !text.startsWith('@');
    if (valid(label)) return label;
    final plist = await _readXml('ios/Runner/Info.plist');
    final elements =
        plist?.findAllElements('dict').firstOrNull?.childElements.toList() ??
        [];
    for (var i = 0; i + 1 < elements.length; i++) {
      if (elements[i].innerText == 'CFBundleDisplayName') {
        label = elements[i + 1].innerText.trim();
        if (valid(label)) return label;
      }
    }
    return name;
  }

  Future<ArfData> card(RemoteControlSettings settings) async => {
    'id': id,
    'name': await title(),
    'platform': platform,
    'production': settings.productionApps.contains(id),
    'gitEnabled': settings.gitApps.contains(id),
    'icon': await _icon(settings.appIcons[id]),
  };

  Future<String?> _icon(String? override) async {
    final icon = (await _manifest)?.getAttribute('android:icon') ?? '';
    final match = RegExp(
      r'^@(mipmap|drawable)/([a-zA-Z0-9_]+)$',
    ).firstMatch(icon);
    final resource = match?[1] ?? 'mipmap';
    final key = match?[2] ?? 'ic_launcher';
    final candidates = [
      ?override,
      for (final size in [
        '-xxxhdpi',
        '-xxhdpi',
        '-xhdpi',
        '-hdpi',
        '-mdpi',
        '',
      ])
        for (final ext in ['png', 'webp'])
          p.join(path, 'android/app/src/main/res/$resource$size/$key.$ext'),
      for (final size in ['60x60@3x', '60x60@2x', '1024x1024@1x'])
        p.join(
          path,
          'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-$size.png',
        ),
    ];
    for (final candidate in candidates) {
      final file = File(candidate);
      try {
        if (!await file.exists() || await file.length() > 8388608) continue;
        final codec = await ui.instantiateImageCodec(
          await file.readAsBytes(),
          targetWidth: 64,
          targetHeight: 64,
        );
        try {
          final image = (await codec.getNextFrame()).image;
          try {
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            if (png != null) return base64Encode(png.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }
}

List<ArfApp> managedApps(ProjectStoreService store) {
  final apps = <String, ArfApp>{};
  for (final play in store.chPlayProjects) {
    final path = p.normalize(play.path);
    if (play.applicationId.trim().isEmpty) continue;
    apps[path] = ArfApp(path, play.name, package: play.applicationId);
  }
  for (final apple in store.appStoreProjects) {
    if (apple.bundleId.trim().isEmpty || apple.inHouse) continue;
    final path = p.normalize(apple.path);
    apps[path] = ArfApp(
      path,
      apps[path]?.name ?? apple.name,
      package: apps[path]?.package,
      bundle: apple.bundleId,
    );
  }
  return apps.values.toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}
