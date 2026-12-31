//! Isolated AMC v1 vault (`amc-rust/vault.sqlite3`) with full Flutter `amc-safe.vault` schema
//! parity and strict read-only import from the legacy Flutter Safe file.

use crate::Result;
use amc_core::security::{SafeItemRecord, SafeSettings, normalize_safe_kind};
use argon2::{Algorithm, Argon2, Params, Version};
use base64::{Engine, engine::general_purpose::STANDARD};
use ring::{
    aead,
    rand::{SecureRandom, SystemRandom},
};
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Value, json};
use std::{
    fs,
    path::{Path, PathBuf},
    sync::Arc,
    time::{Duration, Instant},
};
use zeroize::{Zeroize, Zeroizing};

const KEY_AAD: &[u8] = b"amc-safe.v1.key";
const DATA_AAD: &[u8] = b"amc-safe.v1.data";
type Secret = Zeroizing<[u8; 32]>;
const DAMAGED: &str = "Không đọc được két. Kiểm tra định dạng và tính toàn vẹn của dữ liệu.";
pub const MAX_ATTACH_BYTES: usize = 1024 * 1024;

#[derive(Default)]
pub struct State {
    pub session: Option<Arc<Vault>>,
    pub exists: Option<bool>,
    pub visible: Option<usize>,
    pub generation: u64,
    pub last: Option<Instant>,
    pub failures: u32,
    pub blocked: Option<Instant>,
}

impl State {
    pub fn lock(&mut self) {
        self.session = None;
        self.visible = None;
        self.last = None;
        self.generation += 1;
    }

    pub fn failed(&mut self) {
        self.failures += 1;
        let seconds = match self.failures {
            1 | 2 => 0,
            3 => 5,
            4 => 15,
            5 => 30,
            _ => 60,
        };
        self.blocked = Some(Instant::now() + Duration::from_secs(seconds));
    }
}

pub struct Vault {
    key: Secret,
    envelope: Value,
    revision: i64,
    pub settings: SafeSettings,
    pub items: Vec<Item>,
}

pub struct Item {
    pub id: String,
    pub kind: String,
    pub name: String,
    pub username: String,
    pub value: Zeroizing<String>,
    pub url: String,
    pub notes: String,
    pub file_name: String,
    pub project: String,
    pub source: String,
    pub favorite: bool,
    pub created: String,
    pub updated: String,
}

impl Item {
    pub fn to_record(&self) -> SafeItemRecord {
        SafeItemRecord {
            id: self.id.clone(),
            kind: normalize_safe_kind(&self.kind),
            title: self.name.clone(),
            username: self.username.clone(),
            secret: self.value.as_str().to_string(),
            url: self.url.clone(),
            notes: self.notes.clone(),
            file_name: self.file_name.clone(),
            project: self.project.clone(),
            source: self.source.clone(),
            favorite: self.favorite,
            created_at: self.created.clone(),
            updated_at: self.updated.clone(),
        }
    }

    pub fn from_record(mut rec: SafeItemRecord) -> Self {
        let secret = std::mem::take(&mut rec.secret);
        let created = if rec.created_at.is_empty() {
            crate::store::now_iso().unwrap_or_default()
        } else {
            rec.created_at
        };
        let updated = if rec.updated_at.is_empty() {
            created.clone()
        } else {
            rec.updated_at
        };
        Self {
            id: if rec.id.is_empty() {
                uuid::Uuid::new_v4().to_string()
            } else {
                rec.id
            },
            kind: normalize_safe_kind(&rec.kind),
            name: rec.title,
            username: rec.username,
            value: Zeroizing::new(secret),
            url: rec.url,
            notes: rec.notes,
            file_name: rec.file_name,
            project: rec.project,
            source: rec.source,
            favorite: rec.favorite,
            created,
            updated,
        }
    }
}

fn random<const N: usize>() -> Result<[u8; N]> {
    let mut v = [0; N];
    SystemRandom::new()
        .fill(&mut v)
        .map_err(|_| "Lỗi nguồn ngẫu nhiên")?;
    Ok(v)
}

