//! Shared security models for Safe Vault, E2E Share Links, ZIP Project Kits, and Team QA Vault.
//! Matches Flutter `lib/app/modules/safe/` and `cloudflare/amc-api/src/{safeShares,qaVault}.ts`.

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, HashSet};

pub const SAFE_SHARE_ITERATIONS: u32 = 600_000;
pub const SAFE_SHARE_MIN_PASSWORD_LEN: usize = 8;
pub const SAFE_SHARE_MAX_PLAIN_BYTES: usize = 1024 * 1024;
pub const QA_VAULT_MIN_PASSPHRASE_LEN: usize = 12;
pub const QA_VAULT_CHECK_PLAINTEXT: &str = "qa-desk-vault";
pub const QA_KDF_MEMORY_KIB: u32 = 19_456;
pub const QA_KDF_ITERATIONS: u32 = 2;
pub const QA_KDF_PARALLELISM: u32 = 1;

pub const SAFE_KINDS: [&str; 6] = ["password", "apiKey", "env", "jsonKey", "note", "file"];

pub fn safe_kind_label(kind: &str) -> &'static str {
    match kind {
        "password" => "Mật khẩu",
        "apiKey" => "API Key",
        "env" => "File .env",
        "jsonKey" => "JSON Key",
        "file" => "Tệp đính kèm",
        _ => "Ghi chú",
    }
}

