//! Byte-exact cryptography for:
//! 1. E2E Safe Share links (`amc-share.v1`) — interoperable with Flutter & `cloudflare/amc-api/src/sharePage.html`
//! 2. Team QA Vault (`qav1:`) — interoperable with Flutter QA Vault & `cloudflare/amc-api/src/qaVault.ts`
//! 3. Project ZIP Kit export

use crate::Result;
use amc_core::security::{
    QA_KDF_ITERATIONS, QA_KDF_MEMORY_KIB, QA_KDF_PARALLELISM, QA_VAULT_CHECK_PLAINTEXT,
    QA_VAULT_MIN_PASSPHRASE_LEN, QaVaultKdf, QaVaultMeta, SAFE_SHARE_ITERATIONS,
    SAFE_SHARE_MAX_PLAIN_BYTES, SafeItemRecord, build_project_kit, validate_share_password,
};
use argon2::{Algorithm, Argon2, Params, Version};
use base64::{
    Engine,
    engine::general_purpose::{STANDARD, URL_SAFE, URL_SAFE_NO_PAD},
};
use ring::{
    aead, digest, hkdf, pbkdf2,
    rand::{SecureRandom, SystemRandom},
};
use serde_json::Value;
use std::{fs::File, io::Write, num::NonZeroU32, path::Path};
use zeroize::Zeroizing;

const SHARE_CONTEXT_PREFIX: &str = "amc-share.v1:";

fn random_bytes<const N: usize>() -> Result<[u8; N]> {
    let mut out = [0u8; N];
    SystemRandom::new()
        .fill(&mut out)
        .map_err(|_| "Lỗi nguồn ngẫu nhiên")?;
    Ok(out)
}

/// Generates a 16-char readable ASCII password suitable for E2E share links.
pub fn generate_share_password() -> Result<String> {
    const ALPHABET: &[u8] = b"23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";
    let bytes = random_bytes::<16>()?;
    let mut out = String::with_capacity(19);
    for (i, b) in bytes.iter().enumerate() {
        if i > 0 && i % 4 == 0 {
            out.push('-');
        }
        out.push(ALPHABET[(*b as usize) % ALPHABET.len()] as char);
    }
    Ok(out)
}

struct Key32;
impl hkdf::KeyType for Key32 {
    fn len(&self) -> usize {
        32
    }
}

type ShareKeyPair = (Zeroizing<[u8; 32]>, Zeroizing<[u8; 32]>);

fn derive_share_keys(
    id: &str,
    secret: &[u8],
    password: &str,
    salt: &[u8],
    iterations: u32,
) -> Result<ShareKeyPair> {
    let mut ikm = Zeroizing::new(Vec::with_capacity(secret.len() + 32));
    ikm.extend_from_slice(secret);
    if !salt.is_empty() {
        let iters = NonZeroU32::new(iterations).ok_or("Số vòng KDF không hợp lệ")?;
        let mut stretched = Zeroizing::new([0u8; 32]);
        pbkdf2::derive(
            pbkdf2::PBKDF2_HMAC_SHA256,
            iters,
            salt,
            password.as_bytes(),
            stretched.as_mut(),
        );
        ikm.extend_from_slice(stretched.as_ref());
    }
    let context = format!("{SHARE_CONTEXT_PREFIX}{id}");
    let prk = hkdf::Salt::new(hkdf::HKDF_SHA256, context.as_bytes()).extract(&ikm);

    let mut enc = Zeroizing::new([0u8; 32]);
    prk.expand(&[b"enc"], Key32)
        .map_err(|_| "Lỗi dẫn xuất encKey")?
        .fill(enc.as_mut())
        .map_err(|_| "Lỗi ghi encKey")?;

    let mut access = Zeroizing::new([0u8; 32]);
    prk.expand(&[b"access"], Key32)
        .map_err(|_| "Lỗi dẫn xuất accessKey")?
        .fill(access.as_mut())
        .map_err(|_| "Lỗi ghi accessKey")?;

    Ok((enc, access))
}

