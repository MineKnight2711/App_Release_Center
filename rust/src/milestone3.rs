//! Milestone 3 workflows (Cleaners, AAB Check, FlowFin, Analytics & AMC Pro Billing):
//! - Disk Cleaner guarded real deletion + Recycle Bin empty + Mobile Cleaner (ADB)
//! - Mail Cleaner real IMAP scan, filter/group, Move to Trash / 2-step Flag + Expunge, OS creds
//! - AAB / APK Check pure-Rust PKCS#7 signature, ELF 16 KB, .env/secret checks, ADB/bundletool install
//! - FlowFin structured dashboard (auto-refresh, wallets, budgets, transactions CRUD)
//! - AMC Pro Billing (VietQR EMVCo + License Redeem + Owner Admin) & Feature Analytics Dashboard

use crate::{
    App, Field, Job, Msg, Page, Result, aab_check, background, cleaners, mail_cleaner, net,
    secret_store, store,
};
use amc_core::tools_core::{
    AdbDevice, AnalyticsAccess, AnalyticsFeaturesReport, BillingLicenseKey, BillingStatus,
    BundleReport, DiskCleanItem, FlowBootstrapData, FlowStatsOverview, FlowTransactionPage,
    PRO_PLANS, VietQrPaymentConfig, build_vietqr_image_url, build_vietqr_payload,
    is_reply_mail_subject, parse_vnd_input,
};
use serde_json::json;
use std::path::PathBuf;
use time::Duration;
use zeroize::Zeroizing;

pub const ANALYTICS_DAYS: [u32; 3] = [7, 30, 90];
pub const ANALYTICS_PLATFORMS: [(&str, &str); 4] = [
    ("Tất cả OS", ""),
    ("Windows", "windows"),
    ("macOS", "macos"),
    ("Linux", "linux"),
];
pub const FLOW_TX_TYPES: [(&str, &str); 3] = [
    ("Chi tiêu", "expense"),
    ("Thu nhập", "income"),
    ("Chuyển ví", "transfer"),
];
pub const FLOW_TX_FILTERS: [(&str, &str); 4] = [
    ("Tất cả", "all"),
    ("Chi tiêu", "expense"),
    ("Thu nhập", "income"),
    ("Chuyển ví", "transfer"),
];

pub struct Milestone3State {
    // Disk & Mobile Cleaner
    pub cleaner_tab: usize, // 0 = Máy tính, 1 = Thiết bị di động (ADB)
    pub disk_items: Vec<DiskCleanItem>,
    pub disk_confirm_clean: bool,
    pub disk_confirm_recycle: bool,
    pub disk_notice: String,
    pub adb_devices: Vec<AdbDevice>,
    pub adb_selected_serial: String,
    pub adb_snapshot: cleaners::AdbDeviceSnapshot,
    pub adb_tab: usize, // 0 = Ứng dụng, 1 = Tệp lớn
    pub adb_confirm_uninstall: Option<String>,
    pub adb_confirm_delete_files: bool,
    pub adb_notice: String,

    // Mail Cleaner
    pub mail_info: Option<mail_cleaner::MailSessionInfo>,
    pub mail_save_creds: bool,
    pub mail_keep_replies: bool,
    pub mail_group_mode: usize, // 0 = Danh sách thư, 1 = Nhóm theo người gửi
    pub mail_min_kb: u64,
    pub mail_confirm_expunge: bool,
    pub mail_notice: String,

    // AAB Check
    pub bundle_report: Option<BundleReport>,
    pub bundle_history: Vec<String>,
    pub bundle_confirm_install: bool,
    pub bundle_install_log: String,

    // FlowFin
    pub flow_tab: usize, // 0 = Tổng quan, 1 = Giao dịch, 2 = Ví & Ngân sách
    pub flow_bootstrap: FlowBootstrapData,
    pub flow_stats: FlowStatsOverview,
    pub flow_txs: FlowTransactionPage,
    pub flow_tx_filter: usize,
    pub flow_new_tx_type: usize,
    pub flow_new_tx_wallet_idx: usize,
    pub flow_new_tx_to_wallet_idx: usize,
    pub flow_new_tx_cat_idx: usize,
    pub flow_notice: String,

    // AMC Pro Billing
    pub billing: BillingStatus,
    pub billing_plan_idx: usize,
    pub billing_admin_keys: Vec<BillingLicenseKey>,
    pub billing_last_created_key: String,
    pub billing_notice: String,
    pub billing_admin_plan_idx: usize,

    // Feature Analytics
    pub analytics_access: AnalyticsAccess,
    pub analytics_report: Option<AnalyticsFeaturesReport>,
    pub analytics_days_idx: usize,     // 0=7, 1=30, 2=90
    pub analytics_platform_idx: usize, // 0=all, 1=win, 2=mac, 3=linux
    pub analytics_team_idx: usize,     // 0=Global, 1..=teams
    pub analytics_notice: String,
}

impl Default for Milestone3State {
    fn default() -> Self {
        Self {
            cleaner_tab: 0,
            disk_items: Vec::new(),
            disk_confirm_clean: false,
            disk_confirm_recycle: false,
            disk_notice: String::new(),
            adb_devices: Vec::new(),
            adb_selected_serial: String::new(),
            adb_snapshot: cleaners::AdbDeviceSnapshot::default(),
            adb_tab: 0,
            adb_confirm_uninstall: None,
            adb_confirm_delete_files: false,
            adb_notice: String::new(),
            mail_info: None,
            mail_save_creds: false,
            mail_keep_replies: true,
            mail_group_mode: 0,
            mail_min_kb: 0,
            mail_confirm_expunge: false,
            mail_notice: String::new(),
            bundle_report: None,
            bundle_history: Vec::new(),
            bundle_confirm_install: false,
            bundle_install_log: String::new(),
            flow_tab: 0,
            flow_bootstrap: FlowBootstrapData::default(),
            flow_stats: FlowStatsOverview::default(),
            flow_txs: FlowTransactionPage::default(),
            flow_tx_filter: 0,
            flow_new_tx_type: 0,
            flow_new_tx_wallet_idx: 0,
            flow_new_tx_to_wallet_idx: 0,
            flow_new_tx_cat_idx: 0,
            flow_notice: String::new(),
            billing: BillingStatus::default(),
            billing_plan_idx: 1, // Pro Năm default
            billing_admin_keys: Vec::new(),
            billing_last_created_key: String::new(),
            billing_notice: String::new(),
            billing_admin_plan_idx: 1,
            analytics_access: AnalyticsAccess::default(),
            analytics_report: None,
            analytics_days_idx: 1, // 30d default
            analytics_platform_idx: 0,
            analytics_team_idx: 0,
            analytics_notice: String::new(),
        }
    }
}

