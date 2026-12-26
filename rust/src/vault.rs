//! Isolated AMC v1 vault. The legacy vault is never opened or overwritten.
use crate::Result;
use argon2::{Algorithm, Argon2, Params, Version};
use base64::{Engine, engine::general_purpose::STANDARD};
use ring::{
    aead,
    rand::{SecureRandom, SystemRandom},
};
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Value, json};
use std::{
    sync::Arc,
    time::{Duration, Instant},
};
use zeroize::Zeroizing;

const KEY: &[u8] = b"amc-safe.v1.key";
const DATA: &[u8] = b"amc-safe.v1.data";
type Secret = Zeroizing<[u8; 32]>;
const DAMAGED: &str = "Không đọc được két. Kiểm tra định dạng và tính toàn vẹn của dữ liệu.";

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
    pub items: Vec<Item>,
}
pub struct Item {
    pub name: String,
    pub username: String,
    pub value: Zeroizing<String>,
    id: String,
    created: String,
}
fn random<const N: usize>() -> Result<[u8; N]> {
    let mut v = [0; N];
    SystemRandom::new()
        .fill(&mut v)
        .map_err(|_| "Lỗi nguồn ngẫu nhiên")?;
    Ok(v)
}
fn derive(password: &str, salt: &[u8]) -> Result<Secret> {
    let params = Params::new(65536, 3, 1, Some(32)).map_err(|_| DAMAGED)?;
    let mut key = Zeroizing::new([0; 32]);
    Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        .hash_password_into(password.as_bytes(), salt, key.as_mut())
        .map_err(|_| DAMAGED)?;
    Ok(key)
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
    Ok(
        json!({"nonce":STANDARD.encode(iv),"cipherText":STANDARD.encode(&*buf),"mac":STANDARD.encode(tag.as_ref())}),
    )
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
            if aad == KEY {
                "Sai mã két hoặc tệp đã bị sửa."
            } else {
                DAMAGED
            }
        })?
        .len();
    buf.truncate(length);
    Ok(buf)
}
fn connection() -> Result<Connection> {
    let dir = dirs::data_local_dir()
        .ok_or("Thiếu thư mục dữ liệu")?
        .join("amc-rust");
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let db = Connection::open(dir.join("vault.sqlite3")).map_err(|e| e.to_string())?;
    init(&db)?;
    Ok(db)
}
fn init(db: &Connection) -> Result<()> {
    db.execute_batch("CREATE TABLE IF NOT EXISTS vault(slot INTEGER PRIMARY KEY CHECK(slot=1),revision INTEGER NOT NULL,body TEXT NOT NULL)").map_err(|e|e.to_string())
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
        let envelope = json!({"format":"amc-safe","version":1,"kdf":{"algorithm":"argon2id","memoryKiB":65536,"iterations":3,"parallelism":1,"salt":STANDARD.encode(salt)},"key":seal(&wrapper,key.as_ref(),KEY)?});
        let mut vault = Vault {
            envelope,
            revision: 0,
            items: vec![],
            key,
        };
        vault.persist(db)?;
        return Ok(vault);
    }
    let (revision, raw) = record.ok_or("Chưa tạo két")?;
    let envelope: Value = serde_json::from_str(&raw).map_err(|_| DAMAGED)?;
    let kdf = &envelope["kdf"];
    if envelope["format"] != "amc-safe"
        || envelope["version"] != 1
        || kdf["algorithm"] != "argon2id"
        || kdf["memoryKiB"] != 65536
        || kdf["iterations"] != 3
        || kdf["parallelism"] != 1
    {
        return Err(DAMAGED.into());
    }
    let wrapper = derive(code, &decode(&kdf["salt"])?)?;
    let mut key = Zeroizing::new([0; 32]);
    let bytes = open(&wrapper, &envelope["key"], KEY)?;
    if bytes.len() != 32 {
        return Err(DAMAGED.into());
    }
    key.copy_from_slice(&bytes);
    let clear = open(&key, &envelope["data"], DATA)?;
    let mut contents: Value = serde_json::from_slice(&clear).map_err(|_| DAMAGED)?;
    let mut items = Vec::new();
    for v in contents["items"].as_array_mut().ok_or(DAMAGED)? {
        let Value::String(value) = v["secret"].take() else {
            return Err(DAMAGED.into());
        };
        items.push(Item {
            name: v["title"].as_str().ok_or(DAMAGED)?.to_owned(),
            username: v["username"].as_str().unwrap_or("").to_string(),
            value: Zeroizing::new(value),
            id: v["id"].as_str().ok_or(DAMAGED)?.to_string(),
            created: v["createdAt"].as_str().ok_or(DAMAGED)?.to_string(),
        })
    }
    Ok(Vault {
        key,
        envelope,
        items,
        revision,
    })
}
impl Vault {
    fn persist(&mut self, db: &Connection) -> Result<()> {
        let now = time::OffsetDateTime::now_utc()
            .format(&time::format_description::well_known::Rfc3339)
            .map_err(|_| DAMAGED)?;
        let mut items=self.items.iter().map(|v|json!({"title":v.name,"username":v.username,"secret":v.value.as_str(),"id":v.id,"kind":"password","createdAt":v.created,"updatedAt":v.created})).collect::<Vec<_>>();
        let mut data = json!({"items":items,"settings":{}});
        let bytes = Zeroizing::new(serde_json::to_vec(&data).map_err(|_| DAMAGED)?);
        use zeroize::Zeroize;
        for item in data["items"].as_array_mut().ok_or(DAMAGED)? {
            if let Value::String(v) = &mut item["secret"] {
                v.zeroize()
            }
        }
        for item in &mut items {
            if let Value::String(v) = &mut item["secret"] {
                v.zeroize()
            }
        }
        self.envelope["data"] = seal(&self.key, &bytes, DATA)?;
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
    pub fn add(
        self: Arc<Self>,
        name: String,
        username: String,
        value: Zeroizing<String>,
    ) -> Result<Arc<Self>> {
        if name.trim().is_empty() || value.is_empty() {
            return Err("Thiếu tiêu đề hoặc mật khẩu".into());
        }
        let mut vault = Arc::try_unwrap(self).map_err(|_| "Két đang bận")?;
        let created = time::OffsetDateTime::now_utc()
            .format(&time::format_description::well_known::Rfc3339)
            .map_err(|_| DAMAGED)?;
        vault.items.push(Item {
            name,
            username,
            value,
            id: uuid::Uuid::new_v4().to_string(),
            created,
        });
        vault.persist(&connection()?)?;
        Ok(Arc::new(vault))
    }
}

#[test]
fn vault_round_trip_and_tampering() {
    let db = Connection::open_in_memory().unwrap();
    init(&db).unwrap();
    let mut vault = access(&db, "local-test-only", true).unwrap();
    vault.items.push(Item {
        name: "example".into(),
        username: "user".into(),
        value: Zeroizing::new("test-only-secret".into()),
        id: "1".into(),
        created: "2026-01-20T00:00:00Z".into(),
    });
    vault.persist(&db).unwrap();
    drop(vault);
    let raw: String = db
        .query_row("SELECT body FROM vault", [], |r| r.get(0))
        .unwrap();
    assert!(!raw.contains("test-only-secret"));
    let vault = access(&db, "local-test-only", false).unwrap();
    assert_eq!(vault.items[0].value.as_str(), "test-only-secret");
    db.execute(
        "UPDATE vault SET body=json_set(body,'$.data.mac','AAAA')",
        [],
    )
    .unwrap();
    assert!(access(&db, "local-test-only", false).is_err());
}
