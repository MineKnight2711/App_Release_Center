import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

const iosExportComplianceKey = 'ITSAppUsesNonExemptEncryption';

enum IosExportComplianceState {
  noIosProject,
  declaredFalse,
  declaredTrue,
  missing,
  invalidPlist,
}

class IosPlistComplianceCheck {
  const IosPlistComplianceCheck({
    required this.relativePath,
    required this.absolutePath,
    required this.state,
    this.error,
  });

  final String relativePath;
  final String absolutePath;
  final IosExportComplianceState state;
  final String? error;

  bool get isMissing => state == IosExportComplianceState.missing;
  bool get isDeclared =>
      state == IosExportComplianceState.declaredFalse ||
      state == IosExportComplianceState.declaredTrue;
}

class IosExportComplianceInspection {
  const IosExportComplianceInspection({
    required this.projectPath,
    required this.state,
    this.files = const [],
    this.error,
  });

  final String projectPath;
  final IosExportComplianceState state;
  final List<IosPlistComplianceCheck> files;
  final String? error;

  List<IosPlistComplianceCheck> get missingFiles =>
      files.where((file) => file.isMissing).toList(growable: false);

  bool get needsFix => state == IosExportComplianceState.missing;
  bool get hasIosProject => state != IosExportComplianceState.noIosProject;
}

enum IosExportComplianceFixStatus {
  fixed,
  alreadyDeclared,
  noIosProject,
  failed,
}

class IosExportComplianceFixResult {
  const IosExportComplianceFixResult({
    required this.projectPath,
    required this.status,
    required this.message,
    this.modifiedFiles = const [],
    this.alreadyDeclaredFiles = const [],
  });

  final String projectPath;
  final IosExportComplianceFixStatus status;
  final String message;
  final List<String> modifiedFiles;
  final List<String> alreadyDeclaredFiles;

  bool get changed => status == IosExportComplianceFixStatus.fixed;
}

class IosExportComplianceBatchResult {
  const IosExportComplianceBatchResult({required this.results});

  final List<IosExportComplianceFixResult> results;

  int get fixedCount => results
      .where((r) => r.status == IosExportComplianceFixStatus.fixed)
      .length;
  int get alreadyDeclaredCount => results
      .where((r) => r.status == IosExportComplianceFixStatus.alreadyDeclared)
      .length;
  int get skippedCount => results
      .where((r) => r.status == IosExportComplianceFixStatus.noIosProject)
      .length;
  int get failedCount => results
      .where((r) => r.status == IosExportComplianceFixStatus.failed)
      .length;
}

/// Inspects and auto-fixes iOS `Info.plist` files that omit
/// `ITSAppUsesNonExemptEncryption`, preventing TestFlight "Missing Compliance"
/// holds while never overwriting an existing declaration (`true` or `false`).
class IosExportComplianceService {
  const IosExportComplianceService();

  Future<IosExportComplianceInspection> inspectProject(
    String projectPath,
  ) async {
    final targetFiles = await _discoverTargetPlists(projectPath);
    if (targetFiles.isEmpty) {
      return IosExportComplianceInspection(
        projectPath: projectPath,
        state: IosExportComplianceState.noIosProject,
      );
    }

    final checks = <IosPlistComplianceCheck>[];
    for (final file in targetFiles) {
      checks.add(await _inspectPlistFile(projectPath, file));
    }

    if (checks.any((c) => c.state == IosExportComplianceState.invalidPlist)) {
      final invalid = checks.firstWhere(
        (c) => c.state == IosExportComplianceState.invalidPlist,
      );
      return IosExportComplianceInspection(
        projectPath: projectPath,
        state: IosExportComplianceState.invalidPlist,
        files: checks,
        error: invalid.error,
      );
    }
    if (checks.any((c) => c.isMissing)) {
      return IosExportComplianceInspection(
        projectPath: projectPath,
        state: IosExportComplianceState.missing,
        files: checks,
      );
    }
    if (checks.any((c) => c.state == IosExportComplianceState.declaredTrue)) {
      return IosExportComplianceInspection(
        projectPath: projectPath,
        state: IosExportComplianceState.declaredTrue,
        files: checks,
      );
    }
    return IosExportComplianceInspection(
      projectPath: projectPath,
      state: IosExportComplianceState.declaredFalse,
      files: checks,
    );
  }

