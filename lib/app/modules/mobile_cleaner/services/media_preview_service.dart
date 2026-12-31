import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/mobile_file_entry.dart';
import 'android_local_cleaner_backend.dart';
import 'mobile_cleaner_backend.dart';

/// Pulls temporary previews/thumbnails from a connected mobile device onto a
/// disposable local temp folder and cleans it up when the session closes.
class MediaPreviewService {
  MediaPreviewService({
    required this.backend,
    Directory? cacheRoot,
    this.maxConcurrentPulls = 3,
    this.autoImageMaxBytes = 12 * 1024 * 1024,
    this.autoVideoMaxBytes = 30 * 1024 * 1024,
  }) : _cacheRoot =
           cacheRoot ??
           Directory(
             p.join(
               Directory.systemTemp.path,
               'amc_mobile_cleaner_preview',
               'session_${DateTime.now().microsecondsSinceEpoch}',
             ),
           );

  final MobileCleanerBackend backend;
  final Directory _cacheRoot;
  final int maxConcurrentPulls;
  final int autoImageMaxBytes;
  final int autoVideoMaxBytes;

  final Map<String, String?> _resolvedThumbPaths = {};
  final Map<String, Future<String?>> _inFlight = {};
  int _activePulls = 0;
  final List<Completer<void>> _waitQueue = [];
  bool _disposed = false;

  String _cacheKey(String deviceId, MobileFileEntry entry) =>
      '$deviceId|${entry.path}|${entry.modifiedAt.millisecondsSinceEpoch}';

  String? cachedThumbnailPath(String deviceId, MobileFileEntry entry) =>
      _resolvedThumbPaths[_cacheKey(deviceId, entry)];

  bool isKnownUnavailable(String deviceId, MobileFileEntry entry) {
    final key = _cacheKey(deviceId, entry);
    return _resolvedThumbPaths.containsKey(key) &&
        _resolvedThumbPaths[key] == null;
  }

  /// Ensures a local displayable image file exists for [entry] (either the
  /// pulled image, a converted JPEG for HEIC, or an extracted video frame).
  ///
  /// Returns `null` when skipped due to size limit (unless [forceLarge] is
  /// true) or when conversion tools are unavailable.
  Future<String?> ensureThumbnail(
    String deviceId,
    MobileFileEntry entry, {
    bool forceLarge = false,
  }) {
    if (_disposed) return Future.value(null);
    final key = _cacheKey(deviceId, entry);
    final cached = _resolvedThumbPaths[key];
    if (cached != null && File(cached).existsSync()) {
      return Future.value(cached);
    }
    if (!forceLarge && _resolvedThumbPaths.containsKey(key)) {
      return Future.value(null);
    }
    return _inFlight.putIfAbsent(key, () async {
      try {
        final path = await _buildThumbnail(
          deviceId,
          entry,
          forceLarge: forceLarge,
        );
        if (!_disposed) {
          _resolvedThumbPaths[key] = path;
        }
        return path;
      } catch (_) {
        if (!_disposed && !forceLarge) {
          _resolvedThumbPaths[key] = null;
        }
        return null;
      } finally {
        _inFlight.remove(key);
      }
    });
  }

  /// Pulls the full original file to temp cache and launches the OS default
  /// image viewer / video player / document viewer.
  Future<String> openOnDesktop(String deviceId, MobileFileEntry entry) async {
    final localPath = await _downloadOriginal(deviceId, entry);
    await _launchExternally(localPath);
    return localPath;
  }

  Future<String> _downloadOriginal(
    String deviceId,
    MobileFileEntry entry,
  ) async {
    await _ensureCacheDir();
    final digest = sha1.convert(utf8.encode(_cacheKey(deviceId, entry))).toString().substring(0, 12);
    final safeName = entry.name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_');
    final dest = p.join(_cacheRoot.path, 'orig_${digest}_$safeName');
    if (File(dest).existsSync() && File(dest).lengthSync() == entry.sizeBytes) {
      return dest;
    }
    await _withSlot(() => backend.pullFile(deviceId, entry.path, dest));
    return dest;
  }

