import 'package:flutter/services.dart';

const isMacStoreBuild = bool.fromEnvironment('AMC_MAC_STORE');

class MacStoreRepositoryAccess {
  static const channel = MethodChannel('amc/repository_access');

  static Future<String?> pick({
    required String title,
    String? initialDirectory,
  }) => channel.invokeMethod<String>('pick', {
    'title': title,
    'path': ?initialDirectory,
  });

  static Future<Map<String, Object?>> inspectGit(String path) async =>
      await channel.invokeMapMethod<String, Object?>('inspectGit', {
        'path': path,
      }) ??
      (throw const RepositoryAccessException('Không đọc được thông tin Git.'));

  static Future<void> restore(String path, {bool requireWrite = false}) async {
    if (!isMacStoreBuild) return;
    final granted = await channel.invokeMethod<bool>('restore', {
      'path': path,
      'requireWrite': requireWrite,
    });
    if (granted != true) {
      throw RepositoryAccessException(
        requireWrite
            ? 'Thư mục chưa có quyền ghi (hoặc bookmark cũ chỉ đọc). Hãy chọn lại đúng thư mục repo.'
            : 'Hãy chọn lại thư mục repo để cấp quyền đọc cho AMC.',
      );
    }
  }

  static Future<({
    bool granted,
    bool writable,
    String? worktreeMetadataPath,
    bool worktreeGranted,
  })>
  checkAccess(String path) async {
    if (!isMacStoreBuild) {
      return (
        granted: true,
        writable: true,
        worktreeMetadataPath: null,
        worktreeGranted: true,
      );
    }
    final raw = await channel.invokeMapMethod<String, Object?>('checkAccess', {
      'path': path,
    });
    return (
      granted: raw?['granted'] == true,
      writable: raw?['writable'] == true,
      worktreeMetadataPath: raw?['worktreeMetadataPath'] as String?,
      worktreeGranted: raw?['worktreeGranted'] != false,
    );
  }
}

class RepositoryAccessException implements Exception {
  const RepositoryAccessException(this.message);

  final String message;

  @override
  String toString() => message;
}
