//! OS-backed credential storage for AMC Rust (`amc-rust/secrets.enc.json`).
//! - Windows: Win32 DPAPI (`CryptProtectData` / `CryptUnprotectData`, user-scoped, no UI).
//! - macOS: HKDF-SHA256 from `IOPlatformUUID` (`amc.secret-store.v1`) + AES-256-GCM (matches Flutter).
//! - Linux: HKDF-SHA256 from `/etc/machine-id` + AES-256-GCM.
//!
//! Never writes plaintext credentials to disk or touches Flutter's secret files.

use crate::Result;
use base64::{Engine, engine::general_purpose::STANDARD};
#[cfg(any(not(windows), test))]
use ring::{
    aead, hkdf,
    rand::{SecureRandom, SystemRandom},
};
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
};
use zeroize::Zeroizing;

pub const KEY_AMC_SESSION: &str = "auth.session_token";
pub const KEY_GITHUB_PAT: &str = "amc.git_manager.github_pat";
pub const KEY_GEMINI_API_KEY: &str = "amc.gemini_api_key";
pub const KEY_MAIL_IMAP_CREDS: &str = "amc.mail_cleaner.imap";
pub const KEY_FLOWFIN_SESSION_PREFIX: &str = "amc.flowfin.session.";
pub const KEY_TELEGRAM_CONFIG: &str = "amc.telegram.config";
pub const KEY_RELAY_CONFIG: &str = "amc.relay.config";
pub const KEY_GOOGLE_PLAY_JSON: &str = "amc.google_play.service_account_json";
pub const KEY_STORE_CREDENTIALS: &str = "amc.store.credentials.v1";

pub fn qa_vault_key_name(team_id: &str) -> String {
    format!("qa_desk.vault.{team_id}")
}

pub fn flowfin_session_key(env: usize) -> String {
    format!("{KEY_FLOWFIN_SESSION_PREFIX}{env}")
}

fn store_path() -> Result<PathBuf> {
    Ok(crate::store::data_dir()?.join("secrets.enc.json"))
}

pub fn read_all() -> Result<BTreeMap<String, String>> {
    read_all_at(&store_path()?)
}

pub fn get(key: &str) -> Result<Option<String>> {
    Ok(read_all()?.remove(key))
}

pub fn set(key: &str, value: Option<&str>) -> Result<()> {
    set_at(&store_path()?, key, value)
}

fn read_all_at(path: &Path) -> Result<BTreeMap<String, String>> {
    if !path.is_file() {
        return Ok(BTreeMap::new());
    }
    let raw = fs::read_to_string(path).map_err(|e| e.to_string())?;
    let env: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
    let clear = unseal_envelope(&env)?;
    let parsed: Value = serde_json::from_slice(&clear).map_err(|e| e.to_string())?;
    let mut map = BTreeMap::new();
    if let Some(obj) = parsed["values"].as_object() {
        for (k, v) in obj {
            if let Some(s) = v.as_str() {
                map.insert(k.clone(), s.to_string());
            }
        }
    }
    Ok(map)
}

fn set_at(path: &Path, key: &str, value: Option<&str>) -> Result<()> {
    let mut map = read_all_at(path).unwrap_or_default();
    match value.map(str::trim).filter(|s| !s.is_empty()) {
        Some(v) => {
            map.insert(key.to_string(), v.to_string());
        }
        None => {
            map.remove(key);
        }
    }
    let payload = Zeroizing::new(
        serde_json::to_vec(&json!({ "values": map, "settled": [] })).map_err(|e| e.to_string())?,
    );
    let envelope = seal_envelope(&payload)?;
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let tmp = path.with_extension("enc.json.tmp");
    fs::write(&tmp, envelope.to_string()).map_err(|e| e.to_string())?;
    let _ = fs::remove_file(path);
    fs::rename(&tmp, path).map_err(|e| e.to_string())?;
    Ok(())
}

// --- HKDF-SHA256 + AES-256-GCM envelope (matches Flutter `encrypted_file_secret_store.dart`) ---

#[cfg(any(not(windows), test))]
struct Key32;
#[cfg(any(not(windows), test))]
impl hkdf::KeyType for Key32 {
    fn len(&self) -> usize {
        32
    }
}

