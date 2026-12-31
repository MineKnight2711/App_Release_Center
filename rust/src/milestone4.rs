//! Milestone 4 workflows (9 Themes, EN/VI l10n, Auto-start, App Guard, Telegram, AMC Remote):
//! - Live switching across all 9 Flutter themes (`Console`, `Cyber`, `Default`, `Clay Light/Dark`,
//!   `Glass Light/Dark`, `Pro Basic Light/Dark`) + live Glassmorphism sliders
//! - Live Vietnamese / English switching persisted in `ui_settings`
//! - OS Auto-start toggle (Windows HKCU Run / macOS LaunchAgent / Linux autostart)
//! - App Guard (`AmcAppGuard` Windows service probe + isolated Argon2id config/rules/lockout)
//! - Telegram Bot release alerts & AMC Remote (`amc-relay`) heartbeat, pairing, devices, commands

use crate::{App, Field, Job, Msg, Result, background, l10n::Lang, net, os_bridge, secret_store};
use serde_json::json;
use std::collections::BTreeMap;
use uuid::Uuid;
use zeroize::Zeroize;

pub struct Milestone4State {
    // Theme & Localization
    pub theme_id: usize, // 0..=8
    pub lang: Lang,

    // OS Startup & Security Services Probe
    pub autostart_enabled: bool,
    pub autostart_notice: String,
    pub os_probe: os_bridge::AppGuardOsProbe,

    // App Guard isolated state
    pub guard_cfg: os_bridge::RustAppGuardConfig,
    pub guard_unlocked: bool,
    pub guard_notice: String,

    // Telegram Bot
    pub telegram_auto_send: bool,
    pub telegram_notice: String,

    // AMC Remote (`amc-relay`)
    pub relay_desktop_id: String,
    pub relay_polling: bool,
    pub relay_scope_power: bool,
    pub relay_scope_unlock: bool,
    pub relay_devices: Vec<net::RelayDevice>,
    pub relay_pairing: Option<net::RelayPairing>,
    pub relay_commands: Vec<net::RelayCommand>,
    pub relay_notice: String,
}

impl Default for Milestone4State {
    fn default() -> Self {
        let host_id = std::env::var("COMPUTERNAME")
            .or_else(|_| std::env::var("HOSTNAME"))
            .unwrap_or_else(|_| "amc-rust-desktop".into())
            .to_lowercase();
        Self {
            theme_id: 0,
            lang: Lang::Vi,
            autostart_enabled: false,
            autostart_notice: String::new(),
            os_probe: os_bridge::AppGuardOsProbe::default(),
            guard_cfg: os_bridge::RustAppGuardConfig::default(),
            guard_unlocked: true,
            guard_notice: String::new(),
            telegram_auto_send: false,
            telegram_notice: String::new(),
            relay_desktop_id: format!("rust-{host_id}"),
            relay_polling: false,
            relay_scope_power: true,
            relay_scope_unlock: false,
            relay_devices: Vec::new(),
            relay_pairing: None,
            relay_commands: Vec::new(),
            relay_notice: String::new(),
        }
    }
}

#[derive(Clone)]
pub enum M4 {
    // Theme & Language
    SetTheme(usize),
    SetLang(Lang),

    // OS Auto-start & Service Probe
    StartupBootLoaded {
        autostart: bool,
        probe: os_bridge::AppGuardOsProbe,
        guard_cfg: os_bridge::RustAppGuardConfig,
    },
    ToggleAutostart,
    AutostartResult(Result<bool>),
    RefreshOsProbe,
    OsProbeLoaded(os_bridge::AppGuardOsProbe),

    // App Guard
    GuardSetPassword,
    GuardUnlock,
    GuardLockNow,
    GuardToggleEnabled,
    GuardToggleRelockScreen,
    GuardPickApp,
    GuardAddAppFromPath(Option<std::path::PathBuf>),
    GuardAddManualApp,
    GuardToggleApp(String),
    GuardRemoveApp(String),
    GuardSaved(Result<String>),

    // Telegram
    TelegramToggleAuto,
    TelegramSaveConfig,
    TelegramSendTest,
    TelegramSendReleaseNote,
    TelegramDone(Result<String>),

