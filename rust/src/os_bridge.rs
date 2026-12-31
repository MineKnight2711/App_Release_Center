//! OS integrations for Milestone 4:
//! - Auto-start with Windows (HKCU Run Registry), macOS (LaunchAgent plist), Linux (.desktop)
//! - App Guard status probe (`AmcAppGuard` Windows service) + isolated Rust App Guard config
//!   with Argon2id password hashing & progressive lockout (matching `app_guard_password.dart`)
//! - Windows Remote Unlock Credential Provider diagnostics (read-only) & safe Lock Screen command

use crate::Result;
use argon2::{Algorithm, Argon2, Params, Version};
use base64::{Engine, engine::general_purpose::STANDARD};
use ring::rand::{SecureRandom, SystemRandom};
use serde_json::{Value, json};
use std::{fs, path::PathBuf, process::Stdio};

// ============================================================================
// 1. Launch at Startup (Windows Registry / macOS LaunchAgent / Linux XDG)
// ============================================================================

#[cfg(windows)]
const WIN_RUN_KEY: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
#[cfg(windows)]
const WIN_RUN_VALUE: &str = "AppManagementCenterRust";

pub fn is_autostart_enabled() -> bool {
    #[cfg(windows)]
    {
        let mut cmd = std::process::Command::new("reg.exe");
        cmd.args(["query", WIN_RUN_KEY, "/v", WIN_RUN_VALUE])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x08000000);
        cmd.output().is_ok_and(|o| o.status.success())
    }
    #[cfg(target_os = "macos")]
    {
        dirs::home_dir()
            .map(|h| h.join("Library/LaunchAgents/vn.tommyhuyn.amc.rust.plist"))
            .is_some_and(|p| p.is_file())
    }
    #[cfg(all(not(windows), not(target_os = "macos")))]
    {
        dirs::config_dir()
            .map(|c| c.join("autostart/amc-rust.desktop"))
            .is_some_and(|p| p.is_file())
    }
}

pub fn set_autostart_enabled(enable: bool) -> Result<bool> {
    let exe = std::env::current_exe().map_err(|e| format!("Không xác định được exe · {e}"))?;
    let exe_str = exe.display().to_string();

    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let mut cmd = std::process::Command::new("reg.exe");
        if enable {
            cmd.args([
                "add",
                WIN_RUN_KEY,
                "/v",
                WIN_RUN_VALUE,
                "/t",
                "REG_SZ",
                "/d",
                &format!("\"{exe_str}\""),
                "/f",
            ]);
        } else {
            cmd.args(["delete", WIN_RUN_KEY, "/v", WIN_RUN_VALUE, "/f"]);
        }
        cmd.stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .creation_flags(0x08000000);
        let out = cmd.output().map_err(|e| format!("reg.exe · {e}"))?;
        if !out.status.success() && enable {
            return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
        }
        Ok(enable)
    }

    #[cfg(target_os = "macos")]
    {
        let plist = dirs::home_dir()
            .ok_or("Không tìm thấy thư mục Home")?
            .join("Library/LaunchAgents/vn.tommyhuyn.amc.rust.plist");
        if enable {
            if let Some(parent) = plist.parent() {
                fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
            let xml = format!(
                r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>vn.tommyhuyn.amc.rust</string>
  <key>ProgramArguments</key><array><string>{exe_str}</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
"#
            );
            fs::write(&plist, xml).map_err(|e| e.to_string())?;
        } else if plist.is_file() {
            let _ = fs::remove_file(&plist);
        }
        Ok(enable)
    }

    #[cfg(all(not(windows), not(target_os = "macos")))]
    {
        let file = dirs::config_dir()
            .ok_or("Không tìm thấy thư mục config")?
            .join("autostart/amc-rust.desktop");
        if enable {
            if let Some(parent) = file.parent() {
                fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
            let content = format!(
                "[Desktop Entry]\nType=Application\nName=AMC Rust\nExec=\"{exe_str}\"\nX-GNOME-Autostart-enabled=true\n"
            );
            fs::write(&file, content).map_err(|e| e.to_string())?;
        } else if file.is_file() {
            let _ = fs::remove_file(&file);
        }
        Ok(enable)
    }
}

// ============================================================================
// 2. App Guard Service Probe + Isolated Rust Config + Argon2id Lockout
// ============================================================================

#[derive(Debug, Clone, Default)]
pub struct AppGuardOsProbe {
    pub service_installed: bool,
    pub service_running: bool,
    pub service_detail: String,
    pub remote_unlock_installed: bool,
    pub remote_unlock_detail: String,
}

pub fn probe_os_security_services() -> AppGuardOsProbe {
    let mut probe = AppGuardOsProbe::default();

    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let mut cmd = std::process::Command::new("sc.exe");
        cmd.args(["query", "AmcAppGuard"])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .creation_flags(0x08000000);
        if let Ok(out) = cmd.output() {
            let stdout = String::from_utf8_lossy(&out.stdout);
            if out.status.success() {
                probe.service_installed = true;
                probe.service_running = stdout.contains("RUNNING");
                probe.service_detail = if probe.service_running {
                    "AmcAppGuard SYSTEM service: ĐANG CHẠY".into()
                } else {
                    "AmcAppGuard SYSTEM service: Đã cài (đang dừng)".into()
                };
            } else {
                probe.service_detail =
                    "AmcAppGuard SYSTEM service chưa cài (dùng chế độ App Guard cục bộ).".into();
            }
        }
        let program_data =
            std::env::var("ProgramData").unwrap_or_else(|_| r"C:\ProgramData".into());
        let pub_key = PathBuf::from(program_data)
            .join("AppManagementCenter")
            .join("RemoteUnlock")
            .join("public-key.json");
        if pub_key.is_file() {
            probe.remote_unlock_installed = true;
            probe.remote_unlock_detail = format!(
                "Remote Unlock Credential Provider đã cài ({}).",
                pub_key.display()
            );
        } else {
            probe.remote_unlock_detail =
                "Windows Remote Unlock Credential Provider chưa cài trên máy này.".into();
        }
    }

    #[cfg(target_os = "macos")]
    {
        probe.service_detail = "macOS dùng chế độ App Guard watchdog người dùng.".into();
        probe.remote_unlock_detail =
            "Remote Unlock Credential Provider chỉ dành cho Windows.".into();
    }

    #[cfg(all(not(windows), not(target_os = "macos")))]
    {
        probe.service_detail = "Linux dùng chế độ App Guard cục bộ.".into();
        probe.remote_unlock_detail =
            "Remote Unlock Credential Provider chỉ dành cho Windows.".into();
    }

    probe
}

