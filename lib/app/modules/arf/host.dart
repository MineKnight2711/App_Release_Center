import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../models/remote_control.dart';
import '../../services/release_runner_service.dart';
import 'catalog.dart';

part 'git_host.dart';
part 'progress_push.dart';
part 'store_host.dart';
part 'local_logs.dart';

typedef ArfExecutor = Stream<ArfData> Function(ArfData input);

class _ArfProcessFailure extends StateError {
  _ArfProcessFailure(int code, this.diagnostics)
    : super('ARF dừng với mã $code. Kiểm tra log trên Mac.');

  final String diagnostics;
}

/// The login shell supplies the same PATH, Ruby, Java and Android environment
/// as Terminal. The command is fixed. Project data travels on stdin.
Stream<ArfData> invokeArf(ArfData input) async* {
  final process = await Process.start('/bin/zsh', [
    '-lic',
    'exec /opt/homebrew/bin/arf remote',
  ]);
  final diagnostics = <String>[];
  void remember(String line) {
    if (line.trim().isEmpty) return;
    diagnostics.add(line.length > 2000 ? line.substring(0, 2000) : line);
    if (diagnostics.length > 40) diagnostics.removeAt(0);
  }

  final errors = process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .forEach(remember);
  try {
    process.stdin.write(jsonEncode({'v': 1, ...input}));
    await process.stdin.close();
    final lines = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (!line.startsWith('{"v":1,')) {
        remember(line);
        continue;
      }
      final event = jsonDecode(line) as ArfData;
      if (event['v'] == 1) yield event;
    }
    final code = await process.exitCode;
    await errors;
    if (code != 0) {
      throw _ArfProcessFailure(code, diagnostics.join('\n'));
    }
  } on Object {
    process.kill();
    rethrow;
  }
}

class ArfHost {
  ArfHost({
    required this.catalog,
    required this.settings,
    required this.runner,
    this.execute = invokeArf,
    this.storage,
    this.pushProgress,
  });

  final List<ArfApp> Function() catalog;
  final RemoteControlSettings Function() settings;
  final ReleaseRunnerService runner;
  final ArfExecutor execute;
  final File? storage;
  final Future<void> Function(ArfData)? pushProgress;
  final _progressTimers = <(String, String), Timer>{};
  final _sentProgress = <(String, String), String>{};
  final _previews = <String, ArfData>{};
  final _gitReviews = <String, ArfData>{};
  final _storeReviews = <String, ArfData>{};
  final _jobs = <ArfData>[];
  final _uuid = const Uuid();
  File? _file;
  Future<void>? _loading;
  Future<Directory?>? _runsDirectory;
  Timer? _timer;
  bool _busy = false;
  bool get enabled => settings().allowArf && settings().enabled;

  Future<void> doctor() async {
    final result = await execute({
      'action': 'doctor',
    }).single.timeout(const Duration(seconds: 30));
    _rememberRunsDirectory(result);
    final missing = result['missing'] as List;
    if (missing.isNotEmpty) {
      throw StateError('Cần cấu hình ${missing.join(', ')} trên Mac.');
    }
  }

  Future<void> _load() async {
    final file =
        storage ??
        File(
          p.join(
            (await getApplicationSupportDirectory()).path,
            'arf',
            'jobs.json',
          ),
        );
    file.parent.createSync(recursive: true);
    if (file.existsSync()) {
      final saved = (jsonDecode(file.readAsStringSync()) as List)
          .cast<ArfData>();
      _jobs.addAll(saved);
      for (final job in saved) {
        if (job['status'] == 'running') {
          job['status'] = 'failed';
          job['error'] =
              'AMC đã bị ngắt. Thử lại để đối chiếu các bước đã chạy.';
          _notifyProgress(job);
        }
      }
    }
    _file = file;
  }