    // AMC Remote (`amc-relay`)
    RelaySaveConfig,
    RelayTogglePolling,
    RelayTogglePowerScope,
    RelayToggleUnlockScope,
    RelayHeartbeat,
    RelayHeartbeatDone(Result<String>),
    RelayCreatePairing,
    RelayPairingCreated(Result<net::RelayPairing>),
    RelayRefreshDevices,
    RelayDevicesLoaded(Result<Vec<net::RelayDevice>>),
    RelayDeleteDevice(String),
    RelaySendTestPush,
    RelayPollCommands,
    RelayCommandsLoaded(Result<Vec<net::RelayCommand>>),
    RelayLockWorkstationNow,
    RelayNotice(Result<String>),
}

impl App {
    pub fn hydrate_m4_secrets(&mut self, map: &BTreeMap<String, String>) {
        if let Some(raw) = map.get(secret_store::KEY_TELEGRAM_CONFIG)
            && let Ok(v) = serde_json::from_str::<serde_json::Value>(raw)
        {
            if let Some(tok) = v["botToken"].as_str() {
                self.fields.insert(Field::TelegramBotToken, tok.to_string());
            }
            if let Some(cid) = v["chatId"].as_str() {
                self.fields.insert(Field::TelegramChatId, cid.to_string());
            }
            self.m4.telegram_auto_send = v["autoSend"].as_bool().unwrap_or(false);
        }
        if let Some(raw) = map.get(secret_store::KEY_RELAY_CONFIG)
            && let Ok(v) = serde_json::from_str::<serde_json::Value>(raw)
        {
            if let Some(url) = v["url"].as_str()
                && !url.is_empty()
            {
                self.fields.insert(Field::RelayUrl, url.to_string());
            }
            if let Some(tok) = v["token"].as_str() {
                self.fields.insert(Field::RelayToken, tok.to_string());
            }
            if let Some(did) = v["desktopId"].as_str()
                && !did.is_empty()
            {
                self.m4.relay_desktop_id = did.to_string();
            }
        }
    }

    pub fn boot_os_integrations(&self) -> Job {
        if self.demo {
            return Job::none();
        }
        iced::Task::perform(
            async {
                tokio::task::spawn_blocking(|| {
                    let autostart = os_bridge::is_autostart_enabled();
                    let probe = os_bridge::probe_os_security_services();
                    let guard_cfg = os_bridge::load_app_guard_config().unwrap_or_default();
                    (autostart, probe, guard_cfg)
                })
                .await
                .unwrap_or_default()
            },
            |(autostart, probe, guard_cfg)| {
                Msg::M4(M4::StartupBootLoaded {
                    autostart,
                    probe,
                    guard_cfg,
                })
            },
        )
    }