#[cfg(any(not(windows), test))]
fn derive_hkdf_key(ikm: &[u8], salt: &[u8]) -> Result<Zeroizing<[u8; 32]>> {
    let prk = hkdf::Salt::new(hkdf::HKDF_SHA256, salt).extract(ikm);
    let okm = prk
        .expand(&[b"amc.secret-store.v1"], Key32)
        .map_err(|_| "Lỗi dẫn xuất khoá OS secret store")?;
    let mut key = Zeroizing::new([0u8; 32]);
    okm.fill(key.as_mut())
        .map_err(|_| "Lỗi điền khoá OS secret store")?;
    Ok(key)
}

#[cfg(any(not(windows), test))]
fn seal_hkdf_gcm(ikm: &[u8], plain: &[u8]) -> Result<Value> {
    let rng = SystemRandom::new();
    let mut salt = [0u8; 16];
    let mut nonce = [0u8; 12];
    rng.fill(&mut salt).map_err(|_| "Lỗi nguồn ngẫu nhiên")?;
    rng.fill(&mut nonce).map_err(|_| "Lỗi nguồn ngẫu nhiên")?;
    let key = derive_hkdf_key(ikm, &salt)?;
    let cipher = aead::LessSafeKey::new(
        aead::UnboundKey::new(&aead::AES_256_GCM, key.as_ref())
            .map_err(|_| "Không khởi tạo được AES-GCM")?,
    );
    let mut buf = Zeroizing::new(plain.to_vec());
    let tag = cipher
        .seal_in_place_separate_tag(
            aead::Nonce::assume_unique_for_key(nonce),
            aead::Aad::empty(),
            &mut buf,
        )
        .map_err(|_| "Mã hóa secret store thất bại")?;
    Ok(json!({
        "version": 1,
        "backend": "hkdf-aes-gcm",
        "salt": STANDARD.encode(salt),
        "nonce": STANDARD.encode(nonce),
        "cipherText": STANDARD.encode(&*buf),
        "mac": STANDARD.encode(tag.as_ref()),
    }))
}

#[cfg(any(not(windows), test))]
fn unseal_hkdf_gcm(ikm: &[u8], env: &Value) -> Result<Zeroizing<Vec<u8>>> {
    if env["version"].as_u64() != Some(1) {
        return Err("Phiên bản secret store không hợp lệ".into());
    }
    let salt = STANDARD
        .decode(env["salt"].as_str().ok_or("Thiếu salt")?)
        .map_err(|_| "Salt không hợp lệ")?;
    let nonce_bytes = STANDARD
        .decode(env["nonce"].as_str().ok_or("Thiếu nonce")?)
        .map_err(|_| "Nonce không hợp lệ")?;
    let ct = STANDARD
        .decode(env["cipherText"].as_str().ok_or("Thiếu cipherText")?)
        .map_err(|_| "cipherText không hợp lệ")?;
    let mac = STANDARD
        .decode(env["mac"].as_str().ok_or("Thiếu mac")?)
        .map_err(|_| "mac không hợp lệ")?;
    let key = derive_hkdf_key(ikm, &salt)?;
    let cipher = aead::LessSafeKey::new(
        aead::UnboundKey::new(&aead::AES_256_GCM, key.as_ref())
            .map_err(|_| "Không khởi tạo được AES-GCM")?,
    );
    let mut buf = Zeroizing::new(Vec::with_capacity(ct.len() + mac.len()));
    buf.extend_from_slice(&ct);
    buf.extend_from_slice(&mac);
    let nonce = aead::Nonce::try_assume_unique_for_key(&nonce_bytes)
        .map_err(|_| "Độ dài nonce không hợp lệ")?;
    let plain_len = cipher
        .open_in_place(nonce, aead::Aad::empty(), &mut buf)
        .map_err(|_| "Không giải mã được secret store (dữ liệu bị sửa hoặc đổi máy)")?
        .len();
    buf.truncate(plain_len);
    Ok(buf)
}

// --- Windows DPAPI backend via crypt32.dll (user-scoped, zero external crates) ---

#[cfg(windows)]
mod win_dpapi {
    use super::*;
    use std::{ffi::c_void, ptr, slice};

    #[repr(C)]
    struct DataBlob {
        cb_data: u32,
        pb_data: *mut u8,
    }

    const CRYPTPROTECT_UI_FORBIDDEN: u32 = 0x1;