  /// Adds `<key>ITSAppUsesNonExemptEncryption</key><false/>` ONLY to target
  /// `Info.plist` files in [projectPath] that do not already declare the key.
  Future<IosExportComplianceFixResult> fixProject(String projectPath) async {
    final inspection = await inspectProject(projectPath);
    if (inspection.state == IosExportComplianceState.noIosProject) {
      return IosExportComplianceFixResult(
        projectPath: projectPath,
        status: IosExportComplianceFixStatus.noIosProject,
        message: 'Dự án chưa có ios/Runner/Info.plist.',
      );
    }
    if (inspection.state == IosExportComplianceState.invalidPlist) {
      return IosExportComplianceFixResult(
        projectPath: projectPath,
        status: IosExportComplianceFixStatus.failed,
        message:
            'Không đọc được Info.plist: ${inspection.error ?? 'định dạng không hợp lệ'}.',
      );
    }

    final alreadyDeclared = inspection.files
        .where((file) => file.isDeclared)
        .map((file) => file.relativePath)
        .toList(growable: false);
    final missing = inspection.missingFiles;

    if (missing.isEmpty) {
      final valueLabel =
          inspection.state == IosExportComplianceState.declaredTrue
          ? 'true'
          : 'false';
      return IosExportComplianceFixResult(
        projectPath: projectPath,
        status: IosExportComplianceFixStatus.alreadyDeclared,
        alreadyDeclaredFiles: alreadyDeclared,
        message:
            'Đã khai báo $iosExportComplianceKey ($valueLabel), giữ nguyên.',
      );
    }

    final modified = <String>[];
    final errors = <String>[];
    for (final item in missing) {
      try {
        final file = File(item.absolutePath);
        final bytes = file.readAsBytesSync();
        if (_isBinaryPlist(bytes)) {
          await _patchBinaryPlistWithPlistBuddy(file.path);
        } else {
          final original = file.readAsStringSync();
          final updated = insertExportComplianceIntoXmlPlist(original);
          if (updated == null) {
            errors.add('${item.relativePath}: không tìm thấy </dict> hợp lệ.');
            continue;
          }
          // Validate XML structure strictly before touching disk.
          XmlDocument.parse(updated);
          final tmp = File('${file.path}.amc_tmp');
          tmp.writeAsStringSync(updated);
          tmp.renameSync(file.path);
        }
        modified.add(item.relativePath);
      } catch (error) {
        errors.add('${item.relativePath}: $error');
      }
    }

    if (errors.isNotEmpty) {
      return IosExportComplianceFixResult(
        projectPath: projectPath,
        status: IosExportComplianceFixStatus.failed,
        modifiedFiles: modified,
        alreadyDeclaredFiles: alreadyDeclared,
        message: 'Lỗi cập nhật Export Compliance: ${errors.join('; ')}',
      );
    }

    return IosExportComplianceFixResult(
      projectPath: projectPath,
      status: IosExportComplianceFixStatus.fixed,
      modifiedFiles: modified,
      alreadyDeclaredFiles: alreadyDeclared,
      message:
          'Đã thêm $iosExportComplianceKey=false vào ${modified.join(', ')}.',
    );
  }

  /// Scans and fixes all unique [projectPaths] whose `Info.plist` omits
  /// `ITSAppUsesNonExemptEncryption`.
  Future<IosExportComplianceBatchResult> fixProjects(
    Iterable<String> projectPaths,
  ) async {
    final seen = <String>{};
    final results = <IosExportComplianceFixResult>[];

    for (final rawPath in projectPaths) {
      final trimmed = rawPath.trim();
      if (trimmed.isEmpty) continue;
      final normalized = p.normalize(trimmed);
      if (!seen.add(Platform.isWindows ? normalized.toLowerCase() : normalized)) {
        continue;
      }
      if (!Directory(normalized).existsSync()) continue;
      results.add(await fixProject(normalized));
    }

    return IosExportComplianceBatchResult(results: results);
  }

