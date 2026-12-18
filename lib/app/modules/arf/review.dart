part of 'mobile.dart';

class _Review extends StatefulWidget {
  const _Review({required this.apps, required this.send});
  final List<ArfData> apps;
  final ArfSend send;
  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  String mode = 'test';
  int parallel = 1;
  String? batchId;
  bool busy = false;
  late final targets = {
    for (final app in widget.apps)
      app['id'] as String: app['platform'] as String,
  };
  final previews = <String, ArfData>{};
  final errors = <String, String>{};
  final uploadOnly = <String>{};
  String? error;

  bool get ready => widget.apps.every((app) => previews.containsKey(app['id']));
  bool get production => mode == 'production';
  bool get local => mode == 'build';
  bool get locked => busy || batchId != null;
  bool get multi => widget.apps.length > 1;
  String version(ArfData app) => previews[app['id']]![local ? 'local' : 'next'];

  String? problem(ArfData app) {
    final id = app['id'];
    final view = previews[id];
    if (production && app['production'] != true) {
      return 'Bật quyền Production trên Mac.';
    }
    if (errors[id] != null) return errors[id];
    if (view == null || local) return null;
    final problems = view['problems'] as List;
    if (problems.isNotEmpty) return problems.join(' ');
    if (mode == 'test' && !uploadOnly.contains(id)) return view['testIssue'];
    return null;
  }