fn derive_with_params(
    password: &str,
    salt: &[u8],
    memory_kib: u32,
    iterations: u32,
    parallelism: u32,
) -> Result<Secret> {
    if !(8..=1_048_576).contains(&memory_kib)
        || !(1..=20).contains(&iterations)
        || !(1..=16).contains(&parallelism)
    {
        return Err(DAMAGED.into());
    }
    let params = Params::new(memory_kib, iterations, parallelism, Some(32)).map_err(|_| DAMAGED)?;
    let mut key = Zeroizing::new([0; 32]);
    Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        .hash_password_into(password.as_bytes(), salt, key.as_mut())
        .map_err(|_| DAMAGED)?;
    Ok(key)
}

fn derive(password: &str, salt: &[u8]) -> Result<Secret> {
    derive_with_params(password, salt, 65_536, 3, 1)
}

fn cipher(key: &Secret) -> Result<aead::LessSafeKey> {
    Ok(aead::LessSafeKey::new(
        aead::UnboundKey::new(&aead::AES_256_GCM, key.as_ref()).map_err(|_| DAMAGED)?,
    ))
}

fn seal(key: &Secret, bytes: &[u8], aad: &[u8]) -> Result<Value> {
    let iv = random::<12>()?;
    let mut buf = Zeroizing::new(bytes.to_vec());
    let tag = cipher(key)?
        .seal_in_place_separate_tag(
            aead::Nonce::assume_unique_for_key(iv),
            aead::Aad::from(aad),
            &mut buf,
        )
        .map_err(|_| DAMAGED)?;
    Ok(json!({
        "nonce": STANDARD.encode(iv),
        "cipherText": STANDARD.encode(&*buf),
        "mac": STANDARD.encode(tag.as_ref())
    }))
}

fn decode(value: &Value) -> Result<Vec<u8>> {
    STANDARD
        .decode(value.as_str().ok_or(DAMAGED)?)
        .map_err(|_| DAMAGED.into())
}

fn open(key: &Secret, boxed: &Value, aad: &[u8]) -> Result<Zeroizing<Vec<u8>>> {
    let mut buf = Zeroizing::new(decode(&boxed["cipherText"])?);
    buf.extend(decode(&boxed["mac"])?);
    let nonce =
        aead::Nonce::try_assume_unique_for_key(&decode(&boxed["nonce"])?).map_err(|_| DAMAGED)?;
    let length = cipher(key)?
        .open_in_place(nonce, aead::Aad::from(aad), &mut buf)
        .map_err(|_| {
            if aad == KEY_AAD {
                "Sai mã két hoặc tệp đã bị sửa."
            } else {
                DAMAGED
            }
        })?
        .len();
    buf.truncate(length);
    Ok(buf)
}

fn open_envelope_contents(
    envelope: &Value,
    code: &str,
) -> Result<(Secret, Vec<Item>, SafeSettings)> {
    let kdf = &envelope["kdf"];
    if envelope["format"] != "amc-safe"
        || envelope["version"].as_u64() != Some(1)
        || kdf["algorithm"] != "argon2id"
    {
        return Err(DAMAGED.into());
    }
    let memory_kib = kdf["memoryKiB"].as_u64().ok_or(DAMAGED)? as u32;
    let iterations = kdf["iterations"].as_u64().ok_or(DAMAGED)? as u32;
    let parallelism = kdf["parallelism"].as_u64().ok_or(DAMAGED)? as u32;
    let wrapper = derive_with_params(
        code,
        &decode(&kdf["salt"])?,
        memory_kib,
        iterations,
        parallelism,
    )?;

    let mut key = Zeroizing::new([0; 32]);
    let bytes = open(&wrapper, &envelope["key"], KEY_AAD)?;
    if bytes.len() != 32 {
        return Err(DAMAGED.into());
    }
    key.copy_from_slice(&bytes);

    let clear = open(&key, &envelope["data"], DATA_AAD)?;
    let mut contents: Value = serde_json::from_slice(&clear).map_err(|_| DAMAGED)?;
    let settings = serde_json::from_value::<SafeSettings>(contents["settings"].clone())
        .unwrap_or_default()
        .clamped();
    let mut items = Vec::new();
    for v in contents["items"].as_array_mut().ok_or(DAMAGED)? {
        let secret = match v["secret"].take() {
            Value::String(s) => s,
            Value::Null => String::new(),
            _ => return Err(DAMAGED.into()),
        };
        let title = v["title"].as_str().ok_or(DAMAGED)?.to_owned();
        let id = v["id"].as_str().ok_or(DAMAGED)?.to_string();
        let created = v["createdAt"].as_str().unwrap_or("").to_string();
        let updated = v["updatedAt"].as_str().unwrap_or(&created).to_string();
        let kind = normalize_safe_kind(v["kind"].as_str().unwrap_or("password"));
        items.push(Item {
            id,
            kind,
            name: title,
            username: v["username"].as_str().unwrap_or("").to_string(),
            value: Zeroizing::new(secret),
            url: v["url"].as_str().unwrap_or("").to_string(),
            notes: v["notes"].as_str().unwrap_or("").to_string(),
            file_name: v["fileName"].as_str().unwrap_or("").to_string(),
            project: v["project"].as_str().unwrap_or("").to_string(),
            source: v["source"].as_str().unwrap_or("").to_string(),
            favorite: v["favorite"].as_bool().unwrap_or(false),
            created,
            updated,
        });
    }
    Ok((key, items, settings))
}

