import 'dart:convert';

import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_log_sanitizer.dart';
import 'package:crypto/crypto.dart';

/// Deterministic multi-stage classifier for Android, iOS, Flutter, and Fastlane
/// release failures.
///
/// Evaluation order is strictly enforced:
/// 1. **Exclusion Guard** (store upload permissions, signing credentials,
///    store account/review policy). Never auto-fixed, always recorded.
/// 2. **Known Auto-Healable Rules** (duplicate build numbers, CocoaPods/Podfile,
///    Gradle cache/daemon/build, Flutter/Dart, Fastlane environment).
/// 3. **Fallback** (`unknownSourceOrBuild`) eligible for Tier 2 AI diagnosis.
class ReleaseErrorClassifier {
  const ReleaseErrorClassifier();

  ReleaseErrorDiagnosis classify({
    required String output,
    ReleaseHealPlatform platform = ReleaseHealPlatform.unknown,
    String stepLabel = '',
    String command = '',
    int? exitCode,
    String? errorMessage,
  }) {
    final combinedRaw = [
      if (errorMessage != null && errorMessage.trim().isNotEmpty) errorMessage,
      output,
    ].join('\n');
    final sanitized = ReleaseLogSanitizer.sanitize(combinedRaw);
    final lines = sanitized
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    // -----------------------------------------------------------------------
    // STAGE 0: ARF ARCHIVE VERSION MISMATCH (PARALLEL BUMP)
    // -----------------------------------------------------------------------
    // Check before signing exclusions because `flutter build ipa` in ARF runs
    // with `check: false` and may print `exportArchive No signing certificate
    // "iOS Distribution" found` even after Runner.xcarchive succeeded.
    final arfMismatch = _matchLines(lines, _arfArchiveMismatchPatterns);
    if (arfMismatch.isNotEmpty) {
      return ReleaseErrorDiagnosis(
        category: ReleaseErrorCategory.unknownSourceOrBuild,
        ruleId: 'arf_archive_version_mismatch',
        fingerprint: _fingerprint('arf_archive_version_mismatch', arfMismatch),
        title: 'Archive iOS lệch version/build so với kỳ vọng',
        summary:
            'File Runner.xcarchive đã được build nhưng version/build trong archive khác với version ARF đọc lúc bắt đầu (thường do pubspec.yaml vừa được luồng Android tăng song song).',
        isExcluded: true,
        exclusionReason:
            'Không cần vá code: Runner.xcarchive đã được build xong — hãy mở trực tiếp trong Xcode Organizer hoặc chạy lại ARF sau khi pubspec.yaml đã chốt version.',
        matchedLines: arfMismatch.take(6).toList(),
        suggestedTier: 0,
      );
    }

    // -----------------------------------------------------------------------
    // STAGE 1: EXCLUSION GUARD (ALWAYS RUNS FIRST)
    // -----------------------------------------------------------------------
    for (final rule in _exclusionRules) {
      final matched = _matchLines(lines, rule.patterns);
      if (matched.isEmpty) continue;
      return ReleaseErrorDiagnosis(
        category: rule.category,
        ruleId: rule.ruleId,
        fingerprint: _fingerprint(rule.ruleId, matched),
        title: rule.title,
        summary: rule.summary,
        isExcluded: true,
        exclusionReason: rule.exclusionReason,
        matchedLines: matched.take(6).toList(),
        suggestedTier: 0,
      );
    }

    // -----------------------------------------------------------------------
    // STAGE 2: DETERMINISTIC RULES (TIER 1 PLAYBOOKS & TYPED TIER 2)
    // -----------------------------------------------------------------------
    for (final rule in _knownRules) {
      if (rule.platform != null &&
          platform != ReleaseHealPlatform.unknown &&
          rule.platform != platform) {
        continue;
      }
      final matched = _matchLines(lines, rule.patterns);
      if (matched.isEmpty) continue;
      final metadata = _extractMetadata(sanitized, rule.ruleId);
      return ReleaseErrorDiagnosis(
        category: rule.category,
        ruleId: rule.ruleId,
        fingerprint: _fingerprint(rule.ruleId, matched),
        title: rule.title,
        summary: rule.summary,
        isExcluded: false,
        matchedLines: matched.take(8).toList(),
        suggestedTier: rule.suggestedTier,
        extractedMetadata: metadata,
      );
    }

    // -----------------------------------------------------------------------
    // STAGE 3: FALLBACK (UNKNOWN SOURCE/BUILD ERROR -> TIER 2 AI ELIGIBLE)
    // -----------------------------------------------------------------------
    final fallbackMatched = _extractFallbackErrorLines(lines);
    final metadata = _extractMetadata(sanitized, 'unknown_build_error');
    final inferredCategory = _inferFallbackCategory(
      sanitized: sanitized,
      platform: platform,
      stepLabel: stepLabel,
      command: command,
    );
    return ReleaseErrorDiagnosis(
      category: inferredCategory,
      ruleId: 'unknown_${inferredCategory.name}',
      fingerprint: _fingerprint(
        'unknown_${inferredCategory.name}',
        fallbackMatched,
      ),
      title: 'Lỗi build / lệnh release chưa có rule cố định',
      summary: fallbackMatched.isNotEmpty
          ? fallbackMatched.first
          : 'Lệnh "$stepLabel" dừng với exit code ${exitCode ?? -1}.',
      isExcluded: false,
      matchedLines: fallbackMatched.take(8).toList(),
      suggestedTier: 2,
      extractedMetadata: metadata,
    );
  }

