part of 'host.dart';

class ArfLocalLog {
  const ArfLocalLog({
    required this.text,
    required this.file,
    required this.truncated,
  });

  final String text;
  final File? file;
  final bool truncated;
}

// This API is called by the Mac UI only. Keep file paths and tool output out
// of _publicJob and the remote runner log that is sent with relay heartbeats.
extension ArfLocalLogs on ArfHost {
  Future<List<ArfData>> localRuns() async {
    await (_loading ??= _load());
    return _jobs.reversed.take(100).map(_publicJob).toList();
  }

  void _rememberRunsDirectory(ArfData doctor) {
    final path = doctor['runsDir'];
    if (path is String && p.isAbsolute(path)) {
      _runsDirectory = Future.value(Directory(path));
    }
  }

  Future<Directory?> _findRunsDirectory() async {
    final result = await execute({
      'action': 'doctor',
    }).single.timeout(const Duration(seconds: 10));
    final path = result['runsDir'];
    if (path is String && p.isAbsolute(path)) return Directory(path);
    // Older ARF builds store runs next to the binary targeted by the launcher.
    try {
      final binary = await File('/opt/homebrew/bin/arf').resolveSymbolicLinks();
      return Directory(p.join(p.dirname(binary), 'runs'));
    } on FileSystemException {
      return null;
    }
  }

  void _appendJobSummary(ArfData job) {
    final step = job['step'];
    final error = job['error'];
    runner.appendSystemLog(
      [
        "AMC Remote · ${job['name']} ${job['version']}",
        ?step,
        if (job['status'] == 'failed')
          '${error ?? 'Có lỗi'} · Xem Log AMC Remote',
      ].join(' · '),
    );
  }

  Future<ArfLocalLog> readLocalLog(String id) async {
    await (_loading ??= _load());
    final job = _jobs.where((entry) => entry['id'] == id).firstOrNull;
    if (job == null || !RegExp(r'^[a-zA-Z0-9_-]{1,80}$').hasMatch(id)) {
      throw StateError('Không tìm thấy tác vụ AMC Remote.');
    }
    final diagnostic = job['localDiagnostic'] as String? ?? '';
    final resolved = _runsDirectory ??= _findRunsDirectory();
    Directory? dir;
    try {
      dir = await resolved;
    } catch (_) {
      if (identical(_runsDirectory, resolved)) _runsDirectory = null;
      if (diagnostic.isEmpty) rethrow;
    }
    final file = dir == null
        ? null
        : File(p.join(dir.path, 'mobile', id, 'log.txt'));
    if (file == null || !await file.exists()) {
      return ArfLocalLog(text: diagnostic, file: null, truncated: false);
    }
    final handle = await file.open();
    String contents;
    bool truncated;
    try {
      const maxBytes = 512 * 1024;
      final length = await handle.length();
      truncated = length > maxBytes;
      if (truncated) await handle.setPosition(length - maxBytes);
      contents = const Utf8Decoder(
        allowMalformed: true,
      ).convert(await handle.read(maxBytes));
      if (truncated) {
        final newline = contents.indexOf('\n');
        if (newline >= 0) contents = contents.substring(newline + 1);
      }
    } finally {
      await handle.close();
    }
    return ArfLocalLog(
      text: diagnostic.isEmpty ? contents : '$contents\n$diagnostic',
      file: file,
      truncated: truncated,
    );
  }
}
