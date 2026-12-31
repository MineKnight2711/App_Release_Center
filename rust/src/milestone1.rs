//! Milestone 1 core desktop workflows:
//! - Projects / Release config, AI Release Notes (Gemini + Workers AI), Store links & Auto-Healer
//! - Git Manager local operations, linked repos & GitHub PR API
//! - Plan Studio quick-add, move/reorder, checklist/notes/due dates, reminders & Flutter read-only import
//! - API Tool SQLite persistence, environments (`{{var}}`), Quick Requests & AMC Team sync

use crate::{App, Field, Job, Msg, Page, Result, background, net, repos, store, tools};
use amc_core::{
    api_tool::{
        API_METHODS, AUTH_TYPES, ApiToolAuth, ApiToolCollection, ApiToolEnvironment,
        ApiToolHistoryEntry, ApiToolQuickRequest, ApiToolRequest, ApiToolSnapshot, BODY_MODES,
        format_headers_text, format_kv_lines, parse_headers_text, parse_kv_lines,
    },
    git::{
        GitHubUser, PullRequestSummary, RemoteIdentity, RepoAccess, RepoStatus, parse_remote_url,
    },
    plan::{ChecklistItem, DueState, PlanReminder, WorkItem},
    project::{CommandSpec, PLAY_TRACKS, ProjectReleaseConfig, write_play_changelog},
};
use std::{collections::HashMap, path::PathBuf, sync::Arc};
use time::{OffsetDateTime, format_description::well_known::Rfc3339};
use uuid::Uuid;

#[derive(Default)]
pub struct ReleaseState {
    pub config: ProjectReleaseConfig,
    pub ai_status: String,
    pub cancel_tx: Option<tokio::sync::watch::Sender<bool>>,
    pub stdin_tx: Option<tokio::sync::mpsc::UnboundedSender<String>>,
    pub live_rx: Option<tokio::sync::mpsc::UnboundedReceiver<tools::LiveEvent>>,
    pub log_lines: Vec<String>,
    pub exit_code: Option<i32>,
    pub yes_no_prompt: Option<String>,
    pub log_expanded: bool,
    pub show_log_filter: bool,
    pub step_progress: f32,
    pub step_label: String,
    pub show_pull_panel: bool,
    pub show_jks_panel: bool,
    pub jks_force: bool,
    pub last_command: Option<CommandSpec>,
}

pub struct GitState {
    pub links: HashMap<String, PathBuf>,
    pub status: Option<RepoStatus>,
    pub gh_user: Option<GitHubUser>,
    pub repo_access: Option<RepoAccess>,
    pub prs: Vec<PullRequestSummary>,
    pub pr_draft: bool,
    pub push_before_pr: bool,
    pub active_tab: usize,
    pub notice: String,
}

impl Default for GitState {
    fn default() -> Self {
        Self {
            links: HashMap::new(),
            status: None,
            gh_user: None,
            repo_access: None,
            prs: Vec::new(),
            pr_draft: false,
            push_before_pr: true,
            active_tab: 0,
            notice: String::new(),
        }
    }
}

#[derive(Default)]
pub struct PlanState {
    pub due_filter: usize,
    pub show_archived: bool,
    pub reminders_paused: bool,
    pub due_banner: Vec<(PlanReminder, WorkItem)>,
    pub checklist_draft: Vec<ChecklistItem>,
    pub due_all_day: bool,
    pub notice: String,
}

pub struct ApiState {
    pub snapshot: ApiToolSnapshot,
    pub history: Vec<ApiToolHistoryEntry>,
    pub selected_collection: String,
    pub selected_request: Option<String>,
    pub team_mode: bool,
    pub read_only: bool,
    pub auth_type: usize,
    pub body_mode: usize,
    pub sidebar_tab: usize,
    pub confirm_quick: Option<ApiToolQuickRequest>,
    pub sync_status: String,
}

impl Default for ApiState {
    fn default() -> Self {
        let default_col = ApiToolCollection {
            id: "default".into(),
            name: "Collection mặc định".into(),
            environments: vec![ApiToolEnvironment {
                id: "env-default".into(),
                name: "Mặc định".into(),
                variables: vec![],
                updated_at: String::new(),
            }],
            active_environment_id: "env-default".into(),
            updated_at: String::new(),
        };
        Self {
            snapshot: ApiToolSnapshot {
                collections: vec![default_col],
                ..Default::default()
            },
            history: Vec::new(),
            selected_collection: "default".into(),
            selected_request: None,
            team_mode: false,
            read_only: false,
            auth_type: 0,
            body_mode: 0,
            sidebar_tab: 0,
            confirm_quick: None,
            sync_status: String::new(),
        }
    }
}