fn connection() -> Result<Connection> {
    let dir = crate::store::data_dir()?;
    let db = Connection::open(dir.join("vault.sqlite3")).map_err(|e| e.to_string())?;
    init(&db)?;
    Ok(db)
}

fn init(db: &Connection) -> Result<()> {
    db.execute_batch(
        "CREATE TABLE IF NOT EXISTS vault(slot INTEGER PRIMARY KEY CHECK(slot=1),revision INTEGER NOT NULL,body TEXT NOT NULL)",
    )
    .map_err(|e| e.to_string())
}

pub fn exists() -> Result<bool> {
    connection()?
        .query_row("SELECT EXISTS(SELECT 1 FROM vault)", [], |r| r.get(0))
        .map_err(|e| e.to_string())
}

pub fn unlock(code: Zeroizing<String>, create: bool) -> Result<Arc<Vault>> {
    access(&connection()?, &code, create).map(Arc::new)
}

fn access(db: &Connection, code: &str, create: bool) -> Result<Vault> {
    let record: Option<(i64, String)> = db
        .query_row("SELECT revision,body FROM vault WHERE slot=1", [], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })
        .optional()
        .map_err(|e| e.to_string())?;
    if create {
        if record.is_some() {
            return Err("Két đã tồn tại".into());
        }
        if code.chars().count() < 8 {
            return Err("Cần ít nhất 8 ký tự".into());
        }
        let salt = random::<16>()?;
        let wrapper = derive(code, &salt)?;
        let key = Zeroizing::new(random::<32>()?);
        let envelope = json!({
            "format": "amc-safe",
            "version": 1,
            "kdf": {
                "algorithm": "argon2id",
                "memoryKiB": 65536,
                "iterations": 3,
                "parallelism": 1,
                "salt": STANDARD.encode(salt)
            },
            "key": seal(&wrapper, key.as_ref(), KEY_AAD)?
        });
        let mut vault = Vault {
            envelope,
            revision: 0,
            settings: SafeSettings::default(),
            items: vec![],
            key,
        };
        vault.persist(db)?;
        return Ok(vault);
    }
    let (revision, raw) = record.ok_or("Chưa tạo két")?;
    let envelope: Value = serde_json::from_str(&raw).map_err(|_| DAMAGED)?;
    let (key, items, settings) = open_envelope_contents(&envelope, code)?;
    Ok(Vault {
        key,
        envelope,
        items,
        settings,
        revision,
    })
}

/// Discovers existing Flutter `safe/amc-safe.vault` files (strictly read-only lookup).
pub fn find_flutter_vault_paths() -> Vec<PathBuf> {
    let mut paths = Vec::new();
    if let Some(roaming) = dirs::data_dir() {
        paths.push(
            roaming
                .join("com.example")
                .join("App Management Center")
                .join("safe")
                .join("amc-safe.vault"),
        );
        paths.push(
            roaming
                .join("com.example")
                .join("app_release_center")
                .join("safe")
                .join("amc-safe.vault"),
        );
        paths.push(
            roaming
                .join("vn.tommyhuyn.amc")
                .join("safe")
                .join("amc-safe.vault"),
        );
    }
    paths.into_iter().filter(|p| p.is_file()).collect()
}

