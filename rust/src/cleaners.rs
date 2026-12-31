//! Disk Cleaner (guarded real deletion) and Mobile Cleaner (ADB backend).
//!
//! Safety guarantees matching Flutter `disk_cleaner_executor.dart` & `android_adb_backend.dart`:
//! - Disk Cleaner checks `is_disk_delete_allowed` before touching any path, never follows
//!   symlinks/junctions, and uses tolerant entry-by-entry removal when a file is locked.
//! - Mobile Cleaner checks `is_android_path_allowed` & `is_valid_android_package_name` before
//!   issuing any remote `rm` or `pm` command over ADB.

use crate::Result;
use amc_core::tools_core::{
    ANDROID_STORAGE_ROOT, AdbDevice, AndroidAppEntry, AndroidFileEntry, AndroidStorageUsage,
    DiskCleanItem, format_bytes, is_android_path_allowed, is_disk_delete_allowed,
    is_valid_android_package_name, is_valid_host_port, parse_adb_devices, parse_df_kilobytes,
    parse_dumpsys_diskstats, parse_pm_packages_with_paths, quote_posix_arg,
};
use std::{
    fs, io,
    path::{Path, PathBuf},
    process::Stdio,
    time::Duration,
};

// ============================================================================
// 1. Disk Cleaner Scanner & Guarded Executor
// ============================================================================

pub fn current_home_dir() -> PathBuf {
    dirs::home_dir().unwrap_or_else(|| PathBuf::from("."))
}

fn regular_meta(path: &Path) -> io::Result<Option<fs::Metadata>> {
    let meta = path.symlink_metadata()?;
    if meta.is_symlink() {
        return Ok(None);
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        if meta.file_attributes() & 0x400 != 0 {
            return Ok(None);
        }
    }
    Ok(Some(meta))
}

fn measure_path_bytes(root: &Path) -> u64 {
    let mut total = 0u64;
    let mut stack = vec![root.to_path_buf()];
    let mut visited = 0usize;
    while let Some(p) = stack.pop() {
        visited += 1;
        if visited > 150_000 {
            break;
        }
        match regular_meta(&p) {
            Ok(Some(m)) if m.is_dir() => {
                if let Ok(rd) = fs::read_dir(&p) {
                    for entry in rd.flatten() {
                        stack.push(entry.path());
                    }
                }
            }
            Ok(Some(m)) => total = total.saturating_add(m.len()),
            _ => {}
        }
    }
    total
}