#[derive(Clone)]
pub enum M3 {
    // Disk & Mobile Cleaner
    CleanerTab(usize),
    DiskScanSmart,
    DiskScanned(Result<Vec<DiskCleanItem>>),
    DiskToggleItem(String),
    DiskSelectSafeOnly,
    DiskAskConfirmClean(bool),
    DiskRunClean,
    DiskCleanDone(Result<String>),
    DiskAskConfirmRecycle(bool),
    DiskEmptyRecycle,
    AdbRefreshDevices,
    AdbDevicesLoaded(Result<Vec<AdbDevice>>),
    AdbSelectDevice(String),
    AdbConnectWifi,
    AdbInspectDevice,
    AdbInspected(Result<cleaners::AdbDeviceSnapshot>),
    AdbSubTab(usize),
    AdbToggleFile(String),
    AdbTrimCaches,
    AdbAskUninstall(Option<String>),
    AdbRunUninstall(String),
    AdbAskDeleteFiles(bool),
    AdbRunDeleteFiles,
    AdbOpDone(Result<String>),

    // Mail Cleaner
    MailToggleSaveCreds,
    MailToggleKeepReplies,
    MailGroupMode(usize),
    MailMinSizeKb(u64),
    MailSelectFolder(String),
    MailScan,
    MailScanned(Result<mail_cleaner::MailSessionInfo>),
    MailToggleUid(u32),
    MailSelectSenderGroup(Vec<u32>),
    MailSelectAllFiltered(bool),
    MailMoveToTrash,
    MailFlagDeleted,
    MailUndoDeleted,
    MailAskConfirmExpunge(bool),
    MailRunExpunge,
    MailActionDone(Result<String>),

    // AAB Check
    BundleInspect(PathBuf),
    BundleInspected(Result<BundleReport>),
    BundleAskInstall(bool),
    BundleRunInstall,
    BundleInstallDone(Result<String>),

    // FlowFin
    FlowTab(usize),
    FlowRefreshAll,
    FlowDashboardLoaded(Result<net::FlowDashboardPayload>),
    FlowTxFilter(usize),
    FlowNewTxType(usize),
    FlowNewTxWallet(usize),
    FlowNewTxToWallet(usize),
    FlowNewTxCategory(usize),
    FlowCreateTx,
    FlowDeleteTx(String, i64),
    FlowCreateWallet,
    FlowMutationDone(Result<(String, net::FlowSession)>),

    // AMC Pro Billing
    BillingLoad,
    BillingLoaded(Result<BillingStatus>),
    BillingSelectPlan(usize),
    BillingRedeem,
    BillingRedeemed(Result<amc_core::tools_core::BillingEntitlement>),
    BillingCopyVietQrPayload,
    BillingOpenVietQrImage,
    BillingAdminLoadKeys,
    BillingAdminKeysLoaded(Result<Vec<BillingLicenseKey>>),
    BillingAdminPlan(usize),
    BillingAdminCreateKey,
    BillingAdminKeyCreated(Result<BillingLicenseKey>),
    BillingAdminRevokeKey(String),
    BillingAdminGrant,
    BillingAdminSavePayment,
    BillingAdminOpDone(Result<String>),

    // Feature Analytics
    AnalyticsLoad,
    AnalyticsLoaded(Result<(AnalyticsAccess, AnalyticsFeaturesReport)>),
    AnalyticsDays(usize),
    AnalyticsPlatform(usize),
    AnalyticsTeam(usize),
}

fn today_and_month_start() -> (String, String) {
    let now = store::local_now();
    let y = now.year();
    let m = now.month() as u8;
    let d = now.day();
    (format!("{y:04}-{m:02}-01"), format!("{y:04}-{m:02}-{d:02}"))
}

fn today_iso_date() -> String {
    let now = store::local_now();
    format!(
        "{:04}-{:02}-{:02}",
        now.year(),
        now.month() as u8,
        now.day()
    )
}

impl App {
    pub fn hydrate_m3_secrets(&mut self, map: &std::collections::BTreeMap<String, String>) {
        if let Some(raw) = map.get(secret_store::KEY_MAIL_IMAP_CREDS)
            && let Ok(v) = serde_json::from_str::<serde_json::Value>(raw)
        {
            if let Some(h) = v["host"].as_str().filter(|s| !s.is_empty()) {
                self.fields.insert(Field::Host, h.to_string());
            }
            if let Some(u) = v["user"].as_str().filter(|s| !s.is_empty()) {
                self.fields.insert(Field::MailUser, u.to_string());
            }
            if let Some(p) = v["password"].as_str().filter(|s| !s.is_empty()) {
                self.fields.insert(Field::MailPassword, p.to_string());
            }
            self.m3.mail_save_creds = true;
        }
        let flow_key = secret_store::flowfin_session_key(self.flow_env);
        if self.flow_session.is_none()
            && let Some(raw) = map.get(&flow_key)
            && let Ok(v) = serde_json::from_str::<serde_json::Value>(raw)
            && let (Some(acc), Some(ref_tok)) = (v["access"].as_str(), v["refresh"].as_str())
            && !acc.is_empty()
            && !ref_tok.is_empty()
        {
            self.flow_session = Some(net::FlowSession {
                env: self.flow_env,
                access: Zeroizing::new(acc.to_string()),
                refresh: Zeroizing::new(ref_tok.to_string()),
            });
        }
    }