    pub fn m4(&mut self, msg: M4) -> Job {
        match msg {
            // --- Theme & Language ---
            M4::SetTheme(id) => {
                self.m4.theme_id = id % crate::theme::THEME_COUNT;
                self.glass_light = crate::theme::palette_for(self.m4.theme_id, self.glass).is_light;
                self.pb_overflow_menu = false;
                self.pb_project_menu = false;
                self.pb_options_drawer = false;
            }
            M4::SetLang(lang) => {
                self.m4.lang = lang;
            }

            // --- OS Auto-start & Probe ---
            M4::StartupBootLoaded {
                autostart,
                probe,
                guard_cfg,
            } => {
                self.m4.autostart_enabled = autostart;
                self.m4.os_probe = probe;
                self.m4.guard_unlocked = !(guard_cfg.enabled && guard_cfg.credential.is_some());
                self.m4.guard_cfg = guard_cfg;
            }
            M4::ToggleAutostart => {
                if self.demo {
                    return Job::none();
                }
                let next = !self.m4.autostart_enabled;
                return background(
                    move || os_bridge::set_autostart_enabled(next),
                    |r| Msg::M4(M4::AutostartResult(r)),
                );
            }
            M4::AutostartResult(r) => match r {
                Ok(on) => {
                    self.m4.autostart_enabled = on;
                    self.m4.autostart_notice = if on {
                        "Đã bật tự khởi động cùng hệ điều hành.".into()
                    } else {
                        "Đã tắt tự khởi động cùng hệ điều hành.".into()
                    };
                }
                Err(e) => self.m4.autostart_notice = format!("Lỗi cấu hình tự khởi động · {e}"),
            },
            M4::RefreshOsProbe => {
                if self.demo {
                    return Job::none();
                }
                return iced::Task::perform(
                    async {
                        tokio::task::spawn_blocking(os_bridge::probe_os_security_services)
                            .await
                            .unwrap_or_default()
                    },
                    |p| Msg::M4(M4::OsProbeLoaded(p)),
                );
            }
            M4::OsProbeLoaded(probe) => {
                self.m4.os_probe = probe;
            }

            // --- App Guard ---
            M4::GuardSetPassword => {
                if self.demo {
                    return Job::none();
                }
                let pw = self.take(Field::GuardNewPassword);
                let res = os_bridge::hash_guard_password(&pw);
                let mut pw_z = pw;
                pw_z.zeroize();
                match res {
                    Ok(cred) => {
                        self.m4.guard_cfg.credential = Some(cred);
                        self.m4.guard_cfg.failures = 0;
                        self.m4.guard_cfg.locked_until_unix = 0;
                        self.m4.guard_unlocked = true;
                        return self.save_guard_cfg("Đã đặt mật khẩu Khoá ứng dụng (Argon2id).");
                    }
                    Err(e) => self.m4.guard_notice = e,
                }
            }
            M4::GuardUnlock => {
                let now = time::OffsetDateTime::now_utc().unix_timestamp();
                if self.m4.guard_cfg.locked_until_unix > now {
                    let rem = self.m4.guard_cfg.locked_until_unix - now;
                    self.m4.guard_notice =
                        format!("Nhập sai quá nhiều lần. Thử lại sau {rem} giây.");
                    return Job::none();
                }
                let mut pw = self.take(Field::GuardPassword);
                let ok = self
                    .m4
                    .guard_cfg
                    .credential
                    .as_ref()
                    .is_some_and(|c| os_bridge::verify_guard_password(c, &pw));
                pw.zeroize();
                if ok {
                    self.m4.guard_cfg.failures = 0;
                    self.m4.guard_cfg.locked_until_unix = 0;
                    self.m4.guard_unlocked = true;
                    return self.save_guard_cfg("Đã mở khoá Khoá ứng dụng.");
                } else {
                    self.m4.guard_cfg.failures = self.m4.guard_cfg.failures.saturating_add(1);
                    let lock_s = os_bridge::guard_lockout_seconds(self.m4.guard_cfg.failures);
                    if lock_s > 0 {
                        self.m4.guard_cfg.locked_until_unix = now + lock_s;
                    }
                    let msg = if lock_s > 0 {
                        format!("Sai mật khẩu. Tạm khoá {lock_s} giây.")
                    } else {
                        format!(
                            "Sai mật khẩu. Còn {} lần trước khi tạm khoá.",
                            5u32.saturating_sub(self.m4.guard_cfg.failures)
                        )
                    };
                    return self.save_guard_cfg(&msg);
                }
            }
            M4::GuardLockNow => {
                if self.m4.guard_cfg.credential.is_some() {
                    self.m4.guard_unlocked = false;
                    self.m4.guard_notice = "Đã khoá trang Khoá ứng dụng.".into();
                }
            }
            M4::GuardToggleEnabled => {
                if self.m4.guard_cfg.credential.is_none() {
                    self.m4.guard_notice =
                        "Hãy đặt mật khẩu Argon2id trước khi bật Khoá ứng dụng.".into();
                    return Job::none();
                }
                self.m4.guard_cfg.enabled = !self.m4.guard_cfg.enabled;
                let msg = if self.m4.guard_cfg.enabled {
                    "Đã bật Khoá ứng dụng."
                } else {
                    "Đã tắt Khoá ứng dụng."
                };
                return self.save_guard_cfg(msg);
            }
            M4::GuardToggleRelockScreen => {
                self.m4.guard_cfg.relock_on_screen_lock = !self.m4.guard_cfg.relock_on_screen_lock;
                return self
                    .save_guard_cfg("Đã cập nhật chính sách tự khoá lại khi khoá màn hình.");
            }
            M4::GuardPickApp => {
                if self.demo {
                    return Job::none();
                }
                return Job::perform(
                    async {
                        rfd::AsyncFileDialog::new()
                            .set_title("Chọn ứng dụng cần bảo vệ (.exe / .app)")
                            .pick_file()
                            .await
                            .map(|f| f.path().to_owned())
                    },
                    |p| Msg::M4(M4::GuardAddAppFromPath(p)),
                );
            }
            M4::GuardAddAppFromPath(Some(path)) => {
                let exe = path
                    .file_name()
                    .map(|s| s.to_string_lossy().to_lowercase())
                    .unwrap_or_default();
                let name = path
                    .file_stem()
                    .map(|s| s.to_string_lossy().into_owned())
                    .unwrap_or_else(|| exe.clone());
                if !exe.is_empty()
                    && !self
                        .m4
                        .guard_cfg
                        .apps
                        .iter()
                        .any(|a| a.exe_name.eq_ignore_ascii_case(&exe))
                {
                    self.m4.guard_cfg.apps.push(os_bridge::GuardedAppRule {
                        id: Uuid::new_v4().to_string(),
                        name: name.clone(),
                        exe_name: exe,
                        path: path.display().to_string(),
                        enabled: true,
                    });
                    return self.save_guard_cfg(&format!("Đã thêm `{name}` vào danh sách bảo vệ."));
                }
            }
            M4::GuardAddAppFromPath(None) => {}
            M4::GuardAddManualApp => {
                let raw = self.take(Field::GuardAppName);
                let exe = raw.trim().to_lowercase();
                if exe.is_empty() {
                    return Job::none();
                }
                if !self
                    .m4
                    .guard_cfg
                    .apps
                    .iter()
                    .any(|a| a.exe_name.eq_ignore_ascii_case(&exe))
                {
                    let name = exe.trim_end_matches(".exe").to_string();
                    self.m4.guard_cfg.apps.push(os_bridge::GuardedAppRule {
                        id: Uuid::new_v4().to_string(),
                        name,
                        exe_name: exe.clone(),
                        path: String::new(),
                        enabled: true,
                    });
                    return self.save_guard_cfg(&format!("Đã thêm `{exe}` vào danh sách bảo vệ."));
                }
            }
            M4::GuardToggleApp(id) => {
                if let Some(a) = self.m4.guard_cfg.apps.iter_mut().find(|x| x.id == id) {
                    a.enabled = !a.enabled;
                }
                return self.save_guard_cfg("Đã cập nhật trạng thái ứng dụng.");
            }
            M4::GuardRemoveApp(id) => {
                self.m4.guard_cfg.apps.retain(|x| x.id != id);
                return self.save_guard_cfg("Đã gỡ ứng dụng khỏi danh sách bảo vệ.");
            }
            M4::GuardSaved(r) => {
                self.m4.guard_notice = match r {
                    Ok(m) | Err(m) => m,
                };
            }

            // --- Telegram ---
            M4::TelegramToggleAuto => {
                self.m4.telegram_auto_send = !self.m4.telegram_auto_send;
                return self.m4(M4::TelegramSaveConfig);
            }
            M4::TelegramSaveConfig => {
                let val = json!({
                    "botToken": self.value(Field::TelegramBotToken).trim(),
                    "chatId": self.value(Field::TelegramChatId).trim(),
                    "autoSend": self.m4.telegram_auto_send
                })
                .to_string();
                self.m4.telegram_notice =
                    "Đã lưu cấu hình Telegram vào OS Credential Store.".into();
                return self.persist_os_secret(secret_store::KEY_TELEGRAM_CONFIG, Some(val));
            }
            M4::TelegramSendTest => {
                if self.demo {
                    return Job::none();
                }
                let tok = self.value(Field::TelegramBotToken).to_string();
                let cid = self.value(Field::TelegramChatId).to_string();
                let text = "AMC Rust · Kiểm thử kết nối Telegram Bot thành công!".to_string();
                self.m4.telegram_notice = "Đang gửi tin nhắn thử tới Telegram…".into();
                return Job::perform(
                    net::telegram_send_message(self.client.clone(), tok, cid, text),
                    |r| Msg::M4(M4::TelegramDone(r)),
                );
            }
            M4::TelegramSendReleaseNote => {
                if self.demo {
                    return Job::none();
                }
                let tok = self.value(Field::TelegramBotToken).to_string();
                let cid = self.value(Field::TelegramChatId).to_string();
                let proj = self
                    .project
                    .as_ref()
                    .map(|p| {
                        format!(
                            "{} (v{})",
                            p.path.file_name().unwrap_or_default().to_string_lossy(),
                            p.version
                        )
                    })
                    .unwrap_or_else(|| "AMC Project".into());
                let note = self.value(Field::ReleaseNote).trim();
                let body = if note.is_empty() {
                    format!("🚀 Release cập nhật: {proj}")
                } else {
                    format!("🚀 Release {proj}\n\n{note}")
                };
                self.m4.telegram_notice = "Đang gửi Release Note qua Telegram…".into();
                return Job::perform(
                    net::telegram_send_message(self.client.clone(), tok, cid, body),
                    |r| Msg::M4(M4::TelegramDone(r)),
                );
            }
            M4::TelegramDone(r) => {
                self.m4.telegram_notice = match r {
                    Ok(m) | Err(m) => m,
                };
            }

            // --- AMC Remote (`amc-relay`) ---
            M4::RelaySaveConfig => {
                let url = {
                    let u = self.value(Field::RelayUrl).trim();
                    if u.is_empty() {
                        net::DEFAULT_RELAY_URL.to_string()
                    } else {
                        u.to_string()
                    }
                };
                self.fields.insert(Field::RelayUrl, url.clone());
                let tok = self.value(Field::RelayToken).trim().to_string();
                let val = json!({
                    "url": url,
                    "token": tok,
                    "desktopId": self.m4.relay_desktop_id
                })
                .to_string();
                self.m4.relay_notice = "Đã lưu cấu hình AMC Relay vào OS Credential Store.".into();
                return self.persist_os_secret(secret_store::KEY_RELAY_CONFIG, Some(val));
            }
            M4::RelayTogglePolling => {
                self.m4.relay_polling = !self.m4.relay_polling;
                if self.m4.relay_polling {
                    return Job::batch([
                        self.m4(M4::RelayHeartbeat),
                        self.m4(M4::RelayPollCommands),
                    ]);
                }
            }
            M4::RelayTogglePowerScope => self.m4.relay_scope_power = !self.m4.relay_scope_power,
            M4::RelayToggleUnlockScope => self.m4.relay_scope_unlock = !self.m4.relay_scope_unlock,
            M4::RelayHeartbeat => {
                if self.demo {
                    return Job::none();
                }
                let base = self.relay_base_url();
                let tok = self.value(Field::RelayToken).to_string();
                let did = self.m4.relay_desktop_id.clone();
                let dname = std::env::var("COMPUTERNAME")
                    .or_else(|_| std::env::var("HOSTNAME"))
                    .unwrap_or_else(|_| "AMC Rust Desktop".into());
                let proj = self
                    .project
                    .as_ref()
                    .and_then(|p| p.path.file_name())
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or_default();
                let enabled = self.m4.relay_polling;
                return Job::perform(
                    net::relay_heartbeat(self.client.clone(), base, tok, did, dname, enabled, proj),
                    |r| Msg::M4(M4::RelayHeartbeatDone(r)),
                );
            }
            M4::RelayHeartbeatDone(r) => {
                self.m4.relay_notice = match r {
                    Ok(m) | Err(m) => m,
                };
            }
            M4::RelayCreatePairing => {
                if self.demo {
                    return Job::none();
                }
                let base = self.relay_base_url();
                let tok = self.value(Field::RelayToken).to_string();
                let did = self.m4.relay_desktop_id.clone();
                let mut scopes = vec!["run".to_string(), "window".to_string()];
                if self.m4.relay_scope_power {
                    scopes.push("power".into());
                }
                if self.m4.relay_scope_unlock {
                    scopes.push("unlock".into());
                }
                self.m4.relay_notice = "Đang tạo mã ghép đôi Management Remote (10 phút)…".into();
                return Job::perform(
                    net::relay_create_pairing(self.client.clone(), base, tok, did, scopes),
                    |r| Msg::M4(M4::RelayPairingCreated(r)),
                );
            }
            M4::RelayPairingCreated(r) => match r {
                Ok(p) => {
                    self.m4.relay_notice = format!(
                        "Mã ghép đôi: {} (hết hạn {}).",
                        p.pairing_code, p.expires_at
                    );
                    self.m4.relay_pairing = Some(p);
                }
                Err(e) => self.m4.relay_notice = e,
            },
            M4::RelayRefreshDevices => {
                if self.demo {
                    return Job::none();
                }
                let base = self.relay_base_url();
                let tok = self.value(Field::RelayToken).to_string();
                return Job::perform(
                    net::relay_list_devices(self.client.clone(), base, tok),
                    |r| Msg::M4(M4::RelayDevicesLoaded(r)),
                );
            }
            M4::RelayDevicesLoaded(r) => match r {
                Ok(devs) => {
                    self.m4.relay_notice = format!("Có {} điện thoại đang liên kết.", devs.len());
                    self.m4.relay_devices = devs;
                }
                Err(e) => self.m4.relay_notice = e,
            },
            M4::RelayDeleteDevice(id) => {
                if self.demo {
                    return Job::none();
                }
                let base = self.relay_base_url();
                let tok = self.value(Field::RelayToken).to_string();
                let c = self.client.clone();
                return Job::perform(
                    async move {
                        net::relay_delete_device(c, base, tok, id).await?;
                        Ok("Đã gỡ thiết bị liên kết.".into())
                    },
                    |r| Msg::M4(M4::RelayNotice(r)),
                );
            }
            M4::RelaySendTestPush => {
                if self.demo {
                    return Job::none();
                }
                let base = self.relay_base_url();
                let tok = self.value(Field::RelayToken).to_string();
                return Job::perform(net::relay_test_push(self.client.clone(), base, tok), |r| {
                    Msg::M4(M4::RelayNotice(r))
                });
            }
            M4::RelayPollCommands => {
                if self.demo {
                    return Job::none();
                }
                let base = self.relay_base_url();
                let tok = self.value(Field::RelayToken).to_string();
                let did = self.m4.relay_desktop_id.clone();
                return Job::perform(
                    net::relay_poll_commands(self.client.clone(), base, tok, did),
                    |r| Msg::M4(M4::RelayCommandsLoaded(r)),
                );
            }
            M4::RelayCommandsLoaded(r) => match r {
                Ok(cmds) => {
                    if !cmds.is_empty() {
                        self.m4.relay_notice =
                            format!("Có {} lệnh từ xa đang chờ xử lý.", cmds.len());
                    }
                    self.m4.relay_commands = cmds;
                }
                Err(e) => self.m4.relay_notice = e,
            },
            M4::RelayLockWorkstationNow => {
                if self.demo {
                    return Job::none();
                }
                return background(os_bridge::lock_workstation, |r| Msg::M4(M4::RelayNotice(r)));
            }
            M4::RelayNotice(r) => match r {
                Ok(m) => {
                    self.m4.relay_notice = m;
                    return self.m4(M4::RelayRefreshDevices);
                }
                Err(e) => self.m4.relay_notice = e,
            },
        }
        Job::none()
    }

    fn relay_base_url(&self) -> String {
        let u = self.value(Field::RelayUrl).trim();
        if u.is_empty() {
            net::DEFAULT_RELAY_URL.to_string()
        } else {
            u.to_string()
        }
    }

    fn save_guard_cfg(&self, ok_msg: &str) -> Job {
        if self.demo {
            return Job::none();
        }
        let cfg = self.m4.guard_cfg.clone();
        let msg = ok_msg.to_string();
        background(
            move || {
                os_bridge::save_app_guard_config(&cfg)?;
                Ok(msg)
            },
            |r| Msg::M4(M4::GuardSaved(r)),
        )
    }
}