/// Computes `base64url_nopad(SHA-256(UTF-8(base64url_nopad(accessKey))))`.
pub fn share_access_hash(access_b64url: &str) -> String {
    let hash = digest::digest(&digest::SHA256, access_b64url.as_bytes());
    URL_SAFE_NO_PAD.encode(hash.as_ref())
}

#[derive(Debug, Clone)]
pub struct SealedShare {
    pub id: String,
    pub secret: String,
    pub ciphertext: String,
    pub access_hash: String,
    pub password_salt: String,
    pub kdf_iterations: u32,
}

impl SealedShare {
    pub fn full_link(&self, page_url: &str) -> String {
        format!("{page_url}#{}", self.secret)
    }
}

pub fn seal_share(payload: &Value, password: &str, iterations: u32) -> Result<SealedShare> {
    if !password.is_empty() {
        validate_share_password(password).map_err(str::to_string)?;
    }
    let plain = Zeroizing::new(serde_json::to_vec(payload).map_err(|e| e.to_string())?);
    if plain.len() > SAFE_SHARE_MAX_PLAIN_BYTES {
        return Err(
            "Nội dung lớn hơn giới hạn 1 MB của link chia sẻ. Bỏ bớt mục hoặc xuất file ZIP."
                .into(),
        );
    }
    let id_bytes = random_bytes::<16>()?;
    let id = URL_SAFE_NO_PAD.encode(id_bytes);
    let secret_bytes = Zeroizing::new(random_bytes::<32>()?);
    let (salt_bytes, kdf_iterations) = if password.is_empty() {
        (Vec::new(), 0)
    } else {
        (
            random_bytes::<16>()?.to_vec(),
            if iterations == 0 {
                SAFE_SHARE_ITERATIONS
            } else {
                iterations
            },
        )
    };

    let (enc_key, access_key) = derive_share_keys(
        &id,
        secret_bytes.as_ref(),
        password,
        &salt_bytes,
        kdf_iterations,
    )?;

    let nonce = random_bytes::<12>()?;
    let cipher = aead::LessSafeKey::new(
        aead::UnboundKey::new(&aead::AES_256_GCM, enc_key.as_ref())
            .map_err(|_| "Lỗi khởi tạo AES-256-GCM")?,
    );
    let context = format!("{SHARE_CONTEXT_PREFIX}{id}");
    let mut ct = Zeroizing::new(plain.to_vec());
    let tag = cipher
        .seal_in_place_separate_tag(
            aead::Nonce::assume_unique_for_key(nonce),
            aead::Aad::from(context.as_bytes()),
            &mut ct,
        )
        .map_err(|_| "Mã hóa link chia sẻ thất bại")?;

    let mut combined = Vec::with_capacity(12 + ct.len() + 16);
    combined.extend_from_slice(&nonce);
    combined.extend_from_slice(&ct);
    combined.extend_from_slice(tag.as_ref());

    let access_b64 = URL_SAFE_NO_PAD.encode(access_key.as_ref());
    let access_hash = share_access_hash(&access_b64);

    Ok(SealedShare {
        id,
        secret: URL_SAFE_NO_PAD.encode(secret_bytes.as_ref()),
        ciphertext: URL_SAFE_NO_PAD.encode(&combined),
        access_hash,
        password_salt: if salt_bytes.is_empty() {
            String::new()
        } else {
            URL_SAFE_NO_PAD.encode(&salt_bytes)
        },
        kdf_iterations,
    })
}