/// Safe lock screen action callable from AMC Remote control lane (`power: lock`).
pub fn lock_workstation() -> Result<String> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let mut cmd = std::process::Command::new("rundll32.exe");
        cmd.args(["user32.dll,LockWorkStation"])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .creation_flags(0x08000000);
        cmd.spawn().map_err(|e| format!("LockWorkStation · {e}"))?;
        Ok("Đã khoá màn hình Windows.".into())
    }
    #[cfg(target_os = "macos")]
    {
        std::process::Command::new("pmset")
            .args(["displaysleepnow"])
            .spawn()
            .map_err(|e| format!("pmset · {e}"))?;
        Ok("Đã khoá màn hình macOS.".into())
    }
    #[cfg(all(not(windows), not(target_os = "macos")))]
    {
        Err("Khoá màn hình tự động chưa hỗ trợ trên bản Linux này.".into())
    }
}

#[derive(Debug, Clone)]
pub struct GuardedAppRule {
    pub id: String,
    pub name: String,
    pub exe_name: String,
    pub path: String,
    pub enabled: bool,
}

#[derive(Debug, Clone)]
pub struct AppGuardPasswordHash {
    pub salt_b64: String,
    pub hash_b64: String,
    pub memory_kib: u32,
    pub iterations: u32,
    pub parallelism: u32,
}

#[derive(Debug, Clone, Default)]
pub struct RustAppGuardConfig {
    pub enabled: bool,
    pub relock_on_screen_lock: bool,
    pub max_unlock_minutes: u32,
    pub credential: Option<AppGuardPasswordHash>,
    pub failures: u32,
    pub locked_until_unix: i64,
    pub apps: Vec<GuardedAppRule>,
}

fn guard_config_path() -> Result<PathBuf> {
    Ok(crate::store::data_dir()?.join("app_guard.json"))
}