  Future<void> manageGit(ArfData app) async {
    if (locked) return;
    var changed = false;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _GitView(
          app: app,
          send: widget.send,
          onApply: () {
            changed = true;
            if (mounted) {
              setState(() {
                previews.remove(app['id']);
                errors.remove(app['id']);
              });
            }
          },
        ),
      ),
    );
    if (mounted && changed) await check();
  }

  Future<void> check() async {
    if (locked) return;
    setState(() {
      busy = true;
      error = null;
      errors.clear();
      previews.clear();
    });
    final remaining = widget.apps.iterator;
    Future<void> inspect() async {
      while (mounted && remaining.moveNext()) {
        final id = remaining.current['id'] as String;
        try {
          final value = await widget.send({
            'action': 'preview',
            'appId': id,
            'platform': targets[id],
          });
          if (mounted) {
            setState(() {
              previews[id] = value;
              if (value['canUploadOnly'] != true) uploadOnly.remove(id);
            });
          }
        } catch (e) {
          if (mounted) setState(() => errors[id] = e.toString());
        }
      }
    }

    await Future.wait([inspect(), inspect()]);
    if (mounted) setState(() => busy = false);
  }

  Future<void> submit() async {
    if (busy || !ready) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (production) {
        final message = widget.apps
            .map(
              (app) =>
                  "${app['name']} · ${version(app)}\n${previews[app['id']]!['branch']} · ${(previews[app['id']]!['head'] as String).substring(0, 8)}\n${_dest(targets[app['id']]!, mode)}",
            )
            .join('\n\n');
        if (!await _confirm(
          context,
          'Phát hành Production?',
          message,
          'Phát hành Production',
        )) {
          return;
        }
        if (!await _verifyProduction()) return;
      }
      if (!mounted) return;
      batchId ??= const Uuid().v4();
      await widget.send({
        'action': 'enqueue',
        'batchId': batchId,
        'mode': mode,
        'parallel': parallel,
        'previews': [for (final app in widget.apps) previews[app['id']]!['id']],
        if (mode == 'test' && uploadOnly.isNotEmpty)
          'uploadOnly': [
            for (final id in uploadOnly)
              if (targets[id] != 'android') previews[id]!['id'],
          ],
        'confirmProduction': production,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => error = '$e\nKiểm tra Lịch sử hoặc gửi lại cùng lô.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit = ready && !widget.apps.any((app) => problem(app) != null);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          multi ? '${widget.apps.length} ứng dụng' : 'Tạo bản release',
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _choices(
                    _modes,
                    mode,
                    (value) => setState(() => mode = value),
                  ),
                  if (multi) ...[
                    const SizedBox(height: 10),
                    _choices(
                      {1: 'Lần lượt', 2: 'Song song 2 app'},
                      parallel,
                      (value) => setState(() => parallel = value),
                    ),
                  ],
                  const SizedBox(height: 14),
                  for (final app in widget.apps) _reviewCard(app),
                  if (!local)
                    const Text(
                      'ARF đồng bộ nhánh hiện tại, push commit local đang chờ và commit/push các file release. Bản build gồm thay đổi local.',
                    ),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            if (busy && (!ready || batchId != null))
              const LinearProgressIndicator(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!ready || !canSubmit)
                    FilledButton.icon(
                      onPressed: locked ? null : check,
                      icon: const Icon(Icons.sync),
                      label: Text(
                        busy ? 'Đang kiểm tra…' : 'Kiểm tra phiên bản',
                      ),
                    )
                  else ...[
                    if (batchId == null)
                      TextButton(
                        onPressed: locked ? null : check,
                        child: const Text('Kiểm tra lại'),
                      ),
                    FilledButton.icon(
                      onPressed: busy ? null : submit,
                      icon: const Icon(Icons.rocket_launch_outlined),
                      label: Text(
                        batchId != null
                            ? 'Gửi lại cùng lô'
                            : production
                            ? 'Xác nhận Production'
                            : local
                            ? 'Bắt đầu build'
                            : 'Build và upload',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _choices<T extends Object>(
    Map<T, String> options,
    T selected,
    ValueChanged<T> choose,
  ) {
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final entry in options.entries)
          ChoiceChip(
            showCheckmark: false,
            selectedColor: Theme.of(context).colorScheme.primary,
            label: Text(
              entry.value,
              style: TextStyle(
                color: selected == entry.key
                    ? Theme.of(context).colorScheme.onPrimary
                    : null,
              ),
            ),
            selected: selected == entry.key,
            onSelected: locked ? null : (_) => choose(entry.key),
          ),
      ],
    );
  }

  Widget _reviewCard(ArfData app) {
    final id = app['id'] as String;
    final target = targets[id]!;
    final view = previews[id];
    final issue = problem(app);
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _Icon(app),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        app['name'],
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        _dest(target, mode),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.account_tree_outlined, size: 18),
                  label: const Text('Git'),
                  onPressed: locked ? null : () => manageGit(app),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.fact_check_outlined, size: 18),
                label: const Text('Trạng thái trên store'),
                onPressed: locked
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _StoreReviewView(
                            app: app,
                            send: widget.send,
                            initialPlatform: target == 'android'
                                ? 'android'
                                : 'ios',
                          ),
                        ),
                      ),
              ),
            ),
            if (app['platform'] == 'both') ...[
              const SizedBox(height: 12),
              _choices(
                _targets,
                target,
                (value) => setState(() {
                  targets[id] = value;
                  uploadOnly.remove(id);
                  previews.remove(id);
                  errors.remove(id);
                }),
              ),
            ],
            if (view != null) ...[
              const Divider(height: 24),
              _row('Trên Mac', view['local']),
              if (target != 'ios') ...[
                _row(
                  'CH Play · Production',
                  "${view['play']['production'] ?? '—'}",
                ),
                _row('Internal', "${view['play']['internal'] ?? '—'}"),
                for (final track in ['alpha', 'beta'])
                  if ((view['play'][track] ?? 0) > 0)
                    _row(track, "${view['play'][track]}"),
              ],
              if (target != 'android') ...[
                _row('App Store', view['live'] ?? '—'),
                _row('TestFlight', view['flight'] ?? '—'),
                if (mode == 'test' &&
                    !uploadOnly.contains(id) &&
                    (view['groups'] as List).isNotEmpty)
                  _row('Nhóm', view['groups'].join(', ')),
              ],
              if (mode == 'test' &&
                  target != 'android' &&
                  view['canUploadOnly'] == true)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Chỉ upload TestFlight'),
                  subtitle: const Text(
                    'Không yêu cầu ARF gửi tới nhóm tester.',
                  ),
                  value: uploadOnly.contains(id),
                  onChanged: locked
                      ? null
                      : (selected) => setState(() {
                          if (selected == true) {
                            uploadOnly.add(id);
                          } else {
                            uploadOnly.remove(id);
                          }
                        }),
                ),
              _row('Sẽ build', version(app), bold: true),
              const SizedBox(height: 6),
              Text(
                "${view['branch']} · ${(view['head'] as String).substring(0, 8)} · ${view['dirty']} file đã sửa",
                style: theme.textTheme.bodySmall,
              ),
              if (!local &&
                  view['remoteHead'] != null &&
                  view['remoteHead'] != view['head'])
                Text(
                  "origin/${view['branch']} · ${(view['remoteHead'] as String).substring(0, 8)}",
                  style: theme.textTheme.bodySmall,
                ),
              if (!local && view['remoteHead'] != null)
                Text(
                  "Pull ${view['pull'] ?? '—'} · Push ${view['push'] ?? '—'} commit local",
                  style: theme.textTheme.bodySmall,
                ),
              Text(
                'Đã kiểm tra ${_time(view['checkedAt'])}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (issue != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  issue,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _row(String name, String value, {bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(child: Text(name)),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              fontWeight: bold ? FontWeight.bold : FontWeight.w500,
            ),
          ),
        ),
      ],
    ),
  );
}