  List<String> _matchLines(List<String> lines, List<RegExp> patterns) {
    final matched = <String>[];
    for (final line in lines) {
      if (patterns.any((pattern) => pattern.hasMatch(line))) {
        matched.add(line);
      }
    }
    return matched;
  }

  List<String> _extractFallbackErrorLines(List<String> lines) {
    final pattern = RegExp(
      r'(error:|exception|failure:|\[!\]|failed|fatal:)',
      caseSensitive: false,
    );
    final hits = lines.where(pattern.hasMatch).toList();
    if (hits.isNotEmpty) {
      return hits.length > 8 ? hits.sublist(hits.length - 8) : hits;
    }
    return lines.length > 5 ? lines.sublist(lines.length - 5) : lines;
  }

  ReleaseErrorCategory _inferFallbackCategory({
    required String sanitized,
    required ReleaseHealPlatform platform,
    required String stepLabel,
    required String command,
  }) {
    final lower = '$stepLabel $command $sanitized'.toLowerCase();
    if (lower.contains('podfile') ||
        lower.contains('cocoapods') ||
        lower.contains('xcodebuild')) {
      return ReleaseErrorCategory.cocoapodsPodfile;
    }
    if (lower.contains('gradle') ||
        lower.contains('gradlew') ||
        lower.contains('build.gradle')) {
      return ReleaseErrorCategory.gradleBuild;
    }
    if (lower.contains('fastlane') || lower.contains('bundler')) {
      return ReleaseErrorCategory.fastlaneEnvironment;
    }
    if (lower.contains('.dart:') || lower.contains('pubspec')) {
      return ReleaseErrorCategory.flutterPubOrCodegen;
    }
    if (platform == ReleaseHealPlatform.android && lower.contains('aab')) {
      return ReleaseErrorCategory.gradleBuild;
    }
    return ReleaseErrorCategory.unknownSourceOrBuild;
  }

  Map<String, String> _extractMetadata(String text, String ruleId) {
    final meta = <String, String>{};

    final playCode = RegExp(
      r'version\s*code\s*(\d+)\s*has already been used',
      caseSensitive: false,
    ).firstMatch(text);
    if (playCode != null) {
      meta['conflictingVersionCode'] = playCode.group(1)!;
    }

    final iosBuild = RegExp(
      r'CFBundleVersion.*?["\x27]?(\d+)["\x27]?\s*(?:must be higher|has already|is already)',
      caseSensitive: false,
    ).firstMatch(text);
    if (iosBuild != null) {
      meta['conflictingBuildNumber'] = iosBuild.group(1)!;
    }

    final gradleTask = RegExp(
      r"Execution failed for task '([^']+)'",
    ).firstMatch(text);
    if (gradleTask != null) {
      meta['failedTask'] = gradleTask.group(1)!;
    }

    final dartError = RegExp(
      r'(lib/[^\s:]+\.dart):(\d+):(\d+):',
    ).firstMatch(text);
    if (dartError != null) {
      meta['dartErrorFile'] = dartError.group(1)!;
      meta['dartErrorLine'] = dartError.group(2)!;
    }

    final missingPod = RegExp(
      r'Unable to find a specification for `([^`]+)`',
    ).firstMatch(text);
    if (missingPod != null) {
      meta['missingPod'] = missingPod.group(1)!;
    }

    final missingModule = RegExp(
      r"(?:No such module|Module) '([^']+)'",
    ).firstMatch(text);
    if (missingModule != null) {
      meta['missingModule'] = missingModule.group(1)!;
    }

    return meta;
  }

