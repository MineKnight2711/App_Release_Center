import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:amc_app_guard/amc_app_guard.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'app_guard_service.dart';
import 'app_guard_store.dart';

/// Native checks for App Guard, run against the real watcher in a real AMC
/// build (`--app-guard-smoke-report=<file>`).
///
/// It launches the target the way a person would — through the shell, so it
/// is not AMC's child — and checks that it is frozen, that release lets it
/// run, that a second launch of an unlocked app is let through, that the app
/// relocks once it closes, that kill ends it, and that AMC's own children are
/// never frozen.
class AppGuardNativeSmokeApp extends StatefulWidget {
  const AppGuardNativeSmokeApp({
    super.key,
    required this.reportPath,
    required this.target,
    this.holdSeconds = 2,
  });

  final String reportPath;
  final String target;
  final int holdSeconds;

  @override
  State<AppGuardNativeSmokeApp> createState() => _AppGuardNativeSmokeAppState();
}

class _AppGuardNativeSmokeAppState extends State<AppGuardNativeSmokeApp> {
  final _log = <String>[];

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  void _note(String line) {
    debugPrint('[app-guard-smoke] $line');
    if (mounted) setState(() => _log.add(line));
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('AMC · App Guard native smoke'),
          for (final line in _log) Text(line),
        ],
      ),
    ),
  );

  Future<void> _run() async {
    final checks = <String, Object?>{};
    var passed = false;
    String? failure;
    final guard = MethodChannelAppGuard.instance;
    // A queue rather than a StreamIterator: a timed-out moveNext stays
    // pending and would swallow the next event.
    final queue = <AppGuardEvent>[];
    final events = guard.events.listen(queue.add);
    final exe = p.basename(widget.target).toLowerCase();
    final launched = <int>[];
    Future<T?> next<T extends AppGuardEvent>(Duration timeout) async {
      final deadline = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(deadline)) {
        final index = queue.indexWhere((e) => e is T);
        if (index >= 0) return queue.removeAt(index) as T;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return null;
    }

    try {
      await _killAll(exe);
      await guard.configure(
        enabled: true,
        rules: [AppGuardRule(id: 'smoke', exeName: exe)],
      );

      // 1. A shell launch is frozen.
      var started = DateTime.now();
      await _shellLaunch(widget.target);
      final held = await next<AppGuardHeld>(const Duration(seconds: 6));
      if (held == null) throw StateError('shell launch was not held');
      launched.add(held.pid);
      checks['heldAfterMs'] = DateTime.now().difference(started).inMilliseconds;
      _note('held ${held.name} pid ${held.pid} in ${checks['heldAfterMs']} ms');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      var status = await guard.status();
      final hold = status.holds
          .where((h) => h.holdId == held.holdId)
          .firstOrNull;
      checks['suspended'] = hold?.suspended;
      if (hold == null || !hold.suspended) {
        throw StateError('hold is not suspended');
      }
      _note('every thread suspended');

      // 2. Release lets it run and unlocks the rule.
      await Future<void>.delayed(Duration(seconds: widget.holdSeconds));
      if (!await guard.release(held.holdId)) {
        throw StateError('release refused');
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      status = await guard.status();
      checks['unlockedAfterRelease'] = status.unlockedRules.contains('smoke');
      checks['aliveAfterRelease'] = await _alive(held.pid);
      if (status.holds.isNotEmpty || checks['unlockedAfterRelease'] != true) {
        throw StateError('release left a hold or a locked rule');
      }
      if (checks['aliveAfterRelease'] != true) {
        throw StateError('app died on release');
      }
      _note('released, app alive, rule unlocked');

      // 3. A second launch of an unlocked app is let through.
      await _shellLaunch(widget.target);
      final secondHeld = await next<AppGuardHeld>(const Duration(seconds: 2));
      checks['secondLaunchHeld'] = secondHeld != null;
      if (secondHeld != null) {
        throw StateError('second launch of unlocked app was held');
      }
      status = await guard.status();
      checks['allowedProcesses'] = status.allowed.length;
      launched.addAll(status.allowed.map((a) => a.pid));
      _note('second launch let through (${status.allowed.length} allowed)');

      // 3b. An unlocked app can be frozen again while open (screen lock,
      // unlock time limit), and released again.
      await guard.relock({'smoke'});
      final refrozen = await next<AppGuardHeld>(const Duration(seconds: 2));
      checks['relockHeld'] = refrozen?.relock;
      if (refrozen == null || !refrozen.relock) {
        throw StateError('relock did not freeze the open app');
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      status = await guard.status();
      final again0 = status.holds.where((h) => h.holdId == refrozen.holdId);
      checks['relockSuspendedPids'] = again0.firstOrNull?.pids.length;
      if (again0.isEmpty || !again0.first.suspended) {
        throw StateError('relocked app is not suspended');
      }
      if (!await guard.release(refrozen.holdId)) {
        throw StateError('release after relock refused');
      }
      _note('relocked while open, then released');

      // 4. Closing every instance relocks.
      await _killAll(exe);
      final relocked = await next<AppGuardRelocked>(const Duration(seconds: 4));
      checks['relocked'] = relocked?.ruleId == 'smoke';
      if (relocked == null) {
        throw StateError('closing the app did not relock it');
      }
      _note('relocked after close');

      // 5. The next launch is held again, and kill ends it.
      started = DateTime.now();
      await _shellLaunch(widget.target);
      final again = await next<AppGuardHeld>(const Duration(seconds: 6));
      if (again == null) throw StateError('launch after relock was not held');
      checks['heldAgainAfterMs'] = DateTime.now()
          .difference(started)
          .inMilliseconds;
      if (!await guard.kill(again.holdId)) throw StateError('kill refused');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      checks['aliveAfterKill'] = await _alive(again.pid);
      if (checks['aliveAfterKill'] == true) {
        throw StateError('kill left the app running');
      }
      _note('held again and killed');

      // 6. AMC's own children are never frozen.
      final child = await Process.start(widget.target, const []);
      final childHeld = await next<AppGuardHeld>(const Duration(seconds: 2));
      checks['ownChildHeld'] = childHeld != null;
      child.kill();
      if (childHeld != null) {
        await guard.kill(childHeld.holdId);
        throw StateError('AMC child process was held');
      }
      _note('own child left alone');

      passed = true;
    } catch (e) {
      failure = '$e';
      _note('FAILED: $e');
    } finally {
      await guard.configure(enabled: false, rules: const []);
      await _killAll(exe);
      await events.cancel();
    }
    await File(widget.reportPath).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'outcome': passed ? 'passed' : 'failed',
        'failure': ?failure,
        'target': widget.target,
        'checks': checks,
        'log': _log,
        'checkedAt': DateTime.now().toUtc().toIso8601String(),
      }),
    );
    exit(passed ? 0 : 1);
  }
}

