//! Release Auto-Healer classifier, Workspace Guard, and AI Release Note validation.
//! Mirrors `lib/app/modules/release_healer/` and `release_note_generation_service.dart`.

use regex::Regex;
use serde::{Deserialize, Serialize};
use std::sync::LazyLock;

pub const RELEASE_NOTE_SYSTEM_INSTRUCTION: &str = "\
You write concise, warm Vietnamese Google Play release notes for end users. \
Rules: \
1) Start with a friendly thank-you sentence mentioning the app display name. \
2) Summarize user-facing improvements clearly in natural Vietnamese bullet points or short sentences. \
3) NEVER mention internal engineering terms (refactor, API, service, controller, module, database, migration, schema, repository, endpoint, commit, kiến trúc). \
4) End with a polite call-to-action inviting users to update or experience the new version. \
5) Keep total length strictly under 500 characters. Return plain text only without markdown code fences.";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ErrorCategory {
    StoreDuplicateBuild,
    GradleBuild,
    CocoapodsPodfile,
    FlutterPubOrCodegen,
    FastlaneEnvironment,
    UnknownSourceOrBuild,
    StorePermissionExcluded,
    SigningOrCredentialExcluded,
    StorePolicyOrReviewExcluded,
}

impl ErrorCategory {
    pub fn short_code(self) -> &'static str {
        match self {
            Self::StoreDuplicateBuild => "DUPLICATE_BUILD",
            Self::GradleBuild => "GRADLE_BUILD",
            Self::CocoapodsPodfile => "COCOAPODS_PODFILE",
            Self::FlutterPubOrCodegen => "FLUTTER_DART",
            Self::FastlaneEnvironment => "FASTLANE_ENV",
            Self::UnknownSourceOrBuild => "BUILD_UNKNOWN",
            Self::StorePermissionExcluded => "STORE_PERMISSION",
            Self::SigningOrCredentialExcluded => "SIGNING_CREDENTIAL",
            Self::StorePolicyOrReviewExcluded => "STORE_POLICY",
        }
    }

    pub fn is_excluded(self) -> bool {
        matches!(
            self,
            Self::StorePermissionExcluded
                | Self::SigningOrCredentialExcluded
                | Self::StorePolicyOrReviewExcluded
        )
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PlaybookKind {
    AndroidDuplicateVersionCode,
    IosDuplicateBuildNumber,
    GradleCleanCache,
    GradleDaemonOom,
    GradleWrapperChmod,
    PodInstallSync,
    PodRepoUpdate,
    PodUtf8,
    IosCleanPubPod,
    FlutterCleanPubGet,
    FastlaneBundleInstall,
    FastlaneTrimChangelog,
    TransientNetworkRetry,
}

impl PlaybookKind {
    pub fn id(self) -> &'static str {
        match self {
            Self::AndroidDuplicateVersionCode => "pb_android_duplicate_version_code",
            Self::IosDuplicateBuildNumber => "pb_ios_duplicate_build_number",
            Self::GradleCleanCache => "pb_gradle_clean_cache",
            Self::GradleDaemonOom => "pb_gradle_daemon_oom",
            Self::GradleWrapperChmod => "pb_gradle_wrapper_chmod",
            Self::PodInstallSync => "pb_pod_install_sync",
            Self::PodRepoUpdate => "pb_pod_repo_update",
            Self::PodUtf8 => "pb_pod_utf8",
            Self::IosCleanPubPod => "pb_ios_clean_pub_pod",
            Self::FlutterCleanPubGet => "pb_flutter_clean_pub_get",
            Self::FastlaneBundleInstall => "pb_fastlane_bundle_install",
            Self::FastlaneTrimChangelog => "pb_fastlane_trim_changelog",
            Self::TransientNetworkRetry => "pb_transient_network_retry",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::AndroidDuplicateVersionCode => "Tăng versionCode +1 trong pubspec.yaml",
            Self::IosDuplicateBuildNumber => "Tăng iOS build number +1",
            Self::GradleCleanCache => "Xóa android/.gradle, dừng daemon & flutter pub get",
            Self::GradleDaemonOom => "Tăng RAM Gradle daemon (-Xmx4G) & dừng daemon",
            Self::GradleWrapperChmod => "Cấp quyền thực thi android/gradlew",
            Self::PodInstallSync => "Chạy flutter pub get & pod install --repo-update",
            Self::PodRepoUpdate => "Cập nhật CocoaPods repo & pod install",
            Self::PodUtf8 => "Chạy pod install với UTF-8 locale",
            Self::IosCleanPubPod => "Chạy flutter clean, pub get & pod install",
            Self::FlutterCleanPubGet => "Chạy flutter clean & flutter pub get",
            Self::FastlaneBundleInstall => "Chạy bundle install cho Fastlane",
            Self::FastlaneTrimChangelog => "Rút gọn changelog CH Play xuống <= 500 ký tự",
            Self::TransientNetworkRetry => "Chờ 5 giây và chạy lại (lỗi mạng tạm thời)",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Diagnosis {
    pub rule_id: String,
    pub category: ErrorCategory,
    pub tier: u8,
    pub title: String,
    pub summary: String,
    pub excluded: bool,
    pub exclusion_reason: Option<String>,
    pub playbook: Option<PlaybookKind>,
    pub conflict_code: Option<i64>,
}

fn matches_any(re_list: &[&str], text: &str) -> bool {
    re_list
        .iter()
        .any(|pat| Regex::new(&format!("(?i){pat}")).is_ok_and(|re| re.is_match(text)))
}

pub fn classify_error(log: &str, platform: &str, is_upload_step: bool) -> Diagnosis {
    // 1. Tier 0 Exclusion Guard — NEVER auto-fix permissions, signing, or store policy blocks.
    if matches_any(
        &[
            r"The caller does not have permission",
            r"Google::Apis::ClientError:\s*(forbidden|unauthorized)",
            r"insufficientPermissions",
            r"HTTP 40[13].*(play|androidpublisher|google)",
            r"service account does not have access",
            r"You must be an account owner",
            r"Invalid JWT Signature|invalid_grant",
            r"APK/Bundle is not allowed for this package",
            r"Only releases with status draft may be created on draft app",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "play_store_permission_denied".into(),
            category: ErrorCategory::StorePermissionExcluded,
            tier: 0,
            title: "Thiếu quyền Google Play Console".into(),
            summary: "Service account chưa có quyền phát hành hoặc trạng thái app bị chặn.".into(),
            excluded: true,
            exclusion_reason: Some("Quyền Store — loại trừ khỏi tự sửa".into()),
            playbook: None,
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"Bundle ID not accessible with this API key",
            r"NOT_AUTHORIZED|INSUFFICIENT_PERMISSIONS|FORBIDDEN_ERROR",
            r"Authentication credentials are missing or invalid",
            r"App Store Connect.*(401|403|Forbidden|Unauthorized)",
            r"Paid Applications Agreement|Apple Developer Program License Agreement",
            r"Invalid API key",
            r"App-specific password.*required|Two-factor authentication",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "apple_store_permission_denied".into(),
            category: ErrorCategory::StorePermissionExcluded,
            tier: 0,
            title: "Thiếu quyền App Store Connect".into(),
            summary: "API key không đủ quyền hoặc cần xác nhận thỏa thuận Apple Developer.".into(),
            excluded: true,
            exclusion_reason: Some("Quyền App Store — loại trừ khỏi tự sửa".into()),
            playbook: None,
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"Keystore was tampered with, or password was incorrect",
            r"Failed to read key .* from store",
            r"signed with the wrong key",
            r"upload certificate.*does not match|SHA1:.*expected.*actual",
            r#"No signing certificate "(Apple|iPhone) Distribution" found"#,
            r"No profiles for .* were found",
            r"Code Signing Error:",
            r"provisioning profile",
            r"keystore not found",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "signing_or_keystore_error".into(),
            category: ErrorCategory::SigningOrCredentialExcluded,
            tier: 0,
            title: "Lỗi ký số / Keystore / Provisioning".into(),
            summary: "Sai mật khẩu keystore, thiếu certificate hoặc provisioning profile.".into(),
            excluded: true,
            exclusion_reason: Some("Ký số / bí mật — tuyệt đối không tự sửa".into()),
            playbook: None,
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"app has been suspended|account is terminated",
            r"App đang có hồ sơ duyệt trên App Store Connect",
            r"AMC_REVIEW_BLOCK:",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "store_policy_or_review_block".into(),
            category: ErrorCategory::StorePolicyOrReviewExcluded,
            tier: 0,
            title: "Store đang chặn duyệt / chính sách".into(),
            summary: "Ứng dụng đang có bản chờ duyệt hoặc vướng chính sách store.".into(),
            excluded: true,
            exclusion_reason: Some("Chính sách / Review Store — cần xử lý thủ công".into()),
            playbook: None,
            conflict_code: None,
        };
    }

    // 2. Known Tier 1 Playbooks & Tier 2 rules.
    static DUP_ANDROID: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?i)(?:Version code\s+(\d+)\s+has already been used|versionCode\s*[:=]?\s*(\d+).*already exists)").unwrap()
    });
    if let Some(cap) = DUP_ANDROID.captures(log) {
        let code = cap
            .get(1)
            .or_else(|| cap.get(2))
            .and_then(|m| m.as_str().parse::<i64>().ok());
        return Diagnosis {
            rule_id: "play_duplicate_version_code".into(),
            category: ErrorCategory::StoreDuplicateBuild,
            tier: 1,
            title: "Trùng versionCode trên Google Play".into(),
            summary: format!(
                "versionCode {} đã tồn tại trên Play Store.",
                code.map(|v| v.to_string())
                    .unwrap_or_else(|| "hiện tại".into())
            ),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::AndroidDuplicateVersionCode),
            conflict_code: code,
        };
    }

    if matches_any(
        &[
            r"ITMS-90189|Redundant Binary Upload",
            r"CFBundleVersion.*must be higher",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "ios_duplicate_build_number".into(),
            category: ErrorCategory::StoreDuplicateBuild,
            tier: 1,
            title: "Trùng build number trên App Store".into(),
            summary: "CFBundleVersion đã được tải lên TestFlight/App Store trước đó.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::IosDuplicateBuildNumber),
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"Could not open cp_proj generic class cache",
            r"Corrupt serialized resolution result",
            r"Timeout waiting to lock",
            r"Unexpected lock protocol",
            r"Could not create service of type",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "gradle_cache_corrupt".into(),
            category: ErrorCategory::GradleBuild,
            tier: 1,
            title: "Lỗi hỏng cache / lock Gradle".into(),
            summary: "Cache dự án android/.gradle bị lỗi hoặc khóa daemon treo.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::GradleCleanCache),
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"Gradle build daemon disappeared unexpectedly",
            r"OutOfMemoryError",
            r"Metaspace",
            r"Java heap space",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "gradle_daemon_oom".into(),
            category: ErrorCategory::GradleBuild,
            tier: 1,
            title: "Gradle daemon thiếu bộ nhớ (OOM)".into(),
            summary: "Có thể tăng org.gradle.jvmargs lên -Xmx4G và khởi động lại daemon.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::GradleDaemonOom),
            conflict_code: None,
        };
    }

    if matches_any(&[r"gradlew.*Permission denied"], log) {
        return Diagnosis {
            rule_id: "gradle_wrapper_permission".into(),
            category: ErrorCategory::GradleBuild,
            tier: 1,
            title: "gradlew thiếu quyền thực thi".into(),
            summary: "Cần cấp quyền +x cho android/gradlew.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::GradleWrapperChmod),
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"sandbox is not in sync with the Podfile\.lock",
            r"Manifest\.lock.*No such file",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "pod_lock_out_of_sync".into(),
            category: ErrorCategory::CocoapodsPodfile,
            tier: 1,
            title: "Pods không đồng bộ với Podfile.lock".into(),
            summary: "Cần chạy lại flutter pub get và pod install --repo-update.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::PodInstallSync),
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"CocoaPods could not find compatible versions",
            r"Unable to find a specification for",
            r"pod repo update",
            r"Error running pod install",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "pod_repo_outdated".into(),
            category: ErrorCategory::CocoapodsPodfile,
            tier: 1,
            title: "CocoaPods specs lỗi thời".into(),
            summary: "Cần chạy pod repo update trước khi pod install.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::PodRepoUpdate),
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"Unicode Normalization not appropriate for ASCII-8BIT",
            r"CocoaPods requires your terminal to be using UTF-8",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "pod_encoding_utf8".into(),
            category: ErrorCategory::CocoapodsPodfile,
            tier: 1,
            title: "CocoaPods thiếu UTF-8 locale".into(),
            summary: "Cần đặt LANG/LC_ALL=en_US.UTF-8 khi chạy pod install.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::PodUtf8),
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"No such module '",
            r"Module '.*' not found",
            r"Command PhaseScriptExecution failed",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "xcode_module_or_script_phase".into(),
            category: ErrorCategory::CocoapodsPodfile,
            tier: 1,
            title: "Xcode thiếu module / PhaseScriptExecution".into(),
            summary: "Cần chạy flutter clean, pub get và pod install.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::IosCleanPubPod),
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"package_config\.json.*(not found|does not exist|out of date)",
            r"pubspec\.lock.*out of date",
            r#"Running "flutter pub get".*failed"#,
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "flutter_pub_sync_required".into(),
            category: ErrorCategory::FlutterPubOrCodegen,
            tier: 1,
            title: "Gói Dart / pubspec.lock chưa đồng bộ".into(),
            summary: "Chạy flutter clean && flutter pub get để khôi phục.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::FlutterCleanPubGet),
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"You have already activated .* but your Gemfile requires",
            r"Bundler::GemNotFound",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "fastlane_bundler_mismatch".into(),
            category: ErrorCategory::FastlaneEnvironment,
            tier: 1,
            title: "Sai phiên bản Ruby Bundler / Gem".into(),
            summary: "Cần chạy bundle install để khớp Gemfile.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::FastlaneBundleInstall),
            conflict_code: None,
        };
    }

    if matches_any(
        &[r"changelog.*exceeds.*500|maximum length of 500|releaseNotes.*too long|500 characters"],
        log,
    ) {
        return Diagnosis {
            rule_id: "fastlane_changelog_too_long".into(),
            category: ErrorCategory::FastlaneEnvironment,
            tier: 1,
            title: "Changelog vượt quá 500 ký tự".into(),
            summary: "Tự động cắt gọn các tệp changelog CH Play về <= 500 ký tự.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::FastlaneTrimChangelog),
            conflict_code: None,
        };
    }

    if !is_upload_step
        && matches_any(
            &[
                r"Net::ReadTimeout|Net::OpenTimeout|Faraday::TimeoutError",
                r"502 Bad Gateway|503 Service Unavailable|Connection reset by peer",
            ],
            log,
        )
    {
        return Diagnosis {
            rule_id: "fastlane_transient_network".into(),
            category: ErrorCategory::FastlaneEnvironment,
            tier: 1,
            title: "Lỗi mạng tạm thời".into(),
            summary: "Timeout hoặc lỗi 502/503 tạm thời — có thể chờ 5s và thử lại.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: Some(PlaybookKind::TransientNetworkRetry),
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"Execution failed for task",
            r"Manifest merger failed",
            r"Duplicate class .* found in modules",
            r"Namespace not specified",
            r"Unsupported class file major version",
            r"requires (Java|JDK|compileSdk|minSdk)",
            r"Kotlin.*incompatible",
            r"A problem occurred (evaluating|configuring) project",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "gradle_config_or_dependency_error".into(),
            category: ErrorCategory::GradleBuild,
            tier: 2,
            title: "Lỗi cấu hình / dependency Gradle".into(),
            summary: "Cần xem log chi tiết để chỉnh sửa Gradle hoặc dependency.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: None,
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"higher minimum deployment target",
            r"ENABLE_USER_SCRIPT_SANDBOXING|Sandbox: rsync.*deny",
            r"Invalid `Podfile` file",
            r"Cycle inside Runner",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "pod_deployment_target_or_sandbox".into(),
            category: ErrorCategory::CocoapodsPodfile,
            tier: 2,
            title: "Lỗi Podfile / Deployment Target / Sandbox".into(),
            summary: "Kiểm tra iOS deployment target hoặc cài đặt User Script Sandboxing.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: None,
            conflict_code: None,
        };
    }

    if matches_any(
        &[
            r"lib/.*\.dart:\d+:\d+:\s*Error:",
            r"Target of URI doesn't exist:",
            r"isn't defined for",
            r"Undefined name",
            r"can't be assigned to",
            r"Target kernel_snapshot_program failed",
        ],
        log,
    ) {
        return Diagnosis {
            rule_id: "dart_compile_error".into(),
            category: ErrorCategory::FlutterPubOrCodegen,
            tier: 2,
            title: "Lỗi biên dịch Dart / Flutter".into(),
            summary: "Mã nguồn Dart có lỗi biên dịch cần sửa trực tiếp.".into(),
            excluded: false,
            exclusion_reason: None,
            playbook: None,
            conflict_code: None,
        };
    }

    let inferred =
        if platform.eq_ignore_ascii_case("android") && log.to_lowercase().contains("gradle") {
            ErrorCategory::GradleBuild
        } else if platform.eq_ignore_ascii_case("ios") && log.to_lowercase().contains("xcode") {
            ErrorCategory::CocoapodsPodfile
        } else {
            ErrorCategory::UnknownSourceOrBuild
        };

    Diagnosis {
        rule_id: format!("unknown_{}", inferred.short_code().to_lowercase()),
        category: inferred,
        tier: 2,
        title: "Lệnh release thất bại".into(),
        summary: "Không khớp rule tự sửa tự động — kiểm tra log để chẩn đoán.".into(),
        excluded: false,
        exclusion_reason: None,
        playbook: None,
        conflict_code: None,
    }
}

