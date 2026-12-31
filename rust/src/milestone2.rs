//! Milestone 2 workflows (Data & Security):
//! - OS-backed credential storage hydration & persistence (Windows DPAPI / macOS Hardware UUID)
//! - Enhanced Safe Vault (all 6 Flutter kinds, edit/delete/favorite/attach file, read-only Flutter import, ZIP kit export)
//! - E2E Share Links (`/v1/shares`, single item & project bundle, list, revoke, live open verifier)
//! - Team QA Vault (`/v1/teams/:teamId/qa-vault/*`, Argon2id + `qav1:`, accounts, statuses, leases, audit)

use crate::{
    App, Field, Job, Msg, Page, Result, background, net, secret_store, share_crypto, store, vault,
};
use amc_core::security::{
    QaAccountDoc, QaAccountLease, QaAccountSecret, QaAccountStatus, QaVaultSnapshot, SAFE_KINDS,
    SAFE_SHARE_ITERATIONS, SafeItemRecord, ShareSummary, build_bundle_share_payload,
    build_single_share_payload,
};
use serde_json::json;
use std::{collections::BTreeMap, path::PathBuf, sync::Arc};
use time::{Duration, OffsetDateTime, format_description::well_known::Rfc3339};
use uuid::Uuid;
use zeroize::{Zeroize, Zeroizing};

pub const SHARE_EXPIRY_HOURS: [(&str, u32); 4] = [
    ("1 giờ", 1),
    ("24 giờ", 24),
    ("7 ngày", 168),
    ("30 ngày", 720),
];

pub const SHARE_MAX_VIEWS: [(&str, Option<u32>); 4] = [
    ("1 lượt (tự huỷ)", Some(1)),
    ("3 lượt", Some(3)),
    ("10 lượt", Some(10)),
    ("Không giới hạn", None),
];

pub struct SecurityState {
    // 0 = Két cá nhân, 1 = Link chia sẻ E2E, 2 = Team QA Vault
    pub safe_tab: usize,
    pub os_secrets_status: String,
    pub os_saved_keys_count: usize,

    // Enhanced Safe Vault UI state
    pub kind_idx: usize,
    pub filter_kind: usize, // 0 = Tất cả, 1..=6 = SAFE_KINDS
    pub only_favorites: bool,
    pub editing_item_id: Option<String>,
    pub attached_file_name: String,
    pub flutter_vault_paths: Vec<PathBuf>,
    pub selected_flutter_vault: Option<PathBuf>,
    pub show_change_code: bool,
    pub safe_notice: String,

    // E2E Share Link state
    pub share_target_item_id: Option<String>,
    pub share_bundle_project: String,
    pub share_expiry_idx: usize,
    pub share_views_idx: usize,
    pub share_include_notes: bool,
    pub share_use_password: bool,
    pub last_created_share: Option<net::CreatedShare>,
    pub shares: Vec<ShareSummary>,
    pub opened_share_preview: String,
    pub share_notice: String,

    // Team QA Vault state
    pub qa_snapshot: QaVaultSnapshot,
    pub qa_key: Option<share_crypto::QaKey>,
    pub qa_revealed: BTreeMap<String, QaAccountSecret>,
    pub qa_editing_id: Option<String>,
    pub qa_access_readonly: bool,
    pub qa_my_run_id: String,
    pub qa_notice: String,
}

impl Default for SecurityState {
    fn default() -> Self {
        Self {
            safe_tab: 0,
            os_secrets_status: format!("Kho OS: {}", secret_store::backend_label()),
            os_saved_keys_count: 0,
            kind_idx: 0,
            filter_kind: 0,
            only_favorites: false,
            editing_item_id: None,
            attached_file_name: String::new(),
            flutter_vault_paths: Vec::new(),
            selected_flutter_vault: None,
            show_change_code: false,
            safe_notice: String::new(),
            share_target_item_id: None,
            share_bundle_project: String::new(),
            share_expiry_idx: 1, // 24 giờ
            share_views_idx: 0,  // 1 lượt
            share_include_notes: false,
            share_use_password: true,
            last_created_share: None,
            shares: Vec::new(),
            opened_share_preview: String::new(),
            share_notice: String::new(),
            qa_snapshot: QaVaultSnapshot::default(),
            qa_key: None,
            qa_revealed: BTreeMap::new(),
            qa_editing_id: None,
            qa_access_readonly: false,
            qa_my_run_id: Uuid::new_v4().to_string(),
            qa_notice: String::new(),
        }
    }
}

