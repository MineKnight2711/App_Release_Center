import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/app_guard_models.dart';

/// App Guard's settings, apps and password hash: one JSON file under the
/// application support folder, replaced atomically on every save.
///
/// The file holds only a hash. It does not stop someone signed in as the same
/// user from deleting it — nothing a user-level app stores can — which is the
/// limit the feature states up front.
class AppGuardStore {
  AppGuardStore({String? path}) : _path = path;

  String? _path;
  Future<void> _tail = Future.value();

  Future<File> _file() async {
    final path = _path ??= p.join(
      (await getApplicationSupportDirectory()).path,
      'app_guard',
      'app_guard.json',
    );
    return File(path);
  }

  Future<AppGuardConfig> load() async {
    final file = await _file();
    if (!await file.exists()) return const AppGuardConfig();
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        return AppGuardConfig.fromJson(Map<String, Object?>.from(decoded));
      }
    } on FormatException {
      // Fall through: a damaged file starts over rather than locking the
      // person out of their own apps.
    }
    return const AppGuardConfig();
  }

  Future<void> save(AppGuardConfig config) {
    final done = Completer<void>();
    _tail = _tail.then((_) async {
      try {
        final file = await _file();
        await file.parent.create(recursive: true);
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(jsonEncode(config.toJson()), flush: true);
        await temp.rename(file.path);
        done.complete();
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }
}