/// Scans standard developer & OS cache locations + optional custom folder / project build outputs.
pub fn scan_cleanable_targets(custom_root: Option<PathBuf>) -> Result<Vec<DiskCleanItem>> {
    let home = current_home_dir();
    let mut items = Vec::new();
    let mut seq = 0usize;

    let mut push_target =
        |name: &str, category: &str, path: PathBuf, contents_only: bool, safe_default: bool| {
            if !path.exists() {
                return;
            }
            let bytes = measure_path_bytes(&path);
            if bytes < 1024 * 1024 {
                return; // Skip tiny < 1 MB caches
            }
            seq += 1;
            items.push(DiskCleanItem {
                id: format!("disk-{seq}"),
                name: name.to_string(),
                category: category.to_string(),
                path: path.display().to_string(),
                bytes,
                contents_only,
                safe_default,
                selected: safe_default,
            });
        };

    // OS & Dev Cache presets (strictly inside user Home)
    #[cfg(windows)]
    {
        if let Some(local) = dirs::data_local_dir() {
            push_target(
                "Windows Temp (User)",
                "Hệ thống",
                local.join("Temp"),
                true,
                true,
            );
            push_target(
                "Windows CrashDumps",
                "Hệ thống",
                local.join("CrashDumps"),
                true,
                true,
            );
            push_target(
                "Direct3D Shader Cache",
                "Hệ thống",
                local.join("D3DSCache"),
                true,
                true,
            );
            push_target(
                "NVIDIA DXCache",
                "Hệ thống",
                local.join("NVIDIA/DXCache"),
                true,
                true,
            );
            push_target(
                "Pub / Dart Cache (hosted)",
                "Dart & Flutter",
                local.join("Pub/Cache/hosted"),
                false,
                false,
            );
            push_target(
                "npm-cache",
                "Dev Cache",
                local.join("npm-cache"),
                true,
                true,
            );
            push_target(
                "pip Cache",
                "Dev Cache",
                local.join("pip/Cache"),
                true,
                true,
            );
            push_target(
                "NuGet v3 Cache",
                "Dev Cache",
                local.join("NuGet/v3-cache"),
                true,
                true,
            );
        }
        push_target(
            "Gradle Caches",
            "Android",
            home.join(".gradle/caches"),
            false,
            true,
        );
        push_target(
            "Gradle Daemon Logs",
            "Android",
            home.join(".gradle/daemon"),
            false,
            true,
        );
        push_target(
            "Android Build Cache",
            "Android",
            home.join(".android/build-cache"),
            false,
            true,
        );
        push_target(
            "Cargo Registry Cache",
            "Rust",
            home.join(".cargo/registry/cache"),
            true,
            true,
        );
    }
    #[cfg(not(windows))]
    {
        push_target(
            "Xcode DerivedData",
            "Xcode / macOS",
            home.join("Library/Developer/Xcode/DerivedData"),
            true,
            true,
        );
        push_target(
            "CoreSimulator Caches",
            "Xcode / macOS",
            home.join("Library/Developer/CoreSimulator/Caches"),
            true,
            true,
        );
        push_target(
            "CocoaPods Cache",
            "Xcode / macOS",
            home.join("Library/Caches/CocoaPods"),
            true,
            true,
        );
        push_target(
            "Gradle Caches",
            "Android",
            home.join(".gradle/caches"),
            false,
            true,
        );
        push_target(
            "Pub Cache (hosted)",
            "Dart & Flutter",
            home.join(".pub-cache/hosted"),
            false,
            false,
        );
        push_target(
            "Cargo Registry Cache",
            "Rust",
            home.join(".cargo/registry/cache"),
            true,
            true,
        );
    }

    // Project build artifacts inside custom_root (if provided)
    if let Some(root) = custom_root.filter(|p| p.is_dir()) {
        scan_project_build_dirs(&root, 0, 3, &mut items, &mut seq);
    }

    items.sort_by_key(|a| std::cmp::Reverse(a.bytes));
    Ok(items)
}

fn scan_project_build_dirs(
    dir: &Path,
    depth: usize,
    max_depth: usize,
    items: &mut Vec<DiskCleanItem>,
    seq: &mut usize,
) {
    if depth > max_depth {
        return;
    }
    let project_name = dir
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| dir.display().to_string());

    let mut add_if_present = |sub: &str, label: &str, safe: bool| {
        let target = dir.join(sub);
        if target.is_dir() && regular_meta(&target).ok().flatten().is_some() {
            let bytes = measure_path_bytes(&target);
            if bytes >= 1024 * 1024 {
                *seq += 1;
                items.push(DiskCleanItem {
                    id: format!("proj-{seq}"),
                    name: format!("{project_name} / {label}"),
                    category: "Build dự án".into(),
                    path: target.display().to_string(),
                    bytes,
                    contents_only: false,
                    safe_default: safe,
                    selected: safe,
                });
            }
        }
    };

    if dir.join("pubspec.yaml").is_file() {
        add_if_present("build", "build (Flutter)", true);
        add_if_present(".dart_tool", ".dart_tool", true);
    }
    if dir.join("Cargo.toml").is_file() {
        add_if_present("target", "target (Rust)", true);
    }
    if dir.join("package.json").is_file() {
        add_if_present(".next", ".next", true);
        add_if_present(".turbo", ".turbo", true);
        add_if_present("node_modules", "node_modules", false);
    }

    if depth < max_depth
        && let Ok(rd) = fs::read_dir(dir)
    {
        for entry in rd.flatten().take(40) {
            let p = entry.path();
            let name = entry.file_name().to_string_lossy().to_lowercase();
            if name.starts_with('.')
                || matches!(
                    name.as_str(),
                    "node_modules" | "target" | "build" | "windows" | "program files"
                )
            {
                continue;
            }
            if regular_meta(&p).ok().flatten().is_some_and(|m| m.is_dir()) {
                scan_project_build_dirs(&p, depth + 1, max_depth, items, seq);
            }
        }
    }
}