/// Workspace Guard: returns `true` if `rel_path` MUST NEVER be read by AI or modified by Auto-Healer.
pub fn is_forbidden_path(rel_path: &str) -> bool {
    let norm = rel_path
        .replace('\\', "/")
        .trim_start_matches("./")
        .to_lowercase();
    if norm.starts_with(".git/") || norm == ".git" {
        return true;
    }
    let file_name = norm.rsplit('/').next().unwrap_or(&norm);
    if file_name.starts_with(".env")
        || matches!(
            file_name,
            "env.properties"
                | "key.properties"
                | "google-services.json"
                | "googleservice-info.plist"
        )
        || (file_name.contains("service-account") && file_name.ends_with(".json"))
        || (file_name.contains("google-play") && file_name.ends_with(".json"))
    {
        return true;
    }
    if norm.contains("/fastlane/keys/")
        || norm.starts_with("fastlane/keys/")
        || norm.starts_with("keys/")
    {
        return true;
    }
    const FORBIDDEN_EXTS: [&str; 8] = [
        ".jks",
        ".keystore",
        ".p8",
        ".p12",
        ".mobileprovision",
        ".cer",
        ".pem",
        ".key",
    ];
    FORBIDDEN_EXTS.iter().any(|ext| file_name.ends_with(ext))
}