pub fn normalize_safe_kind(kind: &str) -> String {
    if SAFE_KINDS.contains(&kind) {
        kind.to_string()
    } else {
        "note".into()
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SafeSettings {
    #[serde(default = "default_auto_lock")]
    pub auto_lock_minutes: u32,
    #[serde(default)]
    pub lock_on_close: bool,
    #[serde(default = "default_clipboard_seconds")]
    pub clipboard_seconds: u32,
}

fn default_auto_lock() -> u32 {
    5
}
fn default_clipboard_seconds() -> u32 {
    30
}

impl Default for SafeSettings {
    fn default() -> Self {
        Self {
            auto_lock_minutes: default_auto_lock(),
            lock_on_close: false,
            clipboard_seconds: default_clipboard_seconds(),
        }
    }
}

impl SafeSettings {
    pub fn clamped(mut self) -> Self {
        self.auto_lock_minutes = self.auto_lock_minutes.clamp(1, 240);
        self.clipboard_seconds = self.clipboard_seconds.clamp(5, 600);
        self
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SafeItemRecord {
    pub id: String,
    #[serde(default = "default_password_kind")]
    pub kind: String,
    pub title: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub username: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub secret: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub url: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub notes: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub file_name: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub project: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub source: String,
    #[serde(default)]
    pub favorite: bool,
    #[serde(default)]
    pub created_at: String,
    #[serde(default)]
    pub updated_at: String,
}

fn default_password_kind() -> String {
    "password".into()
}

/// Validates share link or ZIP password: >= 8 printable ASCII chars (`0x20..=0x7E`).
pub fn validate_share_password(password: &str) -> Result<(), &'static str> {
    if password.len() < SAFE_SHARE_MIN_PASSWORD_LEN {
        return Err("Mật khẩu link cần ít nhất 8 ký tự.");
    }
    if password.bytes().any(|b| !(0x20..=0x7E).contains(&b)) {
        return Err("Mật khẩu link chỉ dùng chữ không dấu, số và ký hiệu ASCII.");
    }
    Ok(())
}

/// Mirrors Flutter `zipSafeSegment` (folds Vietnamese diacritics & strips unsafe path chars).
pub fn zip_safe_segment(raw: &str) -> String {
    let folded: String = raw
        .trim()
        .chars()
        .map(fold_vietnamese)
        .map(|c| {
            let u = c as u32;
            if !(0x20..=0x7E).contains(&u)
                || matches!(c, '\\' | '/' | ':' | '*' | '?' | '"' | '<' | '>' | '|')
            {
                '_'
            } else {
                c
            }
        })
        .collect();
    let collapsed = folded.split_whitespace().collect::<Vec<_>>().join(" ");
    if collapsed.is_empty() || collapsed.chars().all(|c| c == '.') {
        "_".into()
    } else {
        collapsed
    }
}

/// Folds Vietnamese diacritics into lowercase ASCII for fuzzy search matching.
pub fn fold_vietnamese_text(s: &str) -> String {
    s.chars()
        .map(fold_vietnamese)
        .collect::<String>()
        .to_lowercase()
}

fn fold_vietnamese(c: char) -> char {
    match c {
        'à' | 'á' | 'ả' | 'ã' | 'ạ' | 'ă' | 'ằ' | 'ắ' | 'ẳ' | 'ẵ' | 'ặ' | 'â' | 'ầ' | 'ấ' | 'ẩ'
        | 'ẫ' | 'ậ' => 'a',
        'À' | 'Á' | 'Ả' | 'Ã' | 'Ạ' | 'Ă' | 'Ằ' | 'Ắ' | 'Ẳ' | 'Ẵ' | 'Ặ' | 'Â' | 'Ầ' | 'Ấ' | 'Ẩ'
        | 'Ẫ' | 'Ậ' => 'A',
        'è' | 'é' | 'ẻ' | 'ẽ' | 'ẹ' | 'ê' | 'ề' | 'ế' | 'ể' | 'ễ' | 'ệ' => 'e',
        'È' | 'É' | 'Ẻ' | 'Ẽ' | 'Ẹ' | 'Ê' | 'Ề' | 'Ế' | 'Ể' | 'Ễ' | 'Ệ' => 'E',
        'ì' | 'í' | 'ỉ' | 'ĩ' | 'ị' => 'i',
        'Ì' | 'Í' | 'Ỉ' | 'Ĩ' | 'Ị' => 'I',
        'ò' | 'ó' | 'ỏ' | 'õ' | 'ọ' | 'ô' | 'ồ' | 'ố' | 'ổ' | 'ỗ' | 'ộ' | 'ơ' | 'ờ' | 'ớ' | 'ở'
        | 'ỡ' | 'ợ' => 'o',
        'Ò' | 'Ó' | 'Ỏ' | 'Õ' | 'Ọ' | 'Ô' | 'Ồ' | 'Ố' | 'Ổ' | 'Ỗ' | 'Ộ' | 'Ơ' | 'Ờ' | 'Ớ' | 'Ở'
        | 'Ỡ' | 'Ợ' => 'O',
        'ù' | 'ú' | 'ủ' | 'ũ' | 'ụ' | 'ư' | 'ừ' | 'ứ' | 'ử' | 'ữ' | 'ự' => 'u',
        'Ù' | 'Ú' | 'Ủ' | 'Ũ' | 'Ụ' | 'Ư' | 'Ừ' | 'Ứ' | 'Ử' | 'Ữ' | 'Ự' => 'U',
        'ỳ' | 'ý' | 'ỷ' | 'ỵ' | 'ỹ' => 'y',
        'Ỳ' | 'Ý' | 'Ỷ' | 'Ỵ' | 'Ỹ' => 'Y',
        'đ' => 'd',
        'Đ' => 'D',
        other => other,
    }
}

fn is_file_like(item: &SafeItemRecord) -> bool {
    matches!(item.kind.as_str(), "file" | "env" | "jsonKey")
        || (matches!(item.kind.as_str(), "apiKey" | "note") && !item.file_name.trim().is_empty())
}

fn relative_kit_path(project: &str, item: &SafeItemRecord) -> String {
    let stripped_source = item
        .source
        .trim()
        .rsplit_once(':')
        .filter(|(_, line)| !line.is_empty() && line.chars().all(|c| c.is_ascii_digit()))
        .map(|(left, _)| left)
        .unwrap_or(item.source.trim());

    let proj_base = project
        .split(" (")
        .next()
        .unwrap_or(project)
        .trim()
        .to_lowercase();

    if !stripped_source.is_empty() && !proj_base.is_empty() {
        let segs: Vec<&str> = stripped_source
            .split(['\\', '/'])
            .filter(|s| !s.is_empty())
            .collect();
        if let Some(pos) = segs.iter().rposition(|s| s.to_lowercase() == proj_base)
            && pos + 1 < segs.len()
        {
            return segs[pos + 1..]
                .iter()
                .map(|s| zip_safe_segment(s))
                .collect::<Vec<_>>()
                .join("/");
        }
    }
    if !item.file_name.trim().is_empty() {
        return zip_safe_segment(&item.file_name);
    }
    let stem = zip_safe_segment(&item.title);
    match item.kind.as_str() {
        "env" => {
            if stem.ends_with(".env") || stem.starts_with(".env") {
                stem
            } else {
                format!("{stem}.env")
            }
        }
        "jsonKey" => {
            if stem.ends_with(".json") {
                stem
            } else {
                format!("{stem}.json")
            }
        }
        _ => stem,
    }
}

fn deduplicate_path(candidate: String, used: &mut HashSet<String>) -> String {
    if used.insert(candidate.to_lowercase()) {
        return candidate;
    }
    let (prefix, last) = match candidate.rsplit_once('/') {
        Some((p, l)) => (format!("{p}/"), l),
        None => (String::new(), candidate.as_str()),
    };
    let (stem, ext) = match last.rsplit_once('.') {
        Some((s, e)) if !s.is_empty() => (s, format!(".{e}")),
        _ => (last, String::new()),
    };
    for n in 2..=999 {
        let next = format!("{prefix}{stem} ({n}){ext}");
        if used.insert(next.to_lowercase()) {
            return next;
        }
    }
    candidate
}

#[derive(Debug, Clone)]
pub struct KitPlacement {
    pub item: SafeItemRecord,
    pub rel_path: String,
}

#[derive(Debug, Clone)]
pub struct ProjectKit {
    pub folder: String,
    pub placements: Vec<KitPlacement>,
    pub readme_text: String,
    pub secrets_text: Option<String>,
}

/// Builds a project kit layout matching Flutter `SafeProjectKit.build`.
pub fn build_project_kit(
    project: &str,
    items: &[SafeItemRecord],
    include_notes: bool,
    include_sources: bool,
) -> ProjectKit {
    let folder = zip_safe_segment(if project.trim().is_empty() {
        "keys"
    } else {
        project
    });
    let mut used = HashSet::<String>::from(["readme.txt".into(), "secrets.txt".into()]);
    let mut placements = Vec::new();
    let mut file_lines = Vec::new();
    let mut loose_lines = Vec::new();
    let mut secret_blocks = Vec::new();

    for orig in items {
        let mut item = orig.clone();
        if !include_notes {
            item.notes.clear();
        }
        if is_file_like(&item) {
            let rel = deduplicate_path(relative_kit_path(project, &item), &mut used);
            file_lines.push(format!("- {rel}  ({})", item.title));
            placements.push(KitPlacement {
                item,
                rel_path: rel,
            });
        } else {
            loose_lines.push(format!("- {}", item.title));
            let mut block = format!("=== {} ===\n", item.title);
            if !item.username.is_empty() {
                block.push_str(&format!("Tài khoản: {}\n", item.username));
            }
            if !item.secret.is_empty() {
                let lbl = if item.kind == "password" {
                    "Mật khẩu"
                } else {
                    "Giá trị"
                };
                block.push_str(&format!("{lbl}: {}\n", item.secret));
            }
            if !item.url.is_empty() {
                block.push_str(&format!("Trang web: {}\n", item.url));
            }
            if include_notes && !item.notes.is_empty() {
                block.push_str(&format!("Ghi chú: {}\n", item.notes));
            }
            if include_sources && !item.source.is_empty() {
                block.push_str(&format!("Nguồn: {}\n", item.source));
            }
            secret_blocks.push(block);
            placements.push(KitPlacement {
                item,
                rel_path: "secrets.txt".into(),
            });
        }
    }

    let mut readme = format!(
        "Bộ keys dự án: {}\n\n",
        if project.is_empty() { &folder } else { project }
    );
    if !file_lines.is_empty() {
        readme.push_str("Tệp cấu hình & khoá:\n");
        readme.push_str(&file_lines.join("\n"));
        readme.push_str("\n\n");
    }
    if !loose_lines.is_empty() {
        readme.push_str("Mật khẩu & khoá lẻ (xem secrets.txt):\n");
        readme.push_str(&loose_lines.join("\n"));
        readme.push('\n');
    }

    let secrets_text = if secret_blocks.is_empty() {
        None
    } else {
        Some(secret_blocks.join("\n"))
    };

    ProjectKit {
        folder,
        placements,
        readme_text: readme,
        secrets_text,
    }
}

fn item_share_fields(item: &SafeItemRecord, include_notes: bool) -> Map<String, Value> {
    let mut m = Map::new();
    m.insert("kind".into(), json!(normalize_safe_kind(&item.kind)));
    m.insert("title".into(), json!(item.title));
    if !item.username.is_empty() {
        m.insert("username".into(), json!(item.username));
    }
    if !item.secret.is_empty() {
        m.insert("secret".into(), json!(item.secret));
    }
    if !item.url.is_empty() {
        m.insert("url".into(), json!(item.url));
    }
    if !item.file_name.is_empty() {
        m.insert("fileName".into(), json!(item.file_name));
    }
    if !item.project.is_empty() {
        m.insert("project".into(), json!(item.project));
    }
    if include_notes && !item.notes.is_empty() {
        m.insert("notes".into(), json!(item.notes));
    }
    m
}

/// Builds exact `safeSharePayload` JSON matching Flutter & `cloudflare/amc-api/src/sharePage.html`.
pub fn build_single_share_payload(
    item: &SafeItemRecord,
    include_notes: bool,
    message: &str,
    from: &str,
    shared_at_iso: &str,
) -> Value {
    let mut m = Map::new();
    m.insert("v".into(), json!(1));
    m.extend(item_share_fields(item, include_notes));
    if !message.trim().is_empty() {
        m.insert("message".into(), json!(message.trim()));
    }
    if !from.trim().is_empty() {
        m.insert("from".into(), json!(from.trim()));
    }
    m.insert("sharedAt".into(), json!(shared_at_iso));
    Value::Object(m)
}

/// Builds exact `safeShareBundlePayload` JSON matching Flutter & `sharePage.html`.
pub fn build_bundle_share_payload(
    project: &str,
    items: &[SafeItemRecord],
    include_notes: bool,
    message: &str,
    from: &str,
    shared_at_iso: &str,
) -> Value {
    let kit = build_project_kit(project, items, include_notes, false);
    let mut m = Map::new();
    m.insert("v".into(), json!(1));
    m.insert("kind".into(), json!("bundle"));
    m.insert(
        "title".into(),
        json!(if project.trim().is_empty() {
            "Bộ keys".to_string()
        } else {
            format!("Bộ keys {}", project.trim())
        }),
    );
    if !project.trim().is_empty() {
        m.insert("project".into(), json!(project.trim()));
    }
    m.insert("folder".into(), json!(kit.folder));
    let item_objs: Vec<Value> = kit
        .placements
        .iter()
        .map(|p| {
            let mut f = item_share_fields(&p.item, include_notes);
            f.insert("path".into(), json!(p.rel_path));
            Value::Object(f)
        })
        .collect();
    m.insert("items".into(), Value::Array(item_objs));

    let mut files = vec![json!({ "path": "README.txt", "text": kit.readme_text })];
    if let Some(sec) = kit.secrets_text {
        files.push(json!({ "path": "secrets.txt", "text": sec }));
    }
    m.insert("files".into(), Value::Array(files));
    if !message.trim().is_empty() {
        m.insert("message".into(), json!(message.trim()));
    }
    if !from.trim().is_empty() {
        m.insert("from".into(), json!(from.trim()));
    }
    m.insert("sharedAt".into(), json!(shared_at_iso));
    Value::Object(m)
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ShareSummary {
    pub id: String,
    #[serde(default)]
    pub item_id: String,
    pub status: String,
    #[serde(default)]
    pub password_protected: bool,
    #[serde(default)]
    pub max_views: Option<u32>,
    #[serde(default)]
    pub views: u32,
    #[serde(default)]
    pub failed_attempts: u32,
    #[serde(default)]
    pub created_at: String,
    #[serde(default)]
    pub expires_at: String,
    #[serde(default)]
    pub last_viewed_at: Option<String>,
    #[serde(default)]
    pub url: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ShareMeta {
    pub password_required: bool,
    #[serde(default)]
    pub password_salt: String,
    #[serde(default)]
    pub kdf_iterations: u32,
    #[serde(default)]
    pub expires_at: String,
    #[serde(default)]
    pub views_left: Option<u32>,
}

// --- Team QA Vault models (matches cloudflare/amc-api/src/qaVault.ts) ---

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct QaVaultKdf {
    pub algorithm: String,
    #[serde(rename = "memoryKiB")]
    pub memory_kib: u32,
    pub iterations: u32,
    pub parallelism: u32,
}

impl Default for QaVaultKdf {
    fn default() -> Self {
        Self {
            algorithm: "argon2id".into(),
            memory_kib: QA_KDF_MEMORY_KIB,
            iterations: QA_KDF_ITERATIONS,
            parallelism: QA_KDF_PARALLELISM,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct QaVaultMeta {
    pub version: u32,
    pub salt: String,
    pub kdf: QaVaultKdf,
    pub check: String,
    #[serde(default)]
    pub created_by: String,
    #[serde(default)]
    pub created_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct QaAccountDoc {
    #[serde(default)]
    pub app: String,
    #[serde(default)]
    pub environment: String,
    #[serde(default)]
    pub role: String,
    #[serde(default = "default_rw")]
    pub access: String,
    #[serde(default)]
    pub updated_at: String,
    #[serde(default)]
    pub updated_by: String,
    #[serde(default)]
    pub secret: String,
}

fn default_rw() -> String {
    "readWrite".into()
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct QaAccountSecret {
    #[serde(default)]
    pub username: String,
    #[serde(default)]
    pub password: String,
    #[serde(default)]
    pub extra: BTreeMap<String, String>,
    #[serde(default)]
    pub notes: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct QaAccountStatus {
    pub status: String,
    #[serde(default)]
    pub message: String,
    #[serde(default)]
    pub at: String,
    #[serde(default)]
    pub by: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct QaAccountLease {
    #[serde(default)]
    pub holder_uid: String,
    #[serde(default)]
    pub holder_name: String,
    #[serde(default)]
    pub machine: String,
    #[serde(default)]
    pub run_id: String,
    #[serde(default)]
    pub expires_at: String,
}

#[derive(Debug, Clone, Default)]
pub struct QaVaultSnapshot {
    pub meta: Option<QaVaultMeta>,
    pub accounts: BTreeMap<String, QaAccountDoc>,
    pub statuses: BTreeMap<String, QaAccountStatus>,
    pub leases: BTreeMap<String, QaAccountLease>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn folds_vietnamese_and_sanitizes_zip_segments() {
        assert_eq!(zip_safe_segment("Ký số CCCD / Prod"), "Ky so CCCD _ Prod");
        assert_eq!(zip_safe_segment("..."), "_");
    }

    #[test]
    fn share_password_validation_enforces_ascii_and_len() {
        assert!(validate_share_password("short").is_err());
        assert!(validate_share_password("mật khẩu dài").is_err());
        assert!(validate_share_password("Open-Sesame-42").is_ok());
    }

    #[test]
    fn single_and_bundle_payloads_strip_source_and_optional_notes() {
        let item = SafeItemRecord {
            id: "i1".into(),
            kind: "apiKey".into(),
            title: "Stripe".into(),
            secret: "sk_live_123".into(),
            notes: "private".into(),
            source: "C:/work/ShopApp/.env:3".into(),
            project: "ShopApp".into(),
            ..Default::default()
        };
        let p1 =
            build_single_share_payload(&item, false, " Gui key ", "Dat", "2026-12-26T00:00:00Z");
        assert_eq!(p1["v"], 1);
        assert!(p1.get("source").is_none());
        assert!(p1.get("notes").is_none());
        assert_eq!(p1["message"], "Gui key");

        let p2 = build_single_share_payload(&item, true, "", "", "2026-12-26T00:00:00Z");
        assert_eq!(p2["notes"], "private");

        let bundle = build_bundle_share_payload(
            "ShopApp",
            &[item],
            false,
            "Kit",
            "Dat",
            "2026-12-26T00:00:00Z",
        );
        assert_eq!(bundle["kind"], "bundle");
        assert_eq!(bundle["folder"], "ShopApp");
        assert_eq!(bundle["items"].as_array().unwrap().len(), 1);
        assert!(!bundle.to_string().contains("C:/work/ShopApp"));
    }
}
