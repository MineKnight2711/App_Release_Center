part of '../home_view.dart';

Future<void> _showArfLogs(BuildContext context, ArfHost host) =>
    showDialog<void>(
      context: context,
      builder: (context) => _ArfLogDialog(host: host),
    );

class _ArfLogDialog extends StatefulWidget {
  const _ArfLogDialog({required this.host});

  final ArfHost host;

  @override
  State<_ArfLogDialog> createState() => _ArfLogDialogState();
}

class _ArfLogDialogState extends State<_ArfLogDialog> {
  List<ArfData> _runs = [];
  ArfLocalLog? _log;
  String? _selectedId;
  String? _error;
  String _query = '';
  bool _loading = false;
  Timer? _timer;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!_loading) unawaited(_refresh());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh({String? selectedId}) async {
    final request = ++_request;
    if (selectedId != null) {
      setState(() {
        _selectedId = selectedId;
        _log = null;
        _error = null;
        _query = '';
      });
    }
    _loading = true;
    try {
      final runs = await widget.host.localRuns();
      if (!mounted || request != _request) return;
      final id = runs.any((run) => run['id'] == _selectedId)
          ? _selectedId
          : runs.firstOrNull?['id'] as String?;
      setState(() {
        _runs = runs;
        if (_selectedId != id) _log = null;
        _selectedId = id;
      });
      final log = id == null ? null : await widget.host.readLocalLog(id);
      if (!mounted || request != _request) return;
      if (_log?.text != log?.text ||
          _log?.file?.path != log?.file?.path ||
          _error != null) {
        setState(() {
          _log = log;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted && request == _request) {
        setState(() => _error = 'Không đọc được log ARF. $error');
      }
    } finally {
      if (request == _request) _loading = false;
    }
  }

  String _status(ArfData run) => switch (run['status']) {
    'failed' => 'Lỗi',
    'done' => 'Hoàn tất',
    'queued' => 'Đang chờ',
    'running' => 'Đang chạy',
    'processing' => 'Apple đang xử lý',
    'review' => 'Apple đang duyệt',
    'canceled' => 'Đã hủy',
    _ => 'AMC Remote',
  };

  Future<void> _reveal(File file) async {
    final result = await Process.run('/usr/bin/open', ['-R', file.path]);
    if (result.exitCode != 0 && mounted) {
      setState(() => _error = 'Finder không mở được file log.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _runs.where((run) => run['id'] == _selectedId).firstOrNull;
    final log = _log;
    final file = log?.file;
    final raw = log?.text ?? '';
    final lines = const LineSplitter().convert(
      raw.replaceAll(RegExp(r'\x1b\[[0-?]*[ -/]*[@-~]'), ''),
    );
    final size = MediaQuery.sizeOf(context);
    return AlertDialog(
      title: const Text('Log AMC Remote'),
      content: SizedBox(
        width: math.min(840, size.width * 0.8),
        height: math.min(520, size.height * 0.65),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (selected != null) ...[
              DropdownButton<String>(
                isExpanded: true,
                value: _selectedId,
                items: [
                  for (final run in _runs)
                    DropdownMenuItem(
                      value: run['id'] as String,
                      child: Text(
                        "${run['name']} · ${run['version']} · ${_status(run)}"
                        " · ${DateTime.tryParse('${run['createdAt']}')?.toLocal().toString().split('.').first ?? ''}",
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) {
                  if (id != null && id != _selectedId) {
                    unawaited(_refresh(selectedId: id));
                  }
                },
              ),
              const SizedBox(height: 8),
              Text(
                [
                  selected['step'],
                  selected['error'],
                ].whereType<String>().join(' · '),
              ),
              if (log?.truncated == true)
                const Text('Đang xem 512 KB cuối. Mở file để xem toàn bộ.'),
              if (file != null) ...[
                Text(
                  file.path,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (lines.isNotEmpty) ...[
              const SizedBox(height: 8),
              SizedBox(
                key: ValueKey(_selectedId),
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'Tìm trong log',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Expanded(
              child: _LogLines(
                lines: lines,
                filterQuery: _query,
                padding: const EdgeInsets.symmetric(vertical: 6),
                emptyLabel: selected == null
                    ? 'Chưa có tác vụ AMC Remote.'
                    : 'Tác vụ chưa có output từ công cụ build.',
                style: AppCyberTheme.dataTextStyle(
                  size: 12,
                ).copyWith(height: 1.38),
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (file != null)
          TextButton.icon(
            icon: const Icon(Icons.folder_open_outlined),
            label: const Text('Hiện trong Finder'),
            onPressed: () => unawaited(_reveal(file)),
          ),
        if (raw.isNotEmpty)
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: raw)),
            child: const Text('Sao chép log'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Đóng'),
        ),
      ],
    );
  }
}
