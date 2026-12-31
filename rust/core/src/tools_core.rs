//! Pure domain logic and parsers for Milestone 3 tools:
//! - Disk Cleaner safety guard & byte formatting (matches `disk_cleaner_scanner.dart`)
//! - Mobile Cleaner (ADB) path safety guard & shell output parsers (matches `android_shell_parsers.dart`)
//! - Mail Cleaner UID range compression, batching & sender/size filters (matches `mail_imap_service.dart`)
//! - AAB / APK Check pure ELF 16KB page-size parser, ASN.1 DER/PKCS#7 parser helpers, .env & secret checks
//! - FlowFin VND integer-minor formatting & models (matches `flowfin_models.dart`)
//! - AMC Pro Billing, EMVCo/NAPAS VietQR builder (CRC-16/CCITT-FALSE), and Analytics models

use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashSet};

// ============================================================================
// 1. Formatting Helpers
// ============================================================================

pub fn format_bytes(bytes: u64) -> String {
    const KB: f64 = 1024.0;
    const MB: f64 = 1024.0 * 1024.0;
    const GB: f64 = 1024.0 * 1024.0 * 1024.0;
    const TB: f64 = 1024.0 * 1024.0 * 1024.0 * 1024.0;
    let b = bytes as f64;
    if b >= TB {
        format!("{:.2} TB", b / TB)
    } else if b >= GB {
        format!("{:.2} GB", b / GB)
    } else if b >= MB {
        format!("{:.1} MB", b / MB)
    } else if b >= KB {
        format!("{:.1} KB", b / KB)
    } else {
        format!("{bytes} B")
    }
}

/// Formats integer minor VND amount (`1250000` -> `1.250.000 đ`).
pub fn format_vnd(minor: i64, with_sign: bool) -> String {
    let sign = if minor < 0 {
        "-"
    } else if with_sign && minor > 0 {
        "+"
    } else {
        ""
    };
    format!("{sign}{} đ", format_grouped_int(minor.unsigned_abs()))
}

pub fn format_grouped_int(value: u64) -> String {
    let digits = value.to_string();
    let len = digits.len();
    let mut out = String::with_capacity(len + len / 3);
    for (i, ch) in digits.chars().enumerate() {
        if i > 0 && (len - i).is_multiple_of(3) {
            out.push('.');
        }
        out.push(ch);
    }
    out
}

/// Parses user-typed money (`1.250.000`, `1250000`, `-50.000`) into integer minor units.
pub fn parse_vnd_input(raw: &str) -> Option<i64> {
    let cleaned: String = raw
        .chars()
        .filter(|c| c.is_ascii_digit() || *c == '-')
        .collect();
    if cleaned.is_empty() || cleaned == "-" {
        return None;
    }
    cleaned.parse::<i64>().ok()
}

// ============================================================================
// 2. Disk Cleaner Safety Guard (matches `disk_cleaner_scanner.dart`)
// ============================================================================

const PROTECTED_HOME_RELS: &[&str] = &[
    "",
    "library",
    "library/application support",
    "library/caches",
    "library/developer",
    "library/developer/xcode",
    "library/developer/coresimulator",
    "appdata",
    "appdata/local",
    "appdata/locallow",
    "appdata/roaming",
    "appdata/local/temp",
    "appdata/local/packages",
    "appdata/local/microsoft",
    "appdata/local/google",
    "appdata/local/programs",
    "appdata/local/pub",
    "appdata/local/android",
    "appdata/local/jetbrains",
    "onedrive",
    "favorites",
    "contacts",
    "links",
    "saved games",
    "searches",
    "documents",
    "desktop",
    "downloads",
    "pictures",
    "movies",
    "music",
    "videos",
    ".android",
    ".gradle",
    ".config",
    ".ssh",
    ".trash",
    ".nuget",
    ".m2",
    ".cargo",
    ".vscode",
    "scoop",
];

fn norm_slash_path(raw: &str, windows: bool) -> String {
    let mut s = raw.trim().replace('\\', "/");
    while s.contains("//") {
        s = s.replace("//", "/");
    }
    while s.len() > 1 && s.ends_with('/') {
        if s.len() == 3 && s.as_bytes()[1] == b':' {
            break;
        }
        s.pop();
    }
    if windows { s.to_lowercase() } else { s }
}

pub fn is_unsafe_system_root(path: &str, windows: bool) -> bool {
    let n = norm_slash_path(path, windows);
    if n.is_empty() || n == "/" {
        return true;
    }
    // Windows drive root `c:/` or `c:`
    if n.len() <= 3 && n.as_bytes().get(1) == Some(&b':') && n.as_bytes()[0].is_ascii_alphabetic() {
        return true;
    }
    if !windows {
        return matches!(
            n.as_str(),
            "/bin"
                | "/sbin"
                | "/usr"
                | "/etc"
                | "/var"
                | "/system"
                | "/System"
                | "/Library"
                | "/Applications"
                | "/Users"
        ) || n.starts_with("/System/")
            || n.starts_with("/usr/")
            || n.starts_with("/bin/")
            || n.starts_with("/sbin/")
            || n.starts_with("/etc/");
    }
    let stripped = if n.len() >= 3 && n.as_bytes()[1] == b':' && n.as_bytes()[2] == b'/' {
        &n[3..]
    } else {
        n.as_str()
    };
    if matches!(
        stripped,
        "windows"
            | "program files"
            | "program files (x86)"
            | "programdata"
            | "users"
            | "$recycle.bin"
            | "system volume information"
            | "recovery"
            | "perflogs"
    ) {
        return true;
    }
    stripped.starts_with("windows/")
        || stripped.starts_with("program files/")
        || stripped.starts_with("program files (x86)/")
        || stripped.starts_with("system volume information/")
}

fn is_strictly_within(root: &str, candidate: &str) -> bool {
    if candidate == root {
        return false;
    }
    let prefix = if root.ends_with('/') {
        root.to_string()
    } else {
        format!("{root}/")
    };
    candidate.starts_with(&prefix)
}

