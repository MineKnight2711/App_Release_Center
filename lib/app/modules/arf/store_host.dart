part of 'host.dart';

extension _StoreReviewHost on ArfHost {
  Future<ArfData> _storeStatus(String owner, Map<String, Object?> data) async {
    final app = _app(data['appId'] as String);
    final platform = data['platform'];
    if (!const ['android', 'ios'].contains(platform) ||
        !app.supports(platform as String)) {
      throw StateError('Nền tảng chưa cấu hình.');
    }
    final result = await execute({
      'action': 'storeStatus',
      ...app.local,
      'platform': platform,
      if (data['version'] != null) 'version': data['version'],
    }).single;
    if (!enabled) throw StateError('AMC Remote đã tắt.');
    if (result['error'] != null) throw StateError(result['error']);
    final store = result['store'] as ArfData;
    if (platform == 'android') return store;
    final now = DateTime.now().toUtc();
    final canSubmit = settings().productionApps.contains(app.id);
    final builds = <ArfData>[];
    for (final row in (store['builds'] as List).cast<ArfData>()) {
      final build = {...row};
      final buildId = build.remove('id');
      if (canSubmit && build['issue'] == null && buildId is String) {
        final key = _uuid.v4();
        _storeReviews[key] = {
          'owner': owner,
          'appId': app.id,
          'buildId': buildId,
          'number': build['number'],
          'version': build['version'],
          'checkedAt': now,
        };
        build['reviewId'] = key;
      }
      builds.add(build);
    }
    return {...store, 'builds': builds, 'canSubmit': canSubmit};
  }

  Future<ArfData> _submitAppleReview(
    String owner,
    Map<String, Object?> data,
  ) async {
    final review = _storeReviews[data['reviewId']];
    if (review == null || review['owner'] != owner) {
      throw StateError(
        'Lựa chọn build đã hết hạn. Tải lại trạng thái App Store.',
      );
    }
    final app = _app(review['appId'] as String);
    if (!app.supports('ios') ||
        !settings().productionApps.contains(app.id) ||
        data['confirmProduction'] != true) {
      throw StateError('Cần quyền Production trên Mac và xác nhận gửi duyệt.');
    }
    if (_busy ||
        runner.isBusy ||
        _jobs.any(
          (j) =>
              j['appId'] == app.id &&
              j['status'] == 'queued' &&
              (j['mode'] == 'production' || j['platform'] != 'android'),
        )) {
      throw StateError('Mac đang xử lý release. Thử lại khi rảnh.');
    }
    _storeReviews.removeWhere((_, other) => other['appId'] == app.id);
    _busy = true;
    var success = false;
    try {
      runner.beginWorkflow(totalSteps: 1, label: 'AMC Remote · App Store');
      runner.beginWorkflowStep('Gửi Apple duyệt · ${app.name}');
      final response = await execute({
        ...app.local,
        'action': 'appleSubmit',
        'platform': 'ios',
        for (final key in ['version', 'number', 'buildId']) key: review[key],
      }).single;
      if (response['error'] != null) throw StateError(response['error']);
      final result = response['store'] as ArfData;
      success = true;
      runner.appendSystemLog(
        "Đã gửi Apple duyệt · ${app.name} · ${result['version']}+${result['number']}",
      );
      return result;
    } finally {
      runner.finishWorkflow(success: success);
      _busy = false;
    }
  }
}
