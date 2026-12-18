part of 'host.dart';

extension _GitOperations on ArfHost {
  Future<ArfData> _git(String owner, Map<String, Object?> data) async {
    final inspect = data['action'] == 'gitInspect';
    final review = _gitReviews[data['previewId']];
    if (!inspect && (review == null || review['owner'] != owner)) {
      throw StateError('Bản xem Git không hợp lệ hoặc đã dùng. Tải lại Git.');
    }
    final app = _app(
      inspect ? data['appId'] as String : review!['appId'] as String,
    );
    if (!enabled || !settings().gitApps.contains(app.id)) {
      throw StateError('Bật Quản lý Git cho ứng dụng này trên Mac.');
    }
    if (_busy ||
        runner.isBusy ||
        _jobs.any((j) => j['appId'] == app.id && j['status'] == 'queued')) {
      throw StateError('Mac đang chạy hoặc chờ build. Thử lại sau.');
    }
    final operation = data['operation'];
    if (!inspect) {
      final files = (data['files'] as List).cast<int>();
      if (data['confirmGit'] != true ||
          !const [
            'commit',
            'push',
            'pr',
            'prSwitch',
            'switch',
            'merge',
          ].contains(operation) ||
          files.toSet().length != files.length ||
          files.any((i) => !(review!['allowed'] as Set<int>).contains(i))) {
        throw StateError('Xác nhận Git hoặc file đã chọn không hợp lệ.');
      }
      _gitReviews.removeWhere((_, v) => v['appId'] == app.id);
      _previews.removeWhere((_, v) => v['appId'] == app.id);
    }
    _busy = true;
    var started = false;
    var success = false;
    try {
      if (!inspect) {
        runner.beginWorkflow(totalSteps: 1, label: 'AMC Remote · Git');
        started = true;
        runner.beginWorkflowStep('${app.name} · $operation');
      }
      final result = await execute({
        'action': data['action'],
        ...app.local,
        'platform': app.platform,
        if (!inspect) ...{
          'fingerprint': review!['fingerprint'],
          'operation': operation,
          'confirmGit': true,
          'files': data['files'],
          'stash': data['stash'] == true,
        },
      }).single;
      if (!inspect) {
        success = result['error'] == null;
        final steps =
            (result['steps'] as List?)?.whereType<String>().toList() ??
            <String>[];
        runner.appendSystemLog(
          [
            'Git · ${app.name}',
            ...steps,
            if (!success) result['error'],
          ].join(' · '),
        );
        return {
          'steps': steps,
          if (result['prUrl'] != null) 'prUrl': result['prUrl'],
          if (!success) 'error': result['error'],
        };
      }
      if (!enabled || !settings().gitApps.contains(app.id)) {
        throw StateError('Quyền Git đã tắt.');
      }
      if (result['error'] != null) throw StateError(result['error']);
      final state = result['git'] as ArfData;
      final files = (state['files'] as List).cast<ArfData>();
      final id = _uuid.v4();
      _gitReviews[id] = {
        'owner': owner,
        'appId': app.id,
        'fingerprint': state['fingerprint'],
        'time': DateTime.now(),
        'allowed': {
          for (var i = 0; i < files.length; i++)
            if (files[i]['selectable'] == true) i,
        },
      };
      return {
        'previewId': id,
        for (final k in [
          'branch',
          'head',
          'mainHead',
          'mainIssue',
          'remoteHead',
          'ahead',
          'behind',
          'canPr',
          'files',
        ])
          k: state[k],
      };
    } finally {
      _busy = false;
      if (started) runner.finishWorkflow(success: success);
    }
  }
}