  /// Inserts `<key>ITSAppUsesNonExemptEncryption</key>\n<false/>` right before
  /// the closing `</dict>` of the root `<plist>`, matching the file's
  /// indentation style (tabs or spaces). Returns null if the XML structure is
  /// invalid or already contains the key.
  static String? insertExportComplianceIntoXmlPlist(String source) {
    final existingState = inspectXmlPlistSource(source);
    if (existingState != IosExportComplianceState.missing) return null;

    final closeDictMatches = RegExp(
      r'([ \t]*)</dict>',
      caseSensitive: false,
    ).allMatches(source).toList();
    if (closeDictMatches.isEmpty) return null;

    final lastClose = closeDictMatches.last;
    final lineBreak = source.contains('\r\n') ? '\r\n' : '\n';
    final keyIndentMatch = RegExp(
      r'^([ \t]+)<key>',
      multiLine: true,
    ).firstMatch(source);
    final indent = keyIndentMatch?.group(1) ?? '\t';
    final insertion =
        '$indent<key>$iosExportComplianceKey</key>$lineBreak'
        '$indent<false/>$lineBreak';

    final prefix = source.substring(0, lastClose.start);
    final needsLeadingNewline =
        prefix.isNotEmpty && !prefix.endsWith('\n') && !prefix.endsWith('\r');
    final updated =
        '$prefix${needsLeadingNewline ? lineBreak : ''}$insertion${source.substring(lastClose.start)}';

    try {
      XmlDocument.parse(updated);
      return updated;
    } on XmlException {
      return null;
    }
  }

  /// Parses an XML Info.plist source string and checks top-level
  /// `ITSAppUsesNonExemptEncryption`.
  static IosExportComplianceState inspectXmlPlistSource(String source) {
    try {
      final doc = XmlDocument.parse(source);
      final rootPlist = doc.rootElement;
      if (rootPlist.name.local != 'plist') {
        return IosExportComplianceState.invalidPlist;
      }
      final topDict = rootPlist.childElements
          .where((element) => element.name.local == 'dict')
          .firstOrNull;
      if (topDict == null) {
        return IosExportComplianceState.invalidPlist;
      }

      final children = topDict.childElements.toList(growable: false);
      for (var i = 0; i < children.length; i++) {
        final node = children[i];
        if (node.name.local == 'key' &&
            node.innerText.trim() == iosExportComplianceKey) {
          if (i + 1 < children.length) {
            final valueNode = children[i + 1];
            if (valueNode.name.local == 'true') {
              return IosExportComplianceState.declaredTrue;
            }
            if (valueNode.name.local == 'false') {
              return IosExportComplianceState.declaredFalse;
            }
            final text = valueNode.innerText.trim().toLowerCase();
            if (text == 'true' || text == 'yes' || text == '1') {
              return IosExportComplianceState.declaredTrue;
            }
            if (text == 'false' || text == 'no' || text == '0') {
              return IosExportComplianceState.declaredFalse;
            }
          }
          return IosExportComplianceState.invalidPlist;
        }
      }
      return IosExportComplianceState.missing;
    } on XmlException {
      return IosExportComplianceState.invalidPlist;
    }
  }

  Future<List<File>> _discoverTargetPlists(String projectPath) async {
    final runnerDir = Directory(p.join(projectPath, 'ios', 'Runner'));
    if (!runnerDir.existsSync()) return const [];

    final files = <File>[];
    final primary = File(p.join(runnerDir.path, 'Info.plist'));
    if (primary.existsSync()) {
      files.add(primary);
    }

    // Also inspect flavor Info plists (e.g. Info-Dev.plist, Info-Prod.plist)
    // while strictly skipping GoogleService-Info.plist and non-app plists.
    try {
      final extras = <File>[];
      for (final entity in runnerDir.listSync(followLinks: false)) {
        if (entity is! File) continue;
        final base = p.basename(entity.path);
        final lower = base.toLowerCase();
        if (lower == 'info.plist') continue;
        if (!lower.endsWith('.plist')) continue;
        if (lower.contains('googleservice') ||
            lower.contains('exportoptions') ||
            lower.contains('entitlements') ||
            lower.contains('privacyinfo')) {
          continue;
        }
        if (!lower.startsWith('info') && !lower.endsWith('info.plist')) {
          continue;
        }
        if (_looksLikeAppBundlePlist(entity)) {
          extras.add(entity);
        }
      }
      extras.sort((a, b) => a.path.compareTo(b.path));
      files.addAll(extras);
    } on FileSystemException {
      // Keep primary Info.plist even if listing extras fails.
    }
    return files;
  }

