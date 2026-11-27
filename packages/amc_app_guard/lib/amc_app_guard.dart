/// The native half of AMC App Guard: watch process starts, freeze the ones a
/// rule names, and let them go (or end them) when the person answers.
///
/// Rules are matched natively so that the watcher never wakes the Flutter UI
/// for a process nobody locked. Only a match crosses the channel.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// How the watcher recognises one locked app.
///
/// On Windows a process matches when its file name equals [exeName], or when
/// its version resource carries the same [originalFileName] *and*
/// [productName] — a renamed copy keeps its version resource, so renaming the
/// .exe does not walk past the lock. On macOS a process matches by
/// [bundleId], which survives moving or renaming the .app.
class AppGuardRule {
  const AppGuardRule({
    required this.id,
    this.exeName = '',
    this.originalFileName = '',
    this.productName = '',
    this.bundleId = '',
  });

  final String id;
  final String exeName;
  final String originalFileName;
  final String productName;
  final String bundleId;

  Map<String, Object?> toWire() => {
    'id': id,
    'exe': exeName.toLowerCase(),
    'originalFileName': originalFileName.toLowerCase(),
    'productName': productName.toLowerCase(),
    'bundleId': bundleId,
  };
}

/// One process, named so that a reused PID is not mistaken for it.
class AppGuardProcess {
  const AppGuardProcess({required this.pid, required this.created});

  final int pid;

  /// Platform creation stamp (FILETIME on Windows, launch time in ms on
  /// macOS). Only compared for equality.
  final int created;

  Map<String, Object?> toWire() => {'pid': pid, 'created': created};

  static AppGuardProcess? fromWire(Object? value) {
    if (value is! Map) return null;
    final pid = value['pid'];
    final created = value['created'];
    if (pid is! int || created is! int) return null;
    return AppGuardProcess(pid: pid, created: created);
  }

  @override
  bool operator ==(Object other) =>
      other is AppGuardProcess && other.pid == pid && other.created == created;

  @override
  int get hashCode => Object.hash(pid, created);
}

sealed class AppGuardEvent {
  const AppGuardEvent();
}

/// A locked app started and is now frozen until [AppGuardPlatform.release]
/// or [AppGuardPlatform.kill].
class AppGuardHeld extends AppGuardEvent {
  const AppGuardHeld({
    required this.holdId,
    required this.ruleId,
    required this.pid,
    required this.name,
    required this.path,
    this.relock = false,
  });

  final int holdId;
  final String ruleId;
  final int pid;
  final String name;
  final String path;

  /// An app that was already unlocked and running, frozen again by
  /// [AppGuardPlatform.relock].
  final bool relock;
}

/// The Windows session or the Mac screen was locked or unlocked.
class AppGuardSession extends AppGuardEvent {
  const AppGuardSession({required this.locked});

  final bool locked;
}

/// Every process in a hold is gone without an answer (closed from Task
/// Manager, crashed, or ended by its own launcher).
class AppGuardHoldEnded extends AppGuardEvent {
  const AppGuardHoldEnded({required this.holdId, required this.reason});

  final int holdId;
  final String reason;
}

/// The last process of an unlocked app exited; the next start asks again.
class AppGuardRelocked extends AppGuardEvent {
  const AppGuardRelocked({required this.ruleId});

  final String ruleId;
}

/// A locked app started but could not be frozen — on Windows, an app running
/// as administrator is out of reach of a non-elevated AMC.
class AppGuardUnprotected extends AppGuardEvent {
  const AppGuardUnprotected({
    required this.ruleId,
    required this.pid,
    required this.path,
    required this.reason,
  });

  final String ruleId;
  final int pid;
  final String path;
  final String reason;
}

class AppGuardHoldStatus {
  const AppGuardHoldStatus({
    required this.holdId,
    required this.ruleId,
    required this.pids,
    required this.suspended,
  });

  final int holdId;
  final String ruleId;
  final List<int> pids;

  /// Whether every thread of every process in the hold is actually stopped.
  final bool suspended;
}

class AppGuardStatus {
  const AppGuardStatus({
    required this.running,
    required this.holds,
    required this.unlockedRules,
    required this.allowed,
  });

  const AppGuardStatus.idle()
    : running = false,
      holds = const [],
      unlockedRules = const {},
      allowed = const [];

  final bool running;
  final List<AppGuardHoldStatus> holds;
  final Set<String> unlockedRules;
  final List<AppGuardProcess> allowed;
}

/// An app as the picker shows it.
class AppDescriptor {
  const AppDescriptor({
    required this.name,
    required this.path,
    this.exeName = '',
    this.originalFileName = '',
    this.productName = '',
    this.bundleId = '',
    this.icon,
  });

  final String name;
  final String path;
  final String exeName;
  final String originalFileName;
  final String productName;
  final String bundleId;

  /// PNG bytes, when the platform could draw one.
  final Uint8List? icon;

  static AppDescriptor? fromWire(Object? value) {
    if (value is! Map) return null;
    String text(String key) => (value[key] as String?)?.trim() ?? '';
    final path = text('path');
    if (path.isEmpty) return null;
    final icon = value['icon'];
    return AppDescriptor(
      name: text('name').isEmpty ? path : text('name'),
      path: path,
      exeName: text('exe'),
      originalFileName: text('originalFileName'),
      productName: text('productName'),
      bundleId: text('bundleId'),
      icon: icon is Uint8List && icon.isNotEmpty ? icon : null,
    );
  }
}

abstract class AppGuardPlatform {
  bool get supported;

  Stream<AppGuardEvent> get events;