pub fn derive_share_access(
    id: &str,
    secret_b64url: &str,
    password: &str,
    password_salt_b64url: &str,
    kdf_iterations: u32,
) -> Result<String> {
    let secret = URL_SAFE_NO_PAD
        .decode(secret_b64url.trim())
        .map_err(|_| "Khoá fragment trong link không hợp lệ")?;
    let salt = if password_salt_b64url.is_empty() {
        Vec::new()
    } else {
        URL_SAFE_NO_PAD
            .decode(password_salt_b64url.trim())
            .map_err(|_| "Salt mật khẩu không hợp lệ")?
    };
    let (_, access_key) = derive_share_keys(id, &secret, password, &salt, kdf_iterations)?;
    Ok(URL_SAFE_NO_PAD.encode(access_key.as_ref()))
}

pub fn open_share(
    id: &str,
    secret_b64url: &str,
    ciphertext_b64url: &str,
    password: &str,
    password_salt_b64url: &str,
    kdf_iterations: u32,
) -> Result<Value> {
    let secret = URL_SAFE_NO_PAD
        .decode(secret_b64url.trim())
        .map_err(|_| "Khoá fragment trong link không hợp lệ")?;
    let salt = if password_salt_b64url.is_empty() {
        Vec::new()
    } else {
        URL_SAFE_NO_PAD
            .decode(password_salt_b64url.trim())
            .map_err(|_| "Salt mật khẩu không hợp lệ")?
    };
    let raw = URL_SAFE_NO_PAD
        .decode(ciphertext_b64url.trim())
        .map_err(|_| "Ciphertext không hợp lệ")?;
    if raw.len() < 12 + 16 {
        return Err("Ciphertext bị cắt ngắn".into());
    }
    let (enc_key, _) = derive_share_keys(id, &secret, password, &salt, kdf_iterations)?;
    let cipher = aead::LessSafeKey::new(
        aead::UnboundKey::new(&aead::AES_256_GCM, enc_key.as_ref())
            .map_err(|_| "Lỗi khởi tạo AES-256-GCM")?,
    );
    let nonce =
        aead::Nonce::try_assume_unique_for_key(&raw[..12]).map_err(|_| "Nonce không hợp lệ")?;
    let context = format!("{SHARE_CONTEXT_PREFIX}{id}");
    let mut buf = Zeroizing::new(raw[12..].to_vec());
    let plain_len = cipher
        .open_in_place(nonce, aead::Aad::from(context.as_bytes()), &mut buf)
        .map_err(|_| "Sai khoá hoặc mật khẩu của link.")?
        .len();
    buf.truncate(plain_len);
    serde_json::from_slice(&buf).map_err(|e| format!("Nội dung JSON không hợp lệ · {e}"))
}

// --- Team QA Vault Cryptography (`qav1:<padded_b64url_nonce>:<padded_b64url_ct>:<padded_b64url_mac>`) ---

pub type QaKey = Zeroizing<[u8; 32]>;

pub fn qa_encode_key(key: &QaKey) -> String {
    URL_SAFE.encode(key.as_ref())
}

pub fn qa_decode_key(raw: &str) -> Result<QaKey> {
    let bytes = URL_SAFE
        .decode(raw.trim())
        .or_else(|_| URL_SAFE_NO_PAD.decode(raw.trim()))
        .map_err(|_| "Khoá QA Vault đã lưu không hợp lệ")?;
    if bytes.len() != 32 {
        return Err("Độ dài khoá QA Vault phải là 32 byte".into());
    }
    let mut key = Zeroizing::new([0u8; 32]);
    key.copy_from_slice(&bytes);
    Ok(key)
}

pub fn qa_derive_key(passphrase: &str, salt: &[u8], kdf: &QaVaultKdf) -> Result<QaKey> {
    if kdf.algorithm != "argon2id"
        || !(8..=1_048_576).contains(&kdf.memory_kib)
        || !(1..=20).contains(&kdf.iterations)
        || !(1..=16).contains(&kdf.parallelism)
    {
        return Err("Tham số KDF của QA Vault không hợp lệ".into());
    }
    let params = Params::new(kdf.memory_kib, kdf.iterations, kdf.parallelism, Some(32))
        .map_err(|_| "Không tạo được tham số Argon2id")?;
    let mut key = Zeroizing::new([0u8; 32]);
    Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        .hash_password_into(passphrase.as_bytes(), salt, key.as_mut())
        .map_err(|_| "Dẫn xuất khoá Argon2id thất bại")?;
    Ok(key)
}