  Future<void> start() async {
    await (_loading ??= _load());
    _timer ??= Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(drain()),
    );
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _previews.clear();
    _gitReviews.clear();
    _storeReviews.clear();
    for (final timer in _progressTimers.values) {
      timer.cancel();
    }
    _progressTimers.clear();
  }

  void _save() {
    final file = _file!;
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(_jobs), flush: true);
    tmp.renameSync(file.path);
  }

  ArfApp _app(String id) {
    final app = catalog().where((a) => a.id == id).firstOrNull;
    if (app == null) {
      throw StateError('Cấu hình ứng dụng đã thay đổi. Tải lại danh sách.');
    }
    return app;
  }

  void _checkPolicy(ArfData job, bool confirmed) {
    final app = _app(job['appId']);
    if (!app.supports(job['platform'])) {
      throw StateError('Nền tảng chưa cấu hình.');
    }
    if (job['mode'] == 'production' &&
        (!confirmed || !settings().productionApps.contains(app.id))) {
      throw StateError(
        'Cần bật Production trên Mac và xác nhận trên điện thoại.',
      );
    }
  }

  Future<ArfData> handle(String owner, Map<String, Object?> data) async {
    if (!enabled || owner.isEmpty) {
      throw StateError('Bật AMC Remote trên máy Mac đã ghép.');
    }
    await (_loading ??= _load());
    final now = DateTime.now().toUtc();
    _previews.removeWhere(
      (_, item) =>
          now.difference(DateTime.parse(item['checkedAt'])).inMinutes >= 15,
    );
    _gitReviews.removeWhere(
      (_, v) => now.difference(v['time']).inMinutes >= 10,
    );
    _storeReviews.removeWhere(
      (_, review) =>
          now.difference(review['checkedAt'] as DateTime) >=
          const Duration(minutes: 10),
    );
    final mine = _jobs.where((j) => j['owner'] == owner);
    switch (data['action']) {
      case 'storeStatus':
        return _storeStatus(owner, data);
      case 'appleSubmit':
        return _submitAppleReview(owner, data);
      case 'gitInspect':
      case 'gitApply':
        return _git(owner, data);
      case 'catalog':
        final cards = <ArfData>[];
        var budget = 200000;
        for (final app in catalog()) {
          final card = await app.card(settings());
          final size = (card['icon'] as String?)?.length ?? 0;
          if (size > budget) {
            card.remove('icon');
          } else {
            budget -= size;
          }
          cards.add(card);
        }
        return {'apps': cards};
      case 'preview':
        final app = _app(data['appId'] as String);
        final platform = data['platform'] as String;
        if (!app.supports(platform)) {
          throw StateError('Nền tảng chưa được cấu hình.');
        }
        final result = await execute({
          'action': 'preview',
          ...app.local,
          'platform': platform,
        }).single;
        if (!enabled) throw StateError('AMC Remote đã tắt.');
        if (result['error'] != null) throw StateError(result['error']);
        final preview = result['preview'] as ArfData;
        final id = _uuid.v4();
        _previews[id] = {
          ...preview,
          ...app.local,
          'id': id,
          'name': await app.title(),
          'appId': app.id,
          'owner': owner,
          'platform': platform,
        };
        return {
          'id': id,
          for (final key in [
            'local',
            'next',
            'play',
            'live',
            'flight',
            'groups',
            'checkedAt',
            'branch',
            'head',
            'remoteHead',
            'dirty',
            'pull',
            'push',
            'problems',
            'testIssue',
            'canUploadOnly',
          ])
            key: preview[key],
        };
      case 'history':
        final rows = mine.toList().reversed;
        return {'jobs': rows.take(100).map(_publicJob).toList()};
      case 'enqueue':
        final batch = data['batchId'];
        if (mine.any((j) => j['batchId'] == batch)) return {'batchId': batch};
        final ids = (data['previews'] as List).cast<String>();
        if (batch is! String ||
            batch.isEmpty ||
            ids.isEmpty ||
            ids.length > 32 ||
            ![1, 2].contains(data['parallel']) ||
            !['build', 'test', 'production'].contains(data['mode'])) {
          throw StateError('Lô release không hợp lệ.');
        }
        final uploadOnly = (data['uploadOnly'] as List? ?? [])
            .cast<String>()
            .toSet();
        if (uploadOnly.isNotEmpty &&
            (data['mode'] != 'test' || !ids.toSet().containsAll(uploadOnly))) {
          throw StateError('Lựa chọn TestFlight không hợp lệ.');
        }
        final incoming = <ArfData>[];
        for (final id in ids) {
          final item = _previews[id];
          if (item == null ||
              item['owner'] != owner ||
              incoming.any((j) => j['appId'] == item['appId'])) {
            throw StateError('Cần kiểm tra lại phiên bản trước khi chạy.');
          }
          if (data['mode'] != 'build' &&
              (item['problems'] as List).isNotEmpty) {
            throw StateError((item['problems'] as List).join(' '));
          }
          if (uploadOnly.contains(id) &&
              (item['platform'] == 'android' ||
                  item['canUploadOnly'] != true)) {
            throw StateError('Ứng dụng chưa chọn iOS.');
          }
          if (data['mode'] == 'test' &&
              !uploadOnly.contains(id) &&
              item['testIssue'] != null) {
            throw StateError(item['testIssue']);
          }
          final job = <String, dynamic>{
            ...item,
            'batchId': batch,
            'mode': data['mode'],
            if (uploadOnly.contains(id)) 'uploadOnly': true,
            'parallel': data['parallel'],
            'version': data['mode'] == 'build' ? item['local'] : item['next'],
            'status': 'queued',
            'attempt': _uuid.v4(),
            'createdAt': now.toIso8601String(),
          };
          _checkPolicy(job, data['confirmProduction'] == true);
          incoming.add(job);
        }
        _jobs.addAll(incoming);
        try {
          _save();
        } catch (_) {
          _jobs.removeRange(_jobs.length - incoming.length, _jobs.length);
          rethrow;
        }
        for (final id in ids) {
          _previews.remove(id);
        }
        _notifyProgress(incoming.first);
        return {'batchId': batch};
      case 'cancel':
      case 'retry':
        final job = mine.where((j) => j['id'] == data['jobId']).firstOrNull;
        if (job == null || job['attempt'] != data['attempt']) {
          throw StateError('Tải lại lịch sử.');
        }
        final retry = data['action'] == 'retry';
        if (job['status'] != (retry ? 'failed' : 'queued')) {
          throw StateError('Trạng thái đã thay đổi.');
        }
        if (retry) _checkPolicy(job, data['confirmProduction'] == true);
        final original = {...job};
        job['status'] = retry ? 'queued' : 'canceled';
        job['attempt'] = _uuid.v4();
        job.remove('error');
        if (retry) {
          job.remove('step');
          job.remove('localDiagnostic');
        }
        try {
          _save();
        } catch (_) {
          job
            ..clear()
            ..addAll(original);
          rethrow;
        }
        _notifyProgress(job);
        return _publicJob(job);
      default:
        throw StateError('Lệnh AMC Remote không hợp lệ.');
    }
  }

  ArfData _publicJob(ArfData job) => {
    for (final key in [
      'id',
      'attempt',
      'batchId',
      'appId',
      'name',
      'platform',
      'mode',
      'uploadOnly',
      'version',
      'createdAt',
      'status',
      'step',
      'android',
      'ios',
      'error',
      'git',
      'log',
      'artifacts',
      'sha',
      'branch',
    ])
      if (job[key] != null) key: job[key],
  };

  List<ArfData> _next() {
    final waiting = _jobs.where((j) => j['status'] == 'queued');
    final first = waiting.firstOrNull;
    if (first == null) return [];
    final group = [first];
    if (first['parallel'] == 2) {
      final keys = (first['locks'] as List).toSet();
      for (final job in waiting.skip(1)) {
        if (job['batchId'] == first['batchId'] &&
            !(job['locks'] as List).any(keys.contains)) {
          group.add(job);
          break;
        }
      }
    }
    return group;
  }

  Future<void> drain() async {
    if (!enabled || _busy || runner.isBusy) return;
    _busy = true;
    try {
      await (_loading ??= _load());
      if (!enabled || runner.isBusy) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final pending = _jobs
          .where(
            (j) =>
                ['processing', 'review'].contains(j['status']) &&
                (j['nextCheck'] as int? ?? 0) <= now,
          )
          .firstOrNull;
      final group = pending == null ? _next() : [pending];
      if (group.isEmpty) return;
      final previous = <String, String>{};
      final affected = group.toList();
      group.removeWhere((job) {
        try {
          _checkPolicy(job, true);
          previous[job['id']] = job['status'];
          job['status'] = 'running';
          return false;
        } catch (e) {
          job['status'] = 'failed';
          job['error'] = e.toString();
          return true;
        }
      });
      try {
        _save();
      } catch (_) {
        for (final job in group) {
          job['status'] = previous[job['id']];
        }
        rethrow;
      }
      if (pending == null) {
        for (final job in affected) {
          _notifyProgress(job);
        }
      }
      if (group.isEmpty) {
        if (pending != null) _notifyProgress(pending);
        return;
      }
      runner.beginWorkflow(totalSteps: 1, label: 'AMC Remote');
      runner.beginWorkflowStep(group.map((j) => j['name']).join(' · '));
      try {
        final stream = execute({
          'action': pending == null ? 'run' : 'observe',
          'jobs': group,
        });
        await for (final event in stream) {
          if (event['busy'] == true) {
            for (final job in group) {
              job['status'] = previous[job['id']];
            }
            break;
          }
          final job = group.singleWhere((j) => j['id'] == event['id']);
          final oldStep = job['step'];
          final oldStatus = job['status'];
          job.addAll(_publicJob(event));
          if (job['step'] != oldStep ||
              (job['status'] != oldStatus && job['status'] == 'failed')) {
            _appendJobSummary(job);
          }
          if (job['status'] == 'processing' || job['status'] == 'review') {
            job['nextCheck'] = DateTime.now()
                .add(Duration(minutes: job['status'] == 'review' ? 15 : 1))
                .millisecondsSinceEpoch;
          }
          _save();
          if (pending == null || job['status'] != 'running') {
            _notifyProgress(job);
          }
        }
      } on _ArfProcessFailure catch (error) {
        for (final job in group.where((j) => j['status'] == 'running')) {
          job['status'] = 'failed';
          job['error'] = error.message;
          job['localDiagnostic'] = error.diagnostics;
          _appendJobSummary(job);
        }
      } finally {
        for (final job in group.where((j) => j['status'] == 'running')) {
          job['status'] = 'failed';
          job['error'] =
              'ARF bị gián đoạn. Thử lại để kiểm tra kết quả trên store.';
          _appendJobSummary(job);
        }
        runner.finishWorkflow(
          success: group.every((j) => j['status'] != 'failed'),
        );
        _save();
        for (final job in group) {
          _notifyProgress(job);
        }
      }
    } catch (e) {
      runner.appendSystemLog('AMC Remote gặp lỗi: $e');
    } finally {
      _busy = false;
    }
  }
}