    pub fn save_flow_session_secret(&self, sess: Option<&net::FlowSession>, env: usize) -> Job {
        if self.demo {
            return Job::none();
        }
        let key = secret_store::flowfin_session_key(env);
        let val = sess.map(|s| {
            json!({
                "access": s.access.as_str(),
                "refresh": s.refresh.as_str()
            })
            .to_string()
        });
        background(
            move || {
                secret_store::set(&key, val.as_deref())?;
                Ok(String::new())
            },
            |_| Msg::Idle,
        )
    }

    pub fn m3(&mut self, msg: M3) -> Job {
        use Page::*;
        match msg {
            // ================= Disk & Mobile Cleaner =================
            M3::CleanerTab(t) => {
                self.m3.cleaner_tab = t % 2;
                if self.m3.cleaner_tab == 1 && self.m3.adb_devices.is_empty() && !self.demo {
                    return self.m3(M3::AdbRefreshDevices);
                }
            }
            M3::DiskScanSmart => {
                if self.demo || !self.pending.insert(Disk) {
                    return Job::none();
                }
                self.m3.disk_confirm_clean = false;
                self.m3.disk_notice = "Đang quét các thư mục cache & build dự án…".into();
                let custom = self
                    .scan_path
                    .clone()
                    .or_else(|| self.project.as_ref().map(|p| p.path.clone()));
                return background(
                    move || cleaners::scan_cleanable_targets(custom),
                    |r| Msg::M3(M3::DiskScanned(r)),
                );
            }
            M3::DiskScanned(r) => {
                self.pending.remove(&Disk);
                match r {
                    Ok(items) => {
                        let total: u64 = items.iter().map(|i| i.bytes).sum();
                        self.m3.disk_notice = format!(
                            "Tìm thấy {} mục có thể dọn · Tổng {}.",
                            items.len(),
                            amc_core::tools_core::format_bytes(total)
                        );
                        self.m3.disk_items = items;
                    }
                    Err(e) => self.m3.disk_notice = format!("Lỗi quét đĩa · {e}"),
                }
            }
            M3::DiskToggleItem(id) => {
                if let Some(it) = self.m3.disk_items.iter_mut().find(|i| i.id == id) {
                    it.selected = !it.selected;
                }
            }
            M3::DiskSelectSafeOnly => {
                for it in &mut self.m3.disk_items {
                    it.selected = it.safe_default;
                }
            }
            M3::DiskAskConfirmClean(v) => self.m3.disk_confirm_clean = v,
            M3::DiskRunClean => {
                if self.demo || !self.pending.insert(Disk) {
                    return Job::none();
                }
                self.m3.disk_confirm_clean = false;
                let items = self.m3.disk_items.clone();
                let mut roots = Vec::new();
                if let Some(p) = &self.scan_path {
                    roots.push(p.display().to_string());
                }
                if let Some(p) = &self.project {
                    roots.push(p.path.display().to_string());
                }
                self.m3.disk_notice = "Đang dọn an toàn các mục đã chọn…".into();
                return background(
                    move || cleaners::execute_disk_clean(items, roots),
                    |r| Msg::M3(M3::DiskCleanDone(r)),
                );
            }
            M3::DiskCleanDone(r) => {
                self.pending.remove(&Disk);
                match r {
                    Ok(summary) => {
                        self.m3.disk_notice = summary;
                        return Job::batch([
                            self.m3(M3::DiskScanSmart),
                            self.update(Msg::RefreshDisks),
                        ]);
                    }
                    Err(e) => self.m3.disk_notice = format!("Lỗi khi dọn · {e}"),
                }
            }
            M3::DiskAskConfirmRecycle(v) => self.m3.disk_confirm_recycle = v,
            M3::DiskEmptyRecycle => {
                if self.demo || !self.pending.insert(Disk) {
                    return Job::none();
                }
                self.m3.disk_confirm_recycle = false;
                self.m3.disk_notice = "Đang dọn Thùng rác hệ thống…".into();
                return Job::perform(cleaners::empty_recycle_bin(), |r| {
                    Msg::M3(M3::DiskCleanDone(r))
                });
            }

            // --- Mobile Cleaner (ADB) ---
            M3::AdbRefreshDevices => {
                if self.demo {
                    return Job::none();
                }
                self.m3.adb_notice = "Đang quét thiết bị Android qua ADB…".into();
                return Job::perform(cleaners::adb_list_devices(), |r| {
                    Msg::M3(M3::AdbDevicesLoaded(r))
                });
            }
            M3::AdbDevicesLoaded(r) => match r {
                Ok(devs) => {
                    self.m3.adb_notice = if devs.is_empty() {
                        "Không thấy thiết bị ADB nào (bật USB Debugging hoặc kết nối Wi-Fi ADB)."
                            .into()
                    } else {
                        format!("Tìm thấy {} thiết bị Android.", devs.len())
                    };
                    if self.m3.adb_selected_serial.is_empty()
                        || !devs.iter().any(|d| d.serial == self.m3.adb_selected_serial)
                    {
                        self.m3.adb_selected_serial = devs
                            .iter()
                            .find(|d| d.state == "device")
                            .or_else(|| devs.first())
                            .map(|d| d.serial.clone())
                            .unwrap_or_default();
                    }
                    self.m3.adb_devices = devs;
                    if !self.m3.adb_selected_serial.is_empty() {
                        return self.m3(M3::AdbInspectDevice);
                    }
                }
                Err(e) => self.m3.adb_notice = e,
            },
            M3::AdbSelectDevice(serial) => {
                self.m3.adb_selected_serial = serial;
                return self.m3(M3::AdbInspectDevice);
            }
            M3::AdbConnectWifi => {
                if self.demo {
                    return Job::none();
                }
                let hp = self.value(Field::AdbHostPort).to_string();
                self.m3.adb_notice = format!("Đang kết nối Wi-Fi ADB {hp}…");
                return Job::perform(cleaners::adb_connect_wifi(hp), |r| {
                    Msg::M3(M3::AdbOpDone(r))
                });
            }
            M3::AdbInspectDevice => {
                if self.demo || self.m3.adb_selected_serial.is_empty() {
                    return Job::none();
                }
                let serial = self.m3.adb_selected_serial.clone();
                self.m3.adb_notice = format!("Đang phân tích bộ nhớ & ứng dụng trên {serial}…");
                return Job::perform(cleaners::adb_inspect_device(serial, 10), |r| {
                    Msg::M3(M3::AdbInspected(r))
                });
            }
            M3::AdbInspected(r) => match r {
                Ok(snap) => {
                    self.m3.adb_notice = format!(
                        "{} · {} app bên thứ 3 · {} tệp lớn (>= 10 MB).",
                        snap.serial,
                        snap.apps.len(),
                        snap.large_files.len()
                    );
                    self.m3.adb_snapshot = snap;
                }
                Err(e) => self.m3.adb_notice = format!("Lỗi phân tích ADB · {e}"),
            },
            M3::AdbSubTab(t) => self.m3.adb_tab = t % 2,
            M3::AdbToggleFile(path) => {
                if let Some(f) = self
                    .m3
                    .adb_snapshot
                    .large_files
                    .iter_mut()
                    .find(|x| x.path == path)
                {
                    f.selected = !f.selected;
                }
            }
            M3::AdbTrimCaches => {
                if self.demo || self.m3.adb_selected_serial.is_empty() {
                    return Job::none();
                }
                let serial = self.m3.adb_selected_serial.clone();
                self.m3.adb_notice = "Đang dọn cache toàn bộ ứng dụng Android…".into();
                return Job::perform(cleaners::adb_trim_caches(serial), |r| {
                    Msg::M3(M3::AdbOpDone(r))
                });
            }
            M3::AdbAskUninstall(pkg) => self.m3.adb_confirm_uninstall = pkg,
            M3::AdbRunUninstall(pkg) => {
                if self.demo || self.m3.adb_selected_serial.is_empty() {
                    return Job::none();
                }
                self.m3.adb_confirm_uninstall = None;
                let serial = self.m3.adb_selected_serial.clone();
                return Job::perform(cleaners::adb_uninstall_app(serial, pkg), |r| {
                    Msg::M3(M3::AdbOpDone(r))
                });
            }
            M3::AdbAskDeleteFiles(v) => self.m3.adb_confirm_delete_files = v,
            M3::AdbRunDeleteFiles => {
                if self.demo || self.m3.adb_selected_serial.is_empty() {
                    return Job::none();
                }
                self.m3.adb_confirm_delete_files = false;
                let serial = self.m3.adb_selected_serial.clone();
                let paths: Vec<String> = self
                    .m3
                    .adb_snapshot
                    .large_files
                    .iter()
                    .filter(|f| f.selected)
                    .map(|f| f.path.clone())
                    .collect();
                return Job::perform(cleaners::adb_delete_files(serial, paths), |r| {
                    Msg::M3(M3::AdbOpDone(r))
                });
            }
            M3::AdbOpDone(r) => match r {
                Ok(msg) => {
                    self.m3.adb_notice = msg;
                    return self.m3(M3::AdbRefreshDevices);
                }
                Err(e) => self.m3.adb_notice = format!("Lỗi ADB · {e}"),
            },

            // ================= Mail Cleaner =================
            M3::MailToggleSaveCreds => {
                self.m3.mail_save_creds = !self.m3.mail_save_creds;
                if !self.m3.mail_save_creds {
                    return self.persist_os_secret(secret_store::KEY_MAIL_IMAP_CREDS, None);
                }
            }
            M3::MailToggleKeepReplies => self.m3.mail_keep_replies = !self.m3.mail_keep_replies,
            M3::MailGroupMode(m) => self.m3.mail_group_mode = m % 2,
            M3::MailMinSizeKb(kb) => self.m3.mail_min_kb = kb,
            M3::MailSelectFolder(folder) => {
                self.fields.insert(Field::MailFolder, folder);
                return self.m3(M3::MailScan);
            }
            M3::MailScan => {
                if self.demo || !self.pending.insert(Mail) {
                    return Job::none();
                }
                let host = self.value(Field::Host).trim().to_string();
                let user = self.value(Field::MailUser).trim().to_string();
                let password = Zeroizing::new(self.value(Field::MailPassword).to_string());
                let folder = {
                    let f = self.value(Field::MailFolder).trim();
                    if f.is_empty() {
                        "INBOX".to_string()
                    } else {
                        f.to_string()
                    }
                };
                self.m3.mail_notice = format!("Đang kết nối IMAP TLS {host} & quét {folder}…");
                let save_job = if self.m3.mail_save_creds && !password.is_empty() {
                    self.persist_os_secret(
                        secret_store::KEY_MAIL_IMAP_CREDS,
                        Some(
                            json!({
                                "host": host,
                                "user": user,
                                "password": password.as_str()
                            })
                            .to_string(),
                        ),
                    )
                } else {
                    Job::none()
                };
                return Job::batch([
                    save_job,
                    background(
                        move || mail_cleaner::scan_mailbox(host, 993, user, password, folder, 500),
                        |r| Msg::M3(M3::MailScanned(r)),
                    ),
                ]);
            }
            M3::MailScanned(r) => {
                self.pending.remove(&Mail);
                match r {
                    Ok(info) => {
                        let mode = if info.delete_is_recoverable() {
                            "Hỗ trợ chuyển Thùng rác (an toàn)"
                        } else {
                            "Không hỗ trợ MOVE — xóa 2 bước (Đánh dấu → EXPUNGE)"
                        };
                        self.m3.mail_notice = format!(
                            "{} · {}/{} thư · {} · {mode}",
                            info.folder,
                            info.items.len(),
                            info.total_in_folder,
                            info.capability_summary()
                        );
                        self.fields.insert(Field::MailFolder, info.folder.clone());
                        self.m3.mail_info = Some(info);
                    }
                    Err(e) => self.m3.mail_notice = e,
                }
            }
            M3::MailToggleUid(uid) => {
                if let Some(info) = &mut self.m3.mail_info
                    && let Some(item) = info.items.iter_mut().find(|i| i.uid == uid)
                {
                    item.selected = !item.selected;
                }
            }
            M3::MailSelectSenderGroup(uids) => {
                let keep_replies = self.m3.mail_keep_replies;
                if let Some(info) = &mut self.m3.mail_info {
                    for item in &mut info.items {
                        if uids.contains(&item.uid)
                            && !(keep_replies && is_reply_mail_subject(&item.subject))
                        {
                            item.selected = true;
                        }
                    }
                }
            }
            M3::MailSelectAllFiltered(selected) => {
                let needle = self.value(Field::MailSearch).trim().to_lowercase();
                let min_bytes = self.m3.mail_min_kb.saturating_mul(1024);
                let keep_replies = self.m3.mail_keep_replies;
                if let Some(info) = &mut self.m3.mail_info {
                    for item in &mut info.items {
                        let matches = item.size_bytes >= min_bytes
                            && (needle.is_empty()
                                || item.subject.to_lowercase().contains(&needle)
                                || item.sender.to_lowercase().contains(&needle))
                            && !(selected && keep_replies && is_reply_mail_subject(&item.subject));
                        if matches {
                            item.selected = selected;
                        }
                    }
                }
            }
            M3::MailMoveToTrash => {
                if let Some(trash) = self
                    .m3
                    .mail_info
                    .as_ref()
                    .and_then(|i| i.trash_folder.clone())
                {
                    return self.run_mail_action(mail_cleaner::MailCleanupAction::MoveToTrash {
                        trash_folder: trash,
                    });
                } else {
                    self.m3.mail_notice =
                        "Máy chủ này không có Thùng rác hỗ trợ MOVE — hãy dùng xóa 2 bước.".into();
                }
            }
            M3::MailFlagDeleted => {
                return self.run_mail_action(mail_cleaner::MailCleanupAction::FlagDeleted);
            }
            M3::MailUndoDeleted => {
                return self.run_mail_action(mail_cleaner::MailCleanupAction::ClearDeletedFlags);
            }
            M3::MailAskConfirmExpunge(v) => self.m3.mail_confirm_expunge = v,
            M3::MailRunExpunge => {
                self.m3.mail_confirm_expunge = false;
                return self.run_mail_action(mail_cleaner::MailCleanupAction::ExpungeForever);
            }
            M3::MailActionDone(r) => {
                self.pending.remove(&Mail);
                match r {
                    Ok(msg) => {
                        self.m3.mail_notice = msg;
                        return self.m3(M3::MailScan);
                    }
                    Err(e) => self.m3.mail_notice = e,
                }
            }

            // ================= AAB Check =================
            M3::BundleInspect(path) => {
                if !self.pending.insert(Bundle) {
                    return Job::none();
                }
                self.m3.bundle_confirm_install = false;
                self.m3.bundle_install_log.clear();
                let expected = self.value(Field::ExpectedSha256).to_string();
                return background(
                    move || aab_check::inspect_bundle(path, &expected),
                    |r| Msg::M3(M3::BundleInspected(r)),
                );
            }
            M3::BundleInspected(r) => {
                self.pending.remove(&Bundle);
                match r {
                    Ok(rep) => {
                        let p = rep.file_path.clone();
                        self.m3.bundle_history.retain(|x| x != &p);
                        self.m3.bundle_history.insert(0, p);
                        self.m3.bundle_history.truncate(8);
                        self.m3.bundle_report = Some(rep);
                        self.output.remove(&Bundle);
                    }
                    Err(e) => self.note(Bundle, e),
                }
            }
            M3::BundleAskInstall(v) => self.m3.bundle_confirm_install = v,
            M3::BundleRunInstall => {
                if self.demo {
                    return Job::none();
                }
                let Some(rep) = &self.m3.bundle_report else {
                    return Job::none();
                };
                self.m3.bundle_confirm_install = false;
                self.m3.bundle_install_log =
                    "Đang cài thử gói lên thiết bị Android qua ADB…".into();
                let p = PathBuf::from(&rep.file_path);
                let serial = self.m3.adb_selected_serial.clone();
                return Job::perform(aab_check::test_install_bundle(p, serial, None), |r| {
                    Msg::M3(M3::BundleInstallDone(r))
                });
            }
            M3::BundleInstallDone(r) => {
                self.m3.bundle_install_log = match r {
                    Ok(s) | Err(s) => s,
                };
            }

            // ================= FlowFin =================
            M3::FlowTab(t) => self.m3.flow_tab = t % 3,
            M3::FlowRefreshAll => {
                if self.demo || !self.pending.insert(Finance) {
                    return Job::none();
                }
                let Some(sess) = self.flow_session.clone() else {
                    self.pending.remove(&Finance);
                    return Job::none();
                };
                let (from, to) = today_and_month_start();
                let tf = FLOW_TX_FILTERS[self.m3.flow_tx_filter].1.to_string();
                let q = self.value(Field::FlowSearch).to_string();
                return Job::perform(
                    net::flow_load_dashboard(self.client.clone(), sess, from, to, tf, q),
                    |r| Msg::M3(M3::FlowDashboardLoaded(r)),
                );
            }
            M3::FlowDashboardLoaded(r) => {
                self.pending.remove(&Finance);
                match r {
                    Ok(payload) => {
                        let save = self
                            .save_flow_session_secret(Some(&payload.session), payload.session.env);
                        self.flow_session = Some(payload.session);
                        self.m3.flow_bootstrap = payload.bootstrap;
                        self.m3.flow_stats = payload.stats;
                        self.m3.flow_txs = payload.transactions;
                        self.m3.flow_notice = format!(
                            "Đã đồng bộ {} ví · {} giao dịch.",
                            self.m3.flow_bootstrap.wallets.len(),
                            self.m3.flow_txs.items.len()
                        );
                        return save;
                    }
                    Err(e) => self.m3.flow_notice = e,
                }
            }
            M3::FlowTxFilter(idx) => {
                self.m3.flow_tx_filter = idx % FLOW_TX_FILTERS.len();
                return self.m3(M3::FlowRefreshAll);
            }
            M3::FlowNewTxType(idx) => self.m3.flow_new_tx_type = idx % FLOW_TX_TYPES.len(),
            M3::FlowNewTxWallet(idx) => {
                let n = self.m3.flow_bootstrap.wallets.len().max(1);
                self.m3.flow_new_tx_wallet_idx = idx % n;
            }
            M3::FlowNewTxToWallet(idx) => {
                let n = self.m3.flow_bootstrap.wallets.len().max(1);
                self.m3.flow_new_tx_to_wallet_idx = idx % n;
            }
            M3::FlowNewTxCategory(idx) => {
                let n = self.m3.flow_bootstrap.categories.len().max(1);
                self.m3.flow_new_tx_cat_idx = idx % n;
            }
            M3::FlowCreateTx => {
                if self.demo || !self.pending.insert(Finance) {
                    return Job::none();
                }
                let Some(sess) = self.flow_session.clone() else {
                    self.pending.remove(&Finance);
                    return Job::none();
                };
                let Some(amount) = parse_vnd_input(self.value(Field::FlowAmount)) else {
                    self.pending.remove(&Finance);
                    self.m3.flow_notice = "Nhập số tiền hợp lệ (vd: 50000 hoặc 1.250.000).".into();
                    return Job::none();
                };
                if amount <= 0 {
                    self.pending.remove(&Finance);
                    self.m3.flow_notice = "Số tiền phải lớn hơn 0.".into();
                    return Job::none();
                }
                let Some(wid) = self
                    .m3
                    .flow_bootstrap
                    .wallets
                    .get(self.m3.flow_new_tx_wallet_idx)
                    .or_else(|| self.m3.flow_bootstrap.wallets.first())
                    .map(|w| w.id.clone())
                else {
                    self.pending.remove(&Finance);
                    self.m3.flow_notice = "Cần có ít nhất 1 ví trước khi thêm giao dịch.".into();
                    return Job::none();
                };
                let tx_type = FLOW_TX_TYPES[self.m3.flow_new_tx_type].1.to_string();
                let to_wallet_id = if tx_type == "transfer" {
                    self.m3
                        .flow_bootstrap
                        .wallets
                        .get(self.m3.flow_new_tx_to_wallet_idx)
                        .map(|w| w.id.clone())
                } else {
                    None
                };
                let cat_id = if tx_type != "transfer" {
                    self.m3
                        .flow_bootstrap
                        .categories
                        .iter()
                        .filter(|c| c.kind == tx_type)
                        .nth(self.m3.flow_new_tx_cat_idx)
                        .or_else(|| {
                            self.m3
                                .flow_bootstrap
                                .categories
                                .iter()
                                .find(|c| c.kind == tx_type)
                        })
                        .map(|c| c.id.clone())
                } else {
                    None
                };
                let date = {
                    let d = self.value(Field::FlowDate).trim();
                    if d.is_empty() {
                        today_iso_date()
                    } else {
                        d.to_string()
                    }
                };
                let note = self.take(Field::FlowNote);
                self.take(Field::FlowAmount);
                let client = self.client.clone();
                return Job::perform(
                    async move {
                        let (_, s) = net::flow_create_transaction(
                            client,
                            sess,
                            tx_type,
                            amount,
                            wid,
                            to_wallet_id,
                            cat_id,
                            date,
                            note,
                        )
                        .await?;
                        Ok(("Đã thêm giao dịch mới!".into(), s))
                    },
                    |r| Msg::M3(M3::FlowMutationDone(r)),
                );
            }
            M3::FlowDeleteTx(id, version) => {
                if self.demo || !self.pending.insert(Finance) {
                    return Job::none();
                }
                let Some(sess) = self.flow_session.clone() else {
                    self.pending.remove(&Finance);
                    return Job::none();
                };
                let client = self.client.clone();
                return Job::perform(
                    async move {
                        let s = net::flow_delete_transaction(client, sess, id, version).await?;
                        Ok(("Đã xóa giao dịch.".into(), s))
                    },
                    |r| Msg::M3(M3::FlowMutationDone(r)),
                );
            }
            M3::FlowCreateWallet => {
                if self.demo || !self.pending.insert(Finance) {
                    return Job::none();
                }
                let Some(sess) = self.flow_session.clone() else {
                    self.pending.remove(&Finance);
                    return Job::none();
                };
                let name = self.take(Field::FlowWalletName);
                if name.trim().is_empty() {
                    self.pending.remove(&Finance);
                    self.m3.flow_notice = "Nhập tên ví mới.".into();
                    return Job::none();
                }
                let init_bal = parse_vnd_input(self.value(Field::FlowWalletInit)).unwrap_or(0);
                self.take(Field::FlowWalletInit);
                let client = self.client.clone();
                let opened = today_iso_date();
                return Job::perform(
                    async move {
                        let (w, s) = net::flow_create_wallet(
                            client,
                            sess,
                            name,
                            "bank".into(),
                            init_bal,
                            opened,
                        )
                        .await?;
                        Ok((format!("Đã tạo ví \"{}\".", w.name), s))
                    },
                    |r| Msg::M3(M3::FlowMutationDone(r)),
                );
            }
            M3::FlowMutationDone(r) => {
                self.pending.remove(&Finance);
                match r {
                    Ok((msg, sess)) => {
                        self.flow_session = Some(sess);
                        self.m3.flow_notice = msg;
                        return self.m3(M3::FlowRefreshAll);
                    }
                    Err(e) => self.m3.flow_notice = e,
                }
            }

            // ================= AMC Pro Billing =================
            M3::BillingLoad => {
                if self.demo || self.token.is_empty() {
                    return Job::none();
                }
                self.m3.billing_notice = "Đang tải trạng thái gói AMC Pro…".into();
                return Job::perform(
                    net::billing_status(self.client.clone(), self.token.clone()),
                    |r| Msg::M3(M3::BillingLoaded(r)),
                );
            }
            M3::BillingLoaded(r) => match r {
                Ok(st) => {
                    let is_admin = st.is_admin;
                    let pc = st.payment_config.clone();
                    self.fields.insert(Field::BankBin, pc.bank_bin);
                    self.fields.insert(Field::BankShort, pc.bank_short_name);
                    self.fields.insert(Field::BankAccNum, pc.account_number);
                    self.fields.insert(Field::BankAccName, pc.account_name);
                    self.fields.insert(Field::BankSupport, pc.support_contact);
                    self.m3.billing_notice = format!(
                        "Gói hiện tại: {} ({})",
                        st.entitlement.display_label(),
                        st.entitlement.source
                    );
                    self.m3.billing = st;
                    if is_admin {
                        return self.m3(M3::BillingAdminLoadKeys);
                    }
                }
                Err(e) => self.m3.billing_notice = e,
            },
            M3::BillingSelectPlan(i) => self.m3.billing_plan_idx = i % PRO_PLANS.len(),
            M3::BillingRedeem => {
                if self.demo || self.token.is_empty() {
                    return Job::none();
                }
                let code = self.take(Field::ProLicenseKey);
                if code.trim().is_empty() {
                    self.m3.billing_notice =
                        "Nhập mã kích hoạt (vd: AMC-PRO-XXXX-XXXX-XXXX).".into();
                    return Job::none();
                }
                self.m3.billing_notice = "Đang kích hoạt mã AMC Pro…".into();
                return Job::perform(
                    net::billing_redeem(self.client.clone(), self.token.clone(), code),
                    |r| Msg::M3(M3::BillingRedeemed(r)),
                );
            }
            M3::BillingRedeemed(r) => match r {
                Ok(ent) => {
                    self.m3.billing_notice =
                        format!("Kích hoạt thành công! Gói: {}", ent.display_label());
                    self.m3.billing.entitlement = ent;
                }
                Err(e) => self.m3.billing_notice = e,
            },
            M3::BillingCopyVietQrPayload => {
                let plan = PRO_PLANS[self.m3.billing_plan_idx];
                let memo = self.current_vietqr_memo();
                let payload = build_vietqr_payload(
                    &self.m3.billing.payment_config.bank_bin,
                    &self.m3.billing.payment_config.account_number,
                    Some(plan.price_vnd),
                    &memo,
                );
                if payload.is_empty() {
                    self.m3.billing_notice = "Chưa cấu hình tài khoản ngân hàng VietQR.".into();
                } else {
                    self.m3.billing_notice = "Đã sao chép chuỗi EMVCo VietQR vào clipboard.".into();
                    return iced::clipboard::write(payload);
                }
            }
            M3::BillingOpenVietQrImage => {
                let plan = PRO_PLANS[self.m3.billing_plan_idx];
                let memo = self.current_vietqr_memo();
                if let Some(url) =
                    build_vietqr_image_url(&self.m3.billing.payment_config, plan.price_vnd, &memo)
                {
                    return self.m1(crate::milestone1::M1::OpenUrl(url));
                }
                self.m3.billing_notice = "Chưa cấu hình tài khoản ngân hàng VietQR.".into();
            }
            M3::BillingAdminLoadKeys => {
                if self.demo || self.token.is_empty() || !self.m3.billing.is_admin {
                    return Job::none();
                }
                return Job::perform(
                    net::billing_admin_list_keys(self.client.clone(), self.token.clone()),
                    |r| Msg::M3(M3::BillingAdminKeysLoaded(r)),
                );
            }
            M3::BillingAdminKeysLoaded(r) => match r {
                Ok(keys) => self.m3.billing_admin_keys = keys,
                Err(e) => self.m3.billing_notice = e,
            },
            M3::BillingAdminPlan(i) => self.m3.billing_admin_plan_idx = i % PRO_PLANS.len(),
            M3::BillingAdminCreateKey => {
                if self.demo || !self.m3.billing.is_admin {
                    return Job::none();
                }
                let plan_id = PRO_PLANS[self.m3.billing_admin_plan_idx].id.to_string();
                let note = self.take(Field::AdminKeyNote);
                return Job::perform(
                    net::billing_admin_create_key(
                        self.client.clone(),
                        self.token.clone(),
                        plan_id,
                        note,
                    ),
                    |r| Msg::M3(M3::BillingAdminKeyCreated(r)),
                );
            }
            M3::BillingAdminKeyCreated(r) => match r {
                Ok(key) => {
                    let full_code = key.code.clone().unwrap_or_else(|| key.code_prefix.clone());
                    self.m3.billing_last_created_key = full_code.clone();
                    self.m3.billing_notice = format!("Đã phát hành mã Pro: {full_code}");
                    self.m3.billing_admin_keys.insert(0, key);
                }
                Err(e) => self.m3.billing_notice = e,
            },
            M3::BillingAdminRevokeKey(id) => {
                if self.demo || !self.m3.billing.is_admin {
                    return Job::none();
                }
                let c = self.client.clone();
                let t = self.token.clone();
                return Job::perform(
                    async move {
                        net::billing_admin_revoke_key(c, t, id).await?;
                        Ok("Đã thu hồi mã kích hoạt.".into())
                    },
                    |r| Msg::M3(M3::BillingAdminOpDone(r)),
                );
            }
            M3::BillingAdminGrant => {
                if self.demo || !self.m3.billing.is_admin {
                    return Job::none();
                }
                let email = self.take(Field::AdminGrantEmail);
                let note = self.take(Field::AdminKeyNote);
                let plan_id = PRO_PLANS[self.m3.billing_admin_plan_idx].id.to_string();
                let c = self.client.clone();
                let t = self.token.clone();
                return Job::perform(
                    async move {
                        let ent =
                            net::billing_admin_grant(c, t, email.clone(), plan_id, note).await?;
                        Ok(format!("Đã cấp gói {} cho {email}.", ent.display_label()))
                    },
                    |r| Msg::M3(M3::BillingAdminOpDone(r)),
                );
            }
            M3::BillingAdminSavePayment => {
                if self.demo || !self.m3.billing.is_admin {
                    return Job::none();
                }
                let cfg = VietQrPaymentConfig {
                    bank_bin: self.value(Field::BankBin).trim().to_string(),
                    bank_short_name: self.value(Field::BankShort).trim().to_string(),
                    account_number: self.value(Field::BankAccNum).trim().to_string(),
                    account_name: self.value(Field::BankAccName).trim().to_string(),
                    support_contact: self.value(Field::BankSupport).trim().to_string(),
                };
                let c = self.client.clone();
                let t = self.token.clone();
                return Job::perform(
                    async move {
                        let _ = net::billing_admin_save_payment(c, t, cfg).await?;
                        Ok("Đã lưu cấu hình thanh toán VietQR.".into())
                    },
                    |r| Msg::M3(M3::BillingAdminOpDone(r)),
                );
            }
            M3::BillingAdminOpDone(r) => match r {
                Ok(msg) => {
                    self.m3.billing_notice = msg;
                    return self.m3(M3::BillingLoad);
                }
                Err(e) => self.m3.billing_notice = e,
            },

            // ================= Feature Analytics =================
            M3::AnalyticsLoad => {
                if self.demo || self.token.is_empty() {
                    return Job::none();
                }
                let days = ANALYTICS_DAYS[self.m3.analytics_days_idx];
                let platform = {
                    let p = ANALYTICS_PLATFORMS[self.m3.analytics_platform_idx].1;
                    (!p.is_empty()).then(|| p.to_string())
                };
                let selected_team = if self.m3.analytics_team_idx > 0 {
                    self.m3
                        .analytics_access
                        .teams
                        .get(self.m3.analytics_team_idx - 1)
                        .map(|t| t.id.clone())
                } else {
                    None
                };
                let c = self.client.clone();
                let t = self.token.clone();
                self.m3.analytics_notice = format!("Đang tải thống kê tính năng ({days} ngày)…");
                return Job::perform(
                    async move {
                        let access = net::analytics_access(c.clone(), t.clone()).await?;
                        let team_arg = if selected_team.is_some() {
                            selected_team
                        } else if !access.global {
                            access.teams.first().map(|x| x.id.clone())
                        } else {
                            None
                        };
                        let report =
                            net::analytics_features(c, t, days, team_arg, platform).await?;
                        Ok((access, report))
                    },
                    |r| Msg::M3(M3::AnalyticsLoaded(r)),
                );
            }
            M3::AnalyticsLoaded(r) => match r {
                Ok((access, rep)) => {
                    self.m3.analytics_access = access;
                    self.m3.analytics_notice = format!(
                        "{} ngày · {} người dùng hoạt động · {} tính năng theo dõi.",
                        rep.days,
                        rep.active_users,
                        rep.features.len()
                    );
                    self.m3.analytics_report = Some(rep);
                }
                Err(e) => self.m3.analytics_notice = e,
            },
            M3::AnalyticsDays(i) => {
                self.m3.analytics_days_idx = i % ANALYTICS_DAYS.len();
                return self.m3(M3::AnalyticsLoad);
            }
            M3::AnalyticsPlatform(i) => {
                self.m3.analytics_platform_idx = i % ANALYTICS_PLATFORMS.len();
                return self.m3(M3::AnalyticsLoad);
            }
            M3::AnalyticsTeam(i) => {
                let count = self.m3.analytics_access.teams.len()
                    + usize::from(self.m3.analytics_access.global);
                if count > 0 {
                    self.m3.analytics_team_idx = i % (self.m3.analytics_access.teams.len() + 1);
                }
                return self.m3(M3::AnalyticsLoad);
            }
        }
        Job::none()
    }

