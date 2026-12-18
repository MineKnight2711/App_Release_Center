part of 'mobile.dart';

class _GitView extends StatefulWidget {
  const _GitView({
    required this.app,
    required this.send,
    required this.onApply,
  });
  final ArfData app;
  final ArfSend send;
  final VoidCallback onApply;

  @override
  State<_GitView> createState() => _GitViewState();
}

class _GitViewState extends State<_GitView> {
  ArfData? state;
  bool loading = false, applying = false, stash = false, switchAfterPr = false;
  final selected = <int>{};
  String? error, prUrl;
  List<String> steps = [];
  List<ArfData> get files => (state!['files'] as List).cast<ArfData>();
  String get branch => state!['branch'];
  bool get commit => selected.isNotEmpty;
  int get left => files.length - selected.length;
  bool get canSwitch => state!['mainIssue'] == null && (left == 0 || stash);

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      state = null;
      selected.clear();
      stash = false;
      switchAfterPr = false;
      error = null;
      steps = [];
      prUrl = null;
    });
    try {
      final info = await widget.send({
        'action': 'gitInspect',
        'appId': widget.app['id'],
      });
      if (mounted) setState(() => state = info);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = widget.app['gitEnabled'] == false
              ? 'Trên Mac, vào Điều khiển từ xa → Icon và quyền Git, Production. Bật Quản lý Git cho ứng dụng này rồi tải lại.'
              : e.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> apply(String op, String title) async {
    final change = ['switch', 'prSwitch', 'merge'].contains(op);
    final push = ['push', 'pr', 'prSwitch'].contains(op);
    final reviewed = state!;
    final plan = [
      "${widget.app['name']} · $branch · ${short(reviewed['head'])}",
      if (commit) ...[
        'Tự commit ${selected.length} file trên $branch',
        for (final i in selected)
          "• ${files[i]['status']}  ${files[i]['file']}",
      ],
      if (push) 'Push các commit của $branch lên origin.',
      if (op == 'pr' || op == 'prSwitch')
        'Tạo PR nháp vào main hoặc dùng PR đang mở.',
      if (op == 'merge')
        'Gộp toàn bộ commit từ $branch vào main và push thẳng lên origin/main.',
      if (change && left > 0)
        'Cất $left file còn lại vào git stash trên Mac. Các file này không đi cùng main.',
      if (change) 'Chuyển checkout của Mac sang main.',
      if (op == 'prSwitch' || op == 'switch')
        'Các thay đổi của $branch chỉ có trong main sau khi merge.',
      if (!change && left > 0)
        'Giữ $left file chưa chọn trong thư mục làm việc.',
    ].join('\n\n');
    if (!await _confirm(
      context,
      title,
      plan,
      op == 'merge' ? 'Merge và push main' : 'Xác nhận Git',
    )) {
      return;
    }
    if (!mounted || applying || state != reviewed) return;
    if (Get.isRegistered<AppLockService>() &&
        !await Get.find<AppLockService>().confirmSensitiveAction(
          AppLockReason.git,
        )) {
      return;
    }
    if (!mounted || applying || state != reviewed) return;
    widget.onApply();
    setState(() {
      applying = true;
      steps = [];
      error = null;
      prUrl = null;
    });
    try {
      final result = await widget.send({
        'action': 'gitApply',
        'previewId': reviewed['previewId'],
        'operation': op,
        'files': selected.toList(),
        'stash': change && left > 0 && stash,
        'confirmGit': true,
      });
      if (!mounted) return;
      setState(() {
        steps = List<String>.from(result['steps'] ?? []);
        prUrl = result['prUrl'];
        error = result['error'];
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => error =
              '$e\nTải lại Git để kiểm tra kết quả trước khi thao tác tiếp.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          applying = false;
          state = null;
        });
      }
    }
  }

  String short(String? ref) => ref == null ? 'Chưa có' : ref.substring(0, 8);

  Widget button(String op, String label, IconData icon, {bool enabled = true}) {
    return OutlinedButton.icon(
      onPressed: enabled ? () => apply(op, label) : null,
      icon: Icon(icon, size: 18),
      label: Text(label, textAlign: TextAlign.center),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = state;
    final cleanPush = info?['behind'] != true;
    final hasDiff = commit || (info?['ahead'] ?? 0) > 0;
    return PopScope(
      canPop: !applying,
      child: Scaffold(
        appBar: AppBar(
          title: Text("Git · ${widget.app['name']}"),
          actions: [
            IconButton(
              onPressed: loading || applying ? null : load,
              tooltip: 'Tải lại Git',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (loading || applying) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 18),
                Text(
                  applying
                      ? 'Mac đang xử lý Git…'
                      : 'Đang kiểm tra nhánh trên Mac…',
                ),
              ] else ...[
                for (final step in steps)
                  ListTile(
                    leading: const Icon(Icons.check_circle_outline),
                    title: Text(step),
                  ),
                if (prUrl != null) ...[
                  SelectableText(prUrl!),
                  TextButton.icon(
                    onPressed: () async {
                      final uri = Uri.tryParse(prUrl!);
                      if (uri != null &&
                          uri.scheme == 'https' &&
                          uri.host == 'github.com') {
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      }
                    },
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Mở PR trên GitHub'),
                  ),
                ],
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                if (info == null) ...[
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(
                      steps.isEmpty ? 'Quay lại' : 'Kiểm tra lại phiên bản',
                    ),
                  ),
                  TextButton(onPressed: load, child: const Text('Tải lại Git')),
                ] else ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(branch, style: theme.textTheme.titleLarge),
                          const SizedBox(height: 6),
                          Text(
                            "Mac · ${short(info['head'])}    Origin · ${short(info['remoteHead'])}",
                          ),
                          if (branch != 'main' && info['mainHead'] != null)
                            Text(
                              "${info['ahead']} commit chưa có trên main · ${short(info['mainHead'])}",
                            ),
                          if (!cleanPush)
                            const Text(
                              'Origin có thay đổi mới. Đồng bộ nhánh trước khi push.',
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (files.isNotEmpty) ...[
                    ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                      title: Text(
                        'Tự commit · ${selected.length}/${files.length} file',
                      ),
                      subtitle: Text(
                        commit
                            ? 'Chỉ commit những file đã chọn'
                            : 'Chọn file để đưa vào commit',
                      ),
                      children: [
                        for (final entry in files.indexed)
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(entry.$2['file']),
                            subtitle: Text(
                              entry.$2['selectable'] != true
                                  ? 'Giữ trên Mac'
                                  : switch (entry.$2['status']) {
                                      'D' => 'Xóa file',
                                      '??' || 'A' => 'File mới',
                                      _ => 'Đã sửa',
                                    },
                            ),
                            value: selected.contains(entry.$1),
                            onChanged: entry.$2['selectable'] != true
                                ? null
                                : (v) => setState(() {
                                    if (v == true) {
                                      selected.add(entry.$1);
                                    } else {
                                      selected.remove(entry.$1);
                                    }
                                    stash = false;
                                  }),
                          ),
                      ],
                    ),
                    if (commit)
                      button(
                        'commit',
                        'Chỉ commit trên Mac',
                        Icons.save_outlined,
                      ),
                  ],
                  button(
                    'push',
                    commit ? 'Commit và push' : 'Push nhánh hiện tại',
                    Icons.cloud_upload_outlined,
                    enabled:
                        cleanPush &&
                        (commit || info['head'] != info['remoteHead']),
                  ),
                  if (branch != 'main') ...[
                    const Divider(height: 30),
                    Text('Đưa về main', style: theme.textTheme.titleMedium),
                    if (info['mainIssue'] != null) Text(info['mainIssue']),
                    if (left > 0)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text('Cất $left file còn lại khi đổi nhánh'),
                        subtitle: const Text(
                          'Lưu vào git stash trên Mac, gồm cả file mới.',
                        ),
                        value: stash,
                        onChanged: (v) => setState(() => stash = v == true),
                      ),
                    if (info['canPr'] == true && info['mainHead'] != null) ...[
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Về main sau khi tạo PR'),
                        subtitle: const Text('PR vẫn chờ merge trên GitHub.'),
                        value: switchAfterPr,
                        onChanged: (v) => setState(() => switchAfterPr = v),
                      ),
                      button(
                        switchAfterPr ? 'prSwitch' : 'pr',
                        commit
                            ? 'Commit, push và tạo PR nháp'
                            : 'Push và tạo PR nháp',
                        Icons.call_split_rounded,
                        enabled:
                            hasDiff &&
                            cleanPush &&
                            (!switchAfterPr || canSwitch),
                      ),
                    ] else if (info['mainHead'] != null)
                      const Text('Tạo PR cần repo GitHub và gh trên Mac.'),
                    button(
                      'switch',
                      commit ? 'Commit rồi về main' : 'Chuyển sang main',
                      Icons.swap_horiz,
                      enabled: canSwitch,
                    ),
                    button(
                      'merge',
                      commit
                          ? 'Commit, merge và push main'
                          : 'Merge trực tiếp và push main',
                      Icons.merge,
                      enabled: cleanPush && canSwitch && hasDiff,
                    ),
                    if (!hasDiff)
                      const Text(
                        'Chọn file để commit nếu muốn đưa thay đổi mới vào main.',
                      ),
                    if (left > 0 && !stash)
                      const Text(
                        'Chọn file để commit hoặc cất phần còn lại trước khi đổi nhánh.',
                      ),
                  ],
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}