    #[link(name = "crypt32")]
    unsafe extern "system" {
        fn CryptProtectData(
            p_data_in: *const DataBlob,
            sz_data_descr: *const u16,
            p_optional_entropy: *const DataBlob,
            pv_reserved: *mut c_void,
            p_prompt_struct: *mut c_void,
            dw_flags: u32,
            p_data_out: *mut DataBlob,
        ) -> i32;

        fn CryptUnprotectData(
            p_data_in: *const DataBlob,
            ppsz_data_descr: *mut *mut u16,
            p_optional_entropy: *const DataBlob,
            pv_reserved: *mut c_void,
            p_prompt_struct: *mut c_void,
            dw_flags: u32,
            p_data_out: *mut DataBlob,
        ) -> i32;
    }

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn LocalFree(h_mem: *mut c_void) -> *mut c_void;
    }

    const ENTROPY: &[u8] = b"amc.rust.secret-store.v1";

    pub fn protect(plain: &[u8]) -> Result<Vec<u8>> {
        let mut input = plain.to_vec();
        let mut entropy = ENTROPY.to_vec();
        let in_blob = DataBlob {
            cb_data: u32::try_from(input.len()).map_err(|_| "Dữ liệu quá lớn")?,
            pb_data: input.as_mut_ptr(),
        };
        let ent_blob = DataBlob {
            cb_data: entropy.len() as u32,
            pb_data: entropy.as_mut_ptr(),
        };
        let mut out_blob = DataBlob {
            cb_data: 0,
            pb_data: ptr::null_mut(),
        };
        let ok = unsafe {
            CryptProtectData(
                &in_blob,
                ptr::null(),
                &ent_blob,
                ptr::null_mut(),
                ptr::null_mut(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out_blob,
            )
        };
        if ok == 0 || out_blob.pb_data.is_null() {
            return Err("Windows DPAPI CryptProtectData thất bại".into());
        }
        let sealed =
            unsafe { slice::from_raw_parts(out_blob.pb_data, out_blob.cb_data as usize) }.to_vec();
        unsafe {
            LocalFree(out_blob.pb_data as *mut c_void);
        }
        Ok(sealed)
    }

    pub fn unprotect(cipher: &[u8]) -> Result<Zeroizing<Vec<u8>>> {
        let mut input = cipher.to_vec();
        let mut entropy = ENTROPY.to_vec();
        let in_blob = DataBlob {
            cb_data: u32::try_from(input.len()).map_err(|_| "Dữ liệu quá lớn")?,
            pb_data: input.as_mut_ptr(),
        };
        let ent_blob = DataBlob {
            cb_data: entropy.len() as u32,
            pb_data: entropy.as_mut_ptr(),
        };
        let mut out_blob = DataBlob {
            cb_data: 0,
            pb_data: ptr::null_mut(),
        };
        let ok = unsafe {
            CryptUnprotectData(
                &in_blob,
                ptr::null_mut(),
                &ent_blob,
                ptr::null_mut(),
                ptr::null_mut(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out_blob,
            )
        };
        if ok == 0 || out_blob.pb_data.is_null() {
            return Err("Windows DPAPI CryptUnprotectData thất bại".into());
        }
        let plain = Zeroizing::new(
            unsafe { slice::from_raw_parts(out_blob.pb_data, out_blob.cb_data as usize) }.to_vec(),
        );
        unsafe {
            ptr::write_bytes(out_blob.pb_data, 0, out_blob.cb_data as usize);
            LocalFree(out_blob.pb_data as *mut c_void);
        }
        Ok(plain)
    }
}

#[cfg(not(windows))]
fn machine_ikm() -> Result<Zeroizing<Vec<u8>>> {
    #[cfg(target_os = "macos")]
    {
        let out = std::process::Command::new("/usr/sbin/ioreg")
            .args(["-rd1", "-c", "IOPlatformExpertDevice"])
            .output()
            .map_err(|e| format!("ioreg · {e}"))?;
        let text = String::from_utf8_lossy(&out.stdout);
        for line in text.lines() {
            if line.contains("IOPlatformUUID")
                && let Some((_, rhs)) = line.split_once('=')
            {
                let uuid = rhs.trim().trim_matches('"');
                if !uuid.is_empty() {
                    return Ok(Zeroizing::new(uuid.as_bytes().to_vec()));
                }
            }
        }
        return Err("Không đọc được IOPlatformUUID trên macOS".into());
    }
    #[cfg(not(target_os = "macos"))]
    {
        let id = fs::read_to_string("/etc/machine-id")
            .or_else(|_| fs::read_to_string("/var/lib/dbus/machine-id"))
            .unwrap_or_else(|_| {
                std::env::var("USER")
                    .or_else(|_| std::env::var("USERNAME"))
                    .unwrap_or_else(|_| "amc-local".into())
            });
        Ok(Zeroizing::new(id.trim().as_bytes().to_vec()))
    }
}

fn seal_envelope(plain: &[u8]) -> Result<Value> {
    #[cfg(windows)]
    {
        let blob = win_dpapi::protect(plain)?;
        Ok(json!({
            "version": 1,
            "backend": "windows-dpapi",
            "blob": STANDARD.encode(blob)
        }))
    }
    #[cfg(not(windows))]
    {
        let ikm = machine_ikm()?;
        seal_hkdf_gcm(&ikm, plain)
    }
}

fn unseal_envelope(env: &Value) -> Result<Zeroizing<Vec<u8>>> {
    match env["backend"].as_str() {
        Some("windows-dpapi") => {
            #[cfg(windows)]
            {
                let blob = STANDARD
                    .decode(env["blob"].as_str().ok_or("Thiếu blob DPAPI")?)
                    .map_err(|_| "Blob DPAPI không hợp lệ")?;
                win_dpapi::unprotect(&blob)
            }
            #[cfg(not(windows))]
            {
                Err("Tệp secret store này được mã hóa bằng Windows DPAPI".into())
            }
        }
        _ => {
            #[cfg(windows)]
            {
                Err("Backend secret store không khớp với Windows DPAPI".into())
            }
            #[cfg(not(windows))]
            {
                let ikm = machine_ikm()?;
                unseal_hkdf_gcm(&ikm, env)
            }
        }
    }
}

pub fn backend_label() -> &'static str {
    #[cfg(windows)]
    {
        "Windows DPAPI"
    }
    #[cfg(target_os = "macos")]
    {
        "macOS Hardware UUID (AES-256-GCM)"
    }
    #[cfg(all(not(windows), not(target_os = "macos")))]
    {
        "Machine-ID HKDF (AES-256-GCM)"
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn os_secret_store_roundtrip_and_delete() {
        let dir = std::env::temp_dir().join(format!("amc-sec-{}", uuid::Uuid::new_v4()));
        let path = dir.join("secrets.enc.json");
        set_at(&path, KEY_AMC_SESSION, Some("amc_secret_token_123")).unwrap();
        set_at(&path, KEY_GITHUB_PAT, Some("ghp_demo_secret_456")).unwrap();
        let disk_raw = fs::read_to_string(&path).unwrap();
        assert!(!disk_raw.contains("amc_secret_token_123"));
        assert!(!disk_raw.contains("ghp_demo_secret_456"));

        let loaded = read_all_at(&path).unwrap();
        assert_eq!(
            loaded.get(KEY_AMC_SESSION).map(String::as_str),
            Some("amc_secret_token_123")
        );
        assert_eq!(
            loaded.get(KEY_GITHUB_PAT).map(String::as_str),
            Some("ghp_demo_secret_456")
        );

        set_at(&path, KEY_GITHUB_PAT, None).unwrap();
        let after = read_all_at(&path).unwrap();
        assert!(!after.contains_key(KEY_GITHUB_PAT));
        assert!(after.contains_key(KEY_AMC_SESSION));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn hkdf_aes_gcm_envelope_matches_macos_format_and_rejects_tampering() {
        let ikm = b"E2C8B0F1-1234-5678-9ABC-DEF012345678";
        let plain = br#"{"values":{"auth.session_token":"amc_xyz"},"settled":[]}"#;
        let mut env = seal_hkdf_gcm(ikm, plain).unwrap();
        assert_eq!(env["version"], 1);
        let opened = unseal_hkdf_gcm(ikm, &env).unwrap();
        assert_eq!(&*opened, plain);

        // Wrong hardware UUID fails
        assert!(unseal_hkdf_gcm(b"OTHER-UUID", &env).is_err());
        // Tampered MAC fails
        env["mac"] = json!(STANDARD.encode([0u8; 16]));
        assert!(unseal_hkdf_gcm(ikm, &env).is_err());
    }
}