  String _fingerprint(String ruleId, List<String> matchedLines) {
    final normalizedSample = matchedLines
        .take(3)
        .map(
          (line) => line
              .toLowerCase()
              .replaceAll(RegExp(r'\b\d+\b'), '<n>')
              .replaceAll(RegExp(r'/[^\s:]+/'), '<path>/')
              .replaceAll(RegExp(r'[a-z]:\\[^\s:]+\\'), '<path>\\')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim(),
        )
        .join('|');
    final digest = sha256
        .convert(utf8.encode('$ruleId::$normalizedSample'))
        .toString();
    return digest.substring(0, 16);
  }
}

class _ExclusionRule {
  const _ExclusionRule({
    required this.ruleId,
    required this.category,
    required this.title,
    required this.summary,
    required this.exclusionReason,
    required this.patterns,
  });

  final String ruleId;
  final ReleaseErrorCategory category;
  final String title;
  final String summary;
  final String exclusionReason;
  final List<RegExp> patterns;
}

class _KnownRule {
  const _KnownRule({
    required this.ruleId,
    required this.category,
    required this.title,
    required this.summary,
    required this.suggestedTier,
    required this.patterns,
    this.platform,
  });

  final String ruleId;
  final ReleaseErrorCategory category;
  final String title;
  final String summary;
  final int suggestedTier;
  final List<RegExp> patterns;
  final ReleaseHealPlatform? platform;
}

final List<RegExp> _arfArchiveMismatchPatterns = [
  RegExp(r'Archive sai thông tin:', caseSensitive: false),
];

