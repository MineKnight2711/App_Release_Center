import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_guard_uac.dart' show AppGuardProcessRunner;

/// On macOS, a LaunchAgent that starts AMC at login and starts it again if it
/// is killed (Activity Monitor, `kill -9`), so ending AMC no longer ends the
/// lock for good. A normal quit — which takes the App Guard password — exits
/// cleanly and is left alone.
///
/// It replaces the login item while App Guard is on: two launchers at login
/// would race, and whichever lost would be the unsupervised copy.
class AppGuardMacWatchdog {
  AppGuardMacWatchdog({
    AppGuardProcessRunner? run,
    String? home,
    String? executable,
  }) : _run = run ?? Process.run,
       _home = home ?? Platform.environment['HOME'] ?? '',
       _executable = executable ?? Platform.resolvedExecutable;

  static const label = 'com.amc.appguard.watchdog';

  final AppGuardProcessRunner _run;
  final String _home;
  final String _executable;

  String get plistPath =>
      p.join(_home, 'Library', 'LaunchAgents', '$label.plist');

  static String _xml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  String plist() =>
      '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array><string>${_xml(_executable)}</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key>
  <dict><key>SuccessfulExit</key><false/></dict>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
  <key>ThrottleInterval</key><integer>5</integer>
</dict>
</plist>
''';

  Future<String> _domain() async {
    final result = await _run('id', ['-u']);
    return 'gui/${'${result.stdout}'.trim()}';
  }

  /// Returns why it could not, or null.
  Future<String?> install() async {
    if (!_executable.contains('.app/')) {
      return 'AMC cần chạy từ một gói .app.';
    }
    final file = File(plistPath);
    await file.parent.create(recursive: true);
    await file.writeAsString(plist());
    final domain = await _domain();
    // Reload so a moved AMC.app is picked up; a missing job is not an error.
    await _run('launchctl', ['bootout', domain, plistPath]);
    final loaded = await _run('launchctl', ['bootstrap', domain, plistPath]);
    if (loaded.exitCode != 0) {
      return 'launchctl: ${'${loaded.stderr}'.trim()}';
    }
    return null;
  }

  Future<void> remove() async {
    final file = File(plistPath);
    if (!await file.exists()) return;
    await _run('launchctl', ['bootout', await _domain(), plistPath]);
    await file.delete();
  }
}