pub fn load_app_guard_config() -> Result<RustAppGuardConfig> {
    let p = guard_config_path()?;
    if !p.is_file() {
        return Ok(RustAppGuardConfig::default());
    }
    let raw = fs::read_to_string(&p).map_err(|e| e.to_string())?;
    let v: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
    let credential = v["credential"].as_object().and_then(|c| {
        Some(AppGuardPasswordHash {
            salt_b64: c.get("saltB64")?.as_str()?.to_string(),
            hash_b64: c.get("hashB64")?.as_str()?.to_string(),
            memory_kib: c.get("memoryKib")?.as_u64()? as u32,
            iterations: c.get("iterations")?.as_u64()? as u32,
            parallelism: c.get("parallelism")?.as_u64()? as u32,
        })
    });
    let apps = v["apps"]
        .as_array()
        .map(|arr| {
            arr.iter()
                .filter_map(|a| {
                    let id = a["id"].as_str()?.to_string();
                    Some(GuardedAppRule {
                        id,
                        name: a["name"].as_str().unwrap_or_default().to_string(),
                        exe_name: a["exeName"].as_str().unwrap_or_default().to_string(),
                        path: a["path"].as_str().unwrap_or_default().to_string(),
                        enabled: a["enabled"].as_bool().unwrap_or(true),
                    })
                })
                .collect()
        })
        .unwrap_or_default();
    Ok(RustAppGuardConfig {
        enabled: v["enabled"].as_bool().unwrap_or(false),
        relock_on_screen_lock: v["relockOnScreenLock"].as_bool().unwrap_or(false),
        max_unlock_minutes: v["maxUnlockMinutes"].as_u64().unwrap_or(0) as u32,
        credential,
        failures: v["failures"].as_u64().unwrap_or(0) as u32,
        locked_until_unix: v["lockedUntilUnix"].as_i64().unwrap_or(0),
        apps,
    })
}

pub fn save_app_guard_config(cfg: &RustAppGuardConfig) -> Result<()> {
    let p = guard_config_path()?;
    if let Some(parent) = p.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let cred_val = cfg.credential.as_ref().map(|c| {
        json!({
            "saltB64": c.salt_b64,
            "hashB64": c.hash_b64,
            "memoryKib": c.memory_kib,
            "iterations": c.iterations,
            "parallelism": c.parallelism
        })
    });
    let apps_val: Vec<Value> = cfg
        .apps
        .iter()
        .map(|a| {
            json!({
                "id": a.id,
                "name": a.name,
                "exeName": a.exe_name,
                "path": a.path,
                "enabled": a.enabled
            })
        })
        .collect();
    let payload = json!({
        "enabled": cfg.enabled,
        "relockOnScreenLock": cfg.relock_on_screen_lock,
        "maxUnlockMinutes": cfg.max_unlock_minutes,
        "credential": cred_val,
        "failures": cfg.failures,
        "lockedUntilUnix": cfg.locked_until_unix,
        "apps": apps_val
    });
    let raw = serde_json::to_string_pretty(&payload).map_err(|e| e.to_string())?;
    fs::write(&p, raw).map_err(|e| e.to_string())
}

/// Progressive lockout matching `appGuardLockout` in Flutter (`app_guard_password.dart`):
/// 5 free attempts, then 30s doubling up to 15 minutes (900s).
pub fn guard_lockout_seconds(failures: u32) -> i64 {
    if failures < 5 {
        return 0;
    }
    let shift = (failures - 5).min(5);
    (30i64 << shift).min(900)
}

pub fn hash_guard_password(password: &str) -> Result<AppGuardPasswordHash> {
    if password.chars().count() < 4 {
        return Err("Mật khẩu Khoá ứng dụng cần ít nhất 4 ký tự.".into());
    }
    let mut salt = [0u8; 16];
    SystemRandom::new()
        .fill(&mut salt)
        .map_err(|_| "Lỗi nguồn ngẫu nhiên")?;
    let (mem, iters, par) = (19456u32, 2u32, 1u32);
    let params = Params::new(mem, iters, par, Some(32)).map_err(|e| e.to_string())?;
    let argon = Argon2::new(Algorithm::Argon2id, Version::V0x13, params);
    let mut hash = [0u8; 32];
    argon
        .hash_password_into(password.as_bytes(), &salt, &mut hash)
        .map_err(|e| e.to_string())?;
    Ok(AppGuardPasswordHash {
        salt_b64: STANDARD.encode(salt),
        hash_b64: STANDARD.encode(hash),
        memory_kib: mem,
        iterations: iters,
        parallelism: par,
    })
}