  Future<String?> _buildThumbnail(
    String deviceId,
    MobileFileEntry entry, {
    required bool forceLarge,
  }) async {
    final currentBackend = backend;
    if (currentBackend is AndroidLocalCleanerBackend) {
      if (entry.isNativePreviewImage || entry.isHeicImage) {
        final localPath = currentBackend.resolveLocalPath(entry.path);
        return File(localPath).existsSync() ? localPath : null;
      }
      if (entry.isVideo) {
        await _ensureCacheDir();
        final digest = sha1
            .convert(utf8.encode(_cacheKey(deviceId, entry)))
            .toString()
            .substring(0, 16);
        final poster = p.join(_cacheRoot.path, 'vid_$digest.jpg');
        if (File(poster).existsSync()) return poster;
        return currentBackend.generateVideoThumbnail(entry.path, poster);
      }
      return null;
    }

    if (entry.isNativePreviewImage) {
      if (!forceLarge && entry.sizeBytes > autoImageMaxBytes) return null;
      await _ensureCacheDir();
      final digest = sha1.convert(utf8.encode(_cacheKey(deviceId, entry))).toString().substring(0, 16);
      final dest = p.join(_cacheRoot.path, 'img_$digest.${entry.extension}');
      if (File(dest).existsSync()) return dest;
      await _withSlot(() => backend.pullFile(deviceId, entry.path, dest));
      return File(dest).existsSync() ? dest : null;
    }

    if (entry.isHeicImage) {
      if (!forceLarge && entry.sizeBytes > autoImageMaxBytes) return null;
      await _ensureCacheDir();
      final digest = sha1.convert(utf8.encode(_cacheKey(deviceId, entry))).toString().substring(0, 16);
      final rawHeic = p.join(_cacheRoot.path, 'heic_$digest.${entry.extension}');
      final jpgOut = p.join(_cacheRoot.path, 'heic_$digest.jpg');
      if (File(jpgOut).existsSync()) return jpgOut;
      await _withSlot(() => backend.pullFile(deviceId, entry.path, rawHeic));
      final converted = await _convertHeicToJpeg(rawHeic, jpgOut);
      return converted ? jpgOut : null;
    }

    if (entry.isVideo) {
      if (!forceLarge && entry.sizeBytes > autoVideoMaxBytes) return null;
      await _ensureCacheDir();
      final digest = sha1.convert(utf8.encode(_cacheKey(deviceId, entry))).toString().substring(0, 16);
      final poster = p.join(_cacheRoot.path, 'vid_$digest.jpg');
      if (File(poster).existsSync()) return poster;
      final localVid = await _downloadOriginal(deviceId, entry);
      final ok = await _extractVideoFrame(localVid, poster);
      return ok ? poster : null;
    }

    return null;
  }

  Future<bool> _convertHeicToJpeg(String srcPath, String dstJpgPath) async {
    if (Platform.isMacOS && File('/usr/bin/sips').existsSync()) {
      final res = await Process.run('/usr/bin/sips', [
        '-s',
        'format',
        'jpeg',
        '-Z',
        '720',
        srcPath,
        '--out',
        dstJpgPath,
      ]);
      if (res.exitCode == 0 && File(dstJpgPath).existsSync()) return true;
    }
    final ffmpeg = _findTool('ffmpeg');
    if (ffmpeg != null) {
      final res = await Process.run(ffmpeg, [
        '-y',
        '-i',
        srcPath,
        '-frames:v',
        '1',
        dstJpgPath,
      ]);
      if (res.exitCode == 0 && File(dstJpgPath).existsSync()) return true;
    }
    return false;
  }

  Future<bool> _extractVideoFrame(String videoPath, String posterJpgPath) async {
    final ffmpeg = _findTool('ffmpeg');
    if (ffmpeg != null) {
      for (final seek in const ['00:00:01', '00:00:00']) {
        final res = await Process.run(ffmpeg, [
          '-y',
          '-ss',
          seek,
          '-i',
          videoPath,
          '-vframes',
          '1',
          '-vf',
          'scale=480:-1',
          posterJpgPath,
        ]);
        if (res.exitCode == 0 &&
            File(posterJpgPath).existsSync() &&
            File(posterJpgPath).lengthSync() > 0) {
          return true;
        }
      }
    }
    if (Platform.isMacOS && File('/usr/bin/qlmanage').existsSync()) {
      final res = await Process.run('/usr/bin/qlmanage', [
        '-t',
        '-s',
        '480',
        '-o',
        _cacheRoot.path,
        videoPath,
      ]);
      final generated = File(
        p.join(_cacheRoot.path, '${p.basename(videoPath)}.png'),
      );
      if (res.exitCode == 0 && generated.existsSync()) {
        await generated.rename(posterJpgPath);
        return true;
      }
    }
    return false;
  }

  static String? _findTool(String name) {
    final exe = Platform.isWindows ? '$name.exe' : name;
    final candidates = [
      if (Platform.isMacOS) ...[
        '/opt/homebrew/bin/$exe',
        '/usr/local/bin/$exe',
        '/usr/bin/$exe',
      ],
      ...(Platform.environment['PATH'] ?? '')
          .split(Platform.isWindows ? ';' : ':')
          .where((d) => d.trim().isNotEmpty)
          .map((d) => p.join(d.trim(), exe)),
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  Future<void> _launchExternally(String localPath) async {
    if (Platform.isMacOS) {
      await Process.start('open', [localPath]);
    } else if (Platform.isWindows) {
      await Process.start('cmd', ['/c', 'start', '', localPath]);
    } else {
      await Process.start('xdg-open', [localPath]);
    }
  }

  Future<void> _ensureCacheDir() async {
    if (!_cacheRoot.existsSync()) {
      _cacheRoot.createSync(recursive: true);
    }
  }

  Future<T> _withSlot<T>(Future<T> Function() action) async {
    while (_activePulls >= maxConcurrentPulls) {
      final waiter = Completer<void>();
      _waitQueue.add(waiter);
      await waiter.future;
    }
    _activePulls++;
    try {
      return await action();
    } finally {
      _activePulls--;
      if (_waitQueue.isNotEmpty) {
        _waitQueue.removeAt(0).complete();
      }
    }
  }

  /// Removes all temporary previews created during this session.
  Future<void> clearCache() async {
    _resolvedThumbPaths.clear();
    if (_cacheRoot.existsSync()) {
      try {
        await _cacheRoot.delete(recursive: true);
      } on FileSystemException {
        // Ignore locked preview files on Windows during shutdown.
      }
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await clearCache();
  }
}
