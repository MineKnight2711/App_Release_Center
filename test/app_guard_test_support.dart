import 'dart:io';

/// Removes a test's folder once App Guard's last log write lets go of it:
/// the log is written without the caller waiting.
Future<void> deleteWhenFree(Directory directory) async {
  for (var attempt = 0; ; attempt++) {
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt >= 50) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
}