final List<_ExclusionRule> _exclusionRules = [
  // ---- STORE UPLOAD PERMISSIONS (GOOGLE PLAY) ----
  _ExclusionRule(
    ruleId: 'play_store_permission_denied',
    category: ReleaseErrorCategory.storePermissionExcluded,
    title: 'Lỗi quyền upload Google Play (CH Play)',
    summary:
        'Service account hoặc tài khoản không có quyền truy cập/upload lên Google Play Console.',
    exclusionReason:
        'Loại trừ tự sửa: đây là lỗi phân quyền trên Google Play Console, cần cấp quyền cho service account.',
    patterns: [
      RegExp(r'The caller does not have permission', caseSensitive: false),
      RegExp(r'Google::Apis::ClientError:\s*(?:forbidden|unauthorized)', caseSensitive: false),
      RegExp(r'insufficientPermissions|Insufficient Permission', caseSensitive: false),
      RegExp(r'HTTP\s*40[13]\b.*(?:play|androidpublisher|google)', caseSensitive: false),
      RegExp(r'service account does not have access', caseSensitive: false),
      RegExp(r'You must be an account owner', caseSensitive: false),
      RegExp(r'Invalid JWT Signature|invalid_grant', caseSensitive: false),
      RegExp(r'APK/Bundle is not allowed for this package', caseSensitive: false),
      RegExp(r'Package not found:.*(?:permission|access)', caseSensitive: false),
      RegExp(
        r'Only releases with status draft may be created on draft app',
        caseSensitive: false,
      ),
    ],
  ),

  // ---- STORE UPLOAD PERMISSIONS (APP STORE CONNECT / APPLE) ----
  _ExclusionRule(
    ruleId: 'apple_store_permission_denied',
    category: ReleaseErrorCategory.storePermissionExcluded,
    title: 'Lỗi quyền upload App Store Connect',
    summary:
        'API key / tài khoản Apple không đủ quyền hoặc chưa hoàn tất thỏa thuận pháp lý trên App Store Connect.',
    exclusionReason:
        'Loại trừ tự sửa: đây là lỗi quyền/tài khoản App Store Connect, cần kiểm tra vai trò API key hoặc thỏa thuận Apple.',
    patterns: [
      RegExp(r'Bundle ID not accessible with this API key', caseSensitive: false),
      RegExp(
        r'\b(?:NOT_AUTHORIZED|INSUFFICIENT_PERMISSIONS|FORBIDDEN_ERROR)\b',
        caseSensitive: false,
      ),
      RegExp(
        r'Authentication credentials are missing or invalid',
        caseSensitive: false,
      ),
      RegExp(
        r'App Store Connect.*(?:401|403|Forbidden|Unauthorized)',
        caseSensitive: false,
      ),
      RegExp(
        r'You must first sign the relevant schedule|Paid Applications Agreement|Apple Developer Program License Agreement',
        caseSensitive: false,
      ),
      RegExp(
        r'Invalid API key|The provided entity includes a relationship with an invalid value.*role',
        caseSensitive: false,
      ),
      RegExp(r'App-specific password.*required|Two-factor authentication', caseSensitive: false),
    ],
  ),

  // ---- SIGNING / KEYSTORE / CERTIFICATE CREDENTIALS ----
  _ExclusionRule(
    ruleId: 'signing_or_keystore_error',
    category: ReleaseErrorCategory.signingOrCredentialExcluded,
    title: 'Lỗi chứng chỉ ký / Keystore / Provisioning',
    summary:
        'Sai mật khẩu keystore, sai upload key hoặc thiếu chứng chỉ Apple Distribution / Provisioning Profile.',
    exclusionReason:
        'Loại trừ tự sửa: AMC không tự ý tạo mới hoặc ghi đè keystore, chứng chỉ ký hay provisioning profile.',
    patterns: [
      RegExp(r'Keystore was tampered with, or password was incorrect', caseSensitive: false),
      RegExp(r'Failed to read key .* from store', caseSensitive: false),
      RegExp(r'signed with the wrong key', caseSensitive: false),
      RegExp(r'upload certificate.*does not match|SHA1:.*expected.*actual', caseSensitive: false),
      RegExp(r'Keychain chưa có Apple Distribution certificate', caseSensitive: false),
      RegExp(r'Distribution certificate/private key is missing', caseSensitive: false),
      RegExp(r'No signing certificate "(?:Apple|iPhone|iOS) Distribution" found', caseSensitive: false),
      RegExp(r'No profiles for .* were found|Provisioning profile .* doesn.t match', caseSensitive: false),
      RegExp(r'requires a provisioning profile with the .* features', caseSensitive: false),
      RegExp(r'Code Signing Error:', caseSensitive: false),
    ],
  ),

  // ---- STORE POLICY / REVIEW STATE ----
  _ExclusionRule(
    ruleId: 'store_policy_or_review_block',
    category: ReleaseErrorCategory.storePolicyOrReviewExcluded,
    title: 'Chặn bởi trạng thái/chính sách trên Store',
    summary:
        'Ứng dụng đang bị giới hạn trạng thái hoặc có hồ sơ duyệt đang chờ trên Store.',
    exclusionReason:
        'Loại trừ tự sửa: cần thao tác trực tiếp trên Google Play Console hoặc App Store Connect.',
    patterns: [
      RegExp(r'app has been suspended|account is terminated', caseSensitive: false),
      RegExp(r'App đang có hồ sơ duyệt trên App Store Connect', caseSensitive: false),
      RegExp(r'AMC_REVIEW_BLOCK:', caseSensitive: false),
    ],
  ),
];