fn delete_tree_tolerant(path: &Path) -> usize {
    let Ok(meta) = path.symlink_metadata() else {
        return 0;
    };
    if meta.is_symlink() || !meta.is_dir() {
        return usize::from(fs::remove_file(path).is_err());
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        if meta.file_attributes() & 0x400 != 0 {
            return usize::from(fs::remove_dir(path).is_err());
        }
    }
    if fs::remove_dir_all(path).is_ok() {
        return 0;
    }
    let Ok(rd) = fs::read_dir(path) else {
        return 1;
    };
    let mut failures = 0usize;
    for entry in rd.flatten() {
        failures += delete_tree_tolerant(&entry.path());
    }
    if fs::remove_dir(path).is_err() && failures == 0 {
        failures = 1;
    }
    failures
}

/// Safely removes selected cleanable items after checking `is_disk_delete_allowed` on every target.
pub fn execute_disk_clean(items: Vec<DiskCleanItem>, allowed_roots: Vec<String>) -> Result<String> {
    let home = current_home_dir().display().to_string();
    let is_win = cfg!(windows);
    let mut freed = 0u64;
    let mut cleaned = 0usize;
    let mut locked_failures = 0usize;
    let mut skipped_guard = 0usize;

    for item in items.into_iter().filter(|i| i.selected) {
        let target = PathBuf::from(&item.path);
        if item.contents_only {
            // Protected parent itself (e.g. AppData/Local/Temp): remove each child after checking guard
            if let Ok(rd) = fs::read_dir(&target) {
                let before = measure_path_bytes(&target);
                for entry in rd.flatten() {
                    let child = entry.path();
                    let child_str = child.display().to_string();
                    if !is_disk_delete_allowed(&child_str, &home, &allowed_roots, is_win) {
                        skipped_guard += 1;
                        continue;
                    }
                    locked_failures += delete_tree_tolerant(&child);
                }
                let after = measure_path_bytes(&target);
                freed = freed.saturating_add(before.saturating_sub(after));
                cleaned += 1;
            }
        } else {
            if !is_disk_delete_allowed(&item.path, &home, &allowed_roots, is_win) {
                skipped_guard += 1;
                continue;
            }
            let before = measure_path_bytes(&target);
            locked_failures += delete_tree_tolerant(&target);
            let after = measure_path_bytes(&target);
            freed = freed.saturating_add(before.saturating_sub(after));
            cleaned += 1;
        }
    }

    Ok(format!(
        "Đã dọn {cleaned} mục · Giải phóng ước tính {} · Bỏ qua (đang bận/khóa): {locked_failures} · Guard chặn: {skipped_guard}.",
        format_bytes(freed)
    ))
}