pub fn verify_guard_password(cred: &AppGuardPasswordHash, password: &str) -> bool {
    let Ok(salt) = STANDARD.decode(&cred.salt_b64) else {
        return false;
    };
    let Ok(expected) = STANDARD.decode(&cred.hash_b64) else {
        return false;
    };
    let Ok(params) = Params::new(
        cred.memory_kib,
        cred.iterations,
        cred.parallelism,
        Some(expected.len()),
    ) else {
        return false;
    };
    let argon = Argon2::new(Algorithm::Argon2id, Version::V0x13, params);
    let mut actual = vec![0u8; expected.len()];
    if argon
        .hash_password_into(password.as_bytes(), &salt, &mut actual)
        .is_err()
    {
        return false;
    }
    if actual.len() != expected.len() {
        return false;
    }
    let mut diff = 0u8;
    for (a, b) in actual.iter().zip(expected.iter()) {
        diff |= a ^ b;
    }
    diff == 0
}

// ============================================================================
// Windows Native System Tray (`Shell_NotifyIconW` pure Win32 FFI, 0 crates)
// ============================================================================

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TrayEvent {
    Restore,
    ToggleReminders,
    Quit,
}

pub struct TrayHandle {
    #[cfg(windows)]
    hwnd: isize,
}

impl Drop for TrayHandle {
    fn drop(&mut self) {
        #[cfg(windows)]
        if self.hwnd != 0 {
            win_tray::shutdown(self.hwnd);
        }
    }
}

/// Spawns the OS system tray icon on Windows (dedicated message thread so it
/// never blocks Iced's winit loop). Returns `(TrayHandle, Receiver<TrayEvent>)`.
pub fn start_system_tray() -> Option<(TrayHandle, tokio::sync::mpsc::UnboundedReceiver<TrayEvent>)>
{
    #[cfg(windows)]
    {
        win_tray::spawn()
    }
    #[cfg(not(windows))]
    {
        None
    }
}

