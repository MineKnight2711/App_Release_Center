//! Chặng E — Core Release App Engine matching Flutter:
//! - Guided 8-Step Android Release Pipeline (`release_workflow_service.dart` + `release_workflow_dialog.dart`)
//! - Live CH Play Store Version Check (`ch_play_version_check_service.dart`) + encrypted Google Play JSON
//! - CI/CD Environment Doctor (`options_setup_tab.dart`) probing 10 dev/release binaries
//! - Per-project Resource & Password Catalog (`options_resources_tab.dart`)

use crate::{App, Field, Job, Msg, Page, Result, background, net, secret_store, store, tools};
use amc_core::project::{
    CommandSpec, MAX_CHANGELOG_CHARS, split_pubspec_version, write_play_changelog,
};
use std::{
    collections::HashMap,
    fs,
    path::{Path, PathBuf},
    process::Stdio,
    time::Duration,
};
use uuid::Uuid;

pub const RESOURCE_KINDS: [&str; 6] =
    ["Link", "Store", "Figma", "API Docs", "Tài khoản", "Ghi chú"];

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum StoreCredDialog {
    #[default]
    None,
    Android,
    Ios,
}

/// Per-project encrypted Store & Signing credentials matching Flutter:
/// - `ChPlayCredentials` (`googlePlayJson`, `jksPath`, `keyAlias`, `storePassword`, `keyPassword`)
/// - `AppStoreCredentials` (`p8PrivateKey`, `keyId`, `issuerId`, `teamId`, `inHouse`)
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProjectStoreCredentials {
    pub google_play_json: String,
    pub jks_path: String,
    pub key_alias: String,
    pub store_password: String,
    pub key_password: String,
    pub key_password_same_as_store: bool,
    pub p8_private_key: String,
    pub key_id: String,
    pub issuer_id: String,
    pub team_id: String,
    pub in_house: bool,
}

impl Default for ProjectStoreCredentials {
    fn default() -> Self {
        Self {
            google_play_json: String::new(),
            jks_path: String::new(),
            key_alias: String::new(),
            store_password: String::new(),
            key_password: String::new(),
            key_password_same_as_store: true,
            p8_private_key: String::new(),
            key_id: String::new(),
            issuer_id: String::new(),
            team_id: String::new(),
            in_house: false,
        }
    }
}

impl ProjectStoreCredentials {
    pub fn has_google_play_json(&self) -> bool {
        !self.google_play_json.trim().is_empty()
    }

    pub fn has_any_signing(&self) -> bool {
        !self.jks_path.trim().is_empty()
            || !self.key_alias.trim().is_empty()
            || !self.store_password.trim().is_empty()
            || !self.key_password.trim().is_empty()
    }

    pub fn has_p8_required(&self) -> bool {
        !self.p8_private_key.trim().is_empty()
            && !self.key_id.trim().is_empty()
            && !self.issuer_id.trim().is_empty()
    }

    pub fn effective_key_password(&self) -> &str {
        if self.key_password_same_as_store {
            self.store_password.trim()
        } else {
            self.key_password.trim()
        }
    }

    pub fn to_json(&self) -> serde_json::Value {
        serde_json::json!({
            "googlePlayJson": self.google_play_json,
            "jksPath": self.jks_path,
            "keyAlias": self.key_alias,
            "storePassword": self.store_password,
            "keyPassword": self.key_password,
            "keyPasswordSameAsStore": self.key_password_same_as_store,
            "p8PrivateKey": self.p8_private_key,
            "keyId": self.key_id,
            "issuerId": self.issuer_id,
            "teamId": self.team_id,
            "inHouse": self.in_house,
        })
    }

    pub fn from_json(v: &serde_json::Value) -> Self {
        let store_pw = v["storePassword"].as_str().unwrap_or_default().to_string();
        let key_pw = v["keyPassword"].as_str().unwrap_or_default().to_string();
        let same = v["keyPasswordSameAsStore"]
            .as_bool()
            .unwrap_or_else(|| key_pw.is_empty() || key_pw == store_pw);
        Self {
            google_play_json: v["googlePlayJson"].as_str().unwrap_or_default().to_string(),
            jks_path: v["jksPath"].as_str().unwrap_or_default().to_string(),
            key_alias: v["keyAlias"].as_str().unwrap_or_default().to_string(),
            store_password: store_pw,
            key_password: key_pw,
            key_password_same_as_store: same,
            p8_private_key: v["p8PrivateKey"].as_str().unwrap_or_default().to_string(),
            key_id: v["keyId"].as_str().unwrap_or_default().to_string(),
            issuer_id: v["issuerId"].as_str().unwrap_or_default().to_string(),
            team_id: v["teamId"].as_str().unwrap_or_default().to_string(),
            in_house: v["inHouse"].as_bool().unwrap_or(false),
        }
    }
}

pub fn normalize_project_key(path: &Path) -> String {
    let raw = path.to_string_lossy().replace('\\', "/");
    let trimmed = raw.trim_end_matches('/');
    #[cfg(windows)]
    {
        trimmed.to_ascii_lowercase()
    }
    #[cfg(not(windows))]
    {
        trimmed.to_string()
    }
}