  /// Replaces the rule set. Processes already running for a rule in
  /// [trustRules], and the exact processes in [trustProcesses], are treated
  /// as unlocked; every other running match is frozen at once.
  ///
  /// [ignoreOwnTree] keeps AMC's own children (git, PowerShell, Flutter)
  /// from ever being frozen. Only the native smoke test turns it off.
  Future<void> configure({
    required bool enabled,
    required List<AppGuardRule> rules,
    Set<String> trustRules = const {},
    List<AppGuardProcess> trustProcesses = const [],
    bool ignoreOwnTree = true,
  });

  Future<bool> release(int holdId);

  Future<bool> kill(int holdId);

  /// Freezes every running process of the unlocked apps in [ruleIds] (all of
  /// them when empty) and reports each as a new hold. Returns how many apps
  /// were frozen.
  Future<int> relock(Set<String> ruleIds);

  Future<AppGuardStatus> status();

  Future<List<AppDescriptor>> installedApps();

  Future<List<AppDescriptor>> runningApps();

  Future<AppDescriptor?> describe(String path);
}

class MethodChannelAppGuard implements AppGuardPlatform {
  MethodChannelAppGuard._(this._channel) {
    _channel.setMethodCallHandler(_receive);
  }

  static const channelName = 'amc/app_guard';

  /// One handler per channel, so one instance per process.
  static final instance = MethodChannelAppGuard._(
    const MethodChannel(channelName),
  );

  final MethodChannel _channel;
  final _events = StreamController<AppGuardEvent>.broadcast();

  @override
  bool get supported => Platform.isWindows || Platform.isMacOS;

  @override
  Stream<AppGuardEvent> get events => _events.stream;

  Future<Object?> _receive(MethodCall call) async {
    final args = call.arguments is Map
        ? Map<Object?, Object?>.from(call.arguments as Map)
        : const <Object?, Object?>{};
    int number(String key) => (args[key] as num?)?.toInt() ?? 0;
    String text(String key) => args[key] as String? ?? '';
    switch (call.method) {
      case 'held':
        _events.add(
          AppGuardHeld(
            holdId: number('holdId'),
            ruleId: text('ruleId'),
            pid: number('pid'),
            name: text('name'),
            path: text('path'),
            relock: text('reason') == 'relock',
          ),
        );
      case 'session':
        _events.add(AppGuardSession(locked: args['locked'] == true));
      case 'holdEnded':
        _events.add(
          AppGuardHoldEnded(holdId: number('holdId'), reason: text('reason')),
        );
      case 'relocked':
        _events.add(AppGuardRelocked(ruleId: text('ruleId')));
      case 'unprotected':
        _events.add(
          AppGuardUnprotected(
            ruleId: text('ruleId'),
            pid: number('pid'),
            path: text('path'),
            reason: text('reason'),
          ),
        );
      default:
        throw MissingPluginException(call.method);
    }
    return null;
  }

  @override
  Future<void> configure({
    required bool enabled,
    required List<AppGuardRule> rules,
    Set<String> trustRules = const {},
    List<AppGuardProcess> trustProcesses = const [],
    bool ignoreOwnTree = true,
  }) => _channel.invokeMethod<void>('configure', {
    'enabled': enabled,
    'rules': [for (final rule in rules) rule.toWire()],
    'trustRules': trustRules.toList(),
    'trustProcesses': [for (final p in trustProcesses) p.toWire()],
    'ignoreOwnTree': ignoreOwnTree,
  });

  @override
  Future<bool> release(int holdId) async =>
      await _channel.invokeMethod<bool>('release', {'holdId': holdId}) ?? false;

  @override
  Future<bool> kill(int holdId) async =>
      await _channel.invokeMethod<bool>('kill', {'holdId': holdId}) ?? false;

  @override
  Future<int> relock(Set<String> ruleIds) async =>
      await _channel.invokeMethod<int>('relock', {
        'ruleIds': ruleIds.toList(),
      }) ??
      0;

  @override
  Future<AppGuardStatus> status() async {
    final raw = await _channel.invokeMapMethod<Object?, Object?>('status');
    if (raw == null) return const AppGuardStatus.idle();
    final holds = <AppGuardHoldStatus>[];
    for (final entry in raw['holds'] as List? ?? const []) {
      if (entry is! Map) continue;
      holds.add(
        AppGuardHoldStatus(
          holdId: (entry['holdId'] as num?)?.toInt() ?? 0,
          ruleId: entry['ruleId'] as String? ?? '',
          pids: [
            for (final pid in entry['pids'] as List? ?? const [])
              if (pid is int) pid,
          ],
          suspended: entry['suspended'] == true,
        ),
      );
    }
    return AppGuardStatus(
      running: raw['running'] == true,
      holds: holds,
      unlockedRules: {
        for (final id in raw['unlocked'] as List? ?? const [])
          if (id is String) id,
      },
      allowed: [
        for (final entry in raw['allowed'] as List? ?? const [])
          ?AppGuardProcess.fromWire(entry),
      ],
    );
  }

  Future<List<AppDescriptor>> _apps(String method) async {
    final raw = await _channel.invokeListMethod<Object?>(method) ?? const [];
    return [for (final entry in raw) ?AppDescriptor.fromWire(entry)];
  }

  @override
  Future<List<AppDescriptor>> installedApps() => _apps('installedApps');

  @override
  Future<List<AppDescriptor>> runningApps() => _apps('runningApps');

  @override
  Future<AppDescriptor?> describe(String path) async => AppDescriptor.fromWire(
    await _channel.invokeMethod<Object?>('describe', {'path': path}),
  );
}