#[cfg(windows)]
mod win_tray {
    use super::{TrayEvent, TrayHandle};
    use std::sync::{OnceLock, mpsc as std_mpsc};
    use tokio::sync::mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel};

    const WM_DESTROY: u32 = 0x0002;
    const WM_CLOSE: u32 = 0x0010;
    const WM_COMMAND: u32 = 0x0111;
    const WM_USER_TRAY: u32 = 0x0400 + 42;
    const WM_LBUTTONUP: isize = 0x0202;
    const WM_LBUTTONDBLCLK: isize = 0x0203;
    const WM_RBUTTONUP: isize = 0x0205;

    const NIM_ADD: u32 = 0x0000_0000;
    const NIM_DELETE: u32 = 0x0000_0002;
    const NIF_MESSAGE: u32 = 0x0000_0001;
    const NIF_ICON: u32 = 0x0000_0002;
    const NIF_TIP: u32 = 0x0000_0004;

    const MF_STRING: u32 = 0x0000_0000;
    const MF_SEPARATOR: u32 = 0x0000_0800;
    const TPM_BOTTOMALIGN: u32 = 0x0020;
    const TPM_LEFTALIGN: u32 = 0x0000;

    const CMD_RESTORE: usize = 1001;
    const CMD_TOGGLE_REM: usize = 1002;
    const CMD_QUIT: usize = 1003;

    #[repr(C)]
    struct Point {
        x: i32,
        y: i32,
    }

    #[repr(C)]
    struct Msg {
        hwnd: isize,
        message: u32,
        w_param: usize,
        l_param: isize,
        time: u32,
        pt: Point,
        l_private: u32,
    }

    #[repr(C)]
    struct WndClassW {
        style: u32,
        lpfn_wnd_proc: unsafe extern "system" fn(isize, u32, usize, isize) -> isize,
        cb_cls_extra: i32,
        cb_wnd_extra: i32,
        h_instance: isize,
        h_icon: isize,
        h_cursor: isize,
        hbr_background: isize,
        lpsz_menu_name: *const u16,
        lpsz_class_name: *const u16,
    }

    // Win32 NOTIFYICONDATAW_V1 (universal Windows 2000..11 ABI)
    #[repr(C)]
    struct NotifyIconDataW {
        cb_size: u32,
        hwnd: isize,
        u_id: u32,
        u_flags: u32,
        u_callback_message: u32,
        h_icon: isize,
        sz_tip: [u16; 64],
    }

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GetModuleHandleW(lp_module_name: *const u16) -> isize;
    }

    #[link(name = "user32")]
    unsafe extern "system" {
        fn RegisterClassW(lp_wnd_class: *const WndClassW) -> u16;
        fn CreateWindowExW(
            dw_ex_style: u32,
            lp_class_name: *const u16,
            lp_window_name: *const u16,
            dw_style: u32,
            x: i32,
            y: i32,
            n_width: i32,
            n_height: i32,
            hwnd_parent: isize,
            h_menu: isize,
            h_instance: isize,
            lp_param: *mut std::ffi::c_void,
        ) -> isize;
        fn DefWindowProcW(hwnd: isize, msg: u32, w_param: usize, l_param: isize) -> isize;
        fn GetMessageW(lp_msg: *mut Msg, hwnd: isize, w_min: u32, w_max: u32) -> i32;
        fn TranslateMessage(lp_msg: *const Msg) -> i32;
        fn DispatchMessageW(lp_msg: *const Msg) -> isize;
        fn PostMessageW(hwnd: isize, msg: u32, w_param: usize, l_param: isize) -> i32;
        fn DestroyWindow(hwnd: isize) -> i32;
        fn PostQuitMessage(n_exit_code: i32);
        fn LoadIconW(h_instance: isize, lp_icon_name: *const u16) -> isize;
        fn CreatePopupMenu() -> isize;
        fn AppendMenuW(
            h_menu: isize,
            u_flags: u32,
            u_id_new_item: usize,
            lp_new_item: *const u16,
        ) -> i32;
        fn TrackPopupMenu(
            h_menu: isize,
            u_flags: u32,
            x: i32,
            y: i32,
            n_reserved: i32,
            hwnd: isize,
            prc_rect: *const std::ffi::c_void,
        ) -> i32;
        fn DestroyMenu(h_menu: isize) -> i32;
        fn GetCursorPos(lp_point: *mut Point) -> i32;
        fn SetForegroundWindow(hwnd: isize) -> i32;
    }

    #[link(name = "shell32")]
    unsafe extern "system" {
        fn Shell_NotifyIconW(dw_message: u32, lp_data: *const NotifyIconDataW) -> i32;
    }

    static TRAY_TX: OnceLock<UnboundedSender<TrayEvent>> = OnceLock::new();

    fn wide_null(s: &str) -> Vec<u16> {
        s.encode_utf16().chain(std::iter::once(0)).collect()
    }

    fn make_nid(hwnd: isize, h_icon: isize) -> NotifyIconDataW {
        let mut tip = [0u16; 64];
        for (slot, unit) in tip.iter_mut().zip("App Management Center".encode_utf16()) {
            *slot = unit;
        }
        NotifyIconDataW {
            cb_size: std::mem::size_of::<NotifyIconDataW>() as u32,
            hwnd,
            u_id: 1,
            u_flags: NIF_MESSAGE | NIF_ICON | NIF_TIP,
            u_callback_message: WM_USER_TRAY,
            h_icon,
            sz_tip: tip,
        }
    }

    unsafe extern "system" fn wnd_proc(
        hwnd: isize,
        msg: u32,
        w_param: usize,
        l_param: isize,
    ) -> isize {
        match msg {
            WM_USER_TRAY => {
                if l_param == WM_LBUTTONUP || l_param == WM_LBUTTONDBLCLK {
                    if let Some(tx) = TRAY_TX.get() {
                        let _ = tx.send(TrayEvent::Restore);
                    }
                } else if l_param == WM_RBUTTONUP {
                    unsafe {
                        let menu = CreatePopupMenu();
                        if menu != 0 {
                            let s1 = wide_null("Mở App Management Center");
                            let s2 = wide_null("Tạm dừng / Tiếp tục nhắc hẹn");
                            let s3 = wide_null("Thoát hoàn toàn");
                            AppendMenuW(menu, MF_STRING, CMD_RESTORE, s1.as_ptr());
                            AppendMenuW(menu, MF_STRING, CMD_TOGGLE_REM, s2.as_ptr());
                            AppendMenuW(menu, MF_SEPARATOR, 0, std::ptr::null());
                            AppendMenuW(menu, MF_STRING, CMD_QUIT, s3.as_ptr());
                            let mut pt = Point { x: 0, y: 0 };
                            GetCursorPos(&mut pt);
                            SetForegroundWindow(hwnd);
                            TrackPopupMenu(
                                menu,
                                TPM_BOTTOMALIGN | TPM_LEFTALIGN,
                                pt.x,
                                pt.y,
                                0,
                                hwnd,
                                std::ptr::null(),
                            );
                            DestroyMenu(menu);
                        }
                    }
                }
                0
            }
            WM_COMMAND => {
                let id = w_param & 0xFFFF;
                if let Some(tx) = TRAY_TX.get() {
                    match id {
                        CMD_RESTORE => {
                            let _ = tx.send(TrayEvent::Restore);
                        }
                        CMD_TOGGLE_REM => {
                            let _ = tx.send(TrayEvent::ToggleReminders);
                        }
                        CMD_QUIT => {
                            let _ = tx.send(TrayEvent::Quit);
                        }
                        _ => {}
                    }
                }
                0
            }
            WM_CLOSE => {
                unsafe {
                    let nid = make_nid(hwnd, 0);
                    Shell_NotifyIconW(NIM_DELETE, &nid);
                    DestroyWindow(hwnd);
                }
                0
            }
            WM_DESTROY => {
                unsafe { PostQuitMessage(0) };
                0
            }
            _ => unsafe { DefWindowProcW(hwnd, msg, w_param, l_param) },
        }
    }

    pub fn spawn() -> Option<(TrayHandle, UnboundedReceiver<TrayEvent>)> {
        let (tx, rx) = unbounded_channel();
        let _ = TRAY_TX.set(tx);
        let (ready_tx, ready_rx) = std_mpsc::sync_channel::<isize>(1);

        std::thread::Builder::new()
            .name("amc-win-tray".into())
            .spawn(move || unsafe {
                let h_inst = GetModuleHandleW(std::ptr::null());
                let class_name = wide_null("AmcRustTrayWindowClass");
                let wc = WndClassW {
                    style: 0,
                    lpfn_wnd_proc: wnd_proc,
                    cb_cls_extra: 0,
                    cb_wnd_extra: 0,
                    h_instance: h_inst,
                    h_icon: 0,
                    h_cursor: 0,
                    hbr_background: 0,
                    lpsz_menu_name: std::ptr::null(),
                    lpsz_class_name: class_name.as_ptr(),
                };
                RegisterClassW(&wc);
                let hwnd = CreateWindowExW(
                    0,
                    class_name.as_ptr(),
                    class_name.as_ptr(),
                    0,
                    0,
                    0,
                    0,
                    0,
                    0,
                    0,
                    h_inst,
                    std::ptr::null_mut(),
                );
                if hwnd == 0 {
                    let _ = ready_tx.send(0);
                    return;
                }
                let mut h_icon = LoadIconW(h_inst, std::ptr::without_provenance::<u16>(1));
                if h_icon == 0 {
                    h_icon = LoadIconW(0, std::ptr::without_provenance::<u16>(32512));
                }
                let nid = make_nid(hwnd, h_icon);
                let added = Shell_NotifyIconW(NIM_ADD, &nid) != 0;
                let _ = ready_tx.send(if added { hwnd } else { 0 });
                if !added {
                    DestroyWindow(hwnd);
                    return;
                }
                let mut msg = std::mem::zeroed::<Msg>();
                while GetMessageW(&mut msg, 0, 0, 0) > 0 {
                    TranslateMessage(&msg);
                    DispatchMessageW(&msg);
                }
            })
            .ok()?;

        let hwnd = ready_rx.recv().ok()?;
        if hwnd == 0 {
            return None;
        }
        Some((TrayHandle { hwnd }, rx))
    }

    pub fn shutdown(hwnd: isize) {
        unsafe {
            PostMessageW(hwnd, WM_CLOSE, 0, 0);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn guard_password_argon2id_and_lockout_schedule() {
        let cred = hash_guard_password("123456").unwrap();
        assert!(verify_guard_password(&cred, "123456"));
        assert!(!verify_guard_password(&cred, "wrong"));
        assert!(hash_guard_password("123").is_err());

        assert_eq!(guard_lockout_seconds(0), 0);
        assert_eq!(guard_lockout_seconds(4), 0);
        assert_eq!(guard_lockout_seconds(5), 30);
        assert_eq!(guard_lockout_seconds(6), 60);
        assert_eq!(guard_lockout_seconds(7), 120);
        assert_eq!(guard_lockout_seconds(10), 900);
    }
}