pub fn is_allowed_cache_dir(rel_path: &str) -> bool {
    let norm = rel_path.replace('\\', "/").trim_matches('/').to_string();
    matches!(
        norm.as_str(),
        "android/.gradle"
            | "android/build"
            | "build"
            | "ios/Pods"
            | "ios/Podfile.lock"
            | "ios/.symlinks"
            | ".dart_tool"
    )
}

/// Pure prompt builder matching Flutter `release_note_generation_service.dart`.
pub fn build_release_note_prompt(
    app_name: &str,
    version: &str,
    git_range: &str,
    custom_prompt: &str,
    commits_text: &str,
) -> String {
    let capped_commits = if commits_text.len() > 30_000 {
        &commits_text[..commits_text.floor_char_boundary(30_000)]
    } else {
        commits_text
    };
    let mut prompt =
        format!("App display name: {app_name}\nVersion: {version}\nGit range: {git_range}\n");
    if !custom_prompt.trim().is_empty() {
        prompt.push_str("\nCustom instructions:\n");
        prompt.push_str(custom_prompt.trim());
        prompt.push('\n');
    }
    prompt.push_str("\nRecent commits:\n");
    prompt.push_str(capped_commits);
    prompt
}

/// Cleans code fences and conventional commit prefixes from AI output.
pub fn clean_release_note(raw: &str) -> String {
    static FENCE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?s)^```[a-zA-Z0-9_-]*\s*|\s*```$").unwrap());
    static CONV: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?im)^([-*•]\s*)?(?:feat|fix|chore|refactor|perf|docs|style|test|build|ci)(?:\([^)]*\))?!?:\s*")
            .unwrap()
    });
    let stripped = FENCE.replace_all(raw.trim(), "");
    let cleaned = CONV.replace_all(stripped.trim(), "$1");
    crate::project::trim_changelog(cleaned.trim())
}

