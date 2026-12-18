part of 'mobile.dart';

class _StoreReviewView extends StatefulWidget {
  const _StoreReviewView({
    required this.app,
    required this.send,
    required this.initialPlatform,
    this.initialVersion,
  });

  final ArfData app;
  final ArfSend send;
  final String initialPlatform;
  final String? initialVersion;

  @override
  State<_StoreReviewView> createState() => _StoreReviewViewState();
}

class _StoreReviewViewState extends State<_StoreReviewView> {
  late String platform = widget.initialPlatform;
  late final _version = TextEditingController(
    text: widget.initialVersion ?? '',
  );
  ArfData? store;
  String? error;
  String? message;
  bool loading = false;
  bool submitting = false;

  bool get ios => platform == 'ios';
  bool get busy => loading || submitting;

  @override
  void initState() {
    super.initState();
    unawaited(refresh());
  }

  @override
  void dispose() {
    _version.dispose();
    super.dispose();
  }

  Future<void> refresh({bool clearMessage = true}) async {
    if (busy) return;
    final version = _version.text.trim();
    if (ios &&
        version.isNotEmpty &&
        !RegExp(r'^\d{1,9}(\.\d{1,9}){0,2}$').hasMatch(version)) {
      setState(() {
        store = null;
        error = 'Nhập phiên bản App Store, ví dụ 1.2.3.';
      });
      return;
    }
    setState(() {
      loading = true;
      error = null;
      store = null;
      if (clearMessage) message = null;
    });
    try {
      final result = await widget.send({
        'action': 'storeStatus',
        'appId': widget.app['id'],
        'platform': platform,
        if (ios && version.isNotEmpty) 'version': version,
      });
      if (mounted) setState(() => store = result);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> submit(ArfData build) async {
    if (busy) return;
    final buildLabel = "${build['version']}+${build['number']}";
    if (!await _confirm(
      context,
      'Gửi Apple duyệt?',
      "${widget.app['name']} · $buildLabel\n\n"
          'ARF dùng build đã upload. Bản được duyệt sẽ chờ phát hành thủ công.',
      'Gửi Apple duyệt',
    )) {
      return;
    }
    if (!mounted || busy || !await _verifyProduction() || !mounted || busy) {
      return;
    }
    setState(() {
      submitting = true;
      error = null;
      message = null;
    });
    try {
      final value = await widget.send({
        'action': 'appleSubmit',
        'reviewId': build['reviewId'],
        'confirmProduction': true,
      });
      if (mounted) {
        setState(() => message = '$buildLabel · ${appleState(value['state'])}');
      }
    } catch (e) {
      if (mounted) setState(() => message = e.toString());
    } finally {
      if (mounted) {
        setState(() => submitting = false);
        await refresh(clearMessage: false);
      }
    }
  }

  List<ArfData> rows(String key) =>
      ((store?[key] as List?) ?? []).cast<ArfData>();

  String appleState(Object? state) => switch (state) {
    'VALID' => 'Đã xử lý',
    'PROCESSING' => 'Đang xử lý build',
    'FAILED' || 'INVALID' || 'INVALID_BINARY' => 'Build lỗi',
    'PREPARE_FOR_SUBMISSION' => 'Đang chuẩn bị',
    'READY_FOR_REVIEW' => 'Sẵn sàng gửi duyệt',
    'WAITING_FOR_REVIEW' => 'Chờ Apple duyệt',
    'IN_REVIEW' => 'Apple đang duyệt',
    'ACCEPTED' => 'Đã duyệt',
    'PENDING_DEVELOPER_RELEASE' => 'Đã duyệt · chờ phát hành',
    'PENDING_APPLE_RELEASE' ||
    'PROCESSING_FOR_DISTRIBUTION' ||
    'PROCESSING_FOR_APP_STORE' => 'Đang phát hành',
    'READY_FOR_DISTRIBUTION' || 'READY_FOR_SALE' => 'Đã phát hành',
    'REJECTED' ||
    'METADATA_REJECTED' ||
    'DEVELOPER_REJECTED' ||
    'UNRESOLVED_ISSUES' => 'Cần xử lý hồ sơ duyệt',
    'WAITING_FOR_EXPORT_COMPLIANCE' => 'Chờ khai báo Export Compliance',
    'REPLACED_WITH_NEW_VERSION' => 'Đã thay bằng bản mới',
    null => 'Chưa có trạng thái',
    _ => state.toString(),
  };

  String playState(Object? state) =>
      switch (state?.toString().replaceFirst('RELEASE_LIFECYCLE_STATE_', '')) {
        'DRAFT' => 'Bản nháp',
        'NOT_SENT_FOR_REVIEW' => 'Chưa gửi duyệt',
        'IN_REVIEW' => 'Google đang duyệt',
        'APPROVED_NOT_PUBLISHED' => 'Đã duyệt · chờ phát hành',
        'NOT_APPROVED' => 'Bị từ chối',
        'PUBLISHED' => 'Google ghi nhận đã phát hành trên track',
        null || 'UNSPECIFIED' => 'Chưa có trạng thái',
        _ => state.toString(),
      };

  String trackName(String track) => switch (track) {
    'production' => 'Production',
    'internal' => 'Internal',
    'beta' => 'Beta',
    'alpha' => 'Alpha',
    _ => track,
  };

  Widget playTrack(ArfData track) {
    final releases = (track['releases'] as List? ?? []).cast<ArfData>();
    final id = track['track'] as String;
    return Card(
      child: ExpansionTile(
        key: PageStorageKey(id),
        title: Text(trackName(id)),
        initiallyExpanded: id == 'production' || releases.isNotEmpty,
        subtitle: Text(
          track['unavailable'] == true
              ? 'Không đọc được track này'
              : releases.isEmpty
              ? 'Chưa có bản trả về'
              : '${releases.length} bản',
        ),
        children: [
          for (final release in releases)
            ListTile(
              title: Text(
                (release['name'] as String?)?.trim().isNotEmpty == true
                    ? release['name']
                    : 'Bản release',
              ),
              subtitle: Text(
                [
                  playState(release['state']),
                  if ((release['codes'] as List? ?? []).isNotEmpty)
                    'Version code ${(release['codes'] as List).join(', ')}',
                ].join('\n'),
              ),
            ),
        ],
      ),
    );
  }

  Widget appleBuild(ArfData build) => Card(
    child: ListTile(
      title: Text("${build['version']}+${build['number']}"),
      subtitle: Text(
        [
          build['expired'] == true
              ? 'Build đã hết hạn'
              : appleState(build['state']),
          if (build['uploadedAt'] != null) _time(build['uploadedAt']),
          if (build['issue'] != null &&
              build['state'] == 'VALID' &&
              build['expired'] != true)
            build['issue'],
        ].join('\n'),
      ),
      trailing: build['reviewId'] == null
          ? null
          : TextButton(
              onPressed: busy ? null : () => submit(build),
              child: const Text('Gửi Apple duyệt'),
            ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !submitting,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.app['name']),
          actions: [
            IconButton(
              tooltip: 'Tải lại trạng thái',
              icon: const Icon(Icons.refresh),
              onPressed: busy ? null : refresh,
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 30),
            children: [
              if (widget.app['platform'] == 'both')
                Wrap(
                  spacing: 8,
                  children: [
                    for (final entry in const {
                      'android': 'CH Play',
                      'ios': 'App Store',
                    }.entries)
                      ChoiceChip(
                        label: Text(entry.value),
                        selected: platform == entry.key,
                        onSelected: busy
                            ? null
                            : (_) {
                                if (platform != entry.key) {
                                  setState(() => platform = entry.key);
                                  unawaited(refresh());
                                }
                              },
                      ),
                  ],
                )
              else
                Text(
                  ios ? 'App Store' : 'CH Play',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              if (ios)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: TextField(
                    controller: _version,
                    enabled: !busy,
                    textInputAction: TextInputAction.search,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onSubmitted: (_) => refresh(),
                    decoration: InputDecoration(
                      labelText: 'Tìm phiên bản App Store',
                      hintText: 'Để trống để xem bản gần đây',
                      suffixIcon: IconButton(
                        tooltip: 'Tìm phiên bản',
                        icon: const Icon(Icons.search),
                        onPressed: busy ? null : refresh,
                      ),
                    ),
                  ),
                ),
              if (busy) const LinearProgressIndicator(),
              if (submitting) const Text('Mac đang gửi Apple duyệt…'),
              if (message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    message!,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(error!, style: TextStyle(color: colors.error)),
                ),
              if (store != null && !ios)
                for (final track in rows('tracks')) playTrack(track),
              if (store != null && ios) ...[
                Text(
                  'Phiên bản App Store',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (rows('versions').isEmpty)
                  const Text('Chưa có phiên bản trên App Store Connect.'),
                for (final version in rows('versions'))
                  ListTile(
                    title: Text("${version['version']}"),
                    subtitle: Text(appleState(version['state'])),
                    trailing: version['buildNumber'] == null
                        ? null
                        : Text("Build ${version['buildNumber']}"),
                  ),
                const SizedBox(height: 12),
                Text(
                  'Build đã upload',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (store!['canSubmit'] != true)
                  const Text(
                    'Bật quyền Production cho app trên Mac để gửi duyệt.',
                  ),
                if (rows('builds').isEmpty)
                  const Text('Chưa tìm thấy build iOS.'),
                for (final build in rows('builds')) appleBuild(build),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
