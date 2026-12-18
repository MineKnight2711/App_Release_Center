part of 'host.dart';

extension _ProgressNotification on ArfHost {
  void _notifyProgress(ArfData job) {
    if (pushProgress == null) return;
    final key = (job['owner'] as String, job['batchId'] as String);
    _progressTimers.putIfAbsent(
      key,
      () => Timer(
        const Duration(seconds: 2),
        () => unawaited(_sendProgress(key)),
      ),
    );
  }

  Future<void> _sendProgress((String, String) key, {bool retry = true}) async {
    _progressTimers.remove(key);
    final jobs = _jobs
        .where((j) => j['owner'] == key.$1 && j['batchId'] == key.$2)
        .toList();
    const terminal = {'done', 'failed', 'canceled'};
    final total = jobs.length;
    final finished = jobs.where((j) => terminal.contains(j['status'])).length;
    final successCount = jobs.where((j) => j['status'] == 'done').length;
    final failures = jobs.where((j) => j['status'] == 'failed').length;
    final canceled = finished - successCount - failures;
    final running = jobs.where((j) => j['status'] == 'running').toList();
    final queued = jobs.where((j) => j['status'] == 'queued').length;
    final review = jobs.where((j) => j['status'] == 'review').length;
    final status = finished == total
        ? (failures > 0
              ? 'failed'
              : successCount > 0
              ? 'done'
              : 'canceled')
        : (running.isNotEmpty
              ? 'running'
              : queued > 0
              ? 'queued'
              : 'waiting');
    final detail = switch (status) {
      'running' =>
        running
            .map(
              (j) => [
                if (total > 1) j['name'],
                j['step'] ?? 'Đang chạy trên Mac',
              ].join(' · '),
            )
            .join(' / '),
      'queued' => 'Đang chờ Mac',
      'waiting' => review > 0 ? 'Đang chờ Apple duyệt' : 'Apple đang xử lý',
      _ => [
        if (successCount > 0) '$successCount thành công',
        if (failures > 0) '$failures lỗi',
        if (canceled > 0) '$canceled đã hủy',
      ].join(' · '),
    };
    final payload = {
      'deviceId': key.$1,
      'desktopId': settings().desktopId,
      'batchId': key.$2,
      'status': status,
      'total': total,
      'finished': finished,
      'title': total == 1
          ? "${jobs.first['name']} · ${jobs.first['version']}"
          : 'AMC Remote · $total ứng dụng',
      'detail': detail,
    };
    final signature = jsonEncode(payload);
    if (_sentProgress[key] == signature) return;
    _sentProgress[key] = signature;
    if (_sentProgress.length > 256) {
      _sentProgress.remove(_sentProgress.keys.first);
    }
    try {
      await pushProgress!({
        ...payload,
        'revision': DateTime.now().microsecondsSinceEpoch,
      });
    } catch (_) {
      // An offline relay must not block release. Retry the latest snapshot
      // once without replaying the individual events from the build.
      if (_sentProgress[key] == signature) {
        _sentProgress.remove(key);
        if (retry) {
          _progressTimers.putIfAbsent(
            key,
            () => Timer(
              const Duration(seconds: 10),
              () => unawaited(_sendProgress(key, retry: false)),
            ),
          );
        }
      }
    }
  }
}