/// Opens a Flutter `amc-safe.vault` file strictly READ-ONLY without modifying it.
pub fn read_flutter_vault_items(path: &Path, code: &str) -> Result<Vec<SafeItemRecord>> {
    let raw =
        fs::read_to_string(path).map_err(|e| format!("Không đọc được tệp két Flutter · {e}"))?;
    let envelope: Value = serde_json::from_str(&raw).map_err(|_| DAMAGED)?;
    let (_, items, _) = open_envelope_contents(&envelope, code)?;
    Ok(items.into_iter().map(|i| i.to_record()).collect())
}

pub fn read_file_attachment(path: &Path) -> Result<(String, Zeroizing<String>)> {
    let bytes = fs::read(path).map_err(|e| format!("Không đọc được tệp · {e}"))?;
    if bytes.len() > MAX_ATTACH_BYTES {
        return Err("Tệp vượt quá giới hạn 1 MB của Két sắt.".into());
    }
    let name = path
        .file_name()
        .unwrap_or_default()
        .to_string_lossy()
        .into_owned();
    Ok((name, Zeroizing::new(STANDARD.encode(&bytes))))
}

impl Vault {
    fn persist(&mut self, db: &Connection) -> Result<()> {
        let now = crate::store::now_iso().map_err(|_| DAMAGED)?;
        let mut records: Vec<Value> = self
            .items
            .iter()
            .map(|v| serde_json::to_value(v.to_record()).unwrap_or(Value::Null))
            .collect();
        let mut data = json!({
            "items": records,
            "settings": self.settings
        });
        let bytes = Zeroizing::new(serde_json::to_vec(&data).map_err(|_| DAMAGED)?);
        for item in data["items"].as_array_mut().ok_or(DAMAGED)? {
            if let Value::String(v) = &mut item["secret"] {
                v.zeroize();
            }
        }
        for item in &mut records {
            if let Value::String(v) = &mut item["secret"] {
                v.zeroize();
            }
        }
        self.envelope["data"] = seal(&self.key, &bytes, DATA_AAD)?;
        self.envelope["savedAt"] = json!(now);
        let body = self.envelope.to_string();
        let changed = if self.revision == 0 {
            db.execute("INSERT OR IGNORE INTO vault VALUES(1,1,?)", [body])
        } else {
            db.execute(
                "UPDATE vault SET body=?,revision=revision+1 WHERE slot=1 AND revision=?",
                params![body, self.revision],
            )
        }
        .map_err(|e| e.to_string())?;
        if changed != 1 {
            return Err("Két đã thay đổi. Đóng và mở lại két.".into());
        }
        self.revision += 1;
        Ok(())
    }

    pub fn upsert(self: Arc<Self>, record: SafeItemRecord) -> Result<Arc<Self>> {
        if record.title.trim().is_empty() {
            return Err("Cần tiêu đề cho mục két.".into());
        }
        if record.secret.is_empty() && record.notes.trim().is_empty() {
            return Err("Cần mật khẩu/giá trị hoặc ghi chú.".into());
        }
        let mut vault = Arc::try_unwrap(self).map_err(|_| "Két đang bận")?;
        let now = crate::store::now_iso()?;
        if let Some(pos) = vault
            .items
            .iter()
            .position(|i| i.id == record.id && !record.id.is_empty())
        {
            let created = vault.items[pos].created.clone();
            let mut updated = Item::from_record(record);
            updated.created = created;
            updated.updated = now;
            vault.items[pos] = updated;
        } else {
            let mut item = Item::from_record(record);
            item.created = now.clone();
            item.updated = now;
            vault.items.insert(0, item);
        }
        vault.persist(&connection()?)?;
        Ok(Arc::new(vault))
    }

    pub fn delete(self: Arc<Self>, id: &str) -> Result<Arc<Self>> {
        let mut vault = Arc::try_unwrap(self).map_err(|_| "Két đang bận")?;
        vault.items.retain(|i| i.id != id);
        vault.persist(&connection()?)?;
        Ok(Arc::new(vault))
    }