pub fn qa_encrypt(key: &QaKey, plaintext: &str) -> Result<String> {
    let nonce = random_bytes::<12>()?;
    let cipher = aead::LessSafeKey::new(
        aead::UnboundKey::new(&aead::AES_256_GCM, key.as_ref())
            .map_err(|_| "Lỗi khởi tạo AES-256-GCM")?,
    );
    let mut buf = Zeroizing::new(plaintext.as_bytes().to_vec());
    let tag = cipher
        .seal_in_place_separate_tag(
            aead::Nonce::assume_unique_for_key(nonce),
            aead::Aad::empty(),
            &mut buf,
        )
        .map_err(|_| "Mã hóa QA Vault thất bại")?;
    // Flutter `VaultCipher` uses Dart `base64UrlEncode` (WITH `=` padding).
    Ok(format!(
        "qav1:{}:{}:{}",
        URL_SAFE.encode(nonce),
        URL_SAFE.encode(&*buf),
        URL_SAFE.encode(tag.as_ref())
    ))
}

pub fn qa_decrypt(key: &QaKey, encoded: &str) -> Result<Zeroizing<String>> {
    let parts: Vec<&str> = encoded.trim().split(':').collect();
    if parts.len() != 4 || parts[0] != "qav1" {
        return Err("Định dạng ciphertext QA Vault không hợp lệ (cần tiền tố qav1:)".into());
    }
    let decode_part = |s: &str| {
        URL_SAFE
            .decode(s)
            .or_else(|_| URL_SAFE_NO_PAD.decode(s))
            .map_err(|_| "Base64url trong qav1 không hợp lệ".to_string())
    };
    let nonce_bytes = decode_part(parts[1])?;
    let ct = decode_part(parts[2])?;
    let mac = decode_part(parts[3])?;
    let cipher = aead::LessSafeKey::new(
        aead::UnboundKey::new(&aead::AES_256_GCM, key.as_ref())
            .map_err(|_| "Lỗi khởi tạo AES-256-GCM")?,
    );
    let nonce = aead::Nonce::try_assume_unique_for_key(&nonce_bytes)
        .map_err(|_| "Nonce QA Vault không hợp lệ")?;
    let mut buf = Zeroizing::new(Vec::with_capacity(ct.len() + mac.len()));
    buf.extend_from_slice(&ct);
    buf.extend_from_slice(&mac);
    let plain_len = cipher
        .open_in_place(nonce, aead::Aad::empty(), &mut buf)
        .map_err(|_| "Sai mật khẩu QA Vault hoặc dữ liệu đã bị sửa.")?
        .len();
    buf.truncate(plain_len);
    String::from_utf8(buf.to_vec())
        .map(Zeroizing::new)
        .map_err(|_| "Nội dung QA Vault không phải UTF-8".into())
}

pub fn qa_create_meta(
    passphrase: &str,
    created_by: &str,
    created_at: &str,
) -> Result<(QaVaultMeta, QaKey)> {
    if passphrase.chars().count() < QA_VAULT_MIN_PASSPHRASE_LEN {
        return Err(format!(
            "Mật khẩu Team QA Vault cần ít nhất {QA_VAULT_MIN_PASSPHRASE_LEN} ký tự."
        ));
    }
    let salt = random_bytes::<16>()?;
    let kdf = QaVaultKdf {
        algorithm: "argon2id".into(),
        memory_kib: QA_KDF_MEMORY_KIB,
        iterations: QA_KDF_ITERATIONS,
        parallelism: QA_KDF_PARALLELISM,
    };
    let key = qa_derive_key(passphrase, &salt, &kdf)?;
    let check = qa_encrypt(&key, QA_VAULT_CHECK_PLAINTEXT)?;
    Ok((
        QaVaultMeta {
            version: 1,
            salt: URL_SAFE.encode(salt),
            kdf,
            check,
            created_by: created_by.to_string(),
            created_at: created_at.to_string(),
        },
        key,
    ))
}