/// Validates AI output against Flutter's quality rules. Returns `Ok(())` or reason for retry.
pub fn validate_release_note(note: &str, app_name: &str) -> Result<(), &'static str> {
    if note.chars().count() < 45 {
        return Err("Quá ngắn (< 45 ký tự)");
    }
    if !app_name.trim().is_empty()
        && !note
            .to_lowercase()
            .contains(&app_name.trim().to_lowercase())
    {
        return Err("Thiếu tên ứng dụng");
    }
    static CTA_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?i)(cập nhật|tải|download|trải nghiệm|khám phá)").unwrap());
    if !CTA_RE.is_match(note) {
        return Err("Thiếu lời kêu gọi cập nhật");
    }
    const FORBIDDEN: [&str; 13] = [
        "triển khai kiến trúc",
        "kiến trúc",
        "refactor",
        "api",
        "service",
        "controller",
        "module",
        "database",
        "migration",
        "schema",
        "repository",
        "endpoint",
        "commit",
    ];
    let lower = note.to_lowercase();
    for term in FORBIDDEN {
        let pat = format!(r"(?i)\b{}\b", regex::escape(term));
        if Regex::new(&pat).is_ok_and(|re| re.is_match(&lower)) {
            return Err("Chứa thuật ngữ kỹ thuật nội bộ");
        }
    }
    Ok(())
}