  bool _looksLikeAppBundlePlist(File file) {
    try {
      final bytes = file.readAsBytesSync();
      if (_isBinaryPlist(bytes)) return false;
      final source = file.readAsStringSync();
      return source.contains('CFBundleIdentifier') ||
          source.contains('CFBundleShortVersionString') ||
          source.contains('CFBundleExecutable');
    } catch (_) {
      return false;
    }
  }

  Future<IosPlistComplianceCheck> _inspectPlistFile(
    String projectPath,
    File file,
  ) async {
    final rel = p
        .relative(file.path, from: projectPath)
        .replaceAll(r'\', '/');
    try {
      final bytes = file.readAsBytesSync();
      if (_isBinaryPlist(bytes)) {
        return await _inspectBinaryPlist(rel, file.path);
      }
      final source = file.readAsStringSync();
      final state = inspectXmlPlistSource(source);
      return IosPlistComplianceCheck(
        relativePath: rel,
        absolutePath: file.path,
        state: state,
        error: state == IosExportComplianceState.invalidPlist
            ? 'XML Info.plist không hợp lệ.'
            : null,
      );
    } catch (error) {
      return IosPlistComplianceCheck(
        relativePath: rel,
        absolutePath: file.path,
        state: IosExportComplianceState.invalidPlist,
        error: error.toString(),
      );
    }
  }

  bool _isBinaryPlist(List<int> bytes) {
    if (bytes.length < 8) return false;
    const magic = [0x62, 0x70, 0x6C, 0x69, 0x73, 0x74, 0x30, 0x30]; // bplist00
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }

  Future<IosPlistComplianceCheck> _inspectBinaryPlist(
    String relativePath,
    String absolutePath,
  ) async {
    if (!Platform.isMacOS) {
      return IosPlistComplianceCheck(
        relativePath: relativePath,
        absolutePath: absolutePath,
        state: IosExportComplianceState.invalidPlist,
        error: 'Binary Info.plist chỉ hỗ trợ xử lý trên macOS.',
      );
    }
    final result = await Process.run('/usr/libexec/PlistBuddy', [
      '-c',
      'Print :$iosExportComplianceKey',
      absolutePath,
    ]);
    if (result.exitCode != 0) {
      final combined = '${result.stdout}${result.stderr}';
      if (combined.contains('Does Not Exist')) {
        return IosPlistComplianceCheck(
          relativePath: relativePath,
          absolutePath: absolutePath,
          state: IosExportComplianceState.missing,
        );
      }
      return IosPlistComplianceCheck(
        relativePath: relativePath,
        absolutePath: absolutePath,
        state: IosExportComplianceState.invalidPlist,
        error: combined.trim(),
      );
    }
    final value = result.stdout.toString().trim().toLowerCase();
    return IosPlistComplianceCheck(
      relativePath: relativePath,
      absolutePath: absolutePath,
      state: value == 'true' || value == 'yes' || value == '1'
          ? IosExportComplianceState.declaredTrue
          : IosExportComplianceState.declaredFalse,
    );
  }

  Future<void> _patchBinaryPlistWithPlistBuddy(String absolutePath) async {
    if (!Platform.isMacOS) {
      throw const FileSystemException(
        'Binary Info.plist chỉ hỗ trợ sửa trên macOS.',
      );
    }
    final addResult = await Process.run('/usr/libexec/PlistBuddy', [
      '-c',
      'Add :$iosExportComplianceKey bool false',
      absolutePath,
    ]);
    if (addResult.exitCode != 0) {
      throw ProcessException(
        '/usr/libexec/PlistBuddy',
        ['-c', 'Add :$iosExportComplianceKey bool false', absolutePath],
        '${addResult.stdout}${addResult.stderr}'.trim(),
        addResult.exitCode,
      );
    }
    final lintResult = await Process.run('/usr/bin/plutil', [
      '-lint',
      absolutePath,
    ]);
    if (lintResult.exitCode != 0) {
      throw ProcessException(
        '/usr/bin/plutil',
        ['-lint', absolutePath],
        '${lintResult.stdout}${lintResult.stderr}'.trim(),
        lintResult.exitCode,
      );
    }
  }
}
