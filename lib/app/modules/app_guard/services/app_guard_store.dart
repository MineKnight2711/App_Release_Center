import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/app_guard_models.dart';
import '../models/app_guard_remote.dart';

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

  Future<void> save(AppGuardConfig config) =>
      _write(_file, jsonEncode(config.toJson()));

  /// The access log sits beside the settings, in its own file: it changes
  /// on every prompt, the settings rarely.
  Future<File> _logFile() async =>
      File(p.join((await _file()).parent.path, 'app_guard_log.json'));

  Future<AppGuardLog> loadLog() async {
    final file = await _logFile();
    if (!await file.exists()) return AppGuardLog();
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        return AppGuardLog.fromJson(Map<String, Object?>.from(decoded));
      }
    } on FormatException {
      // A damaged log starts over; it records, it does not guard.
    }
    return AppGuardLog();
  }

  Future<void> saveLog(AppGuardLog log) =>
      _write(_logFile, jsonEncode(log.toJson()));

  Future<void> _write(Future<File> Function() target, String text) {
    final done = Completer<void>();
    _tail = _tail.then((_) async {
      try {
        final file = await target();
        await file.parent.create(recursive: true);
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(text, flush: true);
        await temp.rename(file.path);
        done.complete();
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }
}