pub fn fallback_release_note(app_name: &str, commit_subjects: &[String]) -> String {
    let app = if app_name.trim().is_empty() {
        "ứng dụng"
    } else {
        app_name.trim()
    };
    let mut lines = Vec::new();
    for s in commit_subjects {
        let cleaned = clean_release_note(s);
        if !cleaned.is_empty() && !lines.contains(&cleaned) {
            lines.push(cleaned);
            if lines.len() >= 8 {
                break;
            }
        }
    }
    if lines.is_empty() {
        return format!(
            "Cảm ơn bạn đã tin tưởng sử dụng {app}.\nPhiên bản mới cải thiện độ ổn định và trải nghiệm sử dụng.\nHãy cập nhật ngay để trải nghiệm nhé."
        );
    }
    let body = lines
        .into_iter()
        .map(|l| format!("- {l}"))
        .collect::<Vec<_>>()
        .join("\n");
    crate::project::trim_changelog(&format!(
        "Cảm ơn bạn đã tin tưởng sử dụng {app}.\n{body}\nHãy cập nhật ngay để trải nghiệm nhé."
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exclusion_guard_beats_all_playbooks() {
        let diag = classify_error(
            "Google::Apis::ClientError: forbidden: The caller does not have permission; Version code 42 has already been used",
            "android",
            true,
        );
        assert!(diag.excluded);
        assert_eq!(diag.tier, 0);
        assert!(diag.playbook.is_none());
    }

    #[test]
    fn detects_duplicate_version_code_and_network_upload_guard() {
        let dup = classify_error("Version code 105 has already been used.", "android", true);
        assert_eq!(
            dup.playbook,
            Some(PlaybookKind::AndroidDuplicateVersionCode)
        );
        assert_eq!(dup.conflict_code, Some(105));

        let net_build = classify_error("Net::ReadTimeout on build", "android", false);
        assert_eq!(
            net_build.playbook,
            Some(PlaybookKind::TransientNetworkRetry)
        );

        let net_upload = classify_error("Net::ReadTimeout on upload", "android", true);
        assert_ne!(
            net_upload.playbook,
            Some(PlaybookKind::TransientNetworkRetry)
        );
    }

    #[test]
    fn workspace_guard_blocks_secrets() {
        assert!(is_forbidden_path(".env.production"));
        assert!(is_forbidden_path("android/key.properties"));
        assert!(is_forbidden_path("ios/fastlane/keys/AuthKey.p8"));
        assert!(is_forbidden_path("keys/release.jks"));
        assert!(!is_forbidden_path("android/gradle.properties"));
        assert!(is_allowed_cache_dir("android/.gradle"));
        assert!(!is_allowed_cache_dir("android/app"));
    }

    #[test]
    fn release_note_validation_and_cleaning() {
        let raw = "```\nCảm ơn bạn đã đồng hành cùng AMC.\n- Cải thiện tốc độ mở ứng dụng.\nHãy cập nhật ngay để trải nghiệm nhé.\n```";
        let clean = clean_release_note(raw);
        assert!(validate_release_note(&clean, "AMC").is_ok());

        let bad = "Cảm ơn bạn dùng AMC. Refactor API controller để tối ưu. Hãy cập nhật ngay.";
        assert!(validate_release_note(bad, "AMC").is_err());
    }
}