#[derive(Clone)]
pub enum M2 {
    // OS Secrets hydration
    OsSecretsLoaded(Result<BTreeMap<String, String>>),
    SessionRestored(Result<net::AuthSession>),
    ClearOsCredential(&'static str),
    OsSecretSaved(Result<String>),

    // Safe Vault enhanced CRUD, Flutter import & ZIP kit
    SafeTab(usize),
    SafeKind(usize),
    SafeFilterKind(usize),
    SafeToggleOnlyFav,
    SafeEditItem(Option<String>),
    SafeSaveFullItem,
    SafeDeleteItem(String),
    SafeToggleFav(String),
    SafePickAttachment,
    SafeAttachmentPicked(Option<PathBuf>),
    SafeToggleChangeCode,
    SafeApplyChangeCode,
    SafeScanFlutterVaults,
    SafePickFlutterVault,
    SafeFlutterVaultPicked(Option<PathBuf>),
    SafeImportFlutterVault,
    SafeImportDone(u64, Result<(Arc<vault::Vault>, usize)>),
    SafeExportProjectZip(String),
    SafeZipExported(Result<usize>),
    CopySecretText(String),

    // E2E Share Links
    SharePrepareItem(String),
    SharePrepareBundle(String),
    ShareExpiry(usize),
    ShareMaxViews(usize),
    ShareToggleNotes,
    ShareTogglePassword,
    ShareGenPassword,
    ShareCreate,
    ShareCreated(Result<net::CreatedShare>),
    ShareRefreshList,
    ShareListLoaded(Result<Vec<ShareSummary>>),
    ShareRevoke(String),
    ShareRevoked(Result<String>),
    ShareVerifyOpen,
    ShareVerifyOpened(Result<String>),

    // Team QA Vault
    QaLoad,
    QaLoaded(Result<QaVaultSnapshot>),
    QaCreateVault,
    QaUnlock,
    QaUnlocked(Result<(share_crypto::QaKey, String)>),
    QaLock,
    QaToggleAccessMode,
    QaEditAccount(Option<String>),
    QaSaveAccount,
    QaDeleteAccount(String),
    QaRevealAccount(String),
    QaSetStatus(String, &'static str),
    QaTakeLease(String),
    QaReleaseLease(String),
    QaOpDone(Result<String>),
}

fn machine_name() -> String {
    std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .unwrap_or_else(|_| std::env::consts::OS.to_string())
}

impl App {
    pub fn hydrate_os_secrets(&self) -> Job {
        if self.demo {
            return Job::none();
        }
        background(secret_store::read_all, |r| Msg::M2(M2::OsSecretsLoaded(r)))
    }

    pub fn persist_os_secret(&self, key: &'static str, val: Option<String>) -> Job {
        if self.demo {
            return Job::none();
        }
        background(
            move || {
                secret_store::set(key, val.as_deref())?;
                Ok(format!(
                    "Đã cập nhật `{key}` trong {}.",
                    secret_store::backend_label()
                ))
            },
            |r| Msg::M2(M2::OsSecretSaved(r)),
        )
    }

    pub fn m2(&mut self, msg: M2) -> Job {
        use Page::*;
        match msg {
            // --- OS Credential Store ---
            M2::OsSecretsLoaded(Ok(map)) => {
                self.sec.os_saved_keys_count = map.len();
                self.sec.os_secrets_status = format!(
                    "{} · {} bí mật đã lưu",
                    secret_store::backend_label(),
                    map.len()
                );
                self.hydrate_m3_secrets(&map);
                self.hydrate_m4_secrets(&map);
                self.hydrate_rw_secrets(&map);
                if let Some(pat) = map.get(secret_store::KEY_GITHUB_PAT)
                    && self.value(Field::GitHubPat).is_empty()
                {
                    self.fields.insert(Field::GitHubPat, pat.clone());
                }
                if let Some(gkey) = map.get(secret_store::KEY_GEMINI_API_KEY)
                    && self.value(Field::GeminiKey).is_empty()
                {
                    self.fields.insert(Field::GeminiKey, gkey.clone());
                    self.release.config.gemini_api_key = gkey.clone();
                }
                if let Some(tok) = map.get(secret_store::KEY_AMC_SESSION)
                    && self.token.is_empty()
                {
                    return Job::perform(
                        net::restore_session(self.client.clone(), tok.clone()),
                        |r| Msg::M2(M2::SessionRestored(r)),
                    );
                }
                self.auth_ready = true;
            }
            M2::OsSecretsLoaded(Err(e)) => {
                self.sec.os_secrets_status = format!("Kho OS lỗi · {e}");
                self.auth_ready = true;
            }
            M2::SessionRestored(Ok(session)) => {
                self.auth_ready = true;
                self.auth_error.clear();
                self.token = session.token.clone();
                self.user = session.email.clone();
                self.auth = session;
                self.sec.os_secrets_status = format!(
                    "{} · Tự đăng nhập {}",
                    secret_store::backend_label(),
                    self.user
                );
                return self.m3(crate::milestone3::M3::BillingLoad);
            }
            M2::SessionRestored(Err(_)) => {
                self.auth_ready = true;
                // Token expired; clear stale entry silently.
                return self.persist_os_secret(secret_store::KEY_AMC_SESSION, None);
            }
            M2::ClearOsCredential(key) => {
                if key == secret_store::KEY_GITHUB_PAT {
                    self.take(Field::GitHubPat).zeroize();
                }
                if key == secret_store::KEY_GEMINI_API_KEY {
                    self.take(Field::GeminiKey).zeroize();
                }
                return self.persist_os_secret(key, None);
            }
            M2::OsSecretSaved(Ok(note)) => {
                self.sec.os_secrets_status = note;
                if !self.demo {
                    return background(
                        || secret_store::read_all().map(|m| m.len()),
                        |r| match r {
                            Ok(n) => Msg::M2(M2::OsSecretSaved(Ok(format!(
                                "{} · {n} bí mật đã lưu",
                                secret_store::backend_label()
                            )))),
                            Err(e) => Msg::M2(M2::OsSecretSaved(Err(e))),
                        },
                    );
                }
            }
            M2::OsSecretSaved(Err(e)) => self.sec.os_secrets_status = format!("Lỗi lưu OS · {e}"),

            // --- Enhanced Safe Vault ---
            M2::SafeTab(t) => {
                self.sec.safe_tab = t % 3;
                if self.sec.safe_tab == 1 && !self.token.is_empty() && self.sec.shares.is_empty() {
                    return self.m2(M2::ShareRefreshList);
                }
                if self.sec.safe_tab == 2 && !self.token.is_empty() && self.auth.team_id.is_some() {
                    return self.m2(M2::QaLoad);
                }
            }
            M2::SafeKind(i) => self.sec.kind_idx = i % SAFE_KINDS.len(),
            M2::SafeFilterKind(i) => self.sec.filter_kind = i % (SAFE_KINDS.len() + 1),
            M2::SafeToggleOnlyFav => self.sec.only_favorites = !self.sec.only_favorites,
            M2::SafeEditItem(id_opt) => {
                self.sec.editing_item_id = id_opt.clone();
                if let Some(id) = id_opt
                    && let Some(v) = &self.vault.session
                    && let Some(item) = v.items.iter().find(|i| i.id == id)
                {
                    self.sec.kind_idx =
                        SAFE_KINDS.iter().position(|k| *k == item.kind).unwrap_or(0);
                    self.fields.insert(Field::ItemName, item.name.clone());
                    self.fields.insert(Field::Username, item.username.clone());
                    self.fields
                        .insert(Field::Secret, item.value.as_str().to_string());
                    self.fields.insert(Field::SafeUrl, item.url.clone());
                    self.fields.insert(Field::SafeProject, item.project.clone());
                    self.fields.insert(Field::SafeNotes, item.notes.clone());
                    self.sec.attached_file_name = item.file_name.clone();
                } else {
                    for f in [
                        Field::ItemName,
                        Field::Username,
                        Field::Secret,
                        Field::SafeUrl,
                        Field::SafeProject,
                        Field::SafeNotes,
                    ] {
                        self.take(f).zeroize();
                    }
                    self.sec.attached_file_name.clear();
                    self.sec.kind_idx = 0;
                }
            }
            M2::SafeSaveFullItem => {
                if self.demo || self.busy(Safe) {
                    return Job::none();
                }
                let Some(session) = self.vault.session.take() else {
                    return Job::none();
                };
                let rec = SafeItemRecord {
                    id: self.sec.editing_item_id.take().unwrap_or_default(),
                    kind: SAFE_KINDS[self.sec.kind_idx].into(),
                    title: self.take(Field::ItemName),
                    username: self.take(Field::Username),
                    secret: self.take(Field::Secret),
                    url: self.take(Field::SafeUrl),
                    notes: self.take(Field::SafeNotes),
                    file_name: std::mem::take(&mut self.sec.attached_file_name),
                    project: self.take(Field::SafeProject),
                    source: String::new(),
                    favorite: false,
                    created_at: String::new(),
                    updated_at: String::new(),
                };
                self.pending.insert(Safe);
                let generation = self.vault.generation;
                return Job::perform(
                    async move {
                        tokio::task::spawn_blocking(move || session.upsert(rec))
                            .await
                            .map_err(|e| e.to_string())?
                    },
                    move |r| Msg::Private(crate::private::Private::VaultResult(generation, r)),
                );
            }
            M2::SafeDeleteItem(id) => {
                if self.demo || self.busy(Safe) {
                    return Job::none();
                }
                let Some(session) = self.vault.session.take() else {
                    return Job::none();
                };
                self.pending.insert(Safe);
                let generation = self.vault.generation;
                return Job::perform(
                    async move {
                        tokio::task::spawn_blocking(move || session.delete(&id))
                            .await
                            .map_err(|e| e.to_string())?
                    },
                    move |r| Msg::Private(crate::private::Private::VaultResult(generation, r)),
                );
            }
            M2::SafeToggleFav(id) => {
                if self.demo || self.busy(Safe) {
                    return Job::none();
                }
                let Some(session) = self.vault.session.take() else {
                    return Job::none();
                };
                self.pending.insert(Safe);
                let generation = self.vault.generation;
                return Job::perform(
                    async move {
                        tokio::task::spawn_blocking(move || session.toggle_favorite(&id))
                            .await
                            .map_err(|e| e.to_string())?
                    },
                    move |r| Msg::Private(crate::private::Private::VaultResult(generation, r)),
                );
            }
            M2::SafePickAttachment => {
                if self.demo {
                    return Job::none();
                }
                return Job::perform(
                    async {
                        rfd::AsyncFileDialog::new()
                            .set_title("Chọn tệp đính kèm vào Két sắt (<= 1 MB)")
                            .pick_file()
                            .await
                            .map(|f| f.path().to_owned())
                    },
                    |p| Msg::M2(M2::SafeAttachmentPicked(p)),
                );
            }
            M2::SafeAttachmentPicked(Some(path)) => match vault::read_file_attachment(&path) {
                Ok((name, b64)) => {
                    self.sec.kind_idx = 5; // "file"
                    if self.value(Field::ItemName).trim().is_empty() {
                        self.fields.insert(Field::ItemName, name.clone());
                    }
                    self.sec.attached_file_name = name.clone();
                    self.fields.insert(Field::Secret, b64.as_str().to_string());
                    self.sec.safe_notice = format!("Đã nạp tệp `{name}` (sẵn sàng lưu vào két).");
                }
                Err(e) => self.sec.safe_notice = e,
            },
            M2::SafeAttachmentPicked(None) => {}
            M2::SafeToggleChangeCode => self.sec.show_change_code = !self.sec.show_change_code,
            M2::SafeApplyChangeCode => {
                if self.demo || self.busy(Safe) {
                    return Job::none();
                }
                let new_code = Zeroizing::new(self.take(Field::NewVaultCode));
                if new_code.chars().count() < 8 {
                    self.sec.safe_notice = "Mã két mới cần ít nhất 8 ký tự.".into();
                    return Job::none();
                }
                let Some(session) = self.vault.session.take() else {
                    return Job::none();
                };
                self.pending.insert(Safe);
                self.sec.show_change_code = false;
                let generation = self.vault.generation;
                return Job::perform(
                    async move {
                        tokio::task::spawn_blocking(move || session.change_code(new_code))
                            .await
                            .map_err(|e| e.to_string())?
                    },
                    move |r| Msg::Private(crate::private::Private::VaultResult(generation, r)),
                );
            }
            M2::SafeScanFlutterVaults => {
                self.sec.flutter_vault_paths = vault::find_flutter_vault_paths();
                if self.sec.selected_flutter_vault.is_none() {
                    self.sec.selected_flutter_vault = self.sec.flutter_vault_paths.first().cloned();
                }
                self.sec.safe_notice = if self.sec.flutter_vault_paths.is_empty() {
                    "Không tự tìm thấy tệp amc-safe.vault của Flutter — có thể bấm Chọn file .vault.".into()
                } else {
                    format!(
                        "Tìm thấy {} tệp két Flutter (chế độ đọc chỉ đọc).",
                        self.sec.flutter_vault_paths.len()
                    )
                };
            }
            M2::SafePickFlutterVault => {
                if self.demo {
                    return Job::none();
                }
                return Job::perform(
                    async {
                        rfd::AsyncFileDialog::new()
                            .set_title("Chọn tệp amc-safe.vault của Flutter (chỉ đọc)")
                            .add_filter("AMC Safe Vault", &["vault"])
                            .pick_file()
                            .await
                            .map(|f| f.path().to_owned())
                    },
                    |p| Msg::M2(M2::SafeFlutterVaultPicked(p)),
                );
            }
            M2::SafeFlutterVaultPicked(Some(path)) => {
                self.sec.safe_notice = format!("Đã chọn tệp Flutter (chỉ đọc): {}", path.display());
                self.sec.selected_flutter_vault = Some(path);
            }
            M2::SafeFlutterVaultPicked(None) => {}
            M2::SafeImportFlutterVault => {
                if self.demo || self.busy(Safe) {
                    return Job::none();
                }
                let Some(path) = self.sec.selected_flutter_vault.clone() else {
                    self.sec.safe_notice = "Chọn tệp amc-safe.vault của Flutter trước.".into();
                    return Job::none();
                };
                let flutter_code = Zeroizing::new(self.take(Field::FlutterVaultCode));
                if flutter_code.is_empty() {
                    self.sec.safe_notice =
                        "Nhập mã mở két Flutter (chỉ dùng để đọc, không lưu).".into();
                    return Job::none();
                }
                let Some(session) = self.vault.session.take() else {
                    return Job::none();
                };
                self.pending.insert(Safe);
                let generation = self.vault.generation;
                return Job::perform(
                    async move {
                        tokio::task::spawn_blocking(move || {
                            let imported = vault::read_flutter_vault_items(&path, &flutter_code)?;
                            session.merge_imported(imported)
                        })
                        .await
                        .map_err(|e| e.to_string())?
                    },
                    move |r| Msg::M2(M2::SafeImportDone(generation, r)),
                );
            }
            M2::SafeImportDone(generation, res) => {
                self.pending.remove(&Safe);
                if generation != self.vault.generation {
                    return Job::none();
                }
                match res {
                    Ok((v, count)) => {
                        self.vault.session = Some(v);
                        self.sec.safe_notice = format!(
                            "Đã nhập an toàn (chỉ đọc) {count} mục mới từ két Flutter vào két Rust."
                        );
                    }
                    Err(e) => {
                        self.sec.safe_notice = format!("Nhập két Flutter thất bại · {e}");
                        return self.private(crate::private::Private::Check);
                    }
                }
            }
            M2::SafeExportProjectZip(project) => {
                if self.demo {
                    return Job::none();
                }
                let Some(v) = &self.vault.session else {
                    return Job::none();
                };
                let items: Vec<SafeItemRecord> = v
                    .items
                    .iter()
                    .filter(|i| project.is_empty() || i.project == project)
                    .map(|i| i.to_record())
                    .collect();
                if items.is_empty() {
                    self.sec.safe_notice = "Không có mục nào thuộc dự án này để xuất ZIP.".into();
                    return Job::none();
                }
                let include_notes = self.sec.share_include_notes;
                let file_name = format!(
                    "{}_keys.zip",
                    amc_core::security::zip_safe_segment(if project.is_empty() {
                        "amc"
                    } else {
                        &project
                    })
                );
                return Job::perform(
                    async move {
                        let Some(dest) = rfd::AsyncFileDialog::new()
                            .set_file_name(&file_name)
                            .save_file()
                            .await
                        else {
                            return Ok(0);
                        };
                        let p = dest.path().to_owned();
                        tokio::task::spawn_blocking(move || {
                            share_crypto::export_project_zip(&p, &project, &items, include_notes)
                        })
                        .await
                        .map_err(|e| e.to_string())?
                    },
                    |r| Msg::M2(M2::SafeZipExported(r)),
                );
            }
            M2::SafeZipExported(Ok(0)) => {}
            M2::SafeZipExported(Ok(n)) => {
                self.sec.safe_notice = format!("Đã xuất bộ keys ZIP ({n} tệp trong gói).");
            }
            M2::SafeZipExported(Err(e)) => {
                self.sec.safe_notice = format!("Xuất ZIP thất bại · {e}");
            }
            M2::CopySecretText(text) => {
                self.sec.safe_notice = "Đã sao chép vào clipboard.".into();
                self.push_toast("Đã sao chép vào clipboard.", false);
                return iced::clipboard::write(text);
            }

            // --- E2E Share Links ---
            M2::SharePrepareItem(id) => {
                self.sec.share_target_item_id = Some(id);
                self.sec.share_bundle_project.clear();
                self.sec.safe_tab = 1;
                if self.sec.share_use_password
                    && self.value(Field::SharePassword).is_empty()
                    && let Ok(pw) = share_crypto::generate_share_password()
                {
                    self.fields.insert(Field::SharePassword, pw);
                }
            }
            M2::SharePrepareBundle(project) => {
                self.sec.share_target_item_id = None;
                self.sec.share_bundle_project = project;
                self.sec.safe_tab = 1;
                if self.sec.share_use_password
                    && self.value(Field::SharePassword).is_empty()
                    && let Ok(pw) = share_crypto::generate_share_password()
                {
                    self.fields.insert(Field::SharePassword, pw);
                }
            }
            M2::ShareExpiry(i) => self.sec.share_expiry_idx = i % SHARE_EXPIRY_HOURS.len(),
            M2::ShareMaxViews(i) => self.sec.share_views_idx = i % SHARE_MAX_VIEWS.len(),
            M2::ShareToggleNotes => self.sec.share_include_notes = !self.sec.share_include_notes,
            M2::ShareTogglePassword => {
                self.sec.share_use_password = !self.sec.share_use_password;
                if self.sec.share_use_password
                    && self.value(Field::SharePassword).is_empty()
                    && let Ok(pw) = share_crypto::generate_share_password()
                {
                    self.fields.insert(Field::SharePassword, pw);
                }
            }
            M2::ShareGenPassword => {
                if let Ok(pw) = share_crypto::generate_share_password() {
                    self.fields.insert(Field::SharePassword, pw);
                }
            }
            M2::ShareCreate => {
                if self.demo {
                    return Job::none();
                }
                if self.token.is_empty() {
                    self.sec.share_notice =
                        "Cần đăng nhập AMC Cloud trước khi tạo link chia sẻ.".into();
                    return Job::none();
                }
                let Some(v) = &self.vault.session else {
                    self.sec.share_notice = "Mở Két cá nhân trước khi chia sẻ mục.".into();
                    return Job::none();
                };
                let now = store::now_iso().unwrap_or_default();
                let message = self.value(Field::ShareMessage).to_string();
                let from = if self.auth.display_name.is_empty() {
                    self.user.clone()
                } else {
                    self.auth.display_name.clone()
                };
                let include_notes = self.sec.share_include_notes;
                let (item_id, payload) = if let Some(id) = &self.sec.share_target_item_id {
                    let Some(item) = v.items.iter().find(|i| &i.id == id) else {
                        self.sec.share_notice = "Không tìm thấy mục cần chia sẻ.".into();
                        return Job::none();
                    };
                    let rec = item.to_record();
                    (
                        rec.id.clone(),
                        build_single_share_payload(&rec, include_notes, &message, &from, &now),
                    )
                } else {
                    let proj = self.sec.share_bundle_project.clone();
                    let items: Vec<SafeItemRecord> = v
                        .items
                        .iter()
                        .filter(|i| proj.is_empty() || i.project == proj)
                        .map(|i| i.to_record())
                        .collect();
                    if items.is_empty() {
                        self.sec.share_notice =
                            "Chọn một mục hoặc một dự án có keys để chia sẻ.".into();
                        return Job::none();
                    }
                    (
                        format!("bundle:{proj}"),
                        build_bundle_share_payload(
                            &proj,
                            &items,
                            include_notes,
                            &message,
                            &from,
                            &now,
                        ),
                    )
                };

                let password = if self.sec.share_use_password {
                    self.value(Field::SharePassword).to_string()
                } else {
                    String::new()
                };
                let hours = SHARE_EXPIRY_HOURS[self.sec.share_expiry_idx].1;
                let max_views = SHARE_MAX_VIEWS[self.sec.share_views_idx].1;
                let client = self.client.clone();
                let token = self.token.clone();
                self.sec.share_notice =
                    "Đang mã hóa AES-256-GCM (PBKDF2 600.000 vòng) & tải bản mã…".into();
                return Job::perform(
                    async move {
                        let pw_for_seal = password.clone();
                        let sealed = tokio::task::spawn_blocking(move || {
                            share_crypto::seal_share(&payload, &pw_for_seal, SAFE_SHARE_ITERATIONS)
                        })
                        .await
                        .map_err(|e| e.to_string())??;
                        net::create_safe_share(
                            client, token, item_id, sealed, hours, max_views, password,
                        )
                        .await
                    },
                    |r| Msg::M2(M2::ShareCreated(r)),
                );
            }
            M2::ShareCreated(r) => match r {
                Ok(created) => {
                    self.sec.share_notice =
                        "Đã tạo link E2E! Khoá nằm sau dấu # — server chỉ giữ bản mã.".into();
                    self.sec.shares.insert(0, created.share.clone());
                    self.sec.last_created_share = Some(created);
                }
                Err(e) => self.sec.share_notice = format!("Tạo link thất bại · {e}"),
            },
            M2::ShareRefreshList => {
                if self.demo || self.token.is_empty() {
                    return Job::none();
                }
                return Job::perform(
                    net::list_safe_shares(self.client.clone(), self.token.clone()),
                    |r| Msg::M2(M2::ShareListLoaded(r)),
                );
            }
            M2::ShareListLoaded(r) => match r {
                Ok(list) => {
                    self.sec.share_notice =
                        format!("Có {} link chia sẻ trong tài khoản.", list.len());
                    self.sec.shares = list;
                }
                Err(e) => self.sec.share_notice = e,
            },
            M2::ShareRevoke(id) => {
                if self.demo || self.token.is_empty() {
                    return Job::none();
                }
                let client = self.client.clone();
                let token = self.token.clone();
                return Job::perform(
                    async move {
                        net::revoke_safe_share(client, token, id.clone())
                            .await
                            .map(|_| id)
                    },
                    |r| Msg::M2(M2::ShareRevoked(r)),
                );
            }
            M2::ShareRevoked(r) => match r {
                Ok(id) => {
                    self.sec.shares.retain(|s| s.id != id);
                    self.sec.share_notice = format!("Đã thu hồi link {id}.");
                }
                Err(e) => self.sec.share_notice = e,
            },
            M2::ShareVerifyOpen => {
                if self.demo {
                    return Job::none();
                }
                let link = self.value(Field::OpenShareUrl).to_string();
                let pw = self.value(Field::OpenSharePass).to_string();
                if link.trim().is_empty() {
                    self.sec.share_notice =
                        "Dán link chia sẻ (gồm phần #khoá) để mở kiểm thử.".into();
                    return Job::none();
                }
                self.sec.share_notice = "Đang giải mã link chia sẻ…".into();
                return Job::perform(
                    async move {
                        let val = net::open_safe_share_link(net::client(), link, pw).await?;
                        serde_json::to_string_pretty(&val).map_err(|e| e.to_string())
                    },
                    |r| Msg::M2(M2::ShareVerifyOpened(r)),
                );
            }
            M2::ShareVerifyOpened(r) => match r {
                Ok(pretty) => {
                    self.sec.opened_share_preview = pretty;
                    self.sec.share_notice = "Giải mã link E2E thành công!".into();
                }
                Err(e) => self.sec.share_notice = e,
            },

            // --- Team QA Vault ---
            M2::QaLoad => {
                if self.demo {
                    return Job::none();
                }
                let Some(team_id) = self.auth.team_id.clone() else {
                    self.sec.qa_notice = "Đăng nhập AMC Cloud có Team để mở Team QA Vault.".into();
                    return Job::none();
                };
                if self.token.is_empty() {
                    return Job::none();
                }
                self.sec.qa_notice = "Đang tải Team QA Vault…".into();
                return Job::perform(
                    net::qa_load_snapshot(self.client.clone(), self.token.clone(), team_id),
                    |r| Msg::M2(M2::QaLoaded(r)),
                );
            }
            M2::QaLoaded(r) => match r {
                Ok(snap) => {
                    // Attempt automatic unlock from cached OS key (`qa_desk.vault.<teamId>`).
                    if self.sec.qa_key.is_none()
                        && let Some(meta) = &snap.meta
                        && let Some(team_id) = &self.auth.team_id
                        && let Ok(Some(cached_b64)) =
                            secret_store::get(&secret_store::qa_vault_key_name(team_id))
                        && let Ok(key) = share_crypto::qa_decode_key(&cached_b64)
                        && share_crypto::qa_verify_key(&key, meta).is_ok()
                    {
                        self.sec.qa_key = Some(key);
                    }
                    self.sec.qa_notice = if snap.meta.is_none() {
                        "Team chưa khởi tạo QA Vault (Admin có thể tạo mới bên dưới).".into()
                    } else {
                        format!(
                            "Team QA Vault: {} tài khoản · {} lease đang hoạt động.",
                            snap.accounts.len(),
                            snap.leases.len()
                        )
                    };
                    self.sec.qa_snapshot = snap;
                }
                Err(e) => self.sec.qa_notice = e,
            },
            M2::QaCreateVault => {
                if self.demo {
                    return Job::none();
                }
                let Some(team_id) = self.auth.team_id.clone() else {
                    return Job::none();
                };
                let pass = Zeroizing::new(self.take(Field::QaPassphrase));
                let email = self.user.clone();
                let client = self.client.clone();
                let token = self.token.clone();
                self.sec.qa_notice = "Đang khởi tạo Team QA Vault (Argon2id)…".into();
                return Job::perform(
                    async move {
                        let now = store::now_iso()?;
                        let (meta, key) = tokio::task::spawn_blocking(move || {
                            share_crypto::qa_create_meta(&pass, &email, &now)
                        })
                        .await
                        .map_err(|e| e.to_string())??;
                        net::qa_write_meta(client.clone(), token.clone(), team_id.clone(), meta)
                            .await?;
                        let encoded = share_crypto::qa_encode_key(&key);
                        let _ = secret_store::set(
                            &secret_store::qa_vault_key_name(&team_id),
                            Some(&encoded),
                        );
                        let _ = net::qa_add_audit(
                            client,
                            token,
                            team_id,
                            json!({
                                "type": "createVault",
                                "machine": machine_name(),
                                "at": store::now_iso().unwrap_or_default()
                            }),
                        )
                        .await;
                        Ok((key, "Đã khởi tạo & mở khoá Team QA Vault.".into()))
                    },
                    |r| Msg::M2(M2::QaUnlocked(r)),
                );
            }
            M2::QaUnlock => {
                if self.demo {
                    return Job::none();
                }
                let Some(meta) = self.sec.qa_snapshot.meta.clone() else {
                    self.sec.qa_notice = "Chưa có QA Vault meta.".into();
                    return Job::none();
                };
                let Some(team_id) = self.auth.team_id.clone() else {
                    return Job::none();
                };
                let pass = Zeroizing::new(self.take(Field::QaPassphrase));
                self.sec.qa_notice = "Đang kiểm tra mật khẩu Team QA Vault…".into();
                return Job::perform(
                    async move {
                        let key = tokio::task::spawn_blocking(move || {
                            share_crypto::qa_unlock_with_passphrase(&pass, &meta)
                        })
                        .await
                        .map_err(|e| e.to_string())??;
                        let encoded = share_crypto::qa_encode_key(&key);
                        let _ = secret_store::set(
                            &secret_store::qa_vault_key_name(&team_id),
                            Some(&encoded),
                        );
                        Ok((
                            key,
                            "Đã mở khoá Team QA Vault (đã cache khoá vào OS store).".into(),
                        ))
                    },
                    |r| Msg::M2(M2::QaUnlocked(r)),
                );
            }
            M2::QaUnlocked(r) => match r {
                Ok((key, note)) => {
                    self.sec.qa_key = Some(key);
                    self.sec.qa_notice = note;
                    return self.m2(M2::QaLoad);
                }
                Err(e) => self.sec.qa_notice = e,
            },
            M2::QaLock => {
                self.sec.qa_key = None;
                self.sec.qa_revealed.clear();
                if let Some(team_id) = &self.auth.team_id
                    && !self.demo
                {
                    let _ = secret_store::set(&secret_store::qa_vault_key_name(team_id), None);
                }
                self.sec.qa_notice = "Đã khoá Team QA Vault và xoá cache khoá.".into();
            }
            M2::QaToggleAccessMode => self.sec.qa_access_readonly = !self.sec.qa_access_readonly,
            M2::QaEditAccount(id_opt) => {
                self.sec.qa_editing_id = id_opt.clone();
                if let Some(id) = id_opt
                    && let Some(doc) = self.sec.qa_snapshot.accounts.get(&id)
                {
                    self.fields.insert(Field::QaApp, doc.app.clone());
                    self.fields.insert(Field::QaEnv, doc.environment.clone());
                    self.fields.insert(Field::QaRole, doc.role.clone());
                    self.sec.qa_access_readonly = doc.access == "readOnly";
                    if let Some(sec) = self.sec.qa_revealed.get(&id) {
                        self.fields.insert(Field::QaUser, sec.username.clone());
                        self.fields.insert(Field::QaPass, sec.password.clone());
                        self.fields.insert(Field::QaNotes, sec.notes.clone());
                    }
                } else {
                    for f in [
                        Field::QaApp,
                        Field::QaEnv,
                        Field::QaRole,
                        Field::QaUser,
                        Field::QaPass,
                        Field::QaNotes,
                    ] {
                        self.take(f).zeroize();
                    }
                }
            }
            M2::QaSaveAccount => {
                if self.demo {
                    return Job::none();
                }
                let Some(key) = self.sec.qa_key.clone() else {
                    self.sec.qa_notice = "Mở khoá Team QA Vault trước.".into();
                    return Job::none();
                };
                let Some(team_id) = self.auth.team_id.clone() else {
                    return Job::none();
                };
                let app_name = self.take(Field::QaApp);
                let env_name = self.take(Field::QaEnv);
                let role = self.take(Field::QaRole);
                let secret_obj = QaAccountSecret {
                    username: self.take(Field::QaUser),
                    password: self.take(Field::QaPass),
                    extra: BTreeMap::new(),
                    notes: self.take(Field::QaNotes),
                };
                if app_name.trim().is_empty() || secret_obj.username.trim().is_empty() {
                    self.sec.qa_notice = "Cần nhập tên App và tài khoản QA.".into();
                    return Job::none();
                }
                let is_update = self.sec.qa_editing_id.is_some();
                let account_id = self
                    .sec
                    .qa_editing_id
                    .take()
                    .unwrap_or_else(|| Uuid::new_v4().to_string());
                let access = if self.sec.qa_access_readonly {
                    "readOnly".into()
                } else {
                    "readWrite".into()
                };
                let email = self.user.clone();
                let client = self.client.clone();
                let token = self.token.clone();
                return Job::perform(
                    async move {
                        let plain_json =
                            serde_json::to_string(&secret_obj).map_err(|e| e.to_string())?;
                        let cipher_secret = share_crypto::qa_encrypt(&key, &plain_json)?;
                        let now = store::now_iso()?;
                        let doc = QaAccountDoc {
                            app: app_name.trim().to_string(),
                            environment: env_name.trim().to_string(),
                            role: role.trim().to_string(),
                            access,
                            updated_at: now.clone(),
                            updated_by: email.clone(),
                            secret: cipher_secret,
                        };
                        net::qa_put_account(
                            client.clone(),
                            token.clone(),
                            team_id.clone(),
                            account_id.clone(),
                            doc,
                        )
                        .await?;
                        let _ = net::qa_add_audit(
                            client,
                            token,
                            team_id,
                            json!({
                                "type": if is_update { "update" } else { "create" },
                                "email": email,
                                "machine": machine_name(),
                                "accountId": account_id,
                                "at": now
                            }),
                        )
                        .await;
                        Ok("Đã lưu tài khoản mã hóa vào Team QA Vault.".into())
                    },
                    |r| Msg::M2(M2::QaOpDone(r)),
                );
            }
            M2::QaDeleteAccount(id) => {
                if self.demo {
                    return Job::none();
                }
                let Some(team_id) = self.auth.team_id.clone() else {
                    return Job::none();
                };
                let client = self.client.clone();
                let token = self.token.clone();
                let email = self.user.clone();
                self.sec.qa_revealed.remove(&id);
                return Job::perform(
                    async move {
                        net::qa_delete_account(
                            client.clone(),
                            token.clone(),
                            team_id.clone(),
                            id.clone(),
                        )
                        .await?;
                        let _ = net::qa_add_audit(
                            client,
                            token,
                            team_id,
                            json!({
                                "type": "delete",
                                "email": email,
                                "machine": machine_name(),
                                "accountId": id,
                                "at": store::now_iso().unwrap_or_default()
                            }),
                        )
                        .await;
                        Ok("Đã xóa tài khoản khỏi Team QA Vault.".into())
                    },
                    |r| Msg::M2(M2::QaOpDone(r)),
                );
            }
            M2::QaRevealAccount(id) => {
                if self.sec.qa_revealed.remove(&id).is_some() {
                    return Job::none();
                }
                let Some(key) = &self.sec.qa_key else {
                    self.sec.qa_notice = "Mở khoá Team QA Vault trước.".into();
                    return Job::none();
                };
                let Some(doc) = self.sec.qa_snapshot.accounts.get(&id) else {
                    return Job::none();
                };
                match share_crypto::qa_decrypt(key, &doc.secret).and_then(|s| {
                    serde_json::from_str::<QaAccountSecret>(&s).map_err(|e| e.to_string())
                }) {
                    Ok(sec) => {
                        self.sec.qa_revealed.insert(id.clone(), sec);
                        if !self.demo
                            && let Some(team_id) = self.auth.team_id.clone()
                        {
                            let client = self.client.clone();
                            let token = self.token.clone();
                            let email = self.user.clone();
                            return Job::perform(
                                async move {
                                    let _ = net::qa_add_audit(
                                        client,
                                        token,
                                        team_id,
                                        json!({
                                            "type": "reveal",
                                            "email": email,
                                            "machine": machine_name(),
                                            "accountId": id,
                                            "at": store::now_iso().unwrap_or_default()
                                        }),
                                    )
                                    .await;
                                    Msg::Idle
                                },
                                |m| m,
                            );
                        }
                    }
                    Err(e) => self.sec.qa_notice = format!("Giải mã tài khoản QA thất bại · {e}"),
                }
            }
            M2::QaSetStatus(id, st) => {
                if self.demo {
                    return Job::none();
                }
                let Some(team_id) = self.auth.team_id.clone() else {
                    return Job::none();
                };
                let doc = QaAccountStatus {
                    status: st.into(),
                    message: format!("Cập nhật từ AMC Rust ({st})"),
                    at: store::now_iso().unwrap_or_default(),
                    by: self.user.clone(),
                };
                let client = self.client.clone();
                let token = self.token.clone();
                return Job::perform(
                    async move {
                        net::qa_put_status(client, token, team_id, id, doc)
                            .await
                            .map(|_| format!("Đã cập nhật trạng thái: {st}."))
                    },
                    |r| Msg::M2(M2::QaOpDone(r)),
                );
            }
            M2::QaTakeLease(id) => {
                if self.demo {
                    return Job::none();
                }
                let Some(team_id) = self.auth.team_id.clone() else {
                    return Job::none();
                };
                let expires_at = (OffsetDateTime::now_utc() + Duration::minutes(30))
                    .format(&Rfc3339)
                    .unwrap_or_default();
                let lease = QaAccountLease {
                    holder_uid: String::new(),
                    holder_name: if self.auth.display_name.is_empty() {
                        self.user.clone()
                    } else {
                        self.auth.display_name.clone()
                    },
                    machine: machine_name(),
                    run_id: self.sec.qa_my_run_id.clone(),
                    expires_at,
                };
                let client = self.client.clone();
                let token = self.token.clone();
                let email = self.user.clone();
                let run_id = lease.run_id.clone();
                return Job::perform(
                    async move {
                        let acquired = net::qa_take_lease(
                            client.clone(),
                            token.clone(),
                            team_id.clone(),
                            id.clone(),
                            lease,
                        )
                        .await?;
                        if acquired {
                            let _ = net::qa_add_audit(
                                client,
                                token,
                                team_id,
                                json!({
                                    "type": "lease",
                                    "email": email,
                                    "machine": machine_name(),
                                    "accountId": id,
                                    "runId": run_id,
                                    "at": store::now_iso().unwrap_or_default()
                                }),
                            )
                            .await;
                            Ok("Đã giữ lease 30 phút cho tài khoản QA.".into())
                        } else {
                            Err("Tài khoản đang được thành viên khác giữ lease.".into())
                        }
                    },
                    |r| Msg::M2(M2::QaOpDone(r)),
                );
            }
            M2::QaReleaseLease(id) => {
                if self.demo {
                    return Job::none();
                }
                let Some(team_id) = self.auth.team_id.clone() else {
                    return Job::none();
                };
                let run_id = self.sec.qa_my_run_id.clone();
                let client = self.client.clone();
                let token = self.token.clone();
                return Job::perform(
                    async move {
                        net::qa_release_lease(client, token, team_id, id, run_id)
                            .await
                            .map(|_| "Đã trả lease tài khoản QA.".into())
                    },
                    |r| Msg::M2(M2::QaOpDone(r)),
                );
            }
            M2::QaOpDone(r) => match r {
                Ok(note) => {
                    self.sec.qa_notice = note;
                    return self.m2(M2::QaLoad);
                }
                Err(e) => self.sec.qa_notice = e,
            },
        }
        Job::none()
    }
}