final List<_KnownRule> _knownRules = [
  // ---- DUPLICATE BUILD FROM STORE (TIER 1) ----
  _KnownRule(
    ruleId: 'play_duplicate_version_code',
    category: ReleaseErrorCategory.storeDuplicateBuild,
    platform: ReleaseHealPlatform.android,
    title: 'Trùng versionCode trên CH Play',
    summary:
        'Version code hiện tại đã được sử dụng trên Google Play. Cần tự tăng versionCode, build lại AAB và upload.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'Version code \d+ has already been used', caseSensitive: false),
      RegExp(r'APK specifies a version code that has already been used', caseSensitive: false),
      RegExp(r'You need to use a different version code', caseSensitive: false),
      RegExp(r'versionCode.*already exists', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'ios_duplicate_build_number',
    category: ReleaseErrorCategory.storeDuplicateBuild,
    platform: ReleaseHealPlatform.ios,
    title: 'Trùng build number trên App Store Connect / TestFlight',
    summary:
        'Build number đã tồn tại trên Apple (ITMS-90189). Cần tự tăng build number, build lại IPA và upload.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'ITMS-90189|Redundant Binary Upload', caseSensitive: false),
      RegExp(r'CFBundleVersion.*must be higher than previously uploaded', caseSensitive: false),
      RegExp(r'Build number already exists on Apple', caseSensitive: false),
      RegExp(r'Another release used this build number', caseSensitive: false),
      RegExp(r'Build number đã được lần release khác sử dụng trên Apple', caseSensitive: false),
      RegExp(r'already exists with the same version.*build', caseSensitive: false),
    ],
  ),

  // ---- COCOAPODS / PODFILE (TIER 1 & TIER 2) ----
  _KnownRule(
    ruleId: 'pod_lock_out_of_sync',
    category: ReleaseErrorCategory.cocoapodsPodfile,
    platform: ReleaseHealPlatform.ios,
    title: 'Podfile.lock lệch với thư mục Pods',
    summary:
        'Sandbox Pods chưa đồng bộ với Podfile.lock. Có thể tự chạy flutter pub get và pod install --repo-update.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'The sandbox is not in sync with the Podfile\.lock', caseSensitive: false),
      RegExp(r'diff: /Podfile\.lock: No such file or directory', caseSensitive: false),
      RegExp(r'Manifest\.lock.*No such file or directory', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'pod_repo_outdated',
    category: ReleaseErrorCategory.cocoapodsPodfile,
    platform: ReleaseHealPlatform.ios,
    title: 'CocoaPods không tìm thấy spec / repo cũ',
    summary:
        'CocoaPods repo cục bộ bị cũ hoặc không giải được phiên bản pod. Thử cập nhật spec repo và pod install.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'CocoaPods could not find compatible versions for pod', caseSensitive: false),
      RegExp(r'Unable to find a specification for', caseSensitive: false),
      RegExp(r'You should run `pod repo update`', caseSensitive: false),
      RegExp(r'Error running pod install', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'pod_encoding_utf8',
    category: ReleaseErrorCategory.cocoapodsPodfile,
    platform: ReleaseHealPlatform.ios,
    title: 'Lỗi bảng mã UTF-8 khi chạy CocoaPods',
    summary:
        'CocoaPods yêu cầu môi trường UTF-8 (LANG/LC_ALL=en_US.UTF-8).',
    suggestedTier: 1,
    patterns: [
      RegExp(r'Unicode Normalization not appropriate for ASCII-8BIT', caseSensitive: false),
      RegExp(r'CocoaPods requires your terminal to be using UTF-8', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'pod_deployment_target_or_sandbox',
    category: ReleaseErrorCategory.cocoapodsPodfile,
    platform: ReleaseHealPlatform.ios,
    title: 'Lỗi cấu hình Podfile / Deployment Target / Xcode Sandbox',
    summary:
        'Podfile hoặc thiết lập Xcode project (deployment target / user script sandboxing) cần chỉnh sửa cấu hình.',
    suggestedTier: 2,
    patterns: [
      RegExp(r'required a higher minimum deployment target', caseSensitive: false),
      RegExp(r'deployment target .* is set to .*, but the range of supported', caseSensitive: false),
      RegExp(r'ENABLE_USER_SCRIPT_SANDBOXING|Sandbox: rsync.*deny', caseSensitive: false),
      RegExp(r'Invalid `Podfile` file', caseSensitive: false),
      RegExp(r'Cycle inside Runner', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'xcode_module_or_script_phase',
    category: ReleaseErrorCategory.cocoapodsPodfile,
    platform: ReleaseHealPlatform.ios,
    title: 'Lỗi thiếu module Xcode hoặc Script Phase',
    summary:
        'Xcode không tìm thấy module hoặc lỗi pha build script. Thử flutter clean + pub get + pod install hoặc nhờ AI kiểm tra.',
    suggestedTier: 1,
    patterns: [
      RegExp(r"No such module '[^']+'", caseSensitive: false),
      RegExp(r"Module '[^']+' not found", caseSensitive: false),
      RegExp(r'Command PhaseScriptExecution failed with a nonzero exit code', caseSensitive: false),
    ],
  ),

  // ---- GRADLE (TIER 1 & TIER 2) ----
  _KnownRule(
    ruleId: 'gradle_cache_corrupt',
    category: ReleaseErrorCategory.gradleBuild,
    platform: ReleaseHealPlatform.android,
    title: 'Lỗi cache hoặc lock của Gradle',
    summary:
        'Gradle cache cục bộ bị hỏng hoặc bị khoá tiến trình. Có thể tự dừng daemon, dọn cache dự án và build lại.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'Could not open cp_proj generic class cache', caseSensitive: false),
      RegExp(r'Corrupt serialized resolution result', caseSensitive: false),
      RegExp(r'Timeout waiting to lock', caseSensitive: false),
      RegExp(r'Unexpected lock protocol', caseSensitive: false),
      RegExp(r'Could not create service of type', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'gradle_daemon_oom',
    category: ReleaseErrorCategory.gradleBuild,
    platform: ReleaseHealPlatform.android,
    title: 'Gradle Daemon tràn bộ nhớ (OOM / Metaspace)',
    summary:
        'Gradle daemon hết heap/Metaspace hoặc bị ngắt đột ngột. Có thể dừng daemon, tăng JVM memory trong gradle.properties và build lại.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'Gradle build daemon disappeared unexpectedly', caseSensitive: false),
      RegExp(r'java\.lang\.OutOfMemoryError', caseSensitive: false),
      RegExp(r'Metaspace', caseSensitive: false),
      RegExp(r'Java heap space', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'gradle_wrapper_permission',
    category: ReleaseErrorCategory.gradleBuild,
    platform: ReleaseHealPlatform.android,
    title: 'android/gradlew thiếu quyền thực thi',
    summary:
        'File android/gradlew không có quyền execute. Có thể tự chạy chmod +x android/gradlew.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'gradlew.*Permission denied', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'gradle_config_or_dependency_error',
    category: ReleaseErrorCategory.gradleBuild,
    platform: ReleaseHealPlatform.android,
    title: 'Lỗi cấu hình / dependency Gradle',
    summary:
        'Lỗi trong build.gradle, Manifest merger, xung đột class/Kotlin/SDK/Namespace. Cần phân tích và vá file cấu hình Gradle.',
    suggestedTier: 2,
    patterns: [
      RegExp(r'Execution failed for task', caseSensitive: false),
      RegExp(r'Manifest merger failed', caseSensitive: false),
      RegExp(r'Duplicate class .* found in modules', caseSensitive: false),
      RegExp(r'Namespace not specified', caseSensitive: false),
      RegExp(r'Unsupported class file major version', caseSensitive: false),
      RegExp(r'requires (?:Java|JDK|compileSdk|minSdk)', caseSensitive: false),
      RegExp(r'Kotlin.*incompatible|compiled with an incompatible version of Kotlin', caseSensitive: false),
      RegExp(r'A problem occurred evaluating project|A problem occurred configuring project', caseSensitive: false),
    ],
  ),

  // ---- FLUTTER / DART (TIER 1 & TIER 2) ----
  _KnownRule(
    ruleId: 'flutter_pub_sync_required',
    category: ReleaseErrorCategory.flutterPubOrCodegen,
    title: 'Thiếu đồng bộ Flutter packages (pub get)',
    summary:
        'Packages chưa đồng bộ hoặc file package_config bị lệch. Thử chạy flutter clean & flutter pub get.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'package_config\.json.*(?:not found|does not exist|out of date)', caseSensitive: false),
      RegExp(r'pubspec\.lock.*out of date', caseSensitive: false),
      RegExp(r'Running "flutter pub get" in .* failed', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'dart_compile_error',
    category: ReleaseErrorCategory.flutterPubOrCodegen,
    title: 'Lỗi biên dịch source Dart / Flutter',
    summary:
        'Phát hiện lỗi biên dịch trong mã nguồn Dart. Có thể dùng AI để đọc file lỗi và đề xuất bản vá.',
    suggestedTier: 2,
    patterns: [
      RegExp(r'lib/[^\s:]+\.dart:\d+:\d+:\s*Error:', caseSensitive: false),
      RegExp(r"Target of URI doesn't exist:", caseSensitive: false),
      RegExp(r"The method '[^']+' isn't defined for", caseSensitive: false),
      RegExp(r"Undefined name '[^']+'", caseSensitive: false),
      RegExp(r"A value of type '[^']+' can't be assigned to", caseSensitive: false),
      RegExp(r'Target kernel_snapshot_program failed', caseSensitive: false),
    ],
  ),

  // ---- FASTLANE ENVIRONMENT (TIER 1) ----
  _KnownRule(
    ruleId: 'ios_missing_export_compliance',
    category: ReleaseErrorCategory.fastlaneEnvironment,
    platform: ReleaseHealPlatform.ios,
    title: 'iOS thiếu khai báo Export Compliance (Missing Compliance)',
    summary:
        'ios/Runner/Info.plist chưa khai báo ITSAppUsesNonExemptEncryption nên TestFlight giữ bản build ở trạng thái Missing Compliance. Có thể tự bổ sung ITSAppUsesNonExemptEncryption=false.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'Missing Compliance', caseSensitive: false),
      RegExp(r'Thiếu Export Compliance', caseSensitive: false),
      RegExp(r'Cần hoàn tất Export Compliance', caseSensitive: false),
      RegExp(r'ITSAppUsesNonExemptEncryption', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'fastlane_version_script_parse',
    category: ReleaseErrorCategory.fastlaneEnvironment,
    platform: ReleaseHealPlatform.android,
    title: 'Script cập nhật version không parse được output Fastlane',
    summary:
        'control_ver_code.sh / control_ver_name.sh không đọc được mã version từ output Fastlane (do Fastfile kiểu cũ hoặc thiếu locale UTF-8). Có thể tự đồng bộ trực tiếp vào pubspec.yaml.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'Could not parse version codes', caseSensitive: false),
      RegExp(r'Failed to retrieve version name', caseSensitive: false),
      RegExp(r'Failed to fetch Play Store version code', caseSensitive: false),
      RegExp(r'Failed to read local version code', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'fastlane_locale_utf8',
    category: ReleaseErrorCategory.fastlaneEnvironment,
    title: 'Fastlane yêu cầu locale UTF-8 (LANG / LC_ALL)',
    summary:
        'Môi trường shell chạy Fastlane chưa cấu hình UTF-8 (en_US.UTF-8). Cần chạy lại với LC_ALL=en_US.UTF-8 và LANG=en_US.UTF-8.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'fastlane requires your locale to be set to UTF-8', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'fastlane_bundler_mismatch',
    category: ReleaseErrorCategory.fastlaneEnvironment,
    title: 'Xung đột phiên bản Gem / Bundler của Fastlane',
    summary:
        'Gemfile yêu cầu phiên bản gem khác với môi trường hiện tại. Có thể tự chạy bundle install.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'You have already activated .* but your Gemfile requires', caseSensitive: false),
      RegExp(r'Bundler::GemNotFound', caseSensitive: false),
      RegExp(r'Could not find .* in locally installed gems', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'fastlane_changelog_too_long',
    category: ReleaseErrorCategory.fastlaneEnvironment,
    platform: ReleaseHealPlatform.android,
    title: 'Changelog vượt giới hạn 500 ký tự CH Play',
    summary:
        'Nội dung changelog vượt quá giới hạn ký tự của Google Play. Có thể tự cắt gọn đúng chuẩn và upload lại.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'changelog.*exceeds.*500|maximum length of 500', caseSensitive: false),
      RegExp(r'releaseNotes.*too long|500 characters', caseSensitive: false),
    ],
  ),
  _KnownRule(
    ruleId: 'fastlane_transient_network',
    category: ReleaseErrorCategory.fastlaneEnvironment,
    title: 'Lỗi mạng tạm thời khi gọi Fastlane / Store',
    summary:
        'Kết nối mạng hoặc cổng API bị timeout/502/503 tạm thời. Chỉ tự thử lại an toàn với các bước không gây upload trùng.',
    suggestedTier: 1,
    patterns: [
      RegExp(r'Net::ReadTimeout|Net::OpenTimeout|Faraday::TimeoutError', caseSensitive: false),
      RegExp(r'502 Bad Gateway|503 Service Unavailable|Connection reset by peer', caseSensitive: false),
    ],
  ),
];