/// End-to-end check of the prompt (`--app-guard-e2e-report=<file>`): the real
/// service, the real runner prompt window and a throwaway store. A driver
/// script types into the prompt; this side records what happened.
class AppGuardPromptSmokeApp extends StatefulWidget {
  const AppGuardPromptSmokeApp({
    super.key,
    required this.reportPath,
    required this.target,
    required this.password,
  });

  final String reportPath;
  final String target;
  final String password;

  @override
  State<AppGuardPromptSmokeApp> createState() => _AppGuardPromptSmokeAppState();
}

class _NoDesktopHooks implements AppGuardDesktopHooks {
  @override
  Future<String?> ensureAutoStart() async => null;
  @override
  void onShutdown(Future<void> Function() save) {}
  @override
  Future<void> setBackground(bool enabled) async {}
}

class _AppGuardPromptSmokeAppState extends State<AppGuardPromptSmokeApp> {
  String _state = 'starting';

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _write(Map<String, Object?> report) => File(
    widget.reportPath,
  ).writeAsString(const JsonEncoder.withIndent('  ').convert(report));

  Future<void> _run() async {
    final report = <String, Object?>{'outcome': 'running'};
    final directory = await Directory.systemTemp.createTemp(
      'amc_app_guard_e2e',
    );
    final service = AppGuardService(
      platform: MethodChannelAppGuard.instance,
      store: AppGuardStore(path: p.join(directory.path, 'app_guard.json')),
      hooks: _NoDesktopHooks(),
      promptTimeout: const Duration(seconds: 90),
    );
    final exe = p.basename(widget.target).toLowerCase();
    try {
      await service.start();
      await service.setPassword(widget.password);
      final app = await service.describe(widget.target);
      if (app == null) throw StateError('cannot describe ${widget.target}');
      final guarded = await service.addApp(app);
      await service.setEnabled(true);
      await Process.run('taskkill', ['/F', '/IM', exe]);
      await Process.start('explorer.exe', [widget.target]);
      final heldAt = DateTime.now();
      while (service.pending.isEmpty) {
        if (DateTime.now().difference(heldAt) > const Duration(seconds: 8)) {
          throw StateError('target was not held');
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final hold = service.pending.first;
      report['held'] = {'pid': hold.pid, 'holdId': hold.holdId};
      report['outcome'] = 'waiting_for_password';
      await _write(report);
      setState(() => _state = 'waiting for password');

      // The driver types a wrong password, then the right one.
      final deadline = DateTime.now().add(const Duration(seconds: 80));
      while (service.pending.any((h) => h.holdId == hold.holdId)) {
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('no password arrived');
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final status = await MethodChannelAppGuard.instance.status();
      report['failuresSeen'] = service.config.failures;
      report['unlocked'] = service.unlockedRules.contains(guarded.id);
      report['allowedPids'] = [for (final a in status.allowed) a.pid];
      report['outcome'] =
          service.unlockedRules.contains(guarded.id) &&
              status.allowed.any((a) => a.pid == hold.pid)
          ? 'passed'
          : 'failed';
    } catch (e) {
      report['outcome'] = 'failed';
      report['failure'] = '$e';
    } finally {
      try {
        await service.setEnabled(false);
      } catch (_) {}
      await Process.run('taskkill', ['/F', '/IM', exe]);
      try {
        await directory.delete(recursive: true);
      } catch (_) {}
    }
    report['checkedAt'] = DateTime.now().toUtc().toIso8601String();
    await _write(report);
    exit(report['outcome'] == 'passed' ? 0 : 1);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: Center(child: Text('App Guard prompt smoke: $_state')),
    ),
  );
}

Future<void> _shellLaunch(String target) async {
  // explorer.exe hands the launch to the shell, so the app's parent is the
  // shell and not AMC — exactly what a double-click produces.
  await Process.start('explorer.exe', [target]);
}

Future<void> _killAll(String exe) async {
  if (Platform.isWindows) {
    await Process.run('taskkill', ['/F', '/IM', exe]);
  } else {
    await Process.run('pkill', ['-x', p.basenameWithoutExtension(exe)]);
  }
  await Future<void>.delayed(const Duration(milliseconds: 300));
}

Future<bool> _alive(int pid) async {
  if (Platform.isWindows) {
    final result = await Process.run('tasklist', [
      '/FI',
      'PID eq $pid',
      '/NH',
      '/FO',
      'CSV',
    ]);
    return '${result.stdout}'.contains('"$pid"');
  }
  final result = await Process.run('kill', ['-0', '$pid']);
  return result.exitCode == 0;
}