/// Single security gate before deleting any local file or directory.
/// Rejects path traversal (`..`), OS system roots, protected user folders themselves,
/// `.git` directories, and paths outside `home` or explicit `allowed_roots`.
pub fn is_disk_delete_allowed(
    candidate: &str,
    home: &str,
    allowed_roots: &[String],
    windows: bool,
) -> bool {
    if candidate.trim().is_empty()
        || candidate.contains('\0')
        || candidate.contains('\n')
        || candidate.contains('\r')
    {
        return false;
    }
    let raw_slash = candidate.replace('\\', "/");
    if raw_slash.split('/').any(|seg| seg == "..") {
        return false;
    }
    let c = norm_slash_path(candidate, windows);
    if is_unsafe_system_root(&c, windows) {
        return false;
    }
    // Never delete `.git` or `.ssh` repositories/keys directly.
    if c.ends_with("/.git") || c.contains("/.git/") || c.ends_with("/.ssh") || c.contains("/.ssh/")
    {
        return false;
    }

    let h = norm_slash_path(home, windows);
    let mut protected = HashSet::new();
    for rel in PROTECTED_HOME_RELS {
        if rel.is_empty() {
            protected.insert(h.clone());
        } else {
            protected.insert(format!("{h}/{rel}"));
        }
    }
    let mut roots = vec![h.clone()];
    for r in allowed_roots {
        let nr = norm_slash_path(r, windows);
        if !is_unsafe_system_root(&nr, windows) {
            protected.insert(nr.clone());
            roots.push(nr);
        }
    }

    if protected.contains(&c) {
        return false;
    }
    roots.iter().any(|r| is_strictly_within(r, &c))
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DiskCleanItem {
    pub id: String,
    pub name: String,
    pub category: String,
    pub path: String,
    pub bytes: u64,
    pub contents_only: bool,
    pub safe_default: bool,
    pub selected: bool,
}

// ============================================================================
// 3. Mobile Cleaner (ADB) Guards & Parsers (matches `android_shell_parsers.dart`)
// ============================================================================

pub const ANDROID_STORAGE_ROOT: &str = "/storage/emulated/0";

const PROTECTED_ANDROID_RELS: &[&str] = &[
    "",
    "DCIM",
    "DCIM/Camera",
    "Pictures",
    "Movies",
    "Download",
    "Documents",
    "Music",
    "Android",
    "Android/data",
    "Android/obb",
    "Android/media",
    "Alarms",
    "Ringtones",
    "Notifications",
    "Podcasts",
    "Audiobooks",
    "Recordings",
];

fn normalize_posix_path(input: &str) -> String {
    let mut stack: Vec<&str> = Vec::new();
    let absolute = input.starts_with('/');
    for seg in input.split('/') {
        match seg {
            "" | "." => {}
            ".." => {
                stack.pop();
            }
            other => stack.push(other),
        }
    }
    if absolute {
        format!("/{}", stack.join("/"))
    } else {
        stack.join("/")
    }
}

pub fn canonicalize_android_path(raw: &str) -> String {
    let mut s = raw.trim().replace('\\', "/");
    if s == "/sdcard" || s == "/sdcard/" {
        s = ANDROID_STORAGE_ROOT.to_string();
    } else if let Some(rest) = s.strip_prefix("/sdcard/") {
        s = format!("{ANDROID_STORAGE_ROOT}/{rest}");
    } else if s == "/storage/self/primary" || s == "/storage/self/primary/" {
        s = ANDROID_STORAGE_ROOT.to_string();
    } else if let Some(rest) = s.strip_prefix("/storage/self/primary/") {
        s = format!("{ANDROID_STORAGE_ROOT}/{rest}");
    }
    normalize_posix_path(&s)
}

pub fn is_android_path_allowed(raw: &str) -> bool {
    if raw.is_empty() || raw.contains('\0') || raw.contains('\n') || raw.contains('\r') {
        return false;
    }
    let norm = canonicalize_android_path(raw);
    if !norm.starts_with(&format!("{ANDROID_STORAGE_ROOT}/")) {
        return false;
    }
    for rel in PROTECTED_ANDROID_RELS {
        let protected = if rel.is_empty() {
            ANDROID_STORAGE_ROOT.to_string()
        } else {
            format!("{ANDROID_STORAGE_ROOT}/{rel}")
        };
        if norm == protected {
            return false;
        }
    }
    true
}

pub fn quote_posix_arg(value: &str) -> Result<String, String> {
    if value.contains('\0') || value.contains('\n') || value.contains('\r') {
        return Err("Đường dẫn chứa ký tự điều khiển không hợp lệ.".into());
    }
    Ok(format!("'{}'", value.replace('\'', "'\\''")))
}

pub fn is_valid_android_package_name(pkg: &str) -> bool {
    if pkg == "android" {
        return true;
    }
    let parts: Vec<&str> = pkg.split('.').collect();
    if parts.len() < 2 {
        return false;
    }
    parts
        .iter()
        .all(|seg| !seg.is_empty() && seg.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_'))
}

pub fn is_valid_host_port(value: &str) -> bool {
    let trimmed = value.trim();
    if trimmed.is_empty()
        || trimmed.chars().any(|c| {
            c.is_whitespace() || matches!(c, '\0' | ';' | '|' | '&' | '`' | '$' | '(' | ')')
        })
    {
        return false;
    }
    let Some((host, port_str)) = trimmed.rsplit_once(':') else {
        return false;
    };
    if host.is_empty() {
        return false;
    }
    matches!(port_str.parse::<u16>(), Ok(p) if p > 0)
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AdbDevice {
    pub serial: String,
    pub state: String,
    pub model: String,
    pub product: String,
    pub connection: String, // usb | wifi | emulator
}

pub fn parse_adb_devices(output: &str) -> Vec<AdbDevice> {
    let mut devices = Vec::new();
    for line in output.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty()
            || trimmed.starts_with("List of devices")
            || trimmed.starts_with("* daemon")
        {
            continue;
        }
        let tokens: Vec<&str> = trimmed.split_whitespace().collect();
        if tokens.len() < 2 {
            continue;
        }
        let serial = tokens[0].to_string();
        let state = tokens[1].to_string();
        let mut model = String::new();
        let mut product = String::new();
        for tok in &tokens[2..] {
            if let Some((k, v)) = tok.split_once(':') {
                match k {
                    "model" => model = v.replace('_', " "),
                    "product" => product = v.to_string(),
                    _ => {}
                }
            }
        }
        let connection = if serial.starts_with("emulator-") {
            "emulator"
        } else if serial.contains(':') || serial.contains("._adb") {
            "wifi"
        } else {
            "usb"
        }
        .to_string();
        devices.push(AdbDevice {
            serial,
            state,
            model,
            product,
            connection,
        });
    }
    devices
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct AndroidStorageUsage {
    pub total_bytes: u64,
    pub used_bytes: u64,
    pub free_bytes: u64,
}

pub fn parse_df_kilobytes(output: &str) -> AndroidStorageUsage {
    let mut rows: Vec<Vec<&str>> = Vec::new();
    let mut pending: Option<Vec<&str>> = None;
    for raw in output.lines() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with("Filesystem") || line.starts_with("df:") {
            continue;
        }
        let parts: Vec<&str> = line.split_whitespace().collect();
        if let Some(mut first) = pending.take() {
            first.extend(parts);
            rows.push(first);
            continue;
        }
        if parts.len() == 1 {
            pending = Some(parts);
            continue;
        }
        rows.push(parts);
    }

    let mut best: Option<(i32, AndroidStorageUsage)> = None;
    for cols in rows {
        if cols.len() < 6 {
            continue;
        }
        let (Ok(total_kb), Ok(used_kb), Ok(avail_kb)) = (
            cols[1].parse::<u64>(),
            cols[2].parse::<u64>(),
            cols[3].parse::<u64>(),
        ) else {
            continue;
        };
        if total_kb == 0 {
            continue;
        }
        let mount = *cols.last().unwrap_or(&"");
        let score = match mount {
            "/storage/emulated/0" | "/storage/emulated" => 3,
            "/data" | "/sdcard" => 2,
            _ => 1,
        };
        let cand = AndroidStorageUsage {
            total_bytes: total_kb.saturating_mul(1024),
            used_bytes: used_kb.saturating_mul(1024),
            free_bytes: avail_kb.saturating_mul(1024),
        };
        if best.as_ref().is_none_or(|(bs, bu)| {
            score > *bs || (score == *bs && cand.total_bytes > bu.total_bytes)
        }) {
            best = Some((score, cand));
        }
    }
    best.map(|(_, u)| u).unwrap_or_default()
}

pub fn parse_pm_packages_with_paths(output: &str) -> BTreeMap<String, String> {
    let mut map = BTreeMap::new();
    for raw in output.lines() {
        let line = raw.trim();
        let Some(body) = line.strip_prefix("package:") else {
            continue;
        };
        if let Some((apk, pkg)) = body.rsplit_once('=') {
            let p = pkg.trim();
            if !p.is_empty() {
                map.insert(p.to_string(), apk.trim().to_string());
            }
        } else if !body.trim().is_empty() {
            map.insert(body.trim().to_string(), String::new());
        }
    }
    map
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct PackageDiskStats {
    pub code_bytes: u64,
    pub data_bytes: u64,
    pub cache_bytes: u64,
}

impl PackageDiskStats {
    pub fn total_bytes(&self) -> u64 {
        self.code_bytes
            .saturating_add(self.data_bytes)
            .saturating_add(self.cache_bytes)
    }
}

pub fn parse_dumpsys_diskstats(output: &str) -> BTreeMap<String, PackageDiskStats> {
    fn extract_bracket(output: &str, label: &str) -> Vec<String> {
        let prefix = format!("{label}:");
        for line in output.lines() {
            let trimmed = line.trim();
            if let Some(rest) = trimmed.strip_prefix(&prefix) {
                let inner = rest
                    .trim()
                    .trim_start_matches('[')
                    .trim_end_matches(']')
                    .trim();
                if inner.is_empty() {
                    return Vec::new();
                }
                return inner
                    .split(',')
                    .map(|s| s.trim().trim_matches(['"', '\'']).to_string())
                    .collect();
            }
        }
        Vec::new()
    }
    let names = extract_bracket(output, "Package Names");
    if names.is_empty() {
        return BTreeMap::new();
    }
    let app_sizes: Vec<u64> = extract_bracket(output, "App Sizes")
        .into_iter()
        .map(|s| s.parse().unwrap_or(0))
        .collect();
    let data_sizes: Vec<u64> = extract_bracket(output, "App Data Sizes")
        .into_iter()
        .map(|s| s.parse().unwrap_or(0))
        .collect();
    let cache_sizes: Vec<u64> = extract_bracket(output, "Cache Sizes")
        .into_iter()
        .map(|s| s.parse().unwrap_or(0))
        .collect();

    let mut map = BTreeMap::new();
    for (i, pkg) in names.into_iter().enumerate() {
        if pkg.is_empty() {
            continue;
        }
        map.insert(
            pkg,
            PackageDiskStats {
                code_bytes: app_sizes.get(i).copied().unwrap_or(0),
                data_bytes: data_sizes.get(i).copied().unwrap_or(0),
                cache_bytes: cache_sizes.get(i).copied().unwrap_or(0),
            },
        );
    }
    map
}

#[derive(Debug, Clone)]
pub struct AndroidAppEntry {
    pub package_name: String,
    pub apk_path: String,
    pub total_bytes: u64,
    pub cache_bytes: u64,
}

#[derive(Debug, Clone)]
pub struct AndroidFileEntry {
    pub path: String,
    pub bytes: u64,
    pub selected: bool,
}

// ============================================================================
// 4. Mail Cleaner Pure Helpers (matches `mail_imap_service.dart`)
// ============================================================================

/// Compresses UIDs into sorted IMAP ranges like `1:3,7,10:12`.
pub fn compress_uid_ranges(uids: &[u32]) -> Vec<String> {
    if uids.is_empty() {
        return Vec::new();
    }
    let mut sorted = uids.to_vec();
    sorted.sort_unstable();
    sorted.dedup();
    let mut ranges = Vec::new();
    let mut start = 0;
    while start < sorted.len() {
        let mut end = start;
        while end + 1 < sorted.len() && sorted[end + 1] == sorted[end] + 1 {
            end += 1;
        }
        if start == end {
            ranges.push(sorted[start].to_string());
        } else {
            ranges.push(format!("{}:{}", sorted[start], sorted[end]));
        }
        start = end + 1;
    }
    ranges
}

/// Packs compressed UID ranges into command sequences <= `max_chars`.
pub fn batch_uid_ranges(ranges: &[String], max_chars: usize) -> Vec<String> {
    let mut out = Vec::new();
    let mut buf = String::new();
    for r in ranges {
        if !buf.is_empty() && buf.len() + 1 + r.len() > max_chars {
            out.push(std::mem::take(&mut buf));
        }
        if !buf.is_empty() {
            buf.push(',');
        }
        buf.push_str(r);
    }
    if !buf.is_empty() {
        out.push(buf);
    }
    out
}

#[derive(Debug, Clone)]
pub struct MailHeaderItem {
    pub uid: u32,
    pub subject: String,
    pub sender: String,
    pub date: String,
    pub size_bytes: u64,
    pub selected: bool,
}

#[derive(Debug, Clone)]
pub struct MailSenderGroup {
    pub sender: String,
    pub count: usize,
    pub total_bytes: u64,
    pub uids: Vec<u32>,
}

pub fn group_mail_by_sender(items: &[MailHeaderItem]) -> Vec<MailSenderGroup> {
    let mut map: BTreeMap<String, MailSenderGroup> = BTreeMap::new();
    for item in items {
        let key = if item.sender.trim().is_empty() {
            "(Không rõ người gửi)".to_string()
        } else {
            item.sender.trim().to_lowercase()
        };
        let entry = map.entry(key).or_insert_with(|| MailSenderGroup {
            sender: if item.sender.trim().is_empty() {
                "(Không rõ người gửi)".to_string()
            } else {
                item.sender.trim().to_string()
            },
            count: 0,
            total_bytes: 0,
            uids: Vec::new(),
        });
        entry.count += 1;
        entry.total_bytes = entry.total_bytes.saturating_add(item.size_bytes);
        entry.uids.push(item.uid);
    }
    let mut groups: Vec<MailSenderGroup> = map.into_values().collect();
    groups.sort_by(|a, b| {
        b.total_bytes
            .cmp(&a.total_bytes)
            .then(b.count.cmp(&a.count))
    });
    groups
}

/// Normalizes a mail subject (uppercase, ASCII Vietnamese fold, collapsed whitespace)
/// matching `lib/app/modules/mail_cleaner/models/subject_text.dart`.
pub fn normalize_mail_subject(raw: &str) -> String {
    let folded: String = raw
        .chars()
        .map(|c| match c {
            'á' | 'à' | 'ả' | 'ã' | 'ạ' | 'ă' | 'ắ' | 'ằ' | 'ẳ' | 'ẵ' | 'ặ' | 'â' | 'ấ' | 'ầ'
            | 'ẩ' | 'ẫ' | 'ậ' | 'Á' | 'À' | 'Ả' | 'Ã' | 'Ạ' | 'Ă' | 'Ắ' | 'Ằ' | 'Ẳ' | 'Ẵ' | 'Ặ'
            | 'Â' | 'Ấ' | 'Ầ' | 'Ẩ' | 'Ẫ' | 'Ậ' => 'A',
            'é' | 'è' | 'ẻ' | 'ẽ' | 'ẹ' | 'ê' | 'ế' | 'ề' | 'ể' | 'ễ' | 'ệ' | 'É' | 'È' | 'Ẻ'
            | 'Ẽ' | 'Ẹ' | 'Ê' | 'Ế' | 'Ề' | 'Ể' | 'Ễ' | 'Ệ' => 'E',
            'í' | 'ì' | 'ỉ' | 'ĩ' | 'ị' | 'Í' | 'Ì' | 'Ỉ' | 'Ĩ' | 'Ị' => 'I',
            'ó' | 'ò' | 'ỏ' | 'õ' | 'ọ' | 'ô' | 'ố' | 'ồ' | 'ổ' | 'ỗ' | 'ộ' | 'ơ' | 'ớ' | 'ờ'
            | 'ở' | 'ỡ' | 'ợ' | 'Ó' | 'Ò' | 'Ỏ' | 'Õ' | 'Ọ' | 'Ô' | 'Ố' | 'Ồ' | 'Ổ' | 'Ỗ' | 'Ộ'
            | 'Ơ' | 'Ớ' | 'Ờ' | 'Ở' | 'Ỡ' | 'Ợ' => 'O',
            'ú' | 'ù' | 'ủ' | 'ũ' | 'ụ' | 'ư' | 'ứ' | 'ừ' | 'ử' | 'ữ' | 'ự' | 'Ú' | 'Ù' | 'Ủ'
            | 'Ũ' | 'Ụ' | 'Ư' | 'Ứ' | 'Ừ' | 'Ử' | 'Ữ' | 'Ự' => 'U',
            'ý' | 'ỳ' | 'ỷ' | 'ỹ' | 'ỵ' | 'Ý' | 'Ỳ' | 'Ỷ' | 'Ỹ' | 'Ỵ' => 'Y',
            'đ' | 'Đ' => 'D',
            other => other.to_ascii_uppercase(),
        })
        .collect();
    folded.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// True when the subject looks like a Reply or Forward (`RE:`, `FW:`, `FWD:`, `TRA LOI:`).
pub fn is_reply_mail_subject(raw: &str) -> bool {
    let norm = normalize_mail_subject(raw);
    for prefix in ["RE:", "FW:", "FWD:", "TRA LOI:", "RE :", "FW :", "FWD :"] {
        if norm.starts_with(prefix) {
            return true;
        }
    }
    false
}

/// Strips leading reply/forward prefixes and computes a group tag (`[TAG]` or first 3 words).
pub fn mail_subject_group(raw: &str) -> String {
    let mut s = normalize_mail_subject(raw);
    loop {
        let mut stripped = false;
        for prefix in ["RE:", "FW:", "FWD:", "TRA LOI:"] {
            if let Some(rest) = s.strip_prefix(prefix) {
                s = rest.trim_start().to_string();
                stripped = true;
                break;
            }
        }
        if !stripped {
            break;
        }
    }
    if s.starts_with('[')
        && let Some(end) = s.find(']')
        && (1..=41).contains(&end)
    {
        return s[..=end].to_string();
    }
    let words: Vec<&str> = s.split_whitespace().take(3).collect();
    if words.is_empty() {
        "(KHÔNG TIÊU ĐỀ)".into()
    } else {
        words.join(" ")
    }
}

/// Detects embedded private keys or Google service-account JSON inside asset text.
pub fn contains_private_key_material(text: &str) -> bool {
    if text.contains("-----BEGIN ") && text.contains("PRIVATE KEY-----") {
        return true;
    }
    text.contains("\"type\"")
        && text.contains("service_account")
        && text.contains("\"private_key\"")
}

// ============================================================================
// 5. AAB / APK Check Pure Parsers (ELF 16KB + .env + Secret Detection)
// ============================================================================

pub const SIXTEEN_KB: u64 = 16 * 1024;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ElfInfo {
    pub is_64_bit: bool,
    pub load_alignments: Vec<u64>,
}

impl ElfInfo {
    pub fn min_load_alignment(&self) -> Option<u64> {
        self.load_alignments.iter().copied().min()
    }
}

/// Parses ELF program headers (`PT_LOAD` `p_align`) for the Google Play 16 KB page-size check.
pub fn parse_elf_header(bytes: &[u8]) -> Option<ElfInfo> {
    if bytes.len() < 52 || &bytes[0..4] != b"\x7fELF" {
        return None;
    }
    let elf_class = bytes[4];
    if bytes[5] != 1 {
        return None; // Little-endian only on Android ABIs
    }
    let u16_le = |off: usize| -> Option<u16> {
        Some(u16::from_le_bytes(
            bytes.get(off..off + 2)?.try_into().ok()?,
        ))
    };
    let u32_le = |off: usize| -> Option<u32> {
        Some(u32::from_le_bytes(
            bytes.get(off..off + 4)?.try_into().ok()?,
        ))
    };
    let u64_le = |off: usize| -> Option<u64> {
        Some(u64::from_le_bytes(
            bytes.get(off..off + 8)?.try_into().ok()?,
        ))
    };

    let (is_64_bit, phoff, phentsize, phnum, min_entry) = match elf_class {
        2 => {
            if bytes.len() < 64 {
                return None;
            }
            (
                true,
                usize::try_from(u64_le(0x20)?).ok()?,
                usize::from(u16_le(0x36)?),
                usize::from(u16_le(0x38)?),
                56usize,
            )
        }
        1 => (
            false,
            usize::try_from(u32_le(0x1c)?).ok()?,
            usize::from(u16_le(0x2a)?),
            usize::from(u16_le(0x2c)?),
            32usize,
        ),
        _ => return None,
    };
    if phentsize < min_entry || phoff.checked_add(phentsize.checked_mul(phnum)?)? > bytes.len() {
        return None;
    }
    const PT_LOAD: u32 = 1;
    let mut alignments = Vec::new();
    for idx in 0..phnum {
        let base = phoff + idx * phentsize;
        if u32_le(base)? != PT_LOAD {
            continue;
        }
        let align = if is_64_bit {
            u64_le(base + 0x30)?
        } else {
            u64::from(u32_le(base + 0x1c)?)
        };
        alignments.push(align);
    }
    Some(ElfInfo {
        is_64_bit,
        load_alignments: alignments,
    })
}

pub fn parse_env_text(content: &str) -> BTreeMap<String, String> {
    let mut map = BTreeMap::new();
    for raw in content.lines() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let line = line.strip_prefix("export ").unwrap_or(line).trim();
        if let Some((k, v)) = line.split_once('=') {
            let key = k.trim();
            if !key.is_empty() {
                let val = v.trim().trim_matches(['"', '\'']).to_string();
                map.insert(key.to_string(), val);
            }
        }
    }
    map
}

pub fn mask_env_value(value: &str) -> String {
    let chars: Vec<char> = value.chars().collect();
    if chars.is_empty() {
        return "(rỗng)".into();
    }
    if chars.len() <= 6 {
        return "••••••".into();
    }
    let head: String = chars.iter().take(4).collect();
    let tail: String = chars.iter().skip(chars.len() - 2).collect();
    format!("{head}••••{tail}")
}

pub fn is_suspicious_secret_asset(entry_name: &str) -> bool {
    let lower = entry_name.to_lowercase();
    let base = lower.rsplit('/').next().unwrap_or(&lower);
    if base.ends_with(".jks")
        || base.ends_with(".keystore")
        || base.ends_with(".p12")
        || base.ends_with(".p8")
        || base.ends_with(".pem")
        || base.ends_with(".key")
        || base == "key.properties"
        || base == "secrets.json"
        || base == "id_rsa"
        || base == "id_ed25519"
    {
        return true;
    }
    base.contains("service-account") && base.ends_with(".json")
}

pub fn is_non_prod_url_value(value: &str) -> bool {
    let lower = value.trim().to_lowercase();
    if lower.contains("localhost") || lower.contains("127.0.0.1") || lower.contains("10.0.2.2") {
        return true;
    }
    if let Some(after) = lower
        .strip_prefix("http://")
        .or_else(|| lower.strip_prefix("https://"))
    {
        let host = after.split('/').next().unwrap_or("");
        let labels: Vec<&str> = host.split('.').collect();
        if labels.len() >= 2 {
            for label in &labels[..labels.len() - 1] {
                for tok in label.split('-') {
                    if matches!(
                        tok,
                        "dev" | "staging" | "stg" | "uat" | "sandbox" | "qa" | "test"
                    ) {
                        return true;
                    }
                }
            }
        }
    }
    false
}

pub fn normalize_fingerprint(value: &str) -> String {
    let hex: String = value
        .chars()
        .filter(|c| c.is_ascii_hexdigit())
        .map(|c| c.to_ascii_uppercase())
        .collect();
    let mut pairs = Vec::with_capacity(hex.len() / 2);
    let bytes = hex.as_bytes();
    let mut i = 0;
    while i + 1 < bytes.len() {
        pairs.push(format!("{}{}", bytes[i] as char, bytes[i + 1] as char));
        i += 2;
    }
    pairs.join(":")
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CheckStatus {
    Pass,
    Warn,
    Fail,
    Info,
}

#[derive(Debug, Clone)]
pub struct BundleCheckItem {
    pub id: String,
    pub status: CheckStatus,
    pub title: String,
    pub detail: String,
}

#[derive(Debug, Clone)]
pub struct BundleSignerInfo {
    pub subject_line: String,
    pub common_name: String,
    pub sha256: String,
    pub sha1: String,
    pub is_android_debug: bool,
    pub not_before: Option<String>,
    pub not_after: Option<String>,
}

#[derive(Debug, Clone)]
pub struct BundleReport {
    pub file_path: String,
    pub file_size: u64,
    pub sha256: String,
    pub is_aab: bool,
    pub entry_count: usize,
    pub modules: Vec<String>,
    pub abis: BTreeMap<String, usize>,
    pub abi_bytes: BTreeMap<String, u64>,
    pub signer: Option<BundleSignerInfo>,
    pub checks: Vec<BundleCheckItem>,
    pub env_preview: Vec<String>,
    pub native_libs_sample: Vec<String>,
}

// ============================================================================
// 6. FlowFin Models (matches `flowfin_models.dart` & `flowfin_api_client.dart`)
// ============================================================================

#[derive(Debug, Clone, Default)]
pub struct FlowWallet {
    pub id: String,
    pub name: String,
    pub wallet_type: String,
    pub currency: String,
    pub initial_balance_minor: i64,
    pub include_in_total: bool,
    pub archived: bool,
    pub version: i64,
}

#[derive(Debug, Clone, Default)]
pub struct FlowCategory {
    pub id: String,
    pub name: String,
    pub kind: String, // income | expense
    pub archived: bool,
    pub version: i64,
}

#[derive(Debug, Clone, Default)]
pub struct FlowBudget {
    pub id: String,
    pub scope: String,
    pub period_key: String,
    pub limit_minor: i64,
    pub category_id: Option<String>,
    pub version: i64,
}

#[derive(Debug, Clone, Default)]
pub struct FlowTransaction {
    pub id: String,
    pub tx_type: String, // expense | income | transfer
    pub amount_minor: i64,
    pub currency: String,
    pub wallet_id: String,
    pub to_wallet_id: Option<String>,
    pub category_id: Option<String>,
    pub local_date: String,
    pub note: String,
    pub version: i64,
}

#[derive(Debug, Clone, Default)]
pub struct FlowStatsOverview {
    pub from: String,
    pub to: String,
    pub total_balance_minor: i64,
    pub income_minor: i64,
    pub expense_minor: i64,
    pub net_minor: i64,
    pub estimated: bool,
    pub wallet_balances: BTreeMap<String, i64>,
}

#[derive(Debug, Clone, Default)]
pub struct FlowBootstrapData {
    pub user_email: String,
    pub user_name: String,
    pub wallets: Vec<FlowWallet>,
    pub categories: Vec<FlowCategory>,
    pub budgets: Vec<FlowBudget>,
    pub insight_title: String,
    pub insight_summary: String,
}

#[derive(Debug, Clone, Default)]
pub struct FlowTransactionPage {
    pub items: Vec<FlowTransaction>,
    pub next_cursor: String,
    pub income_minor: i64,
    pub expense_minor: i64,
}

// ============================================================================
// 7. AMC Pro Billing, VietQR (EMVCo/NAPAS) & Analytics Models
// ============================================================================

#[derive(Debug, Clone, Copy)]
pub struct ProPlanSpec {
    pub id: &'static str,
    pub label: &'static str,
    pub price_vnd: i64,
    pub duration_label: &'static str,
}

pub const PRO_PLANS: [ProPlanSpec; 3] = [
    ProPlanSpec {
        id: "pro_monthly",
        label: "Pro Tháng",
        price_vnd: 49_000,
        duration_label: "30 ngày",
    },
    ProPlanSpec {
        id: "pro_yearly",
        label: "Pro Năm (Tiết kiệm 32%)",
        price_vnd: 399_000,
        duration_label: "365 ngày",
    },
    ProPlanSpec {
        id: "pro_lifetime",
        label: "Pro Trọn đời",
        price_vnd: 899_000,
        duration_label: "Vĩnh viễn",
    },
];

fn deser_null_str<'de, D>(deserializer: D) -> Result<String, D::Error>
where
    D: serde::Deserializer<'de>,
{
    Ok(Option::<String>::deserialize(deserializer)?.unwrap_or_default())
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BillingEntitlement {
    #[serde(default, deserialize_with = "deser_null_str")]
    pub tier: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub source: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub note: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub granted_at: String,
    #[serde(default)]
    pub expires_at: Option<String>,
}

impl BillingEntitlement {
    pub fn is_pro(&self) -> bool {
        matches!(
            self.tier.as_str(),
            "pro_monthly" | "pro_yearly" | "pro_lifetime" | "founder_lifetime"
        )
    }

    pub fn display_label(&self) -> &'static str {
        match self.tier.as_str() {
            "founder_lifetime" => "Founder Trọn đời",
            "pro_lifetime" => "AMC Pro Trọn đời",
            "pro_yearly" => "AMC Pro Năm",
            "pro_monthly" => "AMC Pro Tháng",
            _ => "Free",
        }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VietQrPaymentConfig {
    #[serde(default, deserialize_with = "deser_null_str")]
    pub bank_bin: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub bank_short_name: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub account_number: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub account_name: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub support_contact: String,
}

impl VietQrPaymentConfig {
    pub fn is_configured(&self) -> bool {
        !self.bank_bin.trim().is_empty() && !self.account_number.trim().is_empty()
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BillingStatus {
    #[serde(default)]
    pub entitlement: BillingEntitlement,
    #[serde(default)]
    pub payment_config: VietQrPaymentConfig,
    #[serde(default)]
    pub is_admin: bool,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub transfer_code: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BillingLicenseKey {
    #[serde(default, deserialize_with = "deser_null_str")]
    pub id: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub code_prefix: String,
    #[serde(default)]
    pub code: Option<String>,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub plan_id: String,
    #[serde(default)]
    pub duration_days: Option<i64>,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub note: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub status: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub created_at: String,
    #[serde(default)]
    pub redeemed_by_email: Option<String>,
    #[serde(default)]
    pub redeemed_at: Option<String>,
}

/// Pure-Rust EMVCo / NAPAS VietQR payload builder (`QRIBFTTA`) with CRC-16/CCITT-FALSE,
/// byte-identical to `lib/app/services/viet_qr_builder.dart`.
pub fn build_vietqr_payload(
    bank_bin: &str,
    account_number: &str,
    amount_vnd: Option<i64>,
    transfer_memo: &str,
) -> String {
    let clean_bin: String = bank_bin.chars().filter(|c| !c.is_whitespace()).collect();
    let clean_acc: String = account_number
        .chars()
        .filter(|c| !c.is_whitespace())
        .collect();
    if clean_bin.is_empty() || clean_acc.is_empty() {
        return String::new();
    }
    let tlv = |id: &str, val: &str| format!("{id}{:02}{val}", val.len());
    let beneficiary = format!("{}{}", tlv("00", &clean_bin), tlv("01", &clean_acc));
    let merchant = format!(
        "{}{}{}",
        tlv("00", "A000000727"),
        tlv("01", &beneficiary),
        tlv("02", "QRIBFTTA")
    );
    let mut buf = String::new();
    buf.push_str(&tlv("00", "01"));
    let has_amount = amount_vnd.is_some_and(|a| a > 0);
    buf.push_str(&tlv("01", if has_amount { "12" } else { "11" }));
    buf.push_str(&tlv("38", &merchant));
    buf.push_str(&tlv("53", "704"));
    if let Some(amt) = amount_vnd.filter(|a| *a > 0) {
        buf.push_str(&tlv("54", &amt.to_string()));
    }
    buf.push_str(&tlv("58", "VN"));

    let memo_clean: String = transfer_memo
        .trim()
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || matches!(c, ' ' | '_' | '-'))
        .collect();
    let memo_collapsed = memo_clean.split_whitespace().collect::<Vec<_>>().join(" ");
    if !memo_collapsed.is_empty() {
        let truncated: String = memo_collapsed.chars().take(50).collect();
        buf.push_str(&tlv("62", &tlv("08", &truncated)));
    }
    buf.push_str("6304");
    let crc = crc16_ccitt_false(buf.as_bytes());
    format!("{buf}{crc:04X}")
}

fn crc16_ccitt_false(bytes: &[u8]) -> u16 {
    let mut crc: u16 = 0xFFFF;
    for &b in bytes {
        crc ^= u16::from(b) << 8;
        for _ in 0..8 {
            if (crc & 0x8000) != 0 {
                crc = (crc << 1) ^ 0x1021;
            } else {
                crc <<= 1;
            }
        }
    }
    crc
}

pub fn build_vietqr_image_url(
    cfg: &VietQrPaymentConfig,
    amount_vnd: i64,
    memo: &str,
) -> Option<String> {
    if !cfg.is_configured() {
        return None;
    }
    let encode = |s: &str| {
        let mut out = String::new();
        for b in s.as_bytes() {
            if b.is_ascii_alphanumeric() || matches!(*b, b'-' | b'_' | b'.') {
                out.push(*b as char);
            } else if *b == b' ' {
                out.push_str("%20");
            } else {
                out.push_str(&format!("%{b:02X}"));
            }
        }
        out
    };
    Some(format!(
        "https://img.vietqr.io/image/{}-{}-compact2.png?amount={amount_vnd}&addInfo={}&accountName={}",
        cfg.bank_bin.trim(),
        cfg.account_number.trim(),
        encode(memo.trim()),
        encode(cfg.account_name.trim())
    ))
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct AnalyticsTeamOption {
    #[serde(default, deserialize_with = "deser_null_str")]
    pub id: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub name: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct AnalyticsAccess {
    #[serde(default)]
    pub global: bool,
    #[serde(default)]
    pub teams: Vec<AnalyticsTeamOption>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct AnalyticsFeatureRow {
    #[serde(default, deserialize_with = "deser_null_str")]
    pub id: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub name: String,
    #[serde(default)]
    pub tracked: bool,
    #[serde(default)]
    pub applicable: bool,
    #[serde(default)]
    pub eligible_users: u64,
    #[serde(default)]
    pub users: u64,
    #[serde(default)]
    pub opens: u64,
    #[serde(default)]
    pub uses: u64,
    #[serde(default)]
    pub completed: u64,
    #[serde(default)]
    pub failed: u64,
    #[serde(default)]
    pub cancelled: u64,
    #[serde(default)]
    pub returning_users: u64,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct AnalyticsFeaturesReport {
    #[serde(default)]
    pub days: u32,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub timezone: String,
    #[serde(default, deserialize_with = "deser_null_str")]
    pub generated_at: String,
    #[serde(default)]
    pub active_users: u64,
    #[serde(default)]
    pub features: Vec<AnalyticsFeatureRow>,
    #[serde(default)]
    pub last_received_at: Option<String>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn disk_guard_blocks_system_and_protected_paths_allows_cache_children() {
        let home = r"C:\Users\dev";
        let roots = vec![r"D:\Projects".to_string()];
        // Blocked
        assert!(!is_disk_delete_allowed(r"C:\", home, &roots, true));
        assert!(!is_disk_delete_allowed(
            r"C:\Windows\Temp",
            home,
            &roots,
            true
        ));
        assert!(!is_disk_delete_allowed(r"C:\Users\dev", home, &roots, true));
        assert!(!is_disk_delete_allowed(
            r"C:\Users\dev\Documents",
            home,
            &roots,
            true
        ));
        assert!(!is_disk_delete_allowed(
            r"C:\Users\dev\AppData\Local\Temp",
            home,
            &roots,
            true
        ));
        assert!(!is_disk_delete_allowed(r"D:\Projects", home, &roots, true));
        assert!(!is_disk_delete_allowed(
            r"D:\Projects\app\.git",
            home,
            &roots,
            true
        ));
        assert!(!is_disk_delete_allowed(
            r"D:\Projects\..\Windows",
            home,
            &roots,
            true
        ));
        // Allowed
        assert!(is_disk_delete_allowed(
            r"C:\Users\dev\AppData\Local\Temp\foo.tmp",
            home,
            &roots,
            true
        ));
        assert!(is_disk_delete_allowed(
            r"D:\Projects\app\build",
            home,
            &roots,
            true
        ));
    }

    #[test]
    fn android_guards_and_adb_parsers() {
        assert!(!is_android_path_allowed("/storage/emulated/0"));
        assert!(!is_android_path_allowed("/sdcard/DCIM/Camera"));
        assert!(!is_android_path_allowed("/etc/passwd"));
        assert!(is_android_path_allowed("/sdcard/Download/old.apk"));
        assert!(is_valid_android_package_name("vn.tommyhuyn.amc"));
        assert!(!is_valid_android_package_name("bad;rm -rf /"));
        assert!(is_valid_host_port("192.168.1.50:5555"));
        assert!(!is_valid_host_port("192.168.1.50:99999"));

        let devs = parse_adb_devices(
            "List of devices attached\nR58N12345\tdevice usb:1-1 product:dm1q model:SM_S911B\n192.168.1.20:5555\tunauthorized\n",
        );
        assert_eq!(devs.len(), 2);
        assert_eq!(devs[0].model, "SM S911B");
        assert_eq!(devs[0].connection, "usb");
        assert_eq!(devs[1].connection, "wifi");
        assert_eq!(devs[1].state, "unauthorized");

        let df = parse_df_kilobytes(
            "Filesystem 1K-blocks Used Available Use% Mounted on\n/dev/fuse 115000000 80000000 35000000 70% /storage/emulated/0\n",
        );
        assert_eq!(df.total_bytes, 115_000_000 * 1024);
        assert_eq!(df.free_bytes, 35_000_000 * 1024);

        let pkgs = parse_pm_packages_with_paths("package:/data/app/base.apk=com.example.app\n");
        assert_eq!(
            pkgs.get("com.example.app").map(String::as_str),
            Some("/data/app/base.apk")
        );

        let ds = parse_dumpsys_diskstats(
            "Package Names: [\"com.a\", \"com.b\"]\nApp Sizes: [1000, 2000]\nApp Data Sizes: [300, 400]\nCache Sizes: [50, 60]\n",
        );
        assert_eq!(ds["com.b"].total_bytes(), 2460);
    }

    #[test]
    fn mail_uid_compression_and_batching() {
        let r = compress_uid_ranges(&[10, 1, 2, 3, 7, 11, 12, 2]);
        assert_eq!(r, vec!["1:3", "7", "10:12"]);
        let b = batch_uid_ranges(&r, 7);
        assert_eq!(b, vec!["1:3,7", "10:12"]);
    }

    #[test]
    fn elf_header_64bit_16kb_check() {
        let mut buf = vec![0u8; 64 + 56];
        buf[0..4].copy_from_slice(b"\x7fELF");
        buf[4] = 2; // 64-bit
        buf[5] = 1; // little-endian
        buf[0x20..0x28].copy_from_slice(&(64u64).to_le_bytes()); // e_phoff
        buf[0x36..0x38].copy_from_slice(&(56u16).to_le_bytes()); // e_phentsize
        buf[0x38..0x3a].copy_from_slice(&(1u16).to_le_bytes()); // e_phnum
        buf[64..68].copy_from_slice(&(1u32).to_le_bytes()); // PT_LOAD
        buf[64 + 0x30..64 + 0x38].copy_from_slice(&(16384u64).to_le_bytes()); // p_align = 16KB
        let info = parse_elf_header(&buf).unwrap();
        assert!(info.is_64_bit);
        assert_eq!(info.min_load_alignment(), Some(SIXTEEN_KB));
    }

    #[test]
    fn vietqr_payload_crc_and_money_formatting() {
        let payload =
            build_vietqr_payload("970422", "0123456789", Some(399000), "AMCPRO USER YEARLY");
        assert!(payload.starts_with("000201010212"));
        assert!(payload.contains("A000000727"));
        assert!(payload.contains("QRIBFTTA"));
        assert!(payload.contains("5303704"));
        assert!(payload.contains("5406399000"));
        assert!(payload.contains("5802VN"));
        assert!(payload.contains("AMCPRO USER YEARLY"));
        assert_eq!(payload.len() - payload.rfind("6304").unwrap(), 8);

        assert_eq!(format_vnd(1_250_000, false), "1.250.000 đ");
        assert_eq!(format_vnd(49_000, true), "+49.000 đ");
        assert_eq!(parse_vnd_input("1.250.000 đ"), Some(1_250_000));

        // Regression test: Cloudflare Worker returns `grantedAt: null, expiresAt: null` for founder_lifetime
        let raw_founder = r#"{
            "entitlement": { "tier": "founder_lifetime", "source": "founder", "note": null, "grantedAt": null, "expiresAt": null },
            "paymentConfig": { "bankBin": "970422", "bankShortName": "MB", "accountNumber": "0123", "accountName": null, "supportContact": null },
            "isAdmin": true,
            "transferCode": "AMCPRO DATTOMMY 1A2B"
        }"#;
        let parsed: BillingStatus = serde_json::from_str(raw_founder).unwrap();
        assert!(parsed.entitlement.is_pro());
        assert_eq!(parsed.entitlement.display_label(), "Founder Trọn đời");
        assert!(parsed.is_admin);
    }
}