pub fn qa_unlock_with_passphrase(passphrase: &str, meta: &QaVaultMeta) -> Result<QaKey> {
    if meta.version != 1 {
        return Err("Phiên bản Team QA Vault không được hỗ trợ".into());
    }
    let salt = URL_SAFE
        .decode(meta.salt.trim())
        .or_else(|_| URL_SAFE_NO_PAD.decode(meta.salt.trim()))
        .map_err(|_| "Salt QA Vault không hợp lệ")?;
    let key = qa_derive_key(passphrase, &salt, &meta.kdf)?;
    qa_verify_key(&key, meta)?;
    Ok(key)
}

pub fn qa_verify_key(key: &QaKey, meta: &QaVaultMeta) -> Result<()> {
    let check = qa_decrypt(key, &meta.check)?;
    if check.as_str() != QA_VAULT_CHECK_PLAINTEXT {
        return Err("Sai mật khẩu Team QA Vault.".into());
    }
    Ok(())
}

// --- Local Project ZIP Kit Exporter ---

pub fn export_project_zip(
    dest_path: &Path,
    project: &str,
    items: &[SafeItemRecord],
    include_notes: bool,
) -> Result<usize> {
    let kit = build_project_kit(project, items, include_notes, false);
    let file = File::create(dest_path).map_err(|e| e.to_string())?;
    let mut writer = zip::ZipWriter::new(file);
    let opts = zip::write::SimpleFileOptions::default()
        .compression_method(zip::CompressionMethod::Deflated);

    let mut written = 0usize;
    writer
        .start_file(format!("{}/README.txt", kit.folder), opts)
        .map_err(|e| e.to_string())?;
    writer
        .write_all(kit.readme_text.as_bytes())
        .map_err(|e| e.to_string())?;
    written += 1;

    if let Some(sec) = &kit.secrets_text {
        writer
            .start_file(format!("{}/secrets.txt", kit.folder), opts)
            .map_err(|e| e.to_string())?;
        writer
            .write_all(sec.as_bytes())
            .map_err(|e| e.to_string())?;
        written += 1;
    }

    for placement in &kit.placements {
        if placement.rel_path == "secrets.txt" {
            continue;
        }
        let bytes = if placement.item.kind == "file" {
            STANDARD
                .decode(placement.item.secret.trim())
                .unwrap_or_else(|_| placement.item.secret.as_bytes().to_vec())
        } else {
            placement.item.secret.as_bytes().to_vec()
        };
        writer
            .start_file(format!("{}/{}", kit.folder, placement.rel_path), opts)
            .map_err(|e| e.to_string())?;
        writer.write_all(&bytes).map_err(|e| e.to_string())?;
        written += 1;
    }

    writer.finish().map_err(|e| e.to_string())?;
    Ok(written)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    /// Verbatim shared vector pinned across Flutter (`test/safe_share_test.dart`),
    /// Cloudflare Worker (`cloudflare/amc-api/src/sharePage.html` & `test/api.test.ts`),
    /// and now AMC Rust!
    #[test]
    fn opens_exact_flutter_and_worker_share_test_vector() {
        let id = "HGW-FZJe6hd71He22BrlUA";
        let secret = "BUjd8zykgy2SfDRVaT6o0ortQKuGtIImb65ahvhaZ3s";
        let ciphertext = "y5z3ieEzK4sQDZjQVpoclOJXOSvwH1y7PcRmLOZ34H4QXc-Riqdzb8-DxxUWth7B-l7PM8dcAHgoYVUk3WAbPwki8Qe1mflHIIrgfOYGskihzKvte2xEtK45mQzP9Zk2";
        let expected_access = "zsbkx9-SW66jizZa8JhTx7y9Z1OZbQrjU8cX6c4XRgo";
        let expected_hash = "PAaCOW2JQecbbNhHnh3lkOGga25FlKq341DlBVqzj-Y";
        let password_salt = "dSU7QM9nq5lVIOYkqv3jPQ";
        let password = "Correct-Horse-9";

        let access = derive_share_access(id, secret, password, password_salt, 100_000).unwrap();
        assert_eq!(access, expected_access);
        assert_eq!(share_access_hash(&access), expected_hash);

        let opened = open_share(id, secret, ciphertext, password, password_salt, 100_000).unwrap();
        assert_eq!(
            opened,
            json!({
                "v": 1,
                "kind": "apiKey",
                "title": "Khoá thử",
                "secret": "sk_live_123"
            })
        );
    }

    #[test]
    fn share_seal_and_open_with_and_without_password() {
        let payload = json!({"v": 1, "kind": "password", "title": "Admin", "secret": "s3cr3t"});
        let sealed = seal_share(&payload, "Open-Sesame-42", 100_000).unwrap();
        assert_eq!(sealed.id.len(), 22);
        assert_eq!(sealed.secret.len(), 43);
        assert_eq!(sealed.access_hash.len(), 43);
        assert_eq!(sealed.password_salt.len(), 22);
        let opened = open_share(
            &sealed.id,
            &sealed.secret,
            &sealed.ciphertext,
            "Open-Sesame-42",
            &sealed.password_salt,
            sealed.kdf_iterations,
        )
        .unwrap();
        assert_eq!(opened, payload);
        // Wrong password must fail
        assert!(
            open_share(
                &sealed.id,
                &sealed.secret,
                &sealed.ciphertext,
                "Wrong-Pass-99",
                &sealed.password_salt,
                sealed.kdf_iterations,
            )
            .is_err()
        );
        // Wrong ID (AAD mismatch) must fail
        assert!(
            open_share(
                "AAAAAAAAAAAAAAAAAAAAAA",
                &sealed.secret,
                &sealed.ciphertext,
                "Open-Sesame-42",
                &sealed.password_salt,
                sealed.kdf_iterations,
            )
            .is_err()
        );

        // Passwordless share
        let no_pw = seal_share(&payload, "", 0).unwrap();
        assert!(no_pw.password_salt.is_empty());
        assert_eq!(no_pw.kdf_iterations, 0);
        let opened2 = open_share(&no_pw.id, &no_pw.secret, &no_pw.ciphertext, "", "", 0).unwrap();
        assert_eq!(opened2, payload);
    }

    #[test]
    fn qa_vault_qav1_padded_roundtrip() {
        let (meta, key) = qa_create_meta(
            "Correct-Passphrase-12",
            "admin@amc.test",
            "2026-12-26T00:00:00Z",
        )
        .unwrap();
        assert!(meta.check.starts_with("qav1:"));
        assert!(meta.salt.ends_with('=')); // Dart padded base64url for 16 bytes -> 24 chars with `==`

        let unlocked = qa_unlock_with_passphrase("Correct-Passphrase-12", &meta).unwrap();
        assert_eq!(qa_encode_key(&unlocked), qa_encode_key(&key));
        assert!(qa_unlock_with_passphrase("Wrong-Passphrase-12", &meta).is_err());

        let ct = qa_encrypt(&unlocked, r#"{"username":"qa","password":"123"}"#).unwrap();
        assert!(ct.starts_with("qav1:"));
        let clear = qa_decrypt(&unlocked, &ct).unwrap();
        assert_eq!(clear.as_str(), r#"{"username":"qa","password":"123"}"#);
    }
}