/// Validates Apple App Store Connect `.p8` PEM private key matching Flutter's `pickAppStoreP8Content`.
pub fn validate_p8_pem(raw: &str) -> Result<String> {
    let trimmed = raw.trim();
    let Some(rest) = trimmed.strip_prefix("-----BEGIN PRIVATE KEY-----") else {
        return Err("File không chứa private key PEM hợp lệ của App Store Connect.".into());
    };
    let Some(body) = rest.strip_suffix("-----END PRIVATE KEY-----") else {
        return Err("File không chứa private key PEM hợp lệ của App Store Connect.".into());
    };
    let b64: String = body.chars().filter(|c| !c.is_whitespace()).collect();
    if b64.len() < 32
        || !b64
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '+' | '/' | '='))
    {
        return Err("Nội dung PEM trong file .p8 không hợp lệ.".into());
    }
    Ok(trimmed.to_string())
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProjectResource {
    pub id: String,
    pub project_path: String,
    pub kind: String,
    pub title: String,
    pub value: String,
    pub notes: String,
    pub updated_at: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StepStatus {
    Pending,
    Running,
    Succeeded,
    Failed,
    Skipped,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StepKind {
    Preflight,
    VersionCode,
    VersionName,
    ReleaseNotes,
    CommitPush,
    BuildAab,
    DeployPlay,
    VerifyNotify,
}

impl StepKind {
    pub const ALL: [StepKind; 8] = [
        StepKind::Preflight,
        StepKind::VersionCode,
        StepKind::VersionName,
        StepKind::ReleaseNotes,
        StepKind::CommitPush,
        StepKind::BuildAab,
        StepKind::DeployPlay,
        StepKind::VerifyNotify,
    ];

    pub fn label(self) -> &'static str {
        match self {
            StepKind::Preflight => "1. Preflight & Kiểm tra môi trường",
            StepKind::VersionCode => "2. Tăng Version Code",
            StepKind::VersionName => "3. Cập nhật Version Name",
            StepKind::ReleaseNotes => "4. Ghi Release Notes (CH Play)",
            StepKind::CommitPush => "5. Commit & Push Git",
            StepKind::BuildAab => "6. Build Android App Bundle (.aab)",
            StepKind::DeployPlay => "7. Upload lên Google Play",
            StepKind::VerifyNotify => "8. Xác nhận & Thông báo",
        }
    }
}

#[derive(Debug, Clone)]
pub struct WorkflowStep {
    pub kind: StepKind,
    pub status: StepStatus,
    pub detail: String,
}

#[derive(Debug, Clone, Default)]
pub struct PreflightReport {
    pub branch: String,
    pub track: String,
    pub local_raw: String,
    pub store_code: Option<i64>,
    pub next_name: String,
    pub next_code: i64,
    pub dirty_files: usize,
    pub supports_split: bool,
    pub has_play_json: bool,
    pub notes: Vec<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum ChPlayCompare {
    #[default]
    Unknown,
    LocalHigher,
    Equal,
    LocalBehind,
    MissingCreds,
    Failed,
}

#[derive(Debug, Clone, Default)]
pub struct ChPlaySnapshot {
    pub store_code: Option<i64>,
    pub status: ChPlayCompare,
    pub message: String,
    pub raw_log: String,
    pub checked_at: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum AppStoreCompare {
    #[default]
    Unknown,
    LocalHigher,
    Equal,
    LocalBehind,
    MissingCreds,
    MissingBundleId,
    Failed,
}

#[derive(Debug, Clone, Default)]
pub struct AppStoreSnapshot {
    pub testflight_build: Option<i64>,
    pub live_version: Option<String>,
    pub edit_version: Option<String>,
    pub app_store_state: Option<String>,
    pub status: AppStoreCompare,
    pub message: String,
    pub raw_log: String,
    pub checked_at: String,
}

#[derive(Debug, Clone)]
pub struct DoctorCheck {
    pub name: &'static str,
    pub program: &'static str,
    pub installed: bool,
    pub version: String,
    pub hint: &'static str,
}

#[derive(Debug, Clone, Default)]
pub struct DoctorSnapshot {
    pub checked_at: String,
    pub checks: Vec<DoctorCheck>,
}

impl DoctorSnapshot {
    pub fn installed_count(&self) -> usize {
        self.checks.iter().filter(|c| c.installed).count()
    }
}

pub struct ReleaseWorkflowState {
    // Guided Release Dialog
    pub dialog_open: bool,
    pub target_picker: bool,
    pub selected_target: &'static str, // "android" | "ios"
    pub preparing: bool,
    pub running: bool,
    pub preflight: Option<PreflightReport>,
    pub steps: Vec<WorkflowStep>,
    pub active_step: Option<usize>,
    pub dialog_error: String,
    pub dialog_log: Vec<String>,
    pub cancel_requested: bool,

    // Per-project encrypted Store credentials (Android JSON/JKS + iOS .p8) & live store snapshots
    pub google_play_json: String, // Legacy global fallback
    pub store_creds: HashMap<String, ProjectStoreCredentials>,
    pub cred_dialog: StoreCredDialog,
    pub cred_error: String,
    pub cred_pending_json: String,
    pub cred_pending_p8: String,
    pub cred_force_jks: bool,
    pub cred_key_same_as_store: bool,
    pub cred_in_house: bool,
    pub cred_generating_jks: bool,
    pub play_snapshot: ChPlaySnapshot,
    pub refreshing_play: bool,
    pub app_store_snapshot: AppStoreSnapshot,
    pub refreshing_app_store: bool,

    // CI/CD Environment Doctor
    pub doctor: Option<DoctorSnapshot>,
    pub doctor_running: bool,
    pub doctor_only_missing: bool,

    // Per-project Resource Catalog
    pub resources: Vec<ProjectResource>,
    pub resource_kind_idx: usize,
    pub resource_filter_kind: usize, // 0 = Tất cả, 1..=6 = RESOURCE_KINDS
    pub resource_notice: String,
}

impl Default for ReleaseWorkflowState {
    fn default() -> Self {
        Self {
            dialog_open: false,
            target_picker: false,
            selected_target: "android",
            preparing: false,
            running: false,
            preflight: None,
            steps: StepKind::ALL
                .into_iter()
                .map(|kind| WorkflowStep {
                    kind,
                    status: StepStatus::Pending,
                    detail: String::new(),
                })
                .collect(),
            active_step: None,
            dialog_error: String::new(),
            dialog_log: Vec::new(),
            cancel_requested: false,
            google_play_json: String::new(),
            store_creds: HashMap::new(),
            cred_dialog: StoreCredDialog::None,
            cred_error: String::new(),
            cred_pending_json: String::new(),
            cred_pending_p8: String::new(),
            cred_force_jks: false,
            cred_key_same_as_store: true,
            cred_in_house: false,
            cred_generating_jks: false,
            play_snapshot: ChPlaySnapshot::default(),
            refreshing_play: false,
            app_store_snapshot: AppStoreSnapshot::default(),
            refreshing_app_store: false,
            doctor: None,
            doctor_running: false,
            doctor_only_missing: false,
            resources: Vec::new(),
            resource_kind_idx: 0,
            resource_filter_kind: 0,
            resource_notice: String::new(),
        }
    }
}

#[derive(Clone)]
pub enum Rw {
    // Guided Release Pipeline
    OpenDialog,
    CloseDialog,
    ChooseTarget(&'static str),
    RunPreflight,
    PreflightDone(Result<PreflightReport>),
    StartPipeline,
    RetryFromFailed,
    StopPipeline,
    StepFinished(usize, Result<String>),
    DispatchRemoteIos,
    RemoteIosDone(Result<String>),

    // Store Credentials Modal (Android JSON + JKS & iOS .p8) & Live Store Checks
    OpenAndroidCreds,
    OpenIosCreds,
    CloseCredsDialog,
    PickPlayJson,
    PlayJsonPicked(Option<PathBuf>),
    PickJksFile,
    JksFilePicked(Option<PathBuf>),
    ToggleCredForceJks,
    ToggleCredSamePass,
    GenerateCredJks,
    CredJksGenerated(Result<tools::KeystoreResult>),
    SaveAndroidCreds,
    ClearAndroidCreds,
    PickP8File,
    P8FilePicked(Option<PathBuf>),
    ToggleCredInHouse,
    SaveIosCreds,
    ClearIosCreds,
    RefreshChPlay,
    ChPlayDone(ChPlaySnapshot),
    RefreshAppStore,
    AppStoreDone(AppStoreSnapshot),
    RefreshAllStores,

    // CI/CD Doctor
    RunDoctor,
    DoctorDone(DoctorSnapshot),
    ToggleDoctorOnlyMissing,

    // Project Resources
    ResourcesLoaded(Result<Vec<ProjectResource>>),
    ResourceKind(usize),
    ResourceFilterKind(usize),
    AddResource,
    DeleteResource(String),
}

/// Parses store version code from Fastlane output matching Flutter's 3 patterns
/// (`STORE_CODE_ONLY[:=]`, `Current version code ... :`, `version code on ... :`), taking the last match.
pub fn parse_store_version_code(output: &str) -> Option<i64> {
    let clean = tools::strip_ansi(output);
    let mut found = None;
    for line in clean.lines() {
        let trimmed = line.trim();
        let lower = trimmed.to_ascii_lowercase();
        let tail = if let Some(idx) = lower.find("store_code_only") {
            Some(&trimmed[idx + "store_code_only".len()..])
        } else if let Some(idx) = lower.find("current version code") {
            trimmed[idx..].find(':').map(|c| &trimmed[idx + c + 1..])
        } else if let Some(idx) = lower.find("version code on") {
            trimmed[idx..].find(':').map(|c| &trimmed[idx + c + 1..])
        } else {
            None
        };
        if let Some(rest) = tail {
            let digits: String = rest
                .chars()
                .skip_while(|c| !c.is_ascii_digit())
                .take_while(|c| c.is_ascii_digit())
                .collect();
            if let Ok(code) = digits.parse::<i64>() {
                found = Some(code);
            }
        }
    }
    found
}

fn find_fetch_version_lane_platform(project_dir: &Path) -> Option<Option<String>> {
    let fastfile = project_dir.join("android/fastlane/Fastfile");
    let raw = fs::read_to_string(&fastfile).ok()?;
    let mut default_plat: Option<String> = None;
    let mut cur_plat: Option<String> = None;
    for line in raw.lines() {
        let t = line.trim();
        if let Some(rest) = t.strip_prefix("default_platform(")
            && let Some(colon) = rest.find(':')
        {
            let name: String = rest[colon + 1..]
                .chars()
                .take_while(|c| c.is_ascii_alphanumeric() || *c == '_')
                .collect();
            if !name.is_empty() {
                default_plat = Some(name);
            }
            continue;
        }
        if let Some(rest) = t.strip_prefix("platform ")
            && let Some(colon) = rest.find(':')
        {
            let name: String = rest[colon + 1..]
                .chars()
                .take_while(|c| c.is_ascii_alphanumeric() || *c == '_')
                .collect();
            if !name.is_empty() {
                cur_plat = Some(name);
            }
            continue;
        }
        if let Some(rest) = t.strip_prefix("lane ")
            && let Some(colon) = rest.find(':')
        {
            let name: String = rest[colon + 1..]
                .chars()
                .take_while(|c| c.is_ascii_alphanumeric() || *c == '_')
                .collect();
            if name == "fetch_version_code_from_play_store" {
                return Some(cur_plat.or(default_plat));
            }
        }
    }
    None
}

fn extract_fastlane_error_summary(raw: &str) -> String {
    let clean = tools::strip_ansi(raw);
    let lines: Vec<&str> = clean
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .collect();
    // Prefer Fastlane `[!]` error banner or Google API error lines over the generic `fastlane ... · exit code` header
    if let Some(l) = lines.iter().find(|l| {
        l.contains("[!]")
            || l.contains("Google::Apis")
            || l.contains("Unauthorized")
            || l.contains("forbidden")
            || l.contains("not found")
            || l.contains("Error")
            || l.contains("Exception")
    }) {
        return l.chars().take(180).collect();
    }
    lines
        .iter()
        .rev()
        .find(|l| !l.starts_with("fastlane ") && !l.starts_with("---"))
        .or_else(|| lines.first())
        .copied()
        .unwrap_or("Fastlane kiểm tra CH Play thất bại.")
        .chars()
        .take(180)
        .collect()
}

pub fn compare_codes(local: i64, store: i64) -> ChPlayCompare {
    if local > store {
        ChPlayCompare::LocalHigher
    } else if local == store {
        ChPlayCompare::Equal
    } else {
        ChPlayCompare::LocalBehind
    }
}

pub fn compare_app_store_builds(local: i64, testflight: i64) -> AppStoreCompare {
    if local > testflight {
        AppStoreCompare::LocalHigher
    } else if local == testflight {
        AppStoreCompare::Equal
    } else {
        AppStoreCompare::LocalBehind
    }
}

/// Parses `APPSTORE_BUILD_ONLY:<n>` from Fastlane output matching Flutter `AppStoreVersionCheckService`.
pub fn parse_app_store_build(output: &str) -> Option<i64> {
    let clean = tools::strip_ansi(output);
    let mut found = None;
    for line in clean.lines() {
        let trimmed = line.trim();
        let lower = trimmed.to_ascii_lowercase();
        if let Some(idx) = lower.find("appstore_build_only") {
            let rest = &trimmed[idx + "appstore_build_only".len()..];
            let digits: String = rest
                .chars()
                .skip_while(|c| !c.is_ascii_digit())
                .take_while(|c| c.is_ascii_digit())
                .collect();
            if let Ok(n) = digits.parse::<i64>() {
                found = Some(n);
            }
        }
    }
    found
}

/// Parses `APPSTORE_VERSION_INFO:{"live":"...","edit":"...","state":"..."}` from Fastlane output.
pub fn parse_app_store_info(output: &str) -> (Option<String>, Option<String>, Option<String>) {
    let clean = tools::strip_ansi(output);
    let mut result = (None, None, None);
    for line in clean.lines() {
        if let Some(idx) = line.find("APPSTORE_VERSION_INFO:") {
            let json_str = line[idx + "APPSTORE_VERSION_INFO:".len()..].trim();
            if let Ok(v) = serde_json::from_str::<serde_json::Value>(json_str) {
                let opt_str = |k: &str| {
                    v[k].as_str()
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(str::to_string)
                };
                result = (opt_str("live"), opt_str("edit"), opt_str("state"));
            }
        }
    }
    result
}

const FALLBACK_APPSTORE_FASTFILE: &str = r#"require 'json'
default_platform(:ios)

platform :ios do
  lane :arc_fetch_testflight_build do |options|
    key_id = ENV["ASC_KEY_ID"].to_s.strip
    issuer_id = ENV["ASC_ISSUER_ID"].to_s.strip
    key_filepath = ENV["ASC_KEY_PATH"].to_s.strip
    app_identifier = ENV["ASC_BUNDLE_ID"].to_s.strip
    version = ENV["ASC_APP_VERSION"].to_s.strip
    team_id = ENV["ASC_TEAM_ID"].to_s.strip
    in_house = ENV["ASC_IN_HOUSE"].to_s.downcase == "true"

    api_key = app_store_connect_api_key(
      key_id: key_id,
      issuer_id: issuer_id,
      key_filepath: key_filepath,
      in_house: in_house
    )

    latest_options = {
      app_identifier: app_identifier,
      version: version,
      api_key: api_key
    }
    latest_options[:team_id] = team_id unless team_id.empty?

    latest = latest_testflight_build_number(**latest_options).to_i
    app = Spaceship::ConnectAPI::App.find(app_identifier)
    UI.user_error!("Bundle ID not accessible") unless app
    live = app.get_live_app_store_version(platform: 'IOS')
    edit = app.get_edit_app_store_version(platform: 'IOS')
    pending = app.get_pending_release_app_store_version(platform: 'IOS')
    current = pending || edit || live
    puts "APPSTORE_VERSION_INFO:#{JSON.generate({live: live&.version_string, edit: edit&.version_string, state: current&.app_version_state || current&.app_store_state})}"
    puts "APPSTORE_BUILD_ONLY:#{latest}"
    latest
  end
end
"#;

pub async fn fetch_app_store_version(
    project_dir: PathBuf,
    bundle_id: String,
    creds: ProjectStoreCredentials,
) -> AppStoreSnapshot {
    let now_str = crate::store::now_iso().unwrap_or_default();
    let local_raw = fs::read_to_string(project_dir.join("pubspec.yaml"))
        .ok()
        .and_then(|s| {
            s.lines().find_map(|l| l.strip_prefix("version:")).map(|v| {
                v.split('#')
                    .next()
                    .unwrap_or("")
                    .trim()
                    .trim_matches(['"', '\''])
                    .to_string()
            })
        })
        .unwrap_or_default();
    let (local_name, local_build) = split_pubspec_version(&local_raw);

    if bundle_id.trim().is_empty() {
        return AppStoreSnapshot {
            status: AppStoreCompare::MissingBundleId,
            message: "Phải có Bundle ID trong ios/Runner.xcodeproj.".into(),
            checked_at: now_str,
            ..Default::default()
        };
    }
    if !creds.has_p8_required() {
        return AppStoreSnapshot {
            status: AppStoreCompare::MissingCreds,
            message: "Hãy bấm Key để nhập file .p8 cùng Key ID và Issuer ID.".into(),
            checked_at: now_str,
            ..Default::default()
        };
    }

    let tmp_path = std::env::temp_dir().join(format!("amc_appstore_{}", Uuid::new_v4()));
    let fastlane_dir = tmp_path.join("fastlane");
    if let Err(e) = fs::create_dir_all(&fastlane_dir) {
        return AppStoreSnapshot {
            status: AppStoreCompare::Failed,
            message: format!("Không tạo được thư mục tạm · {e}"),
            checked_at: now_str,
            ..Default::default()
        };
    }
    let _guard = TempDirGuard(tmp_path.clone());
    let key_file = tmp_path.join(format!("AuthKey_{}.p8", creds.key_id.trim()));
    if let Err(e) = fs::write(&key_file, creds.p8_private_key.trim()) {
        return AppStoreSnapshot {
            status: AppStoreCompare::Failed,
            message: format!("Không ghi được file .p8 tạm · {e}"),
            checked_at: now_str,
            ..Default::default()
        };
    }
    let _ = fs::write(fastlane_dir.join("Fastfile"), FALLBACK_APPSTORE_FASTFILE);

    let env_vars = vec![
        ("ASC_KEY_ID".into(), creds.key_id.trim().into()),
        ("ASC_ISSUER_ID".into(), creds.issuer_id.trim().into()),
        (
            "ASC_KEY_PATH".into(),
            key_file.to_string_lossy().into_owned(),
        ),
        ("ASC_BUNDLE_ID".into(), bundle_id.trim().into()),
        ("ASC_APP_VERSION".into(), local_name.clone()),
        ("ASC_TEAM_ID".into(), creds.team_id.trim().into()),
        (
            "ASC_IN_HOUSE".into(),
            if creds.in_house { "true" } else { "false" }.into(),
        ),
    ];

    let spec = CommandSpec {
        directory: tmp_path.clone(),
        program: "fastlane",
        args: vec!["ios".into(), "arc_fetch_testflight_build".into()],
        description: "Kiểm tra bản App Store / TestFlight".into(),
    };
    let mut res = tools::execute_with_options(spec.clone(), env_vars.clone(), None, None).await;
    if let Err(ref err) = res
        && (err.contains("Bundler::")
            || err.contains("Could not find")
            || err.contains("Could not locate Gemfile"))
    {
        res = tools::execute_with_options_no_bundle(spec, env_vars, None, None).await;
    }

    match res {
        Ok(out) => {
            let clean = tools::strip_ansi(&out);
            if let Some(build_num) = parse_app_store_build(&clean) {
                let (live, edit, state) = parse_app_store_info(&clean);
                let status = local_build.map_or(AppStoreCompare::Unknown, |lb| {
                    compare_app_store_builds(lb, build_num)
                });
                AppStoreSnapshot {
                    testflight_build: Some(build_num),
                    live_version: live,
                    edit_version: edit,
                    app_store_state: state,
                    status,
                    message: format!("Đã kiểm tra TestFlight {local_name} (build +{build_num})."),
                    raw_log: clean,
                    checked_at: now_str,
                }
            } else {
                AppStoreSnapshot {
                    status: AppStoreCompare::Failed,
                    message: "Fastlane không trả về APPSTORE_BUILD_ONLY.".into(),
                    raw_log: clean,
                    checked_at: now_str,
                    ..Default::default()
                }
            }
        }
        Err(e) => AppStoreSnapshot {
            status: AppStoreCompare::Failed,
            message: extract_fastlane_error_summary(&e),
            raw_log: tools::strip_ansi(&e),
            checked_at: now_str,
            ..Default::default()
        },
    }
}

/// Computes the next safe `(versionName, versionCode)` greater than both local & store codes.
pub fn compute_next_version(
    local_name: &str,
    local_code: i64,
    store_code: Option<i64>,
) -> (String, i64) {
    let base = store_code.map_or(local_code, |s| local_code.max(s));
    let next_code = base + 1;
    let next_name = if local_name.trim().is_empty() {
        "1.0.0".to_string()
    } else {
        local_name.trim().to_string()
    };
    (next_name, next_code)
}

/// Updates `version: <name>+<code>` inside `pubspec.yaml` preserving comments & formatting.
pub fn update_pubspec_version(
    project_dir: &Path,
    next_name: &str,
    next_code: i64,
) -> Result<String> {
    let pubspec = project_dir.join("pubspec.yaml");
    let raw =
        fs::read_to_string(&pubspec).map_err(|e| format!("Không đọc được pubspec.yaml · {e}"))?;
    let mut updated = false;
    let mut out = Vec::new();
    for line in raw.lines() {
        if !updated && line.trim_start().starts_with("version:") {
            out.push(format!("version: {next_name}+{next_code}"));
            updated = true;
        } else {
            out.push(line.to_string());
        }
    }
    if !updated {
        return Err("Không tìm thấy dòng `version:` trong pubspec.yaml.".into());
    }
    let mut final_text = out.join("\n");
    if raw.ends_with('\n') {
        final_text.push('\n');
    }
    fs::write(&pubspec, final_text).map_err(|e| format!("Không ghi được pubspec.yaml · {e}"))?;
    Ok(format!(
        "Đã cập nhật pubspec.yaml → {next_name}+{next_code}"
    ))
}

struct TempDirGuard(PathBuf);
impl Drop for TempDirGuard {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

const FALLBACK_FETCH_FASTFILE: &str = r#"default_platform(:android)

platform :android do
  lane :arc_fetch_store_code do |options|
    package_name = ENV["ANDROID_PACKAGE_NAME"].to_s.empty? ? options[:package_name].to_s : ENV["ANDROID_PACKAGE_NAME"].to_s
    track = ENV["PLAY_TRACK"].to_s.empty? ? (options[:track].to_s.empty? ? "production" : options[:track].to_s) : ENV["PLAY_TRACK"].to_s
    json_key = ENV["FASTLANE_KEY_PATH"].to_s.empty? ? options[:json_key].to_s : ENV["FASTLANE_KEY_PATH"].to_s

    codes = google_play_track_version_codes(
      package_name: package_name,
      track: track,
      json_key: json_key
    )
    max_code = (codes || []).map(&:to_i).max || 0
    puts "STORE_CODE_ONLY:#{max_code}"
    max_code
  end
end
"#;

pub async fn fetch_ch_play_store_version(
    project_dir: PathBuf,
    application_id: String,
    track: String,
    google_play_json: String,
) -> ChPlaySnapshot {
    let now_str = crate::store::now_iso().unwrap_or_default();
    let local_raw = fs::read_to_string(project_dir.join("pubspec.yaml"))
        .ok()
        .and_then(|s| {
            s.lines().find_map(|l| l.strip_prefix("version:")).map(|v| {
                v.split('#')
                    .next()
                    .unwrap_or("")
                    .trim()
                    .trim_matches(['"', '\''])
                    .to_string()
            })
        })
        .unwrap_or_default();
    let (_, local_code) = split_pubspec_version(&local_raw);

    if google_play_json.trim().is_empty() {
        return ChPlaySnapshot {
            store_code: None,
            status: ChPlayCompare::MissingCreds,
            message: "Chưa nạp Google Play Service Account JSON (vào Tùy chọn → Thiết lập).".into(),
            raw_log: String::new(),
            checked_at: now_str,
        };
    }
    if application_id.trim().is_empty() {
        return ChPlaySnapshot {
            store_code: None,
            status: ChPlayCompare::Failed,
            message: "Chưa nhận diện được applicationId từ build.gradle.".into(),
            raw_log: String::new(),
            checked_at: now_str,
        };
    }

    let tmp_path = std::env::temp_dir().join(format!("amc_play_{}", Uuid::new_v4()));
    if let Err(e) = fs::create_dir_all(&tmp_path) {
        return ChPlaySnapshot {
            store_code: None,
            status: ChPlayCompare::Failed,
            message: format!("Không tạo được thư mục tạm · {e}"),
            raw_log: String::new(),
            checked_at: now_str,
        };
    }
    let _guard = TempDirGuard(tmp_path.clone());
    let key_file = tmp_path.join("google-play-key.json");
    if let Err(e) = fs::write(&key_file, google_play_json.trim()) {
        return ChPlaySnapshot {
            store_code: None,
            status: ChPlayCompare::Failed,
            message: format!("Không ghi được file key tạm · {e}"),
            raw_log: String::new(),
            checked_at: now_str,
        };
    }

    let track_clean = if track.trim().is_empty() {
        "production".to_string()
    } else {
        track.trim().to_string()
    };
    let key_str = key_file.to_string_lossy().to_string();
    let android_dir = project_dir.join("android");
    let env_vars = vec![
        ("FASTLANE_KEY_PATH".into(), key_str),
        ("ANDROID_PACKAGE_NAME".into(), application_id.trim().into()),
        ("PLAY_TRACK".into(), track_clean.clone()),
    ];

    let spec = if let Some(plat_opt) = find_fetch_version_lane_platform(&project_dir) {
        let mut args = Vec::new();
        if let Some(plat) = plat_opt {
            args.push(plat);
        }
        args.push("fetch_version_code_from_play_store".into());
        args.push(format!("track:{track_clean}"));
        CommandSpec {
            directory: android_dir,
            program: "fastlane",
            args,
            description: "Kiểm tra version CH Play".into(),
        }
    } else {
        let fastfile = tmp_path.join("Fastfile");
        let _ = fs::write(&fastfile, FALLBACK_FETCH_FASTFILE);
        CommandSpec {
            directory: tmp_path.clone(),
            program: "fastlane",
            args: vec!["android".into(), "arc_fetch_store_code".into()],
            description: "Kiểm tra version CH Play".into(),
        }
    };

    let mut res = tools::execute_with_options(spec.clone(), env_vars.clone(), None, None).await;
    // If `bundle exec fastlane` failed due to missing bundled gems, retry directly with global `fastlane`.
    if let Err(ref err) = res
        && (err.contains("Bundler::")
            || err.contains("Could not find")
            || err.contains("Could not locate Gemfile"))
    {
        res = tools::execute_with_options_no_bundle(spec, env_vars, None, None).await;
    }
    match res {
        Ok(out) => {
            if let Some(code) = parse_store_version_code(&out) {
                let status =
                    local_code.map_or(ChPlayCompare::Unknown, |lc| compare_codes(lc, code));
                ChPlaySnapshot {
                    store_code: Some(code),
                    status,
                    message: format!("Đã đọc bản trên track {track_clean} (Store +{code})."),
                    raw_log: tools::strip_ansi(&out),
                    checked_at: now_str,
                }
            } else {
                ChPlaySnapshot {
                    store_code: None,
                    status: ChPlayCompare::Failed,
                    message: "Fastlane chạy xong nhưng không trả về STORE_CODE_ONLY.".into(),
                    raw_log: tools::strip_ansi(&out),
                    checked_at: now_str,
                }
            }
        }
        Err(e) => ChPlaySnapshot {
            store_code: None,
            status: ChPlayCompare::Failed,
            message: extract_fastlane_error_summary(&e),
            raw_log: tools::strip_ansi(&e),
            checked_at: now_str,
        },
    }
}

async fn run_preflight(
    project_dir: PathBuf,
    application_id: String,
    track: String,
    google_play_json: String,
) -> Result<PreflightReport> {
    let mut notes = Vec::new();
    let android_dir = project_dir.join("android");
    if !android_dir.is_dir() {
        return Err("Dự án không có thư mục android/.".into());
    }
    let fastfile_path = android_dir.join("fastlane/Fastfile");
    let fastfile_text = fs::read_to_string(&fastfile_path).unwrap_or_default();
    let supports_split = fastfile_text.contains("lane :build_aab")
        && fastfile_text.contains("lane :upload_to_chplay");
    if fastfile_text.is_empty() {
        notes.push(
            "⚠ Chưa có android/fastlane/Fastfile (bước Build vẫn dùng flutter build appbundle)."
                .into(),
        );
    } else if supports_split {
        notes.push("✓ Fastfile hỗ trợ tách riêng build_aab & upload_to_chplay.".into());
    } else {
        notes.push("• Fastfile chế độ chuẩn (build bằng flutter build appbundle).".into());
    }

    let pubspec = fs::read_to_string(project_dir.join("pubspec.yaml")).unwrap_or_default();
    let local_raw = pubspec
        .lines()
        .find_map(|l| l.strip_prefix("version:"))
        .unwrap_or("")
        .split('#')
        .next()
        .unwrap_or("")
        .trim()
        .trim_matches(['"', '\''])
        .to_string();
    let (local_name, local_code_opt) = split_pubspec_version(&local_raw);
    let local_code = local_code_opt.ok_or(
        "Version trong pubspec.yaml phải có dạng <versionName>+<versionCode> (vd: 1.2.0+15).",
    )?;

    // Check Git branch & dirty status
    let mut branch = String::new();
    let mut dirty_files = 0usize;
    if let Ok(st) = tools::git_inspect_repo(project_dir.clone()).await {
        branch = st.branch;
        dirty_files = st.files.len();
        if branch.is_empty() || branch == "HEAD" {
            notes.push(
                "⚠ Repo đang ở detached HEAD (bước Commit & Push có thể cần checkout nhánh)."
                    .into(),
            );
        } else {
            notes.push(format!(
                "✓ Nhánh Git: {branch} ({dirty_files} tệp đang thay đổi)."
            ));
        }
    } else {
        notes.push("⚠ Không phải Git repository (bước Commit & Push sẽ tự bỏ qua).".into());
    }

    let has_play_json = !google_play_json.trim().is_empty();
    let mut store_code = None;
    if has_play_json && !application_id.trim().is_empty() {
        let snap = fetch_ch_play_store_version(
            project_dir.clone(),
            application_id,
            track.clone(),
            google_play_json,
        )
        .await;
        if let Some(sc) = snap.store_code {
            store_code = Some(sc);
            notes.push(format!("✓ CH Play ({track}) hiện tại: versionCode {sc}."));
        } else {
            notes.push(format!("⚠ Không đọc được CH Play: {}", snap.message));
        }
    } else {
        notes.push("• Chưa có Google Play JSON (dùng local versionCode + 1).".into());
    }

    let (next_name, next_code) = compute_next_version(&local_name, local_code, store_code);
    notes.push(format!(
        "→ Phiên bản đề xuất: {next_name}+{next_code} (hiện tại {local_raw})."
    ));

    Ok(PreflightReport {
        branch,
        track,
        local_raw,
        store_code,
        next_name,
        next_code,
        dirty_files,
        supports_split,
        has_play_json,
        notes,
    })
}

async fn probe_single_tool(
    name: &'static str,
    program: &'static str,
    args: &'static [&'static str],
    hint: &'static str,
) -> DoctorCheck {
    let mut cmd = tools::build_command(program);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    match tokio::time::timeout(Duration::from_secs(15), cmd.output()).await {
        Ok(Ok(out)) if out.status.success() => {
            let stdout = tools::strip_ansi(&String::from_utf8_lossy(&out.stdout));
            let stderr = tools::strip_ansi(&String::from_utf8_lossy(&out.stderr));
            let first = stdout
                .lines()
                .chain(stderr.lines())
                .map(str::trim)
                .find(|l| {
                    !l.is_empty()
                        && !l.starts_with("fastlane installation at path")
                        && !l.starts_with("---")
                        && !l.starts_with("###")
                        && !l.contains("WARNING: fastlane requires")
                        && !l.ends_with("/bin/fastlane")
                })
                .unwrap_or("Đã cài")
                .chars()
                .take(64)
                .collect();
            DoctorCheck {
                name,
                program,
                installed: true,
                version: first,
                hint,
            }
        }
        _ => DoctorCheck {
            name,
            program,
            installed: false,
            version: "Chưa tìm thấy trong PATH".into(),
            hint,
        },
    }
}

pub async fn run_cicd_doctor() -> DoctorSnapshot {
    let specs: [(
        &'static str,
        &'static str,
        &'static [&'static str],
        &'static str,
    ); 10] = [
        (
            "Flutter SDK",
            "flutter",
            &["--version"],
            "Cài Flutter SDK & thêm bin/ vào PATH",
        ),
        ("Dart SDK", "dart", &["--version"], "Đi kèm Flutter SDK"),
        (
            "Git",
            "git",
            &["--version"],
            "Cài Git for Windows / Xcode CLI",
        ),
        (
            "Java (JDK)",
            "java",
            &["-version"],
            "Cài JDK 17+ cho Android Gradle",
        ),
        (
            "Keytool",
            "keytool",
            &["-help"],
            "Đi kèm JDK (tạo .jks ký APK/AAB)",
        ),
        (
            "Ruby",
            "ruby",
            &["--version"],
            "Cài Ruby 3.x (RubyInstaller trên Windows)",
        ),
        (
            "Bundler",
            "bundle",
            &["--version"],
            "Chạy `gem install bundler`",
        ),
        (
            "Fastlane",
            "fastlane",
            &["--version"],
            "Chạy `gem install fastlane`",
        ),
        (
            "Android ADB",
            "adb",
            &["version"],
            "Cài Android SDK Platform-Tools",
        ),
        (
            "Bash",
            "bash",
            &["--version"],
            "Đi kèm Git Bash trên Windows",
        ),
    ];
    let mut handles = Vec::with_capacity(specs.len());
    for (name, prog, args, hint) in specs {
        handles.push(tokio::spawn(probe_single_tool(name, prog, args, hint)));
    }
    let mut checks = Vec::with_capacity(handles.len());
    for h in handles {
        if let Ok(c) = h.await {
            checks.push(c);
        }
    }
    DoctorSnapshot {
        checked_at: store::now_iso().unwrap_or_default(),
        checks,
    }
}

impl App {
    pub fn hydrate_rw_secrets(&mut self, map: &std::collections::BTreeMap<String, String>) {
        if let Some(json) = map.get(secret_store::KEY_GOOGLE_PLAY_JSON) {
            self.rw.google_play_json = json.clone();
        }
        if let Some(raw) = map.get(secret_store::KEY_STORE_CREDENTIALS)
            && let Ok(val) = serde_json::from_str::<serde_json::Value>(raw)
            && let Some(obj) = val.as_object()
        {
            self.rw.store_creds.clear();
            for (k, v) in obj {
                self.rw
                    .store_creds
                    .insert(k.clone(), ProjectStoreCredentials::from_json(v));
            }
        }
    }

    pub fn active_store_creds(&self) -> ProjectStoreCredentials {
        let mut creds = self
            .project
            .as_ref()
            .and_then(|p| self.rw.store_creds.get(&normalize_project_key(&p.path)))
            .cloned()
            .unwrap_or_default();
        if creds.google_play_json.trim().is_empty() && !self.rw.google_play_json.trim().is_empty() {
            creds.google_play_json = self.rw.google_play_json.clone();
        }
        creds
    }

    fn persist_store_creds(&self) -> Job {
        let mut obj = serde_json::Map::new();
        for (k, v) in &self.rw.store_creds {
            obj.insert(k.clone(), v.to_json());
        }
        let payload = serde_json::Value::Object(obj).to_string();
        self.persist_os_secret(secret_store::KEY_STORE_CREDENTIALS, Some(payload))
    }

    pub fn load_project_resources(&self, path: PathBuf) -> Job {
        if self.demo {
            return Job::none();
        }
        background(
            move || store::load_project_resources(&path),
            |r| Msg::Rw(Rw::ResourcesLoaded(r)),
        )
    }

    pub fn rw(&mut self, msg: Rw) -> Job {
        match msg {
            Rw::OpenDialog => {
                self.account_menu_open = false;
                self.palette_open = false;
                let Some(p) = &self.project else {
                    self.push_toast("Chọn một thư mục dự án trước khi chạy Release.", true);
                    self.page = Page::Projects;
                    return Job::none();
                };
                self.page = Page::Projects;
                self.rw.dialog_open = true;
                self.rw.dialog_error.clear();
                self.rw.cancel_requested = false;
                if p.play && p.has_ios {
                    self.rw.target_picker = true;
                    return Job::none();
                }
                self.rw.target_picker = false;
                self.rw.selected_target = if p.play { "android" } else { "ios" };
                if self.rw.selected_target == "android" {
                    return self.rw(Rw::RunPreflight);
                }
            }
            Rw::CloseDialog => {
                if !self.rw.running {
                    self.rw.dialog_open = false;
                    self.rw.target_picker = false;
                }
            }
            Rw::ChooseTarget(target) => {
                self.rw.selected_target = target;
                self.rw.target_picker = false;
                self.rw.dialog_error.clear();
                if target == "android" {
                    return self.rw(Rw::RunPreflight);
                }
            }
            Rw::RunPreflight => {
                let Some(p) = self.project.clone() else {
                    return Job::none();
                };
                if self.demo {
                    let rep = PreflightReport {
                        branch: "main".into(),
                        track: self.release.config.track.clone(),
                        local_raw: p.version.clone(),
                        store_code: Some(41),
                        next_name: p.version_name.clone(),
                        next_code: p.version_code.unwrap_or(42) + 1,
                        dirty_files: 0,
                        supports_split: true,
                        has_play_json: true,
                        notes: vec![
                            "✓ [Demo] Nhánh Git: main (working tree sạch).".into(),
                            "✓ [Demo] CH Play (production): versionCode 41.".into(),
                            "→ Phiên bản đề xuất: 1.4.2+43.".into(),
                        ],
                    };
                    return self.rw(Rw::PreflightDone(Ok(rep)));
                }
                self.rw.preparing = true;
                self.rw.dialog_error.clear();
                self.rw.steps = StepKind::ALL
                    .into_iter()
                    .map(|kind| WorkflowStep {
                        kind,
                        status: StepStatus::Pending,
                        detail: String::new(),
                    })
                    .collect();
                let track = self.release.config.track.clone();
                let play_json = self.active_store_creds().google_play_json;
                return Job::perform(
                    run_preflight(p.path, p.application_id, track, play_json),
                    |r| Msg::Rw(Rw::PreflightDone(r)),
                );
            }
            Rw::PreflightDone(res) => {
                self.rw.preparing = false;
                match res {
                    Ok(report) => {
                        self.fields
                            .insert(Field::WorkflowNextName, report.next_name.clone());
                        self.fields
                            .insert(Field::WorkflowNextCode, report.next_code.to_string());
                        if let Some(s0) = self.rw.steps.first_mut() {
                            s0.status = StepStatus::Succeeded;
                            s0.detail = format!(
                                "{} · {}+{}",
                                report.track, report.next_name, report.next_code
                            );
                        }
                        self.rw.preflight = Some(report);
                    }
                    Err(e) => {
                        self.rw.dialog_error = e.clone();
                        if let Some(s0) = self.rw.steps.first_mut() {
                            s0.status = StepStatus::Failed;
                            s0.detail = e;
                        }
                    }
                }
            }
            Rw::StartPipeline => {
                if self.rw.running || self.rw.preflight.is_none() {
                    return Job::none();
                }
                self.rw.running = true;
                self.rw.cancel_requested = false;
                self.rw.dialog_error.clear();
                self.rw.dialog_log.clear();
                for s in self.rw.steps.iter_mut().skip(1) {
                    s.status = StepStatus::Pending;
                    s.detail.clear();
                }
                return self.launch_workflow_step(1);
            }
            Rw::RetryFromFailed => {
                if self.rw.running {
                    return Job::none();
                }
                let start_idx = self
                    .rw
                    .steps
                    .iter()
                    .position(|s| s.status == StepStatus::Failed)
                    .unwrap_or(1);
                self.rw.running = true;
                self.rw.cancel_requested = false;
                self.rw.dialog_error.clear();
                return self.launch_workflow_step(start_idx);
            }
            Rw::StopPipeline => {
                self.rw.cancel_requested = true;
                self.rw.running = false;
                self.rw.dialog_error = "Đã yêu cầu dừng quy trình Release.".into();
                self.release.step_label = "Đã dừng Release".into();
                self.release.exit_code = Some(1);
            }
            Rw::StepFinished(idx, res) => {
                if let Some(kind_label) = self.rw.steps.get(idx).map(|s| s.kind.label()) {
                    match res {
                        Ok(detail) => {
                            if let Some(step) = self.rw.steps.get_mut(idx) {
                                step.status = if detail.starts_with("Bỏ qua") {
                                    StepStatus::Skipped
                                } else {
                                    StepStatus::Succeeded
                                };
                                step.detail = detail.clone();
                            }
                            let line = format!("✓ [{kind_label}] {detail}");
                            self.rw.dialog_log.push(line.clone());
                            self.push_log_line(line);
                        }
                        Err(e) => {
                            if let Some(step) = self.rw.steps.get_mut(idx) {
                                step.status = StepStatus::Failed;
                                step.detail = e.clone();
                            }
                            self.rw.running = false;
                            self.rw.active_step = None;
                            self.rw.dialog_error = e.clone();
                            let line = format!("ERROR [{kind_label}]: {e}");
                            self.rw.dialog_log.push(line.clone());
                            self.push_log_line(line);
                            self.release.exit_code = Some(1);
                            self.release.step_progress = 1.0;
                            self.release.step_label = format!("Lỗi ở {kind_label}");
                            return Job::none();
                        }
                    }
                }
                if self.rw.cancel_requested {
                    self.rw.running = false;
                    self.rw.active_step = None;
                    return Job::none();
                }
                let next_idx = idx + 1;
                if next_idx < self.rw.steps.len() {
                    return self.launch_workflow_step(next_idx);
                }
                self.rw.running = false;
                self.rw.active_step = None;
                self.release.exit_code = Some(0);
                self.release.step_progress = 1.0;
                self.release.step_label = "Hoàn tất quy trình Release 8/8!".into();
                self.push_toast("Hoàn tất quy trình Release!", false);
                if let Some(p) = &self.project {
                    return self.update(Msg::Open(p.path.clone()));
                }
            }
            Rw::DispatchRemoteIos => {
                if self.demo {
                    self.push_toast("[Demo] Đã gửi lệnh Remote iOS Release sang Mac.", false);
                    return Job::none();
                }
                let url = self.value(Field::RelayUrl).trim().to_string();
                let tok = self.value(Field::RelayToken).trim().to_string();
                if url.is_empty() || tok.is_empty() {
                    self.rw.dialog_error =
                        "Cần cấu hình AMC Relay (Tùy chọn → Thông báo) để điều khiển máy Mac build iOS."
                            .into();
                    return Job::none();
                }
                let project_name = self
                    .project
                    .as_ref()
                    .and_then(|p| p.path.file_name())
                    .map(|s| s.to_string_lossy().into_owned())
                    .unwrap_or_else(|| "iOS App".into());
                let client = self.client.clone();
                self.rw.running = true;
                return Job::perform(
                    async move {
                        let out = net::relay_test_push(client, url, tok).await?;
                        Ok(format!("Remote iOS ({project_name}) → {out}"))
                    },
                    |r| Msg::Rw(Rw::RemoteIosDone(r)),
                );
            }
            Rw::RemoteIosDone(res) => {
                self.rw.running = false;
                match res {
                    Ok(msg) => {
                        self.rw.dialog_log.push(format!("✓ {msg}"));
                        self.push_toast("Đã gửi yêu cầu Remote iOS qua AMC Relay.", false);
                    }
                    Err(e) => self.rw.dialog_error = e,
                }
            }

            // --- Store Credentials Modal (Android JSON + JKS & iOS .p8) & Live Store Checks ---
            Rw::OpenAndroidCreds => {
                if self.project.is_none() {
                    self.push_toast("Chọn một thư mục dự án trước.", true);
                    return Job::none();
                }
                let c = self.active_store_creds();
                self.rw.cred_pending_json = c.google_play_json;
                self.rw.cred_key_same_as_store = c.key_password_same_as_store;
                self.rw.cred_force_jks = false;
                self.rw.cred_generating_jks = false;
                self.rw.cred_error.clear();
                self.fields.insert(Field::CredJksPath, c.jks_path);
                self.fields.remove(&Field::CredJksGenPass);
                self.fields.insert(Field::CredKeyAlias, c.key_alias);
                self.fields.insert(Field::CredStorePass, c.store_password);
                self.fields.insert(Field::CredKeyPass, c.key_password);
                self.rw.cred_dialog = StoreCredDialog::Android;
            }
            Rw::OpenIosCreds => {
                if self.project.is_none() {
                    self.push_toast("Chọn một thư mục dự án trước.", true);
                    return Job::none();
                }
                let c = self.active_store_creds();
                self.rw.cred_pending_p8 = c.p8_private_key;
                self.rw.cred_in_house = c.in_house;
                self.rw.cred_error.clear();
                self.fields.insert(Field::CredIosKeyId, c.key_id);
                self.fields.insert(Field::CredIosIssuerId, c.issuer_id);
                self.fields.insert(Field::CredIosTeamId, c.team_id);
                self.rw.cred_dialog = StoreCredDialog::Ios;
            }
            Rw::CloseCredsDialog => {
                self.rw.cred_dialog = StoreCredDialog::None;
                self.rw.cred_error.clear();
                self.fields.remove(&Field::CredJksGenPass);
                self.fields.remove(&Field::CredStorePass);
                self.fields.remove(&Field::CredKeyPass);
            }
            Rw::PickPlayJson => {
                if self.demo {
                    return Job::none();
                }
                return Job::perform(
                    async {
                        rfd::AsyncFileDialog::new()
                            .set_title("Chọn file JSON service-account của Google Play")
                            .add_filter("JSON", &["json"])
                            .pick_file()
                            .await
                            .map(|f| f.path().to_owned())
                    },
                    |p| Msg::Rw(Rw::PlayJsonPicked(p)),
                );
            }
            Rw::PlayJsonPicked(Some(path)) => match fs::read_to_string(&path) {
                Ok(raw) => {
                    if serde_json::from_str::<serde_json::Value>(&raw)
                        .ok()
                        .and_then(|v| v["client_email"].as_str().map(str::to_string))
                        .is_none()
                    {
                        self.rw.cred_error =
                            "File JSON không đúng định dạng Service Account (thiếu client_email)."
                                .into();
                        self.push_toast(self.rw.cred_error.clone(), true);
                        return Job::none();
                    }
                    self.rw.cred_error.clear();
                    self.rw.cred_pending_json = raw.clone();
                    if self.rw.cred_dialog == StoreCredDialog::None
                        && let Some(p) = &self.project
                    {
                        let key = normalize_project_key(&p.path);
                        let mut c = self.active_store_creds();
                        c.google_play_json = raw;
                        self.rw.store_creds.insert(key, c);
                        self.push_toast("Đã lưu mã hoá Google Play JSON.", false);
                        return self.persist_store_creds();
                    }
                    self.push_toast(
                        "Đã nạp file JSON service-account (bấm Lưu để xác nhận).",
                        false,
                    );
                }
                Err(e) => {
                    self.rw.cred_error = format!("Không đọc được file JSON · {e}");
                }
            },
            Rw::PlayJsonPicked(None) => {}
            Rw::PickJksFile => {
                if self.demo {
                    return Job::none();
                }
                return Job::perform(
                    async {
                        rfd::AsyncFileDialog::new()
                            .set_title("Chọn Android keystore (.jks / .keystore)")
                            .add_filter("Android Keystore", &["jks", "keystore"])
                            .pick_file()
                            .await
                            .map(|f| f.path().to_owned())
                    },
                    |p| Msg::Rw(Rw::JksFilePicked(p)),
                );
            }
            Rw::JksFilePicked(Some(path)) => {
                self.fields
                    .insert(Field::CredJksPath, path.to_string_lossy().to_string());
                self.rw.cred_error.clear();
            }
            Rw::JksFilePicked(None) => {}
            Rw::ToggleCredForceJks => {
                self.rw.cred_force_jks = !self.rw.cred_force_jks;
            }
            Rw::ToggleCredSamePass => {
                self.rw.cred_key_same_as_store = !self.rw.cred_key_same_as_store;
            }
            Rw::GenerateCredJks => {
                let Some(proj) = &self.project else {
                    return Job::none();
                };
                if self.demo {
                    self.push_toast("Chế độ mẫu không tạo file .jks thật.", false);
                    return Job::none();
                }
                let manual_pw = self.value(Field::CredJksGenPass).trim().to_string();
                if !manual_pw.is_empty() && manual_pw.len() < 6 {
                    self.rw.cred_error = "Mật khẩu JKS phải từ 6 ký tự trở lên.".into();
                    return Job::none();
                }
                let alias = self.value(Field::CredKeyAlias).trim().to_string();
                let dir = proj.path.clone();
                let force = self.rw.cred_force_jks;
                self.rw.cred_generating_jks = true;
                self.rw.cred_error.clear();
                return Job::perform(
                    tools::generate_android_keystore_detailed(dir, alias, manual_pw, force),
                    |r| Msg::Rw(Rw::CredJksGenerated(r)),
                );
            }
            Rw::CredJksGenerated(res) => {
                self.rw.cred_generating_jks = false;
                match res {
                    Ok(ks) => {
                        self.fields.insert(Field::CredJksPath, ks.keystore_path);
                        self.fields.insert(Field::CredKeyAlias, ks.key_alias);
                        self.fields
                            .insert(Field::CredJksGenPass, ks.store_password.clone());
                        self.fields
                            .insert(Field::CredStorePass, ks.store_password.clone());
                        self.fields.insert(Field::CredKeyPass, ks.key_password);
                        self.rw.cred_key_same_as_store = true;
                        self.push_log_line(format!("✓ {}", ks.summary));
                        self.push_toast("Đã tạo JKS keystore & điền tự động!", false);
                    }
                    Err(e) => {
                        self.rw.cred_error = e;
                    }
                }
            }
            Rw::SaveAndroidCreds => {
                let Some(proj) = &self.project else {
                    return Job::none();
                };
                if self.rw.cred_pending_json.trim().is_empty()
                    && self.value(Field::CredJksPath).trim().is_empty()
                {
                    self.rw.cred_error =
                        "Phải chọn file JSON service-account của Google Play hoặc JKS keystore."
                            .into();
                    return Job::none();
                }
                let key = normalize_project_key(&proj.path);
                let mut c = self.active_store_creds();
                c.google_play_json = self.rw.cred_pending_json.trim().to_string();
                c.jks_path = self.value(Field::CredJksPath).trim().to_string();
                c.key_alias = self.value(Field::CredKeyAlias).trim().to_string();
                c.store_password = self.value(Field::CredStorePass).trim().to_string();
                c.key_password_same_as_store = self.rw.cred_key_same_as_store;
                c.key_password = if self.rw.cred_key_same_as_store {
                    c.store_password.clone()
                } else {
                    self.value(Field::CredKeyPass).trim().to_string()
                };
                self.rw.store_creds.insert(key, c);
                self.rw.cred_dialog = StoreCredDialog::None;
                self.rw.cred_error.clear();
                self.fields.remove(&Field::CredJksGenPass);
                self.fields.remove(&Field::CredStorePass);
                self.fields.remove(&Field::CredKeyPass);
                self.push_toast(
                    "Đã lưu mã hoá thông tin Android (JSON & JKS) vào OS Credential Store.",
                    false,
                );
                let save_cfg = self.m1(crate::milestone1::M1::SaveReleaseConfig);
                return Job::batch([self.persist_store_creds(), save_cfg]);
            }
            Rw::ClearAndroidCreds => {
                let Some(proj) = &self.project else {
                    return Job::none();
                };
                let key = normalize_project_key(&proj.path);
                let mut c = self.active_store_creds();
                c.google_play_json.clear();
                c.jks_path.clear();
                c.key_alias.clear();
                c.store_password.clear();
                c.key_password.clear();
                c.key_password_same_as_store = true;
                self.rw.store_creds.insert(key, c);
                self.rw.google_play_json.clear();
                self.rw.cred_pending_json.clear();
                self.rw.cred_dialog = StoreCredDialog::None;
                self.rw.play_snapshot = Default::default();
                self.push_toast("Đã xoá thông tin đăng nhập Android của dự án này.", false);
                return Job::batch([
                    self.persist_store_creds(),
                    self.persist_os_secret(secret_store::KEY_GOOGLE_PLAY_JSON, None),
                ]);
            }
            Rw::PickP8File => {
                if self.demo {
                    return Job::none();
                }
                return Job::perform(
                    async {
                        rfd::AsyncFileDialog::new()
                            .set_title("Chọn file private key .p8 của App Store Connect")
                            .add_filter("App Store Connect Key (.p8)", &["p8", "txt"])
                            .pick_file()
                            .await
                            .map(|f| f.path().to_owned())
                    },
                    |p| Msg::Rw(Rw::P8FilePicked(p)),
                );
            }
            Rw::P8FilePicked(Some(path)) => match fs::read_to_string(&path) {
                Ok(raw) => match validate_p8_pem(&raw) {
                    Ok(pem) => {
                        self.rw.cred_pending_p8 = pem;
                        self.rw.cred_error.clear();
                        // Auto-infer Key ID from standard Apple filename `AuthKey_XXXXXXXXXX.p8`
                        if self.value(Field::CredIosKeyId).trim().is_empty()
                            && let Some(stem) = path.file_stem().and_then(|s| s.to_str())
                            && let Some(id) = stem.strip_prefix("AuthKey_")
                            && !id.is_empty()
                        {
                            self.fields.insert(Field::CredIosKeyId, id.to_string());
                        }
                        self.push_toast("Đã nạp private key .p8 hợp lệ.", false);
                    }
                    Err(e) => {
                        self.rw.cred_error = e;
                    }
                },
                Err(e) => {
                    self.rw.cred_error = format!("Không đọc được file .p8 · {e}");
                }
            },
            Rw::P8FilePicked(None) => {}
            Rw::ToggleCredInHouse => {
                self.rw.cred_in_house = !self.rw.cred_in_house;
            }
            Rw::SaveIosCreds => {
                let Some(proj) = &self.project else {
                    return Job::none();
                };
                if self.rw.cred_pending_p8.trim().is_empty() {
                    self.rw.cred_error = "Phải chọn file private key .p8.".into();
                    return Job::none();
                }
                let key_id = self.value(Field::CredIosKeyId).trim().to_string();
                let issuer_id = self.value(Field::CredIosIssuerId).trim().to_string();
                if key_id.is_empty() || issuer_id.is_empty() {
                    self.rw.cred_error = "Phải nhập đầy đủ Key ID và Issuer ID.".into();
                    return Job::none();
                }
                let key = normalize_project_key(&proj.path);
                let mut c = self.active_store_creds();
                c.p8_private_key = self.rw.cred_pending_p8.trim().to_string();
                c.key_id = key_id;
                c.issuer_id = issuer_id;
                c.team_id = self.value(Field::CredIosTeamId).trim().to_string();
                c.in_house = self.rw.cred_in_house;
                self.rw.store_creds.insert(key, c);
                self.rw.cred_dialog = StoreCredDialog::None;
                self.rw.cred_error.clear();
                self.push_toast(
                    "Đã lưu mã hoá API Key App Store (.p8) vào OS Credential Store.",
                    false,
                );
                return self.persist_store_creds();
            }
            Rw::ClearIosCreds => {
                let Some(proj) = &self.project else {
                    return Job::none();
                };
                let key = normalize_project_key(&proj.path);
                let mut c = self.active_store_creds();
                c.p8_private_key.clear();
                c.key_id.clear();
                c.issuer_id.clear();
                c.team_id.clear();
                c.in_house = false;
                self.rw.store_creds.insert(key, c);
                self.rw.cred_pending_p8.clear();
                self.rw.cred_dialog = StoreCredDialog::None;
                self.rw.app_store_snapshot = Default::default();
                self.push_toast("Đã xoá API Key App Store (.p8) của dự án này.", false);
                return self.persist_store_creds();
            }
            Rw::RefreshChPlay => {
                let Some(p) = self.project.clone() else {
                    return Job::none();
                };
                if self.demo {
                    self.rw.play_snapshot = ChPlaySnapshot {
                        store_code: Some(41),
                        status: ChPlayCompare::LocalHigher,
                        message: "[Demo] Local 42 > CH Play 41 (production)".into(),
                        raw_log: String::new(),
                        checked_at: "Demo".into(),
                    };
                    return Job::none();
                }
                self.rw.refreshing_play = true;
                let track = self.release.config.track.clone();
                let json = self.active_store_creds().google_play_json;
                return Job::perform(
                    fetch_ch_play_store_version(p.path, p.application_id, track, json),
                    |s| Msg::Rw(Rw::ChPlayDone(s)),
                );
            }
            Rw::ChPlayDone(snap) => {
                self.rw.refreshing_play = false;
                let msg = snap.message.clone();
                let is_err = matches!(
                    snap.status,
                    ChPlayCompare::Failed | ChPlayCompare::MissingCreds
                );
                if !snap.raw_log.trim().is_empty() {
                    self.push_log_line(format!("--- Check CH Play: {msg} ---"));
                    for line in snap.raw_log.lines().take(60) {
                        if !line.trim().is_empty() {
                            self.push_log_line(line.to_string());
                        }
                    }
                }
                self.rw.play_snapshot = snap;
                self.push_toast(msg, is_err);
            }
            Rw::RefreshAppStore => {
                let Some(p) = self.project.clone() else {
                    return Job::none();
                };
                if self.demo {
                    self.rw.app_store_snapshot = AppStoreSnapshot {
                        testflight_build: Some(41),
                        live_version: Some("1.4.1".into()),
                        edit_version: Some("1.4.2".into()),
                        app_store_state: Some("READY_FOR_SALE".into()),
                        status: AppStoreCompare::LocalHigher,
                        message: "[Demo] TestFlight +41 · App Store 1.4.1".into(),
                        raw_log: String::new(),
                        checked_at: "Demo".into(),
                    };
                    return Job::none();
                }
                self.rw.refreshing_app_store = true;
                let creds = self.active_store_creds();
                return Job::perform(fetch_app_store_version(p.path, p.bundle_id, creds), |s| {
                    Msg::Rw(Rw::AppStoreDone(s))
                });
            }
            Rw::AppStoreDone(snap) => {
                self.rw.refreshing_app_store = false;
                let msg = snap.message.clone();
                let is_err = matches!(
                    snap.status,
                    AppStoreCompare::Failed
                        | AppStoreCompare::MissingCreds
                        | AppStoreCompare::MissingBundleId
                );
                if !snap.raw_log.trim().is_empty() {
                    self.push_log_line(format!("--- Check App Store: {msg} ---"));
                    for line in snap.raw_log.lines().take(60) {
                        if !line.trim().is_empty() {
                            self.push_log_line(line.to_string());
                        }
                    }
                }
                self.rw.app_store_snapshot = snap;
                self.push_toast(msg, is_err);
            }
            Rw::RefreshAllStores => {
                let creds = self.active_store_creds();
                let mut jobs = Vec::new();
                if creds.has_google_play_json() && !self.rw.refreshing_play {
                    jobs.push(self.rw(Rw::RefreshChPlay));
                }
                if creds.has_p8_required() && !self.rw.refreshing_app_store {
                    jobs.push(self.rw(Rw::RefreshAppStore));
                }
                if jobs.is_empty() {
                    if let Some(p) = &self.project {
                        return self.update(Msg::Open(p.path.clone()));
                    }
                } else {
                    return Job::batch(jobs);
                }
            }

            // --- CI/CD Environment Doctor ---
            Rw::RunDoctor => {
                if self.rw.doctor_running {
                    return Job::none();
                }
                self.rw.doctor_running = true;
                return Job::perform(run_cicd_doctor(), |s| Msg::Rw(Rw::DoctorDone(s)));
            }
            Rw::DoctorDone(snap) => {
                self.rw.doctor_running = false;
                let msg = format!(
                    "CI/CD Doctor: đạt {}/{} công cụ.",
                    snap.installed_count(),
                    snap.checks.len()
                );
                self.rw.doctor = Some(snap);
                self.push_toast(msg, false);
            }
            Rw::ToggleDoctorOnlyMissing => {
                self.rw.doctor_only_missing = !self.rw.doctor_only_missing;
            }

            // --- Per-Project Resource Catalog ---
            Rw::ResourcesLoaded(Ok(list)) => {
                self.rw.resources = list;
            }
            Rw::ResourcesLoaded(Err(e)) => {
                self.rw.resource_notice = e;
            }
            Rw::ResourceKind(idx) => {
                self.rw.resource_kind_idx = idx % RESOURCE_KINDS.len();
            }
            Rw::ResourceFilterKind(idx) => {
                self.rw.resource_filter_kind = idx % (RESOURCE_KINDS.len() + 1);
            }
            Rw::AddResource => {
                let Some(proj) = &self.project else {
                    self.rw.resource_notice = "Chọn một dự án trước.".into();
                    return Job::none();
                };
                let title = self.value(Field::ResTitle).trim().to_string();
                let value = self.value(Field::ResValue).trim().to_string();
                let notes = self.value(Field::ResNotes).trim().to_string();
                if title.is_empty() || value.is_empty() {
                    self.rw.resource_notice = "Nhập đủ tiêu đề và đường dẫn/giá trị.".into();
                    return Job::none();
                }
                let item = ProjectResource {
                    id: Uuid::new_v4().to_string(),
                    project_path: proj.path.to_string_lossy().to_string(),
                    kind: RESOURCE_KINDS[self.rw.resource_kind_idx].to_string(),
                    title,
                    value,
                    notes,
                    updated_at: store::now_iso().unwrap_or_default(),
                };
                self.fields.remove(&Field::ResTitle);
                self.fields.remove(&Field::ResValue);
                self.fields.remove(&Field::ResNotes);
                if self.demo {
                    self.rw.resources.insert(0, item);
                    self.push_toast("Đã thêm tài nguyên (chế độ mẫu).", false);
                    return Job::none();
                }
                let path = proj.path.clone();
                self.push_toast("Đã lưu tài nguyên vào dự án.", false);
                return background(
                    move || {
                        store::save_project_resource(&item)?;
                        store::load_project_resources(&path)
                    },
                    |r| Msg::Rw(Rw::ResourcesLoaded(r)),
                );
            }
            Rw::DeleteResource(id) => {
                if self.demo {
                    self.rw.resources.retain(|r| r.id != id);
                    return Job::none();
                }
                let Some(path) = self.project.as_ref().map(|p| p.path.clone()) else {
                    return Job::none();
                };
                self.push_toast("Đã xoá tài nguyên.", false);
                return background(
                    move || {
                        store::delete_project_resource(&id)?;
                        store::load_project_resources(&path)
                    },
                    |r| Msg::Rw(Rw::ResourcesLoaded(r)),
                );
            }
        }
        Job::none()
    }

    fn launch_workflow_step(&mut self, idx: usize) -> Job {
        let Some(step) = self.rw.steps.get_mut(idx) else {
            return Job::none();
        };
        let kind = step.kind;
        step.status = StepStatus::Running;
        step.detail = "Đang thực thi…".into();
        self.rw.active_step = Some(idx);
        let total = self.rw.steps.len();
        self.release.step_progress = (idx as f32 / total as f32).clamp(0.1, 0.95);
        self.release.step_label = format!("BƯỚC {}/{total} · {}", idx + 1, kind.label());

        if self.demo {
            return Job::perform(
                async move {
                    tokio::time::sleep(Duration::from_millis(120)).await;
                    Ok(format!("[Demo] Hoàn tất {}", kind.label()))
                },
                move |r| Msg::Rw(Rw::StepFinished(idx, r)),
            );
        }

        let Some(proj) = self.project.clone() else {
            return self.rw(Rw::StepFinished(idx, Err("Chưa mở dự án.".into())));
        };
        let next_name = {
            let v = self.value(Field::WorkflowNextName).trim();
            if v.is_empty() {
                proj.version_name.clone()
            } else {
                v.to_string()
            }
        };
        let next_code = self
            .value(Field::WorkflowNextCode)
            .trim()
            .parse::<i64>()
            .unwrap_or(proj.version_code.unwrap_or(1) + 1);
        let release_note = self.value(Field::ReleaseNote).trim().to_string();
        let envs = self.release_env_vars();
        let play_json = self.active_store_creds().google_play_json;
        let supports_split = self
            .rw
            .preflight
            .as_ref()
            .is_some_and(|pf| pf.supports_split);
        let dirty_files = self.rw.preflight.as_ref().map_or(0, |pf| pf.dirty_files);
        let branch = self
            .rw
            .preflight
            .as_ref()
            .map(|pf| pf.branch.clone())
            .unwrap_or_default();
        let tg_token = self.value(Field::TelegramBotToken).trim().to_string();
        let tg_chat = self.value(Field::TelegramChatId).trim().to_string();
        let tg_auto = self.m4.telegram_auto_send;
        let client = self.client.clone();

        Job::perform(
            async move {
                match kind {
                    StepKind::Preflight => Ok("Preflight đã hoàn tất.".into()),
                    StepKind::VersionCode | StepKind::VersionName => {
                        tokio::task::spawn_blocking(move || {
                            update_pubspec_version(&proj.path, &next_name, next_code)
                        })
                        .await
                        .map_err(|e| e.to_string())?
                    }
                    StepKind::ReleaseNotes => {
                        let text = if release_note.is_empty() {
                            format!(
                                "Cập nhật phiên bản {next_name} ({next_code}) với nhiều cải tiến hiệu năng và độ ổn định."
                            )
                        } else {
                            release_note
                        };
                        let len = text.chars().count().min(MAX_CHANGELOG_CHARS);
                        let dir = proj.path.clone();
                        tokio::task::spawn_blocking(move || {
                            let files = write_play_changelog(&dir, Some(next_code), &text)
                                .map_err(|e| e.to_string())?;
                            Ok(format!(
                                "Đã ghi {} tệp changelog ({len} ký tự).",
                                files.len()
                            ))
                        })
                        .await
                        .map_err(|e| e.to_string())?
                    }
                    StepKind::CommitPush => {
                        if branch.is_empty() || branch == "HEAD" {
                            return Ok("Bỏ qua (không có nhánh Git hợp lệ).".into());
                        }
                        let msg = format!("chore(release): v{next_name}+{next_code}");
                        let _ = tools::execute_with_options(
                            CommandSpec {
                                directory: proj.path.clone(),
                                program: "git",
                                args: vec!["add".into(), "-A".into()],
                                description: String::new(),
                            },
                            vec![],
                            None,
                            None,
                        )
                        .await;
                        let commit_res = tools::execute_with_options(
                            CommandSpec {
                                directory: proj.path.clone(),
                                program: "git",
                                args: vec!["commit".into(), "-m".into(), msg],
                                description: String::new(),
                            },
                            vec![],
                            None,
                            None,
                        )
                        .await;
                        if let Err(e) = commit_res {
                            if dirty_files == 0 || e.contains("nothing to commit") {
                                return Ok("Bỏ qua (không có thay đổi mới để commit).".into());
                            }
                            return Err(e);
                        }
                        tools::execute_with_options(
                            CommandSpec {
                                directory: proj.path.clone(),
                                program: "git",
                                args: vec!["push".into()],
                                description: String::new(),
                            },
                            vec![],
                            None,
                            None,
                        )
                        .await?;
                        Ok(format!("Đã commit & push nhánh {branch}."))
                    }
                    StepKind::BuildAab => {
                        let spec = if supports_split {
                            CommandSpec {
                                directory: proj.path.join("android"),
                                program: "fastlane",
                                args: vec!["android".into(), "build_aab".into()],
                                description: "Build AAB".into(),
                            }
                        } else {
                            CommandSpec {
                                directory: proj.path.clone(),
                                program: "flutter",
                                args: vec!["build".into(), "appbundle".into(), "--release".into()],
                                description: "Flutter Build AAB".into(),
                            }
                        };
                        tools::execute_with_options(spec, envs, None, None).await?;
                        Ok("Build AAB thành công.".into())
                    }
                    StepKind::DeployPlay => {
                        let mut deploy_envs = envs;
                        let mut _guard = None;
                        if !play_json.trim().is_empty() {
                            let tmp =
                                std::env::temp_dir().join(format!("amc_deploy_{}", Uuid::new_v4()));
                            fs::create_dir_all(&tmp).map_err(|e| e.to_string())?;
                            let key_path = tmp.join("google-play-key.json");
                            fs::write(&key_path, play_json.trim()).map_err(|e| e.to_string())?;
                            deploy_envs.push((
                                "FASTLANE_KEY_PATH".into(),
                                key_path.to_string_lossy().to_string(),
                            ));
                            _guard = Some(TempDirGuard(tmp));
                        }
                        let spec = CommandSpec {
                            directory: proj.path.join("android"),
                            program: "fastlane",
                            args: vec!["android".into(), "upload_to_chplay".into()],
                            description: "Upload CH Play".into(),
                        };
                        tools::execute_with_options(spec, deploy_envs, None, None).await?;
                        Ok("Đã upload AAB lên Google Play.".into())
                    }
                    StepKind::VerifyNotify => {
                        if tg_auto && !tg_token.is_empty() && !tg_chat.is_empty() {
                            let app_name = proj
                                .path
                                .file_name()
                                .map(|s| s.to_string_lossy().into_owned())
                                .unwrap_or_else(|| "App".into());
                            let text = format!(
                                "🚀 Release thành công *{app_name}* v{next_name}+{next_code}!"
                            );
                            let _ =
                                net::telegram_send_message(client, tg_token, tg_chat, text).await;
                            Ok("Đã gửi thông báo Telegram sau phát hành.".into())
                        } else {
                            Ok("Hoàn tất phát hành (Telegram tự động đang tắt).".into())
                        }
                    }
                }
            },
            move |r| Msg::Rw(Rw::StepFinished(idx, r)),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_store_code_and_computes_safe_next_version() {
        assert_eq!(
            parse_store_version_code("[10:00:00]: \x1b[32mSTORE_CODE_ONLY=142\x1b[0m\nDone"),
            Some(142)
        );
        assert_eq!(parse_store_version_code("STORE_CODE_ONLY: 88"), Some(88));
        assert_eq!(
            parse_store_version_code("Current version code on production: 103"),
            Some(103)
        );
        assert_eq!(
            parse_store_version_code("STORE_CODE_ONLY:10\nSTORE_CODE_ONLY:105"),
            Some(105)
        );
        assert_eq!(parse_store_version_code("no code here"), None);

        assert_eq!(compare_codes(43, 42), ChPlayCompare::LocalHigher);
        assert_eq!(compare_codes(42, 42), ChPlayCompare::Equal);
        assert_eq!(compare_codes(40, 42), ChPlayCompare::LocalBehind);

        assert_eq!(
            compute_next_version("2.1.0", 40, Some(45)),
            ("2.1.0".into(), 46)
        );
        assert_eq!(
            compute_next_version("2.1.0", 50, Some(45)),
            ("2.1.0".into(), 51)
        );
    }

    #[test]
    fn updates_pubspec_version_in_place() {
        let dir = std::env::temp_dir().join(format!("amc_pubspec_{}", Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        fs::write(
            dir.join("pubspec.yaml"),
            "name: demo\nversion: 1.0.0+10\nenvironment:\n  sdk: ^3.0.0\n",
        )
        .unwrap();
        let msg = update_pubspec_version(&dir, "1.1.0", 11).unwrap();
        assert!(msg.contains("1.1.0+11"));
        let updated = fs::read_to_string(dir.join("pubspec.yaml")).unwrap();
        assert!(updated.contains("version: 1.1.0+11"));
        assert!(updated.contains("name: demo"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn validates_p8_pem_and_parses_app_store_output_and_store_creds_roundtrip() {
        let valid_pem = "-----BEGIN PRIVATE KEY-----\nMIGTAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBHkwdwIBAQQg1234567890abcdef\n-----END PRIVATE KEY-----";
        assert!(validate_p8_pem(valid_pem).is_ok());
        assert!(validate_p8_pem("not-a-key").is_err());

        let out = "APPSTORE_VERSION_INFO:{\"live\":\"2.8.0\",\"edit\":\"2.8.1\",\"state\":\"READY_FOR_SALE\"}\nAPPSTORE_BUILD_ONLY:104";
        assert_eq!(parse_app_store_build(out), Some(104));
        assert_eq!(
            parse_app_store_info(out),
            (
                Some("2.8.0".into()),
                Some("2.8.1".into()),
                Some("READY_FOR_SALE".into())
            )
        );

        let orig = ProjectStoreCredentials {
            google_play_json: "{\"client_email\":\"a@b.iam.gserviceaccount.com\"}".into(),
            jks_path: "android/fastlane/keys/release.jks".into(),
            key_alias: "release".into(),
            store_password: "secret".into(),
            key_password: "secret".into(),
            key_password_same_as_store: true,
            p8_private_key: valid_pem.into(),
            key_id: "ABC123DEFG".into(),
            issuer_id: "11111111-2222-3333-4444-555555555555".into(),
            team_id: "TEAM99".into(),
            in_house: false,
        };
        assert!(orig.has_google_play_json());
        assert!(orig.has_any_signing());
        assert!(orig.has_p8_required());
        let decoded = ProjectStoreCredentials::from_json(&orig.to_json());
        assert_eq!(decoded, orig);
    }
}