    pub fn toggle_favorite(self: Arc<Self>, id: &str) -> Result<Arc<Self>> {
        let mut vault = Arc::try_unwrap(self).map_err(|_| "Két đang bận")?;
        if let Some(item) = vault.items.iter_mut().find(|i| i.id == id) {
            item.favorite = !item.favorite;
            item.updated = crate::store::now_iso()?;
        }
        vault.persist(&connection()?)?;
        Ok(Arc::new(vault))
    }

    /// Merges items imported from a read-only Flutter `.vault` file by `id` (never overwrites existing IDs).
    pub fn merge_imported(
        self: Arc<Self>,
        imported: Vec<SafeItemRecord>,
    ) -> Result<(Arc<Self>, usize)> {
        let mut vault = Arc::try_unwrap(self).map_err(|_| "Két đang bận")?;
        let mut added = 0usize;
        for rec in imported {
            if !rec.id.is_empty() && vault.items.iter().any(|i| i.id == rec.id) {
                continue;
            }
            vault.items.push(Item::from_record(rec));
            added += 1;
        }
        if added > 0 {
            vault.persist(&connection()?)?;
        }
        Ok((Arc::new(vault), added))
    }

    pub fn change_code(self: Arc<Self>, new_code: Zeroizing<String>) -> Result<Arc<Self>> {
        if new_code.chars().count() < 8 {
            return Err("Mã két mới cần ít nhất 8 ký tự.".into());
        }
        let mut vault = Arc::try_unwrap(self).map_err(|_| "Két đang bận")?;
        let salt = random::<16>()?;
        let wrapper = derive(&new_code, &salt)?;
        vault.envelope["kdf"] = json!({
            "algorithm": "argon2id",
            "memoryKiB": 65536,
            "iterations": 3,
            "parallelism": 1,
            "salt": STANDARD.encode(salt)
        });
        vault.envelope["key"] = seal(&wrapper, vault.key.as_ref(), KEY_AAD)?;
        vault.persist(&connection()?)?;
        Ok(Arc::new(vault))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn vault_round_trip_and_tampering() {
        let db = Connection::open_in_memory().unwrap();
        init(&db).unwrap();
        let mut vault = access(&db, "local-test-only", true).unwrap();
        vault.items.push(Item::from_record(SafeItemRecord {
            id: "1".into(),
            kind: "apiKey".into(),
            title: "Stripe".into(),
            username: "user".into(),
            secret: "test-only-secret".into(),
            project: "ShopApp".into(),
            notes: "prod key".into(),
            favorite: true,
            created_at: "2026-01-20T00:00:00Z".into(),
            updated_at: "2026-01-20T00:00:00Z".into(),
            ..Default::default()
        }));
        vault.persist(&db).unwrap();
        drop(vault);
        let raw: String = db
            .query_row("SELECT body FROM vault", [], |r| r.get(0))
            .unwrap();
        assert!(!raw.contains("test-only-secret"));
        let vault = access(&db, "local-test-only", false).unwrap();
        assert_eq!(vault.items[0].value.as_str(), "test-only-secret");
        assert_eq!(vault.items[0].kind, "apiKey");
        assert_eq!(vault.items[0].project, "ShopApp");
        assert!(vault.items[0].favorite);

        // Simulate Flutter `.vault` JSON file read-only import (with custom Argon2 params)
        let dir = std::env::temp_dir().join(format!("amc-fv-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        let fv = dir.join("amc-safe.vault");
        fs::write(&fv, &raw).unwrap();
        let imported = read_flutter_vault_items(&fv, "local-test-only").unwrap();
        assert_eq!(imported.len(), 1);
        assert_eq!(imported[0].title, "Stripe");
        assert_eq!(imported[0].secret, "test-only-secret");
        assert!(read_flutter_vault_items(&fv, "wrong-code").is_err());
        let _ = fs::remove_dir_all(&dir);

        db.execute(
            "UPDATE vault SET body=json_set(body,'$.data.mac','AAAA')",
            [],
        )
        .unwrap();
        assert!(access(&db, "local-test-only", false).is_err());
    }
}