#[derive(Clone)]
pub enum M1 {
    // Projects / Release / AI / Healer
    ReleaseConfigLoaded(Result<ProjectReleaseConfig>),
    SaveReleaseConfig,
    ReleaseConfigSaved(Result<ProjectReleaseConfig>),
    SetTrack(usize),
    ToggleUploadImages,
    ToggleValidateImages,
    ToggleAutoHeal,
    OpenUrl(String),
    GenerateAiNotes,
    AiNotesReady(Result<(String, String)>),
    SavePlayChangelog,
    StopRelease,
    ReleasePoll,
    SendLiveStdin(String),
    RunCommandWithStdin,
    ClearLog,
    ToggleLogExpand,
    ToggleLogFilter,
    CopyAllLog,
    TogglePullPanel,
    RunPullBranch,
    RunProjectTask(&'static str),
    ToggleJksPanel,
    ToggleJksForce,
    GenerateKeystore,
    KeystoreDone(Result<String>),
    ScaffoldCicd(bool),
    OpenFolder(PathBuf),
    RemoveRecent(PathBuf),
    HealEntry(String),
    HealDone(String, Result<Arc<tools::HealOutcome>>),
    RollbackEntry(String),
    RollbackDone(String, Result<usize>),

    // Git Manager & GitHub PR
    GitLinksLoaded(Result<HashMap<String, PathBuf>>),
    LinkCatalogRepo(usize),
    LinkCatalogRepoPicked(usize, Option<PathBuf>),
    UnlinkCatalogRepo(usize),
    GitInspect,
    GitInspected(Result<RepoStatus>),
    GitAction(tools::GitOp),
    GitActionDone(Result<(String, Option<RepoStatus>)>),
    GitTab(usize),
    GhVerify,
    GhVerified(Result<GitHubUser>),
    GhRefreshRepo,
    GhAccessLoaded(Result<RepoAccess>),
    GhPrsLoaded(Result<Vec<PullRequestSummary>>),
    TogglePrDraft,
    TogglePushBeforePr,
    GhCreatePr,
    GhPrCreated(Result<PullRequestSummary>),

    // Plan Studio
    QuickAddTicket,
    MoveTicket {
        id: String,
        revision: i64,
        target_status: String,
        before_id: Option<String>,
    },
    ToggleCheckItem {
        id: String,
        revision: i64,
        index: usize,
    },
    AddDraftCheck,
    RemoveDraftCheck(usize),
    ToggleDraftCheck(usize),
    ToggleDueAllDay,
    SetDuePreset(&'static str),
    AddTicketNote,
    ArchiveTicket {
        id: String,
        revision: i64,
        archived: bool,
    },
    DeleteTicket(String),
    SetDueFilter(usize),
    ToggleShowArchived,
    ToggleRemindersPaused,
    AddReminder {
        item_id: String,
        offset_minutes: Option<i64>,
        interval_minutes: Option<i64>,
    },
    ActReminder(String, store::ReminderAction),
    CheckDueReminders,
    ImportFlutterPlanDb,
    ImportedFlutterPlanDb(Result<(store::Board, usize)>),
    ExportPlanBackup,
    ExportedPlanBackup(Result<usize>),

    // API Tool persistence & Team sync
    ApiLocalLoaded(Result<(ApiToolSnapshot, Vec<ApiToolHistoryEntry>)>),
    ApiSelectCollection(String),
    ApiCreateCollection,
    ApiDeleteCollection(String),
    ApiSelectEnvironment(String),
    ApiAddEnvironment,
    ApiSaveEnvVars,
    ApiSelectRequest(String),
    ApiDeleteRequest(String),
    ApiSaveCurrentRequest,
    ApiSaveQuickRequest,
    ApiRunQuickRequest(String),
    ApiConfirmQuickRequest,
    ApiCancelQuickRequest,
    ApiDeleteQuickRequest(String),
    ApiSetAuthType(usize),
    ApiSetBodyMode(usize),
    ApiSetSidebarTab(usize),
    ApiLoadHistory(usize),
    ApiExecuted(Box<ApiToolRequest>, u64, Result<Arc<net::HttpExecOutput>>),
    ApiHistorySaved(Result<Vec<ApiToolHistoryEntry>>),
    ApiToggleTeamMode,
    ApiSyncPullTeam,
    ApiTeamPulled(Result<ApiToolSnapshot>),
    ApiSyncPushDone(Result<String>),
    ApiImportLocalToTeam,
}

pub fn ticket_due_state(item: &WorkItem, now: OffsetDateTime) -> DueState {
    let Some(due_raw) = item.due_at_utc.as_deref() else {
        return DueState::None;
    };
    let Ok(due) = OffsetDateTime::parse(due_raw, &Rfc3339) else {
        return DueState::None;
    };
    if item.status == "done" {
        if let Some(done_raw) = item.completed_at.as_deref()
            && let Ok(done) = OffsetDateTime::parse(done_raw, &Rfc3339)
        {
            return if done <= due {
                DueState::DoneOnTime
            } else {
                DueState::DoneLate
            };
        }
        return DueState::DoneOnTime;
    }
    if due < now {
        return DueState::Overdue;
    }
    let delta = due - now;
    if due.date() == now.date() {
        DueState::Today
    } else if delta.whole_hours() <= 48 {
        DueState::Soon
    } else if delta.whole_days() <= 7 {
        DueState::ThisWeek
    } else {
        DueState::Later
    }
}

pub fn catalog_repo_key(index: usize) -> String {
    parse_remote_url(repos::REPOS[index].url)
        .map(|r| r.canonical_key)
        .unwrap_or_else(|| repos::REPOS[index].url.to_lowercase())
}

impl App {
    pub fn active_git_dir(&self) -> Option<PathBuf> {
        if let Some(i) = self.repo {
            let key = catalog_repo_key(i);
            if let Some(p) = self.git_mgr.links.get(&key)
                && p.is_dir()
            {
                return Some(p.clone());
            }
            return None;
        }
        self.project.as_ref().map(|p| p.path.clone())
    }

    pub fn active_remote_identity(&self) -> Option<RemoteIdentity> {
        if let Some(i) = self.repo {
            return parse_remote_url(repos::REPOS[i].url);
        }
        self.git_mgr
            .status
            .as_ref()
            .and_then(|s| parse_remote_url(&s.origin_url))
    }

    pub fn release_env_vars(&self) -> Vec<(String, String)> {
        let mut env = vec![
            ("PLAY_TRACK".into(), self.release.config.track.clone()),
            (
                "UPLOAD_PLAY_IMAGES".into(),
                if self.release.config.upload_listing_images {
                    "1".into()
                } else {
                    "0".into()
                },
            ),
        ];
        if !self.release.config.validate_listing_images {
            env.push(("SKIP_PLAY_IMAGE_CHECK".into(), "1".into()));
        }
        if let Some(p) = &self.project {
            if !p.application_id.is_empty() {
                env.push(("ANDROID_PACKAGE_NAME".into(), p.application_id.clone()));
            }
            if !p.android_flavor.is_empty() {
                env.push(("ANDROID_FLAVOR".into(), p.android_flavor.clone()));
            }
        }
        let creds = self.active_store_creds();
        if !creds.jks_path.trim().is_empty() {
            env.push(("ANDROID_JKS_PATH".into(), creds.jks_path.trim().into()));
        }
        if !creds.key_alias.trim().is_empty() {
            env.push(("KEY_ALIAS".into(), creds.key_alias.trim().into()));
        }
        if !creds.store_password.trim().is_empty() {
            env.push(("STORE_PASSWORD".into(), creds.store_password.trim().into()));
        }
        if !creds.effective_key_password().is_empty() {
            env.push((
                "KEY_PASSWORD".into(),
                creds.effective_key_password().to_string(),
            ));
        }
        env
    }

    pub fn sync_release_config_to_fields(&mut self) {
        self.fields.insert(
            Field::PlayConsoleUrl,
            self.release.config.play_console_url.clone(),
        );
        self.fields.insert(
            Field::AppStoreUrl,
            self.release.config.app_store_connect_url.clone(),
        );
        self.fields
            .insert(Field::GeminiKey, self.release.config.gemini_api_key.clone());
        self.fields.insert(
            Field::CustomPrompt,
            self.release.config.custom_prompt.clone(),
        );
    }

    pub fn load_project_release_config(&self, path: PathBuf) -> Job {
        if self.demo {
            return Job::none();
        }
        background(
            move || store::release_config(&path, None),
            |r| Msg::M1(M1::ReleaseConfigLoaded(r)),
        )
    }

    pub fn refresh_due_banner(&mut self) {
        if self.plan_ui.reminders_paused {
            self.plan_ui.due_banner.clear();
            return;
        }
        let now = OffsetDateTime::now_utc();
        let mut due = Vec::new();
        for rem in &self.board.reminders {
            if !rem.is_active() {
                continue;
            }
            if let Ok(eligible) = OffsetDateTime::parse(&rem.eligible_at, &Rfc3339)
                && eligible <= now
                && let Some(ticket) = self.board.tickets.iter().find(|t| t.id == rem.item_id)
            {
                due.push((rem.clone(), ticket.clone()));
            }
        }
        self.plan_ui.due_banner = due;
    }

    pub fn ensure_default_collection(&mut self) {
        if self.api.snapshot.collections.is_empty() {
            let def = ApiToolCollection {
                id: "default".into(),
                name: "Collection mặc định".into(),
                environments: vec![ApiToolEnvironment {
                    id: "env-default".into(),
                    name: "Mặc định".into(),
                    variables: vec![],
                    updated_at: store::now_iso().unwrap_or_default(),
                }],
                active_environment_id: "env-default".into(),
                updated_at: store::now_iso().unwrap_or_default(),
            };
            self.api.snapshot.collections.push(def);
        }
        if !self
            .api
            .snapshot
            .collections
            .iter()
            .any(|c| c.id == self.api.selected_collection)
        {
            self.api.selected_collection = self.api.snapshot.collections[0].id.clone();
        }
        self.sync_env_vars_field();
    }

    pub fn sync_env_vars_field(&mut self) {
        if let Some(col) = self
            .api
            .snapshot
            .collections
            .iter()
            .find(|c| c.id == self.api.selected_collection)
            && let Some(env) = col
                .environments
                .iter()
                .find(|e| e.id == col.active_environment_id)
                .or_else(|| col.environments.first())
        {
            self.fields
                .insert(Field::EnvVars, format_kv_lines(&env.variables));
        } else {
            self.fields.insert(Field::EnvVars, String::new());
        }
    }

    pub fn build_current_api_request(&self) -> ApiToolRequest {
        let now = store::now_iso().unwrap_or_default();
        let id = self
            .api
            .selected_request
            .clone()
            .unwrap_or_else(|| Uuid::new_v4().to_string());
        let auth_type = AUTH_TYPES[self.api.auth_type.min(AUTH_TYPES.len() - 1)].to_string();
        let body_mode = BODY_MODES[self.api.body_mode.min(BODY_MODES.len() - 1)].to_string();
        let body_raw = self.value(Field::Request).to_string();
        let url_encoded_fields = if body_mode == "urlEncoded" {
            parse_kv_lines(&body_raw)
        } else {
            vec![]
        };
        ApiToolRequest {
            id,
            name: self.value(Field::RequestName).trim().to_string(),
            method: self.method.to_string(),
            url: self.value(Field::Url).trim().to_string(),
            collection_id: self.api.selected_collection.clone(),
            folder_id: String::new(),
            headers: parse_headers_text(self.value(Field::Headers)),
            authorization: ApiToolAuth {
                auth_type,
                token: self.value(Field::Bearer).to_string(),
                username: self.value(Field::AuthUser).to_string(),
                password: self.value(Field::AuthPass).to_string(),
                api_key_name: self.value(Field::ApiKeyName).to_string(),
                api_key_value: self.value(Field::ApiKeyValue).to_string(),
            },
            body_mode,
            body: body_raw,
            multipart_fields: vec![],
            url_encoded_fields,
            updated_at: now,
        }
    }

    pub fn load_api_request_into_editor(&mut self, req: &ApiToolRequest) {
        self.api.selected_request = Some(req.id.clone());
        if !req.collection_id.is_empty()
            && self
                .api
                .snapshot
                .collections
                .iter()
                .any(|c| c.id == req.collection_id)
        {
            self.api.selected_collection = req.collection_id.clone();
            self.sync_env_vars_field();
        }
        self.method = API_METHODS
            .iter()
            .copied()
            .find(|m| m.eq_ignore_ascii_case(&req.method))
            .unwrap_or("GET");
        self.api.auth_type = AUTH_TYPES
            .iter()
            .position(|a| *a == req.authorization.auth_type)
            .unwrap_or(0);
        self.api.body_mode = BODY_MODES
            .iter()
            .position(|b| *b == req.body_mode)
            .unwrap_or(0)
            .min(1);
        self.fields.insert(Field::RequestName, req.name.clone());
        self.fields.insert(Field::Url, req.url.clone());
        self.fields
            .insert(Field::Headers, format_headers_text(&req.headers));
        self.fields
            .insert(Field::Bearer, req.authorization.token.clone());
        self.fields
            .insert(Field::AuthUser, req.authorization.username.clone());
        self.fields
            .insert(Field::AuthPass, req.authorization.password.clone());
        self.fields
            .insert(Field::ApiKeyName, req.authorization.api_key_name.clone());
        self.fields
            .insert(Field::ApiKeyValue, req.authorization.api_key_value.clone());
        let body_text = if req.body_mode == "urlEncoded" && !req.url_encoded_fields.is_empty() {
            format_kv_lines(&req.url_encoded_fields)
        } else {
            req.body.clone()
        };
        self.fields.insert(Field::Request, body_text);
        self.methods = false;
    }

    fn persist_or_sync_api_kind(&mut self, segment: &'static str) -> Job {
        self.api.snapshot.sort_all();
        if self.demo {
            return Job::none();
        }
        if self.api.team_mode
            && let Some(team_id) = self.auth.team_id.clone()
            && !self.token.is_empty()
        {
            if self.api.read_only {
                self.api.sync_status = "Chế độ chỉ đọc (không thể đồng bộ lên Team).".into();
                return Job::none();
            }
            let items = match segment {
                "collections" => serde_json::to_value(&self.api.snapshot.collections),
                "folders" => serde_json::to_value(&self.api.snapshot.folders),
                "requests" => serde_json::to_value(&self.api.snapshot.requests),
                "quick-requests" => serde_json::to_value(&self.api.snapshot.quick_requests),
                _ => return Job::none(),
            };
            let Ok(items_val) = items else {
                return Job::none();
            };
            let client = self.client.clone();
            let token = self.token.clone();
            self.api.sync_status = format!("Đang đồng bộ {segment} lên Team…");
            return Job::perform(
                async move {
                    net::team_replace_api_tools(client, token, team_id, segment, items_val)
                        .await
                        .map(|_| format!("Đã đồng bộ {segment} lên Team."))
                },
                |r| Msg::M1(M1::ApiSyncPushDone(r)),
            );
        }

        let snap = self.api.snapshot.clone();
        background(
            move || store::save_api_tool_snapshot(&snap).map(|_| "Đã lưu cục bộ.".into()),
            |r| Msg::M1(M1::ApiSyncPushDone(r)),
        )
    }

    pub fn send_api_tool_request(&mut self, req: ApiToolRequest) -> Job {
        if !self.pending.insert(Page::Http) {
            return Job::none();
        }
        let vars = self.api.snapshot.variables_for(&req.collection_id);
        let pkey = self.value(Field::ParamKey).to_string();
        let pval = self.value(Field::ParamValue).to_string();
        let epoch = self.epoch;
        let req_copy = req.clone();
        Job::perform(
            net::execute_api_tool_request(req, vars, pkey, pval),
            move |r| Msg::M1(M1::ApiExecuted(Box::new(req_copy), epoch, r.map(Arc::new))),
        )
    }

    pub fn m1(&mut self, msg: M1) -> Job {
        use Page::*;
        match msg {
            // --- Projects / Release / AI / Healer ---
            M1::ReleaseConfigLoaded(Ok(cfg)) => {
                self.release.config = cfg;
                self.sync_release_config_to_fields();
            }
            M1::ReleaseConfigLoaded(Err(e)) => self.release.ai_status = e,
            M1::SetTrack(i) => {
                if let Some(&t) = PLAY_TRACKS.get(i) {
                    self.release.config.track = t.into();
                    return self.m1(M1::SaveReleaseConfig);
                }
            }
            M1::ToggleUploadImages => {
                self.release.config.upload_listing_images =
                    !self.release.config.upload_listing_images;
                return self.m1(M1::SaveReleaseConfig);
            }
            M1::ToggleValidateImages => {
                self.release.config.validate_listing_images =
                    !self.release.config.validate_listing_images;
                return self.m1(M1::SaveReleaseConfig);
            }
            M1::ToggleAutoHeal => {
                self.release.config.auto_heal_enabled = !self.release.config.auto_heal_enabled;
                return self.m1(M1::SaveReleaseConfig);
            }
            M1::SaveReleaseConfig => {
                self.release.config.play_console_url =
                    self.value(Field::PlayConsoleUrl).trim().to_string();
                self.release.config.app_store_connect_url =
                    self.value(Field::AppStoreUrl).trim().to_string();
                self.release.config.gemini_api_key =
                    self.value(Field::GeminiKey).trim().to_string();
                let prompt = self.value(Field::CustomPrompt).trim().to_string();
                if !prompt.is_empty() {
                    self.release.config.custom_prompt = prompt;
                }
                if self.demo {
                    self.release.ai_status = "Đã cập nhật cấu hình (chế độ mẫu).".into();
                    return Job::none();
                }
                let gemini_key = self.release.config.gemini_api_key.clone();
                let os_save = if !gemini_key.is_empty() {
                    self.persist_os_secret(
                        crate::secret_store::KEY_GEMINI_API_KEY,
                        Some(gemini_key),
                    )
                } else {
                    Job::none()
                };
                if let Some(p) = &self.project {
                    let path = p.path.clone();
                    let cfg = self.release.config.clone();
                    return Job::batch([
                        os_save,
                        background(
                            move || store::release_config(&path, Some(cfg)),
                            |r| Msg::M1(M1::ReleaseConfigSaved(r)),
                        ),
                    ]);
                }
                return os_save;
            }
            M1::ReleaseConfigSaved(Ok(cfg)) => {
                self.release.config = cfg;
                self.release.ai_status = "Đã lưu cấu hình Release & Store.".into();
                self.push_toast("Đã lưu cấu hình Release & Store.", false);
            }
            M1::ReleaseConfigSaved(Err(e)) => {
                self.release.ai_status = format!("Lỗi lưu cấu hình · {e}");
            }
            M1::OpenUrl(url) => {
                let trimmed = url.trim().to_string();
                if !trimmed.starts_with("https://") && !trimmed.starts_with("http://localhost") {
                    self.note(self.page, "URL phải bắt đầu bằng https://");
                    return Job::none();
                }
                let page = self.page;
                return Job::perform(
                    async move {
                        #[cfg(windows)]
                        let program = "explorer.exe";
                        #[cfg(target_os = "macos")]
                        let program = "open";
                        #[cfg(target_os = "linux")]
                        let program = "xdg-open";
                        tokio::process::Command::new(program)
                            .arg(trimmed)
                            .spawn()
                            .map_err(|e| e.to_string())
                            .map(|_| ())
                    },
                    move |r| match r {
                        Ok(()) => Msg::Idle,
                        Err(e) => Msg::Done(page, 0, Err(e)),
                    },
                );
            }
            M1::GenerateAiNotes => {
                if self.demo {
                    self.fields.insert(
                        Field::ReleaseNote,
                        "Cảm ơn bạn đã sử dụng AMC demo_app.\n- Cải thiện tốc độ và độ ổn định giao diện.\nHãy cập nhật ngay để trải nghiệm nhé.".into(),
                    );
                    self.release.ai_status = "Đã tạo bản mẫu (chế độ demo).".into();
                    return Job::none();
                }
                let Some(proj) = self.project.clone() else {
                    self.release.ai_status = "Chọn thư mục dự án trước.".into();
                    return Job::none();
                };
                if !self.pending.insert(Projects) {
                    return Job::none();
                }
                self.release.ai_status = "Đang thu thập git log và tạo release note…".into();
                let client = self.client.clone();
                let amc_token = self.token.clone();
                let saved_key = self.value(Field::GeminiKey).trim().to_string();
                let gemini_key = net::resolve_gemini_key(
                    if saved_key.is_empty() {
                        &self.release.config.gemini_api_key
                    } else {
                        &saved_key
                    },
                    Some(&proj.path),
                );
                let custom_prompt = {
                    let p = self.value(Field::CustomPrompt).trim();
                    if p.is_empty() {
                        self.release.config.custom_prompt.clone()
                    } else {
                        p.to_string()
                    }
                };
                let app_name = proj
                    .path
                    .file_name()
                    .unwrap_or_default()
                    .to_string_lossy()
                    .into_owned();
                let version = proj.version.clone();
                return Job::perform(
                    async move {
                        let collected = tools::collect_release_commits(proj.path).await;
                        net::generate_release_notes(
                            client,
                            amc_token,
                            gemini_key,
                            app_name,
                            version,
                            collected.git_range,
                            custom_prompt,
                            collected.formatted,
                            collected.subjects,
                        )
                        .await
                        .map(|res| (res.text, res.source))
                    },
                    |r| Msg::M1(M1::AiNotesReady(r)),
                );
            }
            M1::AiNotesReady(r) => {
                self.pending.remove(&Projects);
                match r {
                    Ok((text, source)) => {
                        self.fields.insert(Field::ReleaseNote, text);
                        self.release.ai_status = format!("Nguồn: {source}");
                    }
                    Err(e) => self.release.ai_status = format!("Lỗi tạo AI note · {e}"),
                }
            }
            M1::SavePlayChangelog => {
                if self.demo {
                    self.release.ai_status = "Chế độ mẫu không ghi tệp changelog.".into();
                    return Job::none();
                }
                let Some(proj) = &self.project else {
                    self.release.ai_status = "Chọn dự án trước.".into();
                    return Job::none();
                };
                let notes = self.value(Field::ReleaseNote);
                match write_play_changelog(&proj.path, proj.version_code, notes) {
                    Ok(files) => {
                        let msg = format!(
                            "Đã ghi {} tệp changelog ({} ký tự).",
                            files.len(),
                            notes.trim().chars().count().min(500)
                        );
                        self.release.ai_status = msg.clone();
                        self.push_toast(msg, false);
                    }
                    Err(e) => self.release.ai_status = format!("Không ghi được changelog · {e}"),
                }
            }
            M1::StopRelease => {
                if let Some(tx) = self.release.cancel_tx.take() {
                    let _ = tx.send(true);
                    self.release.ai_status = "Đã gửi tín hiệu dừng cây tiến trình…".into();
                    self.release.step_label = "Đang dừng tiến trình…".into();
                }
            }
            M1::ReleasePoll => {
                self.drain_release_stream();
            }
            M1::SendLiveStdin(line) => {
                if let Some(tx) = &self.release.stdin_tx {
                    let _ = tx.send(line.clone());
                    self.push_log_line(format!("> {line}"));
                    self.release.yes_no_prompt = None;
                }
            }
            M1::RunCommandWithStdin => {
                let input = self.take(Field::StdinInput);
                if input.trim().is_empty() {
                    return Job::none();
                }
                if let Some(tx) = &self.release.stdin_tx {
                    let _ = tx.send(input.clone());
                    self.push_log_line(format!("> {input}"));
                    self.release.yes_no_prompt = None;
                    return Job::none();
                }
                if let Some(spec) = self
                    .confirm
                    .take()
                    .or_else(|| self.release.last_command.clone())
                {
                    return self.run_release_command(spec, Some(input));
                }
            }
            M1::ClearLog => {
                self.release.log_lines.clear();
                self.release.exit_code = None;
                self.release.yes_no_prompt = None;
                self.output.remove(&Projects);
            }
            M1::ToggleLogExpand => {
                self.release.log_expanded = !self.release.log_expanded;
            }
            M1::ToggleLogFilter => {
                self.release.show_log_filter = !self.release.show_log_filter;
                if !self.release.show_log_filter {
                    self.fields.remove(&Field::LogFilter);
                }
            }
            M1::CopyAllLog => {
                let joined = if !self.release.log_lines.is_empty() {
                    self.release.log_lines.join("\n")
                } else {
                    self.output
                        .get(&Projects)
                        .map(|s| s.to_string())
                        .unwrap_or_default()
                };
                if !joined.is_empty() {
                    self.push_toast("Đã sao chép toàn bộ log.", false);
                    return iced::clipboard::write(joined);
                }
            }
            M1::TogglePullPanel => {
                self.release.show_pull_panel = !self.release.show_pull_panel;
                self.release.show_jks_panel = false;
                if self.value(Field::PullRemote).is_empty() {
                    self.fields.insert(Field::PullRemote, "origin".into());
                }
                if self.value(Field::PullBranch).is_empty() {
                    let branch = self
                        .git_mgr
                        .status
                        .as_ref()
                        .map(|s| s.branch.clone())
                        .filter(|b| !b.is_empty() && b != "HEAD")
                        .unwrap_or_else(|| "main".into());
                    self.fields.insert(Field::PullBranch, branch);
                }
            }
            M1::RunPullBranch => {
                let Some(proj) = &self.project else {
                    return Job::none();
                };
                let remote = {
                    let r = self.value(Field::PullRemote).trim();
                    if r.is_empty() { "origin" } else { r }.to_string()
                };
                let branch = self.value(Field::PullBranch).trim().to_string();
                let mut args = vec!["pull".to_string(), remote];
                if !branch.is_empty() {
                    args.push(branch);
                }
                self.release.show_pull_panel = false;
                let spec = CommandSpec {
                    directory: proj.path.clone(),
                    program: "git",
                    args,
                    description: "Pull nhánh từ Remote".into(),
                };
                return self.run_release_command(spec, None);
            }
            M1::RunProjectTask(kind) => {
                let Some(proj) = &self.project else {
                    self.push_toast("Chọn một dự án trước.", true);
                    return Job::none();
                };
                if self.demo {
                    self.push_log_line(format!("[Demo] Giả lập tác vụ: {kind}"));
                    self.push_toast(format!("Đã chạy mẫu: {kind}"), false);
                    return Job::none();
                }
                let spec = match kind {
                    "flutter_clean" => CommandSpec {
                        directory: proj.path.clone(),
                        program: "flutter",
                        args: vec!["clean".into()],
                        description: "Dọn build cache Flutter".into(),
                    },
                    "flutter_pub_get" => CommandSpec {
                        directory: proj.path.clone(),
                        program: "flutter",
                        args: vec!["pub".into(), "get".into()],
                        description: "Tải lại packages pubspec.yaml".into(),
                    },
                    "update_fastlane" => CommandSpec {
                        directory: proj.path.clone(),
                        program: "gem",
                        args: vec!["update".into(), "fastlane".into()],
                        description: "Cập nhật Fastlane qua RubyGems".into(),
                    },
                    _ => CommandSpec {
                        directory: proj.path.clone(),
                        program: "fastlane",
                        args: vec!["--version".into()],
                        description: "Kiểm tra phiên bản Fastlane".into(),
                    },
                };
                return self.run_release_command(spec, None);
            }
            M1::ToggleJksPanel => {
                self.release.show_jks_panel = !self.release.show_jks_panel;
                self.release.show_pull_panel = false;
                if self.value(Field::JksAlias).is_empty() {
                    self.fields.insert(Field::JksAlias, "upload".into());
                }
            }
            M1::ToggleJksForce => {
                self.release.jks_force = !self.release.jks_force;
            }
            M1::GenerateKeystore => {
                let Some(proj) = &self.project else {
                    return Job::none();
                };
                if self.demo {
                    self.push_toast("Chế độ mẫu không tạo file .jks thật.", false);
                    return Job::none();
                }
                let dir = proj.path.clone();
                let alias = self.value(Field::JksAlias).trim().to_string();
                let pass = self.take(Field::JksPassword);
                let force = self.release.jks_force;
                self.release.show_jks_panel = false;
                return Job::perform(
                    tools::generate_android_keystore(dir, alias, pass, force),
                    |r| Msg::M1(M1::KeystoreDone(r)),
                );
            }
            M1::KeystoreDone(res) => match res {
                Ok(msg) => {
                    self.push_log_line(format!("✓ {msg}"));
                    self.push_toast(msg, false);
                }
                Err(e) => {
                    self.push_log_line(format!("ERROR: {e}"));
                    self.push_toast(e, true);
                }
            },
            M1::ScaffoldCicd(fallback) => {
                let Some(dir) = self.project.as_ref().map(|p| p.path.clone()) else {
                    return Job::none();
                };
                if self.demo {
                    self.push_toast("Chế độ mẫu không ghi script vào ổ đĩa.", false);
                    return Job::none();
                }
                match tools::scaffold_android_cicd(&dir, fallback) {
                    Ok(msg) => {
                        self.push_log_line(format!("✓ {msg}"));
                        self.push_toast(msg, false);
                        return self.update(Msg::Open(dir));
                    }
                    Err(e) => {
                        self.push_log_line(format!("ERROR: {e}"));
                        self.push_toast(e, true);
                    }
                }
            }
            M1::OpenFolder(path) => {
                let target = path.to_string_lossy().to_string();
                return Job::perform(
                    async move {
                        #[cfg(windows)]
                        let program = "explorer.exe";
                        #[cfg(target_os = "macos")]
                        let program = "open";
                        #[cfg(target_os = "linux")]
                        let program = "xdg-open";
                        let _ = tokio::process::Command::new(program).arg(target).spawn();
                    },
                    |()| Msg::Idle,
                );
            }
            M1::RemoveRecent(path) => {
                self.board.recents.retain(|p| p != &path);
                self.push_toast("Đã gỡ khỏi danh sách gần đây.", false);
            }
            M1::HealEntry(id) => {
                if self.demo || self.busy(Projects) {
                    return Job::none();
                }
                let Some(entry) = self.ledger.items.iter().find(|e| e.id == id).cloned() else {
                    return Job::none();
                };
                let Some(playbook) = entry.playbook else {
                    self.note(
                        Ledger,
                        "Lỗi này thuộc loại loại trừ hoặc cần xử lý thủ công.",
                    );
                    return Job::none();
                };
                if !self.pending.insert(Projects) {
                    return Job::none();
                }
                let eid = id.clone();
                return Job::perform(
                    tools::execute_playbook(entry.project, playbook, entry.conflict_code),
                    move |r| Msg::M1(M1::HealDone(eid, r.map(Arc::new))),
                );
            }
            M1::HealDone(id, r) => {
                self.pending.remove(&Projects);
                match r {
                    Ok(outcome) => {
                        let summary = outcome.summary.clone();
                        self.ledger.record_heal_result(
                            &id,
                            summary.clone(),
                            outcome.snapshot_dir.clone(),
                            false,
                            !self.demo,
                        );
                        self.note(Projects, summary.clone());
                        self.note(Ledger, summary);
                        if let Some(path) = self.project.as_ref().map(|p| p.path.clone()) {
                            return self.update(Msg::Open(path));
                        }
                    }
                    Err(e) => {
                        self.ledger.record_heal_result(
                            &id,
                            format!("Tự sửa thất bại · {e}"),
                            None,
                            false,
                            !self.demo,
                        );
                        self.note(Ledger, format!("Tự sửa thất bại · {e}"));
                    }
                }
            }
            M1::RollbackEntry(id) => {
                if self.demo {
                    return Job::none();
                }
                let Some(entry) = self.ledger.items.iter().find(|e| e.id == id).cloned() else {
                    return Job::none();
                };
                let Some(snap) = entry.snapshot_dir else {
                    self.note(Ledger, "Mục này không có snapshot để rollback.");
                    return Job::none();
                };
                let proj = entry.project;
                let eid = id.clone();
                return Job::perform(
                    async move {
                        tokio::task::spawn_blocking(move || tools::rollback_snapshot(&proj, &snap))
                            .await
                            .map_err(|e| e.to_string())?
                    },
                    move |r| Msg::M1(M1::RollbackDone(eid, r)),
                );
            }
            M1::RollbackDone(id, r) => match r {
                Ok(n) => {
                    let msg = format!("Đã rollback {n} tệp từ snapshot.");
                    self.ledger
                        .record_heal_result(&id, msg.clone(), None, false, !self.demo);
                    self.note(Ledger, msg);
                }
                Err(e) => self.note(Ledger, format!("Rollback thất bại · {e}")),
            },

            // --- Git Manager & GitHub PR ---
            M1::GitLinksLoaded(Ok(links)) => {
                self.git_mgr.links = links;
            }
            M1::GitLinksLoaded(Err(e)) => self.git_mgr.notice = e,
            M1::LinkCatalogRepo(i) => {
                if self.demo {
                    return Job::none();
                }
                return Job::perform(
                    async move {
                        rfd::AsyncFileDialog::new()
                            .set_title(format!(
                                "Liên kết thư mục local cho {}",
                                repos::REPOS[i].name
                            ))
                            .pick_folder()
                            .await
                            .map(|f| f.path().to_owned())
                    },
                    move |p| Msg::M1(M1::LinkCatalogRepoPicked(i, p)),
                );
            }
            M1::LinkCatalogRepoPicked(i, Some(path)) => {
                let key = catalog_repo_key(i);
                self.git_mgr.links.insert(key.clone(), path.clone());
                self.repo = Some(i);
                let save = background(
                    move || store::set_git_link(key, Some(path)),
                    |r| Msg::M1(M1::GitLinksLoaded(r)),
                );
                return Job::batch([save, self.m1(M1::GitInspect)]);
            }
            M1::LinkCatalogRepoPicked(_, None) => {}
            M1::UnlinkCatalogRepo(i) => {
                let key = catalog_repo_key(i);
                self.git_mgr.links.remove(&key);
                self.git_mgr.status = None;
                self.git_mgr.notice = "Đã hủy liên kết thư mục local.".into();
                if !self.demo {
                    return background(
                        move || store::set_git_link(key, None),
                        |r| Msg::M1(M1::GitLinksLoaded(r)),
                    );
                }
            }
            M1::GitInspect => {
                if self.demo {
                    return Job::none();
                }
                let Some(dir) = self.active_git_dir() else {
                    self.git_mgr.status = None;
                    return Job::none();
                };
                if !self.pending.insert(Git) {
                    return Job::none();
                }
                return Job::perform(tools::git_inspect_repo(dir), |r| {
                    Msg::M1(M1::GitInspected(r))
                });
            }
            M1::GitInspected(r) => {
                self.pending.remove(&Git);
                match r {
                    Ok(st) => {
                        if self.value(Field::PrBase).trim().is_empty()
                            && !st.default_branch.is_empty()
                        {
                            self.fields.insert(Field::PrBase, st.default_branch.clone());
                        }
                        if self.value(Field::PrHead).trim().is_empty() && !st.branch.is_empty() {
                            self.fields.insert(Field::PrHead, st.branch.clone());
                        }
                        self.git_mgr.status = Some(st);
                        self.git_mgr.notice.clear();
                    }
                    Err(e) => self.git_mgr.notice = format!("Không đọc được Git · {e}"),
                }
            }
            M1::GitAction(op) => {
                if self.demo {
                    return Job::none();
                }
                let Some(dir) = self.active_git_dir() else {
                    self.git_mgr.notice = "Liên kết thư mục local trước.".into();
                    return Job::none();
                };
                if !self.pending.insert(Git) {
                    return Job::none();
                }
                let pat = self.value(Field::GitHubPat).to_string();
                let is_commit = matches!(&op, tools::GitOp::Commit(_));
                if is_commit {
                    self.fields.remove(&Field::GitCommitMsg);
                }
                if matches!(&op, tools::GitOp::CreateBranch(_)) {
                    self.fields.remove(&Field::GitNewBranch);
                }
                return Job::perform(tools::git_run_op(dir, op, pat), |r| {
                    Msg::M1(M1::GitActionDone(r))
                });
            }
            M1::GitActionDone(r) => {
                self.pending.remove(&Git);
                match r {
                    Ok((summary, status_opt)) => {
                        if let Some(st) = status_opt {
                            self.fields.insert(Field::PrHead, st.branch.clone());
                            self.git_mgr.status = Some(st);
                        }
                        self.note(Git, summary.clone());
                        self.git_mgr.notice =
                            summary.lines().next().unwrap_or("Hoàn tất.").to_string();
                    }
                    Err(e) => {
                        self.note(Git, e.clone());
                        self.git_mgr.notice =
                            e.lines().next().unwrap_or("Thao tác Git lỗi.").to_string();
                    }
                }
            }
            M1::GitTab(t) => self.git_mgr.active_tab = t,
            M1::GhVerify => {
                if self.demo {
                    return Job::none();
                }
                let pat = self.value(Field::GitHubPat).to_string();
                if pat.trim().is_empty() {
                    self.git_mgr.notice = "Nhập GitHub Personal Access Token trước.".into();
                    return Job::none();
                }
                return Job::perform(net::github_verify(self.client.clone(), pat), |r| {
                    Msg::M1(M1::GhVerified(r))
                });
            }
            M1::GhVerified(r) => match r {
                Ok(user) => {
                    self.git_mgr.notice = format!(
                        "Đã xác thực GitHub: @{} ({})",
                        user.login,
                        if user.scopes.is_empty() {
                            "fine-grained".into()
                        } else {
                            user.scopes.join(", ")
                        }
                    );
                    self.git_mgr.gh_user = Some(user);
                    let pat = self.value(Field::GitHubPat).trim().to_string();
                    let save_pat = if !pat.is_empty() {
                        self.persist_os_secret(crate::secret_store::KEY_GITHUB_PAT, Some(pat))
                    } else {
                        Job::none()
                    };
                    return Job::batch([save_pat, self.m1(M1::GhRefreshRepo)]);
                }
                Err(e) => self.git_mgr.notice = e,
            },
            M1::GhRefreshRepo => {
                if self.demo {
                    return Job::none();
                }
                let Some(remote) = self.active_remote_identity().filter(|r| r.is_github()) else {
                    self.git_mgr.notice = "Repo hiện tại không phải GitHub.".into();
                    return Job::none();
                };
                let pat = self.value(Field::GitHubPat).to_string();
                let c1 = self.client.clone();
                let c2 = self.client.clone();
                let (o1, r1, p1) = (remote.owner.clone(), remote.repo.clone(), pat.clone());
                let (o2, r2, p2) = (remote.owner, remote.repo, pat);
                return Job::batch([
                    Job::perform(net::github_repo_access(c1, p1, o1, r1), |r| {
                        Msg::M1(M1::GhAccessLoaded(r))
                    }),
                    Job::perform(net::github_list_prs(c2, p2, o2, r2), |r| {
                        Msg::M1(M1::GhPrsLoaded(r))
                    }),
                ]);
            }
            M1::GhAccessLoaded(r) => match r {
                Ok(acc) => {
                    if self.value(Field::PrBase).trim().is_empty() {
                        self.fields
                            .insert(Field::PrBase, acc.default_branch.clone());
                    }
                    self.git_mgr.repo_access = Some(acc);
                }
                Err(e) => self.git_mgr.notice = e,
            },
            M1::GhPrsLoaded(r) => match r {
                Ok(prs) => {
                    self.git_mgr.notice = format!("Tìm thấy {} Pull Request đang mở.", prs.len());
                    self.git_mgr.prs = prs;
                }
                Err(e) => self.git_mgr.notice = e,
            },
            M1::TogglePrDraft => self.git_mgr.pr_draft = !self.git_mgr.pr_draft,
            M1::TogglePushBeforePr => self.git_mgr.push_before_pr = !self.git_mgr.push_before_pr,
            M1::GhCreatePr => {
                if self.demo {
                    return Job::none();
                }
                let Some(remote) = self.active_remote_identity().filter(|r| r.is_github()) else {
                    self.git_mgr.notice = "Không xác định được repo GitHub.".into();
                    return Job::none();
                };
                let pat = self.value(Field::GitHubPat).to_string();
                let title = self.value(Field::PrTitle).to_string();
                let head = {
                    let h = self.value(Field::PrHead).trim();
                    if h.is_empty() {
                        self.git_mgr
                            .status
                            .as_ref()
                            .map(|s| s.branch.clone())
                            .unwrap_or_default()
                    } else {
                        h.to_string()
                    }
                };
                let base = {
                    let b = self.value(Field::PrBase).trim();
                    if b.is_empty() {
                        self.git_mgr
                            .repo_access
                            .as_ref()
                            .map(|a| a.default_branch.clone())
                            .or_else(|| {
                                self.git_mgr
                                    .status
                                    .as_ref()
                                    .map(|s| s.default_branch.clone())
                            })
                            .unwrap_or_else(|| "main".into())
                    } else {
                        b.to_string()
                    }
                };
                let body = self.value(Field::PrBody).to_string();
                let draft = self.git_mgr.pr_draft;
                let push_first = self.git_mgr.push_before_pr;
                let local_dir = self.active_git_dir();
                let client = self.client.clone();
                if !self.pending.insert(Git) {
                    return Job::none();
                }
                return Job::perform(
                    async move {
                        if push_first && let Some(dir) = local_dir {
                            let _ = tools::git_run_op(dir, tools::GitOp::Push, pat.clone()).await?;
                        }
                        net::github_create_pr(
                            client,
                            pat,
                            remote.owner,
                            remote.repo,
                            title,
                            head,
                            base,
                            body,
                            draft,
                        )
                        .await
                    },
                    |r| Msg::M1(M1::GhPrCreated(r)),
                );
            }
            M1::GhPrCreated(r) => {
                self.pending.remove(&Git);
                match r {
                    Ok(pr) => {
                        self.fields.remove(&Field::PrTitle);
                        self.fields.remove(&Field::PrBody);
                        self.git_mgr.notice = if pr.already_existed {
                            format!("Đã có sẵn PR #{}: {}", pr.number, pr.html_url)
                        } else {
                            format!("Đã tạo PR #{}: {}", pr.number, pr.html_url)
                        };
                        if !self.git_mgr.prs.iter().any(|p| p.number == pr.number) {
                            self.git_mgr.prs.insert(0, pr);
                        }
                    }
                    Err(e) => self.git_mgr.notice = e,
                }
            }

            // --- Plan Studio ---
            M1::QuickAddTicket => {
                let raw = self.take(Field::QuickAdd);
                if raw.trim().is_empty() {
                    return Job::none();
                }
                return self.board(store::Edit::QuickAdd { raw, status: 0 });
            }
            M1::MoveTicket {
                id,
                revision,
                target_status,
                before_id,
            } => {
                return self.board(store::Edit::Move {
                    id,
                    revision,
                    target_status,
                    before_id,
                });
            }
            M1::ToggleCheckItem {
                id,
                revision,
                index,
            } => {
                return self.board(store::Edit::ToggleCheck {
                    id,
                    revision,
                    index,
                });
            }
            M1::AddDraftCheck => {
                let text = self.take(Field::CheckItem);
                if !text.trim().is_empty() {
                    self.plan_ui.checklist_draft.push(ChecklistItem {
                        text: text.trim().to_string(),
                        done: false,
                    });
                }
            }
            M1::RemoveDraftCheck(i) => {
                if i < self.plan_ui.checklist_draft.len() {
                    self.plan_ui.checklist_draft.remove(i);
                }
            }
            M1::ToggleDraftCheck(i) => {
                if let Some(item) = self.plan_ui.checklist_draft.get_mut(i) {
                    item.done = !item.done;
                }
            }
            M1::ToggleDueAllDay => self.plan_ui.due_all_day = !self.plan_ui.due_all_day,
            M1::SetDuePreset(tok) => {
                self.fields.insert(Field::DueInput, tok.to_string());
                if tok.is_empty() {
                    self.plan_ui.due_all_day = false;
                }
            }
            M1::AddTicketNote => {
                let body = self.take(Field::TicketNote);
                if let Some(t) = &self.edit {
                    return self.board(store::Edit::AddNote {
                        id: t.id.clone(),
                        revision: t.revision,
                        body,
                    });
                }
            }
            M1::ArchiveTicket {
                id,
                revision,
                archived,
            } => {
                return self.board(store::Edit::Archive {
                    id,
                    revision,
                    archived,
                });
            }
            M1::DeleteTicket(id) => {
                return self.board(store::Edit::Delete(id));
            }
            M1::SetDueFilter(f) => self.plan_ui.due_filter = f % 5,
            M1::ToggleShowArchived => self.plan_ui.show_archived = !self.plan_ui.show_archived,
            M1::ToggleRemindersPaused => {
                self.plan_ui.reminders_paused = !self.plan_ui.reminders_paused;
                self.refresh_due_banner();
            }
            M1::AddReminder {
                item_id,
                offset_minutes,
                interval_minutes,
            } => {
                if self.demo {
                    return Job::none();
                }
                let Some(path) = self.project.as_ref().map(|p| p.path.clone()) else {
                    return Job::none();
                };
                self.pending.insert(Plan);
                return background(
                    move || store::add_reminder(path, item_id, offset_minutes, interval_minutes),
                    Msg::Board,
                );
            }
            M1::ActReminder(id, act) => {
                if self.demo {
                    return Job::none();
                }
                let Some(path) = self.project.as_ref().map(|p| p.path.clone()) else {
                    return Job::none();
                };
                self.pending.insert(Plan);
                return background(move || store::act_reminder(path, id, act), Msg::Board);
            }
            M1::CheckDueReminders => self.refresh_due_banner(),
            M1::ImportFlutterPlanDb => {
                if self.demo {
                    return Job::none();
                }
                let Some(path) = self.project.as_ref().map(|p| p.path.clone()) else {
                    self.plan_ui.notice = "Chọn thư mục dự án trước.".into();
                    return Job::none();
                };
                return background(
                    move || store::import_from_flutter_plan_db(path),
                    |r| Msg::M1(M1::ImportedFlutterPlanDb(r)),
                );
            }
            M1::ImportedFlutterPlanDb(r) => match r {
                Ok((board, count)) => {
                    self.board = board;
                    self.refresh_due_banner();
                    self.plan_ui.notice =
                        format!("Đã sao chép (chỉ đọc) {count} ticket từ DB Flutter.");
                }
                Err(e) => self.plan_ui.notice = e,
            },
            M1::ExportPlanBackup => {
                if self.demo {
                    return Job::none();
                }
                return Job::perform(
                    async {
                        let Some(file) = rfd::AsyncFileDialog::new()
                            .set_file_name("plan_studio_backup_v3.json")
                            .save_file()
                            .await
                        else {
                            return Ok(0);
                        };
                        let p = file.path().to_owned();
                        tokio::task::spawn_blocking(move || store::export_plan_backup(p))
                            .await
                            .map_err(|e| e.to_string())?
                    },
                    |r| Msg::M1(M1::ExportedPlanBackup(r)),
                );
            }
            M1::ExportedPlanBackup(r) => match r {
                Ok(0) => {}
                Ok(n) => self.plan_ui.notice = format!("Đã xuất backup JSON v3 ({n} ticket)."),
                Err(e) => self.plan_ui.notice = format!("Lỗi xuất backup · {e}"),
            },

            // --- API Tool Persistence & Team Sync ---
            M1::ApiLocalLoaded(Ok((snap, history))) => {
                if !self.api.team_mode {
                    self.api.snapshot = snap;
                    self.ensure_default_collection();
                }
                self.api.history = history;
            }
            M1::ApiLocalLoaded(Err(e)) => self.api.sync_status = e,
            M1::ApiSelectCollection(id) => {
                self.api.selected_collection = id;
                self.sync_env_vars_field();
            }
            M1::ApiCreateCollection => {
                let name = self.take(Field::NewCollectionName);
                let title = if name.trim().is_empty() {
                    format!("Collection {}", self.api.snapshot.collections.len() + 1)
                } else {
                    name.trim().to_string()
                };
                let id = Uuid::new_v4().to_string();
                let env_id = Uuid::new_v4().to_string();
                let now = store::now_iso().unwrap_or_default();
                self.api.snapshot.collections.push(ApiToolCollection {
                    id: id.clone(),
                    name: title,
                    environments: vec![ApiToolEnvironment {
                        id: env_id.clone(),
                        name: "Mặc định".into(),
                        variables: vec![],
                        updated_at: now.clone(),
                    }],
                    active_environment_id: env_id,
                    updated_at: now,
                });
                self.api.selected_collection = id;
                self.sync_env_vars_field();
                return self.persist_or_sync_api_kind("collections");
            }
            M1::ApiDeleteCollection(id) => {
                if self.api.snapshot.collections.len() <= 1 {
                    self.api.sync_status = "Cần giữ lại ít nhất 1 collection.".into();
                    return Job::none();
                }
                self.api.snapshot.collections.retain(|c| c.id != id);
                self.api.snapshot.folders.retain(|f| f.collection_id != id);
                self.api.snapshot.requests.retain(|r| r.collection_id != id);
                self.api
                    .snapshot
                    .quick_requests
                    .retain(|q| q.collection_id != id);
                self.ensure_default_collection();
                if self.api.team_mode
                    && let Some(team_id) = self.auth.team_id.clone()
                    && !self.token.is_empty()
                {
                    let client = self.client.clone();
                    let token = self.token.clone();
                    return Job::perform(
                        async move {
                            net::team_delete_api_collection(client, token, team_id, id)
                                .await
                                .map(|_| "Đã xóa collection trên Team.".into())
                        },
                        |r| Msg::M1(M1::ApiSyncPushDone(r)),
                    );
                }
                return self.persist_or_sync_api_kind("collections");
            }
            M1::ApiSelectEnvironment(env_id) => {
                if let Some(col) = self
                    .api
                    .snapshot
                    .collections
                    .iter_mut()
                    .find(|c| c.id == self.api.selected_collection)
                {
                    col.active_environment_id = env_id;
                    col.updated_at = store::now_iso().unwrap_or_default();
                }
                self.sync_env_vars_field();
                return self.persist_or_sync_api_kind("collections");
            }
            M1::ApiAddEnvironment => {
                let name = self.take(Field::NewEnvName);
                let now = store::now_iso().unwrap_or_default();
                if let Some(col) = self
                    .api
                    .snapshot
                    .collections
                    .iter_mut()
                    .find(|c| c.id == self.api.selected_collection)
                {
                    let title = if name.trim().is_empty() {
                        format!("Env {}", col.environments.len() + 1)
                    } else {
                        name.trim().to_string()
                    };
                    let env_id = Uuid::new_v4().to_string();
                    col.environments.push(ApiToolEnvironment {
                        id: env_id.clone(),
                        name: title,
                        variables: vec![],
                        updated_at: now.clone(),
                    });
                    col.active_environment_id = env_id;
                    col.updated_at = now;
                }
                self.sync_env_vars_field();
                return self.persist_or_sync_api_kind("collections");
            }
            M1::ApiSaveEnvVars => {
                let vars = parse_kv_lines(self.value(Field::EnvVars));
                let now = store::now_iso().unwrap_or_default();
                if let Some(col) = self
                    .api
                    .snapshot
                    .collections
                    .iter_mut()
                    .find(|c| c.id == self.api.selected_collection)
                {
                    let idx = col
                        .environments
                        .iter()
                        .position(|e| e.id == col.active_environment_id)
                        .unwrap_or(0);
                    if let Some(env) = col.environments.get_mut(idx) {
                        env.variables = vars;
                        env.updated_at = now.clone();
                    }
                    col.updated_at = now;
                }
                return self.persist_or_sync_api_kind("collections");
            }
            M1::ApiSelectRequest(id) => {
                if let Some(req) = self
                    .api
                    .snapshot
                    .requests
                    .iter()
                    .find(|r| r.id == id)
                    .cloned()
                {
                    self.load_api_request_into_editor(&req);
                }
            }
            M1::ApiDeleteRequest(id) => {
                self.api.snapshot.requests.retain(|r| r.id != id);
                if self.api.selected_request.as_deref() == Some(id.as_str()) {
                    self.api.selected_request = None;
                }
                return self.persist_or_sync_api_kind("requests");
            }
            M1::ApiSaveCurrentRequest => {
                if self.value(Field::Url).trim().is_empty() {
                    self.api.sync_status = "Nhập URL trước khi lưu request.".into();
                    return Job::none();
                }
                self.ensure_default_collection();
                let mut req = self.build_current_api_request();
                if req.name.is_empty() {
                    req.name = req.url.clone();
                }
                self.api.selected_request = Some(req.id.clone());
                self.api.snapshot.requests.retain(|r| r.id != req.id);
                self.api.snapshot.requests.insert(0, req);
                return self.persist_or_sync_api_kind("requests");
            }
            M1::ApiSaveQuickRequest => {
                if self.value(Field::Url).trim().is_empty() {
                    self.api.sync_status = "Nhập URL trước khi lưu Quick Request.".into();
                    return Job::none();
                }
                self.ensure_default_collection();
                let req = self.build_current_api_request();
                let name = if req.name.is_empty() {
                    format!("{} {}", req.method, req.url)
                } else {
                    req.name.clone()
                };
                let requires_confirmation =
                    matches!(req.method.as_str(), "DELETE" | "PUT" | "PATCH");
                let qr = ApiToolQuickRequest {
                    id: Uuid::new_v4().to_string(),
                    name,
                    collection_id: self.api.selected_collection.clone(),
                    request: req,
                    requires_confirmation,
                    updated_at: store::now_iso().unwrap_or_default(),
                };
                self.api.snapshot.quick_requests.insert(0, qr);
                return self.persist_or_sync_api_kind("quick-requests");
            }
            M1::ApiRunQuickRequest(id) => {
                if let Some(qr) = self
                    .api
                    .snapshot
                    .quick_requests
                    .iter()
                    .find(|q| q.id == id)
                    .cloned()
                {
                    if qr.requires_confirmation {
                        self.api.confirm_quick = Some(qr);
                        return Job::none();
                    }
                    let exec = qr.executable_request();
                    self.load_api_request_into_editor(&exec);
                    return self.send_api_tool_request(exec);
                }
            }
            M1::ApiConfirmQuickRequest => {
                if let Some(qr) = self.api.confirm_quick.take() {
                    let exec = qr.executable_request();
                    self.load_api_request_into_editor(&exec);
                    return self.send_api_tool_request(exec);
                }
            }
            M1::ApiCancelQuickRequest => self.api.confirm_quick = None,
            M1::ApiDeleteQuickRequest(id) => {
                self.api.snapshot.quick_requests.retain(|q| q.id != id);
                return self.persist_or_sync_api_kind("quick-requests");
            }
            M1::ApiSetAuthType(i) => self.api.auth_type = i % AUTH_TYPES.len(),
            M1::ApiSetBodyMode(i) => self.api.body_mode = i % 2,
            M1::ApiSetSidebarTab(i) => self.api.sidebar_tab = i % 4,
            M1::ApiLoadHistory(i) => {
                if let Some(entry) = self.api.history.get(i).cloned() {
                    self.load_api_request_into_editor(&entry.request);
                }
            }
            M1::ApiExecuted(req, epoch, res) => {
                self.pending.remove(&Http);
                if epoch != self.epoch {
                    return Job::none();
                }
                let now = store::now_iso().unwrap_or_default();
                let entry = match res {
                    Ok(out) => {
                        self.note(Http, out.formatted.clone());
                        ApiToolHistoryEntry {
                            id: Uuid::new_v4().to_string(),
                            request: *req,
                            status_code: out.status_code,
                            duration_ms: out.duration_ms,
                            sent_at: now,
                            error: String::new(),
                        }
                    }
                    Err(e) => {
                        self.note(Http, e.clone());
                        ApiToolHistoryEntry {
                            id: Uuid::new_v4().to_string(),
                            request: *req,
                            status_code: 0,
                            duration_ms: 0,
                            sent_at: now,
                            error: e,
                        }
                    }
                };
                self.api.history.insert(0, entry.clone());
                self.api.history.truncate(50);
                if !self.demo {
                    return background(
                        move || store::append_api_tool_history(&entry),
                        |r| Msg::M1(M1::ApiHistorySaved(r)),
                    );
                }
            }
            M1::ApiHistorySaved(Ok(h)) => self.api.history = h,
            M1::ApiHistorySaved(Err(_)) => {}
            M1::ApiToggleTeamMode => {
                if self.api.team_mode {
                    self.api.team_mode = false;
                    self.api.read_only = false;
                    self.api.sync_status = "Đang dùng Workspace cục bộ.".into();
                    if !self.demo {
                        return background(store::load_api_tool_local, |r| {
                            Msg::M1(M1::ApiLocalLoaded(r))
                        });
                    }
                } else {
                    if self.token.is_empty() || self.auth.team_id.is_none() {
                        self.api.sync_status =
                            "Đăng nhập AMC Cloud có Team đang hoạt động để đồng bộ.".into();
                        return Job::none();
                    }
                    self.api.team_mode = true;
                    return self.m1(M1::ApiSyncPullTeam);
                }
            }
            M1::ApiSyncPullTeam => {
                let Some(team_id) = self.auth.team_id.clone() else {
                    self.api.sync_status = "Tài khoản chưa thuộc Team nào.".into();
                    return Job::none();
                };
                if self.token.is_empty() {
                    self.api.sync_status = "Cần đăng nhập AMC Cloud.".into();
                    return Job::none();
                }
                self.api.sync_status = "Đang tải API Tools từ Team…".into();
                return Job::perform(
                    net::team_load_api_tools(self.client.clone(), self.token.clone(), team_id),
                    |r| Msg::M1(M1::ApiTeamPulled(r)),
                );
            }
            M1::ApiTeamPulled(r) => match r {
                Ok(snap) => {
                    self.api.snapshot = snap;
                    self.api.read_only = false;
                    self.ensure_default_collection();
                    self.api.sync_status = format!(
                        "Đã đồng bộ Team {} ({} collection, {} request).",
                        self.auth.team_name,
                        self.api.snapshot.collections.len(),
                        self.api.snapshot.requests.len()
                    );
                }
                Err(e) => {
                    self.api.read_only = true;
                    self.api.sync_status = format!("Tải Team lỗi (chuyển chỉ đọc) · {e}");
                }
            },
            M1::ApiSyncPushDone(r) => match r {
                Ok(msg) => self.api.sync_status = msg,
                Err(e) => self.api.sync_status = e,
            },
            M1::ApiImportLocalToTeam => {
                if self.demo {
                    return Job::none();
                }
                let Some(team_id) = self.auth.team_id.clone() else {
                    self.api.sync_status = "Cần đăng nhập AMC Cloud có Team để đẩy lên.".into();
                    return Job::none();
                };
                if self.token.is_empty() {
                    return Job::none();
                }
                let client = self.client.clone();
                let token = self.token.clone();
                self.api.sync_status = "Đang gộp & đẩy dữ liệu máy lên Team…".into();
                return Job::perform(
                    async move {
                        let (local, _) = tokio::task::spawn_blocking(store::load_api_tool_local)
                            .await
                            .map_err(|e| e.to_string())??;
                        net::team_import_local_api_tools(client, token, team_id, local).await
                    },
                    |r| Msg::M1(M1::ApiTeamPulled(r)),
                );
            }
        }
        Job::none()
    }

    pub fn push_log_line(&mut self, line: String) {
        self.release.log_lines.push(line);
        if self.release.log_lines.len() > 4000 {
            let excess = self.release.log_lines.len() - 4000;
            self.release.log_lines.drain(..excess);
        }
    }

    pub fn drain_release_stream(&mut self) {
        let mut drained = Vec::new();
        if let Some(rx) = &mut self.release.live_rx {
            while let Ok(ev) = rx.try_recv() {
                drained.push(ev);
            }
        }
        for ev in drained {
            match ev {
                tools::LiveEvent::Line(l) => self.push_log_line(l),
                tools::LiveEvent::Prompt(p) => self.release.yes_no_prompt = p,
            }
        }
        if self.release.live_rx.is_some() && self.release.step_progress < 0.92 {
            self.release.step_progress = (self.release.step_progress + 0.015).min(0.92);
        }
    }

    pub fn run_release_command(&mut self, spec: CommandSpec, stdin_input: Option<String>) -> Job {
        if !self.pending.insert(Page::Projects) {
            return Job::none();
        }
        self.release.last_command = Some(spec.clone());
        self.release.exit_code = None;
        self.release.yes_no_prompt = None;
        self.release.step_progress = 0.12;
        self.release.step_label = format!("Đang chạy {}…", spec.title());
        let (cancel_tx, cancel_rx) = tokio::sync::watch::channel(false);
        let (stdin_tx, stdin_rx) = tokio::sync::mpsc::unbounded_channel();
        let (live_tx, live_rx) = tokio::sync::mpsc::unbounded_channel();
        self.release.cancel_tx = Some(cancel_tx);
        self.release.stdin_tx = Some(stdin_tx);
        self.release.live_rx = Some(live_rx);
        let envs = self.release_env_vars();
        let captured = Arc::new(spec.clone());
        Job::perform(
            tools::execute_streaming(spec, envs, stdin_input, stdin_rx, cancel_rx, live_tx),
            move |v| Msg::ReleaseDone(captured.clone(), v.map(Arc::from)),
        )
    }

    pub fn open_editor_for_ticket(&mut self, ticket: Option<WorkItem>) {
        self.fields.insert(
            Field::Title,
            ticket.as_ref().map(|t| t.title.clone()).unwrap_or_default(),
        );
        self.fields.insert(
            Field::Body,
            ticket.as_ref().map(|t| t.body.clone()).unwrap_or_default(),
        );
        self.fields.insert(
            Field::BlockedReason,
            ticket
                .as_ref()
                .map(|t| t.blocked_reason.clone())
                .unwrap_or_default(),
        );
        self.fields.insert(
            Field::Labels,
            ticket
                .as_ref()
                .map(|t| t.labels.join(", "))
                .unwrap_or_default(),
        );
        self.fields.insert(
            Field::DueInput,
            ticket
                .as_ref()
                .and_then(|t| t.due_at_utc.clone())
                .unwrap_or_default(),
        );
        self.plan_ui.due_all_day = ticket.as_ref().is_some_and(|t| t.due_all_day);
        self.plan_ui.checklist_draft = ticket
            .as_ref()
            .map(|t| t.checklist.clone())
            .unwrap_or_default();
        self.editing = ticket.is_some();
        self.stage = ticket.as_ref().map(WorkItem::status_index).unwrap_or(0);
        self.priority = ticket.as_ref().map(WorkItem::priority_index).unwrap_or(2);
        self.kind = ticket.as_ref().map(WorkItem::kind_index).unwrap_or(0);
        self.edit = ticket;
    }

    pub fn save_current_ticket(&mut self) -> Job {
        let title = self.value(Field::Title).to_owned();
        let body = self.value(Field::Body).to_owned();
        let blocked_reason = self.value(Field::BlockedReason).to_owned();
        let labels: Vec<String> = self
            .value(Field::Labels)
            .split(',')
            .map(|s| s.trim().to_lowercase())
            .filter(|s| !s.is_empty())
            .collect();
        let local_now = store::local_now();
        let due_raw = self.value(Field::DueInput).trim();
        let (due_at_utc, due_all_day) = if due_raw.is_empty() {
            (None, false)
        } else if let Some((iso, inferred_all_day)) = store::parse_due_input(due_raw, local_now) {
            (Some(iso), self.plan_ui.due_all_day || inferred_all_day)
        } else {
            self.plan_ui.notice =
                "Định dạng hạn chưa đúng (vd: 2026-12-30, 2026-12-30 15:00, mai, tuan sau).".into();
            return Job::none();
        };
        let checklist = self.plan_ui.checklist_draft.clone();

        if let Some(t) = self.edit.clone() {
            self.board(store::Edit::Update(Box::new(WorkItem {
                title,
                body,
                status: store::STATES[self.stage].0.to_string(),
                priority: store::PRIORITIES[self.priority].to_string(),
                kind: store::TYPES[self.kind].to_string(),
                blocked_reason,
                due_at_utc,
                due_all_day,
                labels,
                checklist,
                ..t
            })))
        } else {
            self.board(store::Edit::Add {
                title,
                body,
                status: self.stage,
                priority: self.priority,
                kind: self.kind,
                blocked_reason,
                due_at_utc,
                due_all_day,
                labels,
                checklist,
            })
        }
    }
}

pub fn format_short_due(due_at_utc: &str, all_day: bool) -> String {
    if let Ok(dt) = OffsetDateTime::parse(due_at_utc, &Rfc3339) {
        let local = dt.to_offset(store::local_offset());
        if all_day {
            return format!("{:02}/{:02}", local.day(), local.month() as u8);
        }
        return format!(
            "{:02}/{:02} {:02}:{:02}",
            local.day(),
            local.month() as u8,
            local.hour(),
            local.minute()
        );
    }
    due_at_utc.chars().take(10).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn computes_due_states_and_catalog_keys() {
        let now = OffsetDateTime::parse("2026-12-26T10:00:00Z", &Rfc3339).unwrap();
        let mut item = WorkItem {
            id: "1".into(),
            number: 1,
            project_id: "p".into(),
            title: "Check".into(),
            body: String::new(),
            status: "inProgress".into(),
            priority: "P1".into(),
            kind: "task".into(),
            parent_id: None,
            order: 0,
            revision: 1,
            blocked_reason: String::new(),
            archived: false,
            created_at: String::new(),
            updated_at: String::new(),
            completed_at: None,
            due_at_utc: Some("2026-12-25T10:00:00Z".into()),
            due_all_day: false,
            labels: vec![],
            checklist: vec![],
            notes: vec![],
            activity: vec![],
            due_history: vec![],
        };
        assert_eq!(ticket_due_state(&item, now), DueState::Overdue);
        item.due_at_utc = Some("2026-12-26T22:00:00Z".into());
        assert_eq!(ticket_due_state(&item, now), DueState::Today);
        item.status = "done".into();
        item.completed_at = Some("2026-12-26T12:00:00Z".into());
        assert_eq!(ticket_due_state(&item, now), DueState::DoneOnTime);
        assert_eq!(
            catalog_repo_key(9),
            "github.com/escovietnam-vn/emed_plus_new"
        );
    }
}