    pub fn current_vietqr_memo(&self) -> String {
        let plan = PRO_PLANS[self.m3.billing_plan_idx];
        let suffix = plan
            .id
            .strip_prefix("pro_")
            .unwrap_or(plan.id)
            .to_uppercase();
        let base = if self.m3.billing.transfer_code.trim().is_empty() {
            "AMCPRO"
        } else {
            self.m3.billing.transfer_code.trim()
        };
        format!("{base} {suffix}")
    }

    fn run_mail_action(&mut self, action: mail_cleaner::MailCleanupAction) -> Job {
        if self.demo || !self.pending.insert(Page::Mail) {
            return Job::none();
        }
        let host = self.value(Field::Host).trim().to_string();
        let user = self.value(Field::MailUser).trim().to_string();
        let password = Zeroizing::new(self.value(Field::MailPassword).to_string());
        let folder = self
            .m3
            .mail_info
            .as_ref()
            .map(|i| i.folder.clone())
            .unwrap_or_else(|| "INBOX".into());
        let uids: Vec<u32> = self
            .m3
            .mail_info
            .as_ref()
            .map(|i| {
                i.items
                    .iter()
                    .filter(|m| m.selected)
                    .map(|m| m.uid)
                    .collect()
            })
            .unwrap_or_default();
        self.m3.mail_notice = "Đang thực thi lệnh dọn hộp thư qua IMAP TLS…".into();
        background(
            move || {
                mail_cleaner::execute_mail_cleanup(host, 993, user, password, folder, uids, action)
            },
            |r| Msg::M3(M3::MailActionDone(r)),
        )
    }

    /// Unused helper kept strictly for date math clarity if needed by FlowFin.
    #[allow(dead_code)]
    fn _unused_duration_marker() -> Duration {
        Duration::days(1)
    }
}