/// Empties OS Recycle Bin / Trash when user explicitly confirms.
pub async fn empty_recycle_bin() -> Result<String> {
    #[cfg(windows)]
    {
        let mut cmd = tokio::process::Command::new("powershell.exe");
        cmd.args([
            "-NoProfile",
            "-NonInteractive",
            "-Command",
            "Clear-RecycleBin -Force -ErrorAction SilentlyContinue",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .creation_flags(0x08000000);
        let out = cmd
            .output()
            .await
            .map_err(|e| format!("Clear-RecycleBin · {e}"))?;
        if out.status.success() {
            Ok("Đã dọn sạch Thùng rác Windows.".into())
        } else {
            Err(String::from_utf8_lossy(&out.stderr).trim().to_string())
        }
    }
    #[cfg(not(windows))]
    {
        let trash = current_home_dir().join(".Trash");
        let home = current_home_dir().display().to_string();
        let mut fails = 0usize;
        if let Ok(rd) = fs::read_dir(&trash) {
            for e in rd.flatten() {
                let p = e.path();
                if is_disk_delete_allowed(&p.display().to_string(), &home, &[], false) {
                    fails += delete_tree_tolerant(&p);
                }
            }
        }
        Ok(format!("Đã dọn Thùng rác (mục không xóa được: {fails})."))
    }
}

// ============================================================================
// 2. Mobile Cleaner (ADB) Backend
// ============================================================================

pub fn find_adb_binary() -> Option<PathBuf> {
    let exe = if cfg!(windows) { "adb.exe" } else { "adb" };
    for env_key in ["ANDROID_HOME", "ANDROID_SDK_ROOT"] {
        if let Ok(root) = std::env::var(env_key) {
            let cand = PathBuf::from(root.trim()).join("platform-tools").join(exe);
            if cand.is_file() {
                return Some(cand);
            }
        }
    }
    let mut candidates = Vec::new();
    if let Some(local) = dirs::data_local_dir() {
        candidates.push(local.join("Android/Sdk/platform-tools").join(exe));
    }
    if let Some(home) = dirs::home_dir() {
        candidates.push(home.join("Library/Android/sdk/platform-tools").join(exe));
        candidates.push(home.join("Android/Sdk/platform-tools").join(exe));
    }
    #[cfg(windows)]
    candidates.push(PathBuf::from(r"C:\Android\platform-tools\adb.exe"));
    #[cfg(not(windows))]
    {
        candidates.push(PathBuf::from("/opt/homebrew/bin/adb"));
        candidates.push(PathBuf::from("/usr/local/bin/adb"));
    }
    if let Some(found) = candidates.into_iter().find(|p| p.is_file()) {
        return Some(found);
    }
    // Fallback to PATH
    Some(PathBuf::from(exe))
}

async fn run_adb(args: &[&str], timeout_secs: u64) -> Result<String> {
    let adb = find_adb_binary().ok_or("Không tìm thấy adb.")?;
    let mut cmd = tokio::process::Command::new(&adb);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);
    #[cfg(windows)]
    cmd.creation_flags(0x08000000);
    let out = tokio::time::timeout(Duration::from_secs(timeout_secs), cmd.output())
        .await
        .map_err(|_| "Quá thời gian chờ ADB".to_string())?
        .map_err(|e| format!("Không chạy được adb ({}) · {e}", adb.display()))?;
    let stdout = String::from_utf8_lossy(&out.stdout).into_owned();
    let stderr = String::from_utf8_lossy(&out.stderr).into_owned();
    if out.status.success() {
        Ok(stdout)
    } else {
        Err(format!("{stdout}\n{stderr}").trim().to_string())
    }
}

pub async fn adb_list_devices() -> Result<Vec<AdbDevice>> {
    let out = run_adb(&["devices", "-l"], 15).await?;
    Ok(parse_adb_devices(&out))
}

pub async fn adb_connect_wifi(host_port: String) -> Result<String> {
    if !is_valid_host_port(&host_port) {
        return Err("Địa chỉ không hợp lệ (cần dạng IP:PORT, vd 192.168.1.50:5555).".into());
    }
    run_adb(&["connect", host_port.trim()], 15).await
}

#[derive(Debug, Clone, Default)]
pub struct AdbDeviceSnapshot {
    pub serial: String,
    pub storage: AndroidStorageUsage,
    pub apps: Vec<AndroidAppEntry>,
    pub large_files: Vec<AndroidFileEntry>,
}

pub async fn adb_inspect_device(serial: String, min_file_mb: u64) -> Result<AdbDeviceSnapshot> {
    let df_out = run_adb(
        &[
            "-s",
            &serial,
            "shell",
            "df -k /storage/emulated/0 /data 2>/dev/null || df -k /data",
        ],
        20,
    )
    .await
    .unwrap_or_default();
    let storage = parse_df_kilobytes(&df_out);

    let pm_out = run_adb(&["-s", &serial, "shell", "pm list packages -3 -f"], 25)
        .await
        .unwrap_or_default();
    let pkgs = parse_pm_packages_with_paths(&pm_out);

    let diskstats_out = run_adb(&["-s", &serial, "shell", "dumpsys diskstats"], 25)
        .await
        .unwrap_or_default();
    let stats = parse_dumpsys_diskstats(&diskstats_out);

    let mut apps: Vec<AndroidAppEntry> = pkgs
        .into_iter()
        .map(|(pkg, apk)| {
            let st = stats.get(&pkg).cloned().unwrap_or_default();
            AndroidAppEntry {
                package_name: pkg,
                apk_path: apk,
                total_bytes: st.total_bytes(),
                cache_bytes: st.cache_bytes,
            }
        })
        .collect();
    apps.sort_by(|a, b| {
        b.total_bytes
            .cmp(&a.total_bytes)
            .then(a.package_name.cmp(&b.package_name))
    });

    // Scan large files under /storage/emulated/0
    let min_bytes = min_file_mb.saturating_mul(1024 * 1024);
    let find_cmd = format!(
        "find {ANDROID_STORAGE_ROOT} -maxdepth 6 -type f -exec stat -c '%s\t%n' {{}} + 2>/dev/null"
    );
    let files_out = run_adb(&["-s", &serial, "shell", &find_cmd], 40)
        .await
        .unwrap_or_default();
    let mut large_files = Vec::new();
    for line in files_out.lines() {
        if let Some((sz_s, p)) = line.split_once('\t')
            && let Ok(bytes) = sz_s.trim().parse::<u64>()
            && bytes >= min_bytes
            && is_android_path_allowed(p.trim())
        {
            large_files.push(AndroidFileEntry {
                path: p.trim().to_string(),
                bytes,
                selected: false,
            });
        }
    }
    large_files.sort_by_key(|a| std::cmp::Reverse(a.bytes));
    large_files.truncate(120);

    Ok(AdbDeviceSnapshot {
        serial,
        storage,
        apps,
        large_files,
    })
}

pub async fn adb_trim_caches(serial: String) -> Result<String> {
    let before = parse_df_kilobytes(
        &run_adb(&["-s", &serial, "shell", "df -k /data"], 15)
            .await
            .unwrap_or_default(),
    );
    let _ = run_adb(
        &[
            "-s",
            &serial,
            "shell",
            "pm trim-caches 999999999999 2>/dev/null || pm trim-caches 100G",
        ],
        30,
    )
    .await?;
    let after = parse_df_kilobytes(
        &run_adb(&["-s", &serial, "shell", "df -k /data"], 15)
            .await
            .unwrap_or_default(),
    );
    let freed = after.free_bytes.saturating_sub(before.free_bytes);
    Ok(format!(
        "Đã dọn cache ứng dụng Android (giữ nguyên đăng nhập) · Giải phóng ~{}.",
        format_bytes(freed)
    ))
}

pub async fn adb_uninstall_app(serial: String, package_name: String) -> Result<String> {
    if !is_valid_android_package_name(&package_name) {
        return Err("Tên package Android không hợp lệ.".into());
    }
    let out = run_adb(&["-s", &serial, "uninstall", &package_name], 30).await?;
    Ok(format!("Đã gỡ cài đặt {package_name}: {}", out.trim()))
}

pub async fn adb_delete_files(serial: String, paths: Vec<String>) -> Result<String> {
    let mut allowed = Vec::new();
    let mut blocked = 0usize;
    for p in paths {
        if is_android_path_allowed(&p) {
            allowed.push(p);
        } else {
            blocked += 1;
        }
    }
    if allowed.is_empty() {
        return Err("Không có tệp hợp lệ để xóa (bị chặn bởi Android Path Guard).".into());
    }
    let mut deleted = 0usize;
    for chunk in allowed.chunks(25) {
        let mut quoted = Vec::with_capacity(chunk.len());
        for p in chunk {
            quoted.push(quote_posix_arg(p)?);
        }
        let cmd = format!("rm -f -- {}", quoted.join(" "));
        if run_adb(&["-s", &serial, "shell", &cmd], 30).await.is_ok() {
            deleted += chunk.len();
        }
    }
    Ok(format!(
        "Đã xóa {deleted} tệp trên thiết bị Android (Guard chặn: {blocked})."
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn guarded_disk_cleaner_only_deletes_inside_allowed_root() {
        let base = std::env::temp_dir().join(format!("amc_clean_{}", uuid::Uuid::new_v4()));
        let child = base.join("build_cache");
        fs::create_dir_all(&child).unwrap();
        fs::write(child.join("a.bin"), vec![1u8; 4096]).unwrap();

        let items = vec![
            DiskCleanItem {
                id: "1".into(),
                name: "Allowed".into(),
                category: "Test".into(),
                path: child.display().to_string(),
                bytes: 4096,
                contents_only: false,
                safe_default: true,
                selected: true,
            },
            DiskCleanItem {
                id: "2".into(),
                name: "Blocked root".into(),
                category: "Test".into(),
                path: base.display().to_string(),
                bytes: 4096,
                contents_only: false,
                safe_default: false,
                selected: true,
            },
        ];
        let msg = execute_disk_clean(items, vec![base.display().to_string()]).unwrap();
        assert!(!child.exists());
        assert!(base.exists()); // Root itself was protected!
        assert!(msg.contains("Guard chặn: 1"));
        let _ = fs::remove_dir_all(&base);
    }
}
