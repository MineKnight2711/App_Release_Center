import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../models/migration_models.dart';
import 'migration_process_runner.dart';
import 'toolchain_catalog_client.dart';

class ToolchainDownloadException implements Exception {
  const ToolchainDownloadException(this.message, {this.isCancelled = false});

  final String message;
  final bool isCancelled;

  @override
  String toString() => message;
}

class ToolchainChecksumException extends ToolchainDownloadException {
  const ToolchainChecksumException(super.message);
}

/// Streams large SDK archives (Flutter ~1GB+, JDK ~200MB+, Android cmdline-tools)
/// to disk with HTTP Range resume, cooperative cancellation, streaming checksum
/// verification, and native OS extraction that preserves execute permissions.
class ResumableArchiveDownloader {
  ResumableArchiveDownloader({
    http.Client? httpClient,
    MigrationProcessRunner? processRunner,
    HostPlatformArch? host,
  }) : _http = httpClient ?? http.Client(),
       _ownsClient = httpClient == null,
       _runner = processRunner ?? const IoMigrationProcessRunner(),
       _host = host ?? HostPlatformArch.detect();

  final http.Client _http;
  final bool _ownsClient;
  final MigrationProcessRunner _runner;
  final HostPlatformArch _host;

  void close() {
    if (_ownsClient) _http.close();
  }

  /// Downloads [archive] into [downloadsDirectory], resuming an existing `.part`
  /// file when [resetPartial] is false. Verifies publisher checksum before
  /// renaming `.part` to the final archive path.
  Future<File> download({
    required ToolchainArchiveDescriptor archive,
    required Directory downloadsDirectory,
    bool resetPartial = false,
    MigrationCancellationToken? cancellationToken,
    void Function(ToolchainInstallProgress progress)? onProgress,
  }) async {
    await downloadsDirectory.create(recursive: true);
    final finalFile = File(p.join(downloadsDirectory.path, archive.fileName));
    final partFile = File('${finalFile.path}.part');

    // Reuse an already-downloaded file if its checksum still matches!
    if (!resetPartial && await finalFile.exists()) {
      onProgress?.call(
        ToolchainInstallProgress(
          itemId: archive.id,
          label: archive.label,
          phase: 'verifying',
          detail: 'Kiểm tra lại checksum file đã tải sẵn…',
        ),
      );
      final existingHash = await computeFileChecksum(
        finalFile,
        archive.checksumAlgorithm,
      );
      if (existingHash == archive.checksum.toLowerCase()) {
        return finalFile;
      }
      await finalFile.delete();
    }

    if (resetPartial && await partFile.exists()) {
      await partFile.delete();
    }

    var existingOffset = await partFile.exists() ? await partFile.length() : 0;

    // First attempt (possibly with Range resume); if server returns 416, retry once from 0.
    for (var attempt = 0; attempt < 2; attempt++) {
      if (cancellationToken?.isCancelled == true) {
        throw const ToolchainDownloadException(
          'Đã huỷ tải xuống (có thể bấm Tiếp tục để tải tiếp).',
          isCancelled: true,
        );
      }

      final request = http.Request('GET', archive.downloadUrl);
      if (existingOffset > 0) {
        request.headers['Range'] = 'bytes=$existingOffset-';
      }

      final http.StreamedResponse response;
      try {
        response = await _http
            .send(request)
            .timeout(const Duration(seconds: 30));
      } catch (error) {
        throw ToolchainDownloadException(
          'Lỗi kết nối khi tải ${archive.label}: $error',
        );
      }

      if (response.statusCode == 416 && existingOffset > 0) {
        // Check if the .part file is already complete and matches checksum!
        await response.stream.drain<void>();
        final partHash = await computeFileChecksum(
          partFile,
          archive.checksumAlgorithm,
        );
        if (partHash == archive.checksum.toLowerCase()) {
          if (await finalFile.exists()) await finalFile.delete();
          await partFile.rename(finalFile.path);
          return finalFile;
        }
        await partFile.delete();
        existingOffset = 0;
        continue;
      }

      final isPartial = response.statusCode == 206;
      if (response.statusCode != 200 && !isPartial) {
        await response.stream.drain<void>();
        throw ToolchainDownloadException(
          'Tải ${archive.label} lỗi HTTP ${response.statusCode}.',
        );
      }

      final fileMode = isPartial ? FileMode.append : FileMode.write;
      var received = isPartial ? existingOffset : 0;
      final contentLen = response.contentLength ?? 0;
      final totalBytes = isPartial
          ? (contentLen > 0 ? existingOffset + contentLen : archive.sizeBytes)
          : (contentLen > 0 ? contentLen : archive.sizeBytes);

      final sink = partFile.openWrite(mode: fileMode);
      final completer = Completer<void>();
      StreamSubscription<List<int>>? subscription;
      var cancelled = false;

      final removeCancel = cancellationToken?.onCancel(() {
        cancelled = true;
        unawaited(subscription?.cancel());
        if (!completer.isCompleted) {
          completer.completeError(
            const ToolchainDownloadException(
              'Đã huỷ tải xuống (có thể bấm Tiếp tục để tải tiếp).',
              isCancelled: true,
            ),
          );
        }
      });

      try {
        subscription = response.stream.listen(
          (chunk) {
            if (cancelled) return;
            sink.add(chunk);
            received += chunk.length;
            onProgress?.call(
              ToolchainInstallProgress(
                itemId: archive.id,
                label: archive.label,
                phase: 'downloading',
                receivedBytes: received,
                totalBytes: totalBytes,
                resumable: true,
                detail: isPartial
                    ? 'Đang tiếp tục tải…'
                    : 'Đang tải xuống…',
              ),
            );
          },
          onDone: () {
            if (!completer.isCompleted) completer.complete();
          },
          onError: (Object err, StackTrace st) {
            if (!completer.isCompleted) {
              completer.completeError(
                ToolchainDownloadException(
                  'Tải ${archive.label} bị gián đoạn: $err',
                ),
                st,
              );
            }
          },
          cancelOnError: true,
        );

        await completer.future;
      } finally {
        removeCancel?.call();
        await subscription?.cancel();
        await sink.flush();
        await sink.close();
      }

      break;
    }

    if (cancellationToken?.isCancelled == true) {
      throw const ToolchainDownloadException(
        'Đã huỷ tải xuống (có thể bấm Tiếp tục để tải tiếp).',
        isCancelled: true,
      );
    }

    onProgress?.call(
      ToolchainInstallProgress(
        itemId: archive.id,
        label: archive.label,
        phase: 'verifying',
        receivedBytes: await partFile.length(),
        totalBytes: await partFile.length(),
        detail:
            'Đang kiểm tra checksum ${archive.checksumAlgorithm.name.toUpperCase()}…',
      ),
    );

    final actualChecksum = await computeFileChecksum(
      partFile,
      archive.checksumAlgorithm,
    );
    final expectedChecksum = archive.checksum.toLowerCase();
    if (actualChecksum != expectedChecksum) {
      // Remove corrupted partial download so retry starts clean.
      if (await partFile.exists()) await partFile.delete();
      throw ToolchainChecksumException(
        'Checksum ${archive.checksumAlgorithm.name.toUpperCase()} của '
        '${archive.label} không khớp với nhà phát hành '
        '(kỳ vọng $expectedChecksum, thực tế $actualChecksum). Đã xoá file lỗi.',
      );
    }

    if (await finalFile.exists()) await finalFile.delete();
    await partFile.rename(finalFile.path);
    return finalFile;
  }

  /// Extracts a `.zip` or `.tar.gz`/`.tgz` archive into [targetDirectory]
  /// atomically via a temporary staging folder.
  Future<Directory> extract({
    required File archiveFile,
    required Directory targetDirectory,
    required String itemId,
    required String label,
    MigrationCancellationToken? cancellationToken,
    void Function(ToolchainInstallProgress progress)? onProgress,
  }) async {
    await targetDirectory.parent.create(recursive: true);
    final stagingDir = Directory(
      '${targetDirectory.path}.staging_${DateTime.now().microsecondsSinceEpoch}',
    );
    await stagingDir.create(recursive: true);

    onProgress?.call(
      ToolchainInstallProgress(
        itemId: itemId,
        label: label,
        phase: 'extracting',
        detail: 'Đang giải nén ${p.basename(archiveFile.path)}…',
      ),
    );

    try {
      final lower = archiveFile.path.toLowerCase();
      MigrationProcessResult result;

      if (lower.endsWith('.tar.gz') || lower.endsWith('.tgz')) {
        result = await _runner.run(
          _host.isWindows ? 'tar' : '/usr/bin/tar',
          ['-xzf', archiveFile.path, '-C', stagingDir.path],
          cancellationToken: cancellationToken,
          timeout: const Duration(minutes: 15),
        );
      } else if (lower.endsWith('.zip')) {
        if (_host.isMacOS) {
          result = await _runner.run(
            '/usr/bin/ditto',
            ['-xk', archiveFile.path, stagingDir.path],
            cancellationToken: cancellationToken,
            timeout: const Duration(minutes: 15),
          );
        } else if (_host.isWindows) {
          result = await _runner.run(
            'tar',
            ['-xf', archiveFile.path, '-C', stagingDir.path],
            cancellationToken: cancellationToken,
            timeout: const Duration(minutes: 15),
          );
          if (result.exitCode != 0 && !result.cancelled) {
            result = await _runner.run(
              'powershell',
              [
                '-NoProfile',
                '-Command',
                "Expand-Archive -LiteralPath '${archiveFile.path.replaceAll("'", "''")}' "
                    "-DestinationPath '${stagingDir.path.replaceAll("'", "''")}' -Force",
              ],
              cancellationToken: cancellationToken,
              timeout: const Duration(minutes: 15),
            );
          }
        } else {
          result = await _runner.run(
            'unzip',
            ['-q', archiveFile.path, '-d', stagingDir.path],
            cancellationToken: cancellationToken,
            timeout: const Duration(minutes: 15),
          );
        }
      } else {
        throw ToolchainDownloadException(
          'Định dạng archive chưa hỗ trợ: ${p.basename(archiveFile.path)}',
        );
      }

      if (result.cancelled) {
        throw const ToolchainDownloadException(
          'Đã huỷ trong lúc giải nén.',
          isCancelled: true,
        );
      }
      if (result.exitCode != 0) {
        throw ToolchainDownloadException(
          'Giải nén $label thất bại (exit ${result.exitCode}): ${result.combinedOutput}',
        );
      }

      if (await targetDirectory.exists()) {
        await targetDirectory.delete(recursive: true);
      }
      await stagingDir.rename(targetDirectory.path);
      return targetDirectory;
    } catch (_) {
      if (await stagingDir.exists()) {
        try {
          await stagingDir.delete(recursive: true);
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// Streams [file] through SHA-256 or SHA-1 without buffering the archive in RAM.
  static Future<String> computeFileChecksum(
    File file,
    ChecksumAlgorithm algorithm,
  ) async {
    final hash = algorithm == ChecksumAlgorithm.sha256 ? sha256 : sha1;
    final digest = await hash.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }
}
