//! Full AAB / APK static inspection and optional ADB / bundletool test-install runner.
//!
//! Pure-Rust ASN.1 DER + PKCS#7 SignedData signer certificate extraction
//! (mirrors `lib/app/modules/bundle_check/services/signing_certificate.dart`),
//! ELF 16 KB page-size alignment checks (`B08`), Flutter release & ABI checks (`B01..B12`),
//! and `.env` / secret leak checks (`E00..E06`).

use crate::Result;
use amc_core::tools_core::{
    BundleCheckItem, BundleReport, BundleSignerInfo, CheckStatus, SIXTEEN_KB,
    contains_private_key_material, format_bytes, is_non_prod_url_value, is_suspicious_secret_asset,
    mask_env_value, normalize_fingerprint, parse_elf_header, parse_env_text,
};
use ring::digest;
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::Read,
    path::{Path, PathBuf},
    process::Stdio,
};

// ============================================================================
// Minimal ASN.1 DER & PKCS#7 SignedData Parser (zero external crates)
// ============================================================================

struct Der<'a> {
    tag: u8,
    encoded: &'a [u8],
    content: &'a [u8],
}

impl<'a> Der<'a> {
    fn read(src: &'a [u8], offset: usize) -> Result<Self> {
        if offset + 2 > src.len() {
            return Err("DER bị cắt dở.".into());
        }
        let tag = src[offset];
        let mut cursor = offset + 1;
        let first_len = src[cursor];
        cursor += 1;
        if first_len == 0x80 {
            return Err("DER độ dài không xác định chưa hỗ trợ.".into());
        }
        let length: usize = if first_len < 0x80 {
            usize::from(first_len)
        } else {
            let count = usize::from(first_len & 0x7f);
            if count > 4 || cursor + count > src.len() {
                return Err("Độ dài DER bất thường.".into());
            }
            let mut n = 0usize;
            for _ in 0..count {
                n = (n << 8) | usize::from(src[cursor]);
                cursor += 1;
            }
            n
        };
        let end = cursor
            .checked_add(length)
            .filter(|&e| e <= src.len())
            .ok_or("DER vượt giới hạn buffer.")?;
        Ok(Self {
            tag,
            encoded: &src[offset..end],
            content: &src[cursor..end],
        })
    }

    fn children(&self) -> Result<Vec<Der<'a>>> {
        let mut res = Vec::new();
        let mut cursor = 0;
        while cursor < self.content.len() {
            let child = Der::read(self.content, cursor)?;
            cursor += child.encoded.len();
            res.push(child);
        }
        Ok(res)
    }
}

fn format_colon_hex(bytes: &[u8]) -> String {
    bytes
        .iter()
        .map(|b| format!("{b:02X}"))
        .collect::<Vec<_>>()
        .join(":")
}

fn decode_oid(bytes: &[u8]) -> String {
    if bytes.is_empty() {
        return String::new();
    }
    let mut parts = vec![u64::from(bytes[0] / 40), u64::from(bytes[0] % 40)];
    let mut val = 0u64;
    for &b in &bytes[1..] {
        val = (val << 7) | u64::from(b & 0x7f);
        if b < 0x80 {
            parts.push(val);
            val = 0;
        }
    }
    parts
        .into_iter()
        .map(|n| n.to_string())
        .collect::<Vec<_>>()
        .join(".")
}

fn decode_der_text(node: &Der<'_>) -> String {
    match node.tag {
        0x1e => {
            // BMPString (UTF-16BE)
            let units: Vec<u16> = node
                .content
                .as_chunks::<2>()
                .0
                .iter()
                .map(|c| u16::from_be_bytes(*c))
                .collect();
            String::from_utf16_lossy(&units)
        }
        0x14 => node.content.iter().map(|&b| b as char).collect(),
        _ => String::from_utf8_lossy(node.content).into_owned(),
    }
}

fn decode_der_time(node: &Der<'_>) -> Option<String> {
    let s = std::str::from_utf8(node.content).ok()?.trim();
    if !s.ends_with('Z') || s.len() < 11 {
        return None;
    }
    let digits = &s[..s.len() - 1];
    let (year, rest) = if node.tag == 0x17 && digits.len() >= 10 {
        let yy: u32 = digits[0..2].parse().ok()?;
        (if yy >= 50 { 1900 + yy } else { 2000 + yy }, &digits[2..])
    } else if digits.len() >= 12 {
        (digits[0..4].parse::<u32>().ok()?, &digits[4..])
    } else {
        return None;
    };
    if rest.len() < 8 {
        return None;
    }
    Some(format!(
        "{year:04}-{}-{} {}:{}Z",
        &rest[0..2],
        &rest[2..4],
        &rest[4..6],
        &rest[6..8]
    ))
}

fn parse_x509_der(der: &[u8]) -> Result<BundleSignerInfo> {
    let cert = Der::read(der, 0)?;
    let cert_children = cert.children()?;
    let tbs = cert_children
        .first()
        .ok_or("Chứng chỉ thiếu TBSCertificate.")?;
    let fields = tbs.children()?;
    let shift = usize::from(fields.first().is_some_and(|f| f.tag == 0xa0));
    if fields.len() < shift + 6 {
        return Err("Chứng chỉ thiếu trường bắt buộc.".into());
    }
    let validity = fields[shift + 3].children().unwrap_or_default();
    let not_before = validity.first().and_then(decode_der_time);
    let not_after = validity.get(1).and_then(decode_der_time);

    let mut subject = BTreeMap::<&'static str, String>::new();
    for set in fields[shift + 4].children().unwrap_or_default() {
        for pair in set.children().unwrap_or_default() {
            let parts = pair.children().unwrap_or_default();
            if parts.len() < 2 || parts[0].tag != 0x06 {
                continue;
            }
            let key = match decode_oid(parts[0].content).as_str() {
                "2.5.4.3" => Some("CN"),
                "2.5.4.6" => Some("C"),
                "2.5.4.7" => Some("L"),
                "2.5.4.8" => Some("ST"),
                "2.5.4.10" => Some("O"),
                "2.5.4.11" => Some("OU"),
                _ => None,
            };
            if let Some(k) = key {
                subject
                    .entry(k)
                    .or_insert_with(|| decode_der_text(&parts[1]));
            }
        }
    }

    let order = ["CN", "OU", "O", "L", "ST", "C"];
    let subject_line = order
        .iter()
        .filter_map(|k| {
            subject
                .get(k)
                .filter(|v| !v.is_empty())
                .map(|v| format!("{k}={v}"))
        })
        .collect::<Vec<_>>()
        .join(", ");
    let common_name = subject.get("CN").cloned().unwrap_or_default();
    let sha256 = format_colon_hex(digest::digest(&digest::SHA256, cert.encoded).as_ref());
    let sha1 =
        format_colon_hex(digest::digest(&digest::SHA1_FOR_LEGACY_USE_ONLY, cert.encoded).as_ref());

    Ok(BundleSignerInfo {
        subject_line,
        is_android_debug: common_name == "Android Debug",
        common_name,
        sha256,
        sha1,
        not_before,
        not_after,
    })
}

pub fn parse_pkcs7_signer_certificate(block: &[u8]) -> Result<BundleSignerInfo> {
    let content_info = Der::read(block, 0)?;
    let ci_children = content_info.children()?;
    let wrapped = ci_children
        .iter()
        .find(|c| c.tag == 0xa0)
        .ok_or("Khối chữ ký không phải PKCS#7 SignedData.")?;
    let wrapped_children = wrapped.children()?;
    let signed_data = wrapped_children.first().ok_or("Khối chữ ký rỗng.")?;
    let sd_children = signed_data.children()?;
    let cert_set = sd_children
        .iter()
        .find(|c| c.tag == 0xa0)
        .ok_or("Khối chữ ký không mang chứng chỉ nào.")?;
    let certs = cert_set.children()?;
    if certs.is_empty() {
        return Err("Khối chữ ký không có chứng chỉ.".into());
    }
    let mut signer = &certs[0];
    if certs.len() > 1
        && let Some(signer_infos) = sd_children.last()
        && let Ok(sis) = signer_infos.children()
        && let Some(first_si) = sis.first()
        && let Ok(si_fields) = first_si.children()
        && let Some(ias) = si_fields.get(1)
        && let Ok(ias_fields) = ias.children()
        && let Some(target_serial) = ias_fields.get(1)
    {
        for cert in &certs {
            if let Ok(cc) = cert.children()
                && let Some(tbs) = cc.first()
                && let Ok(tf) = tbs.children()
            {
                let shift = usize::from(tf.first().is_some_and(|f| f.tag == 0xa0));
                if let Some(serial) = tf.get(shift)
                    && serial.content == target_serial.content
                {
                    signer = cert;
                    break;
                }
            }
        }
    }
    parse_x509_der(signer.encoded)
}

// ============================================================================
// Static Bundle (.aab / .apk) Inspector
// ============================================================================

fn sha256_file(path: &Path) -> Result<String> {
    let mut file = fs::File::open(path).map_err(|e| e.to_string())?;
    let mut ctx = digest::Context::new(&digest::SHA256);
    let mut buf = [0u8; 65536];
    loop {
        let n = file.read(&mut buf).map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        ctx.update(&buf[..n]);
    }
    Ok(ctx
        .finish()
        .as_ref()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect())
}

pub fn inspect_bundle(path: PathBuf, expected_sha256: &str) -> Result<BundleReport> {
    let meta = fs::metadata(&path).map_err(|e| format!("Không mở được tệp · {e}"))?;
    let file_size = meta.len();
    let sha256 = sha256_file(&path)?;

    let file = fs::File::open(&path).map_err(|e| e.to_string())?;
    let mut zip =
        zip::ZipArchive::new(file).map_err(|e| format!("Không đọc được ZIP/AAB · {e}"))?;
    let entry_count = zip.len();

    let mut has_bundle_config = false;
    let mut has_base_manifest = false;
    let mut has_apk_manifest = false;
    let mut unsafe_paths = 0usize;
    let mut modules_set = BTreeSet::<String>::new();
    let mut abis = BTreeMap::<String, usize>::new();
    let mut abi_bytes = BTreeMap::<String, u64>::new();
    let mut libflutter_abis = BTreeSet::<String>::new();
    let mut libapp_abis = BTreeSet::<String>::new();
    let mut has_kernel_blob = false;
    let mut has_r8_map = false;
    let mut has_debug_symbols = false;

    let mut unaligned_64_libs = Vec::<String>::new();
    let mut native_libs_sample = Vec::<String>::new();
    let mut signer: Option<BundleSignerInfo> = None;
    let mut signer_err: Option<String> = None;
    let mut env_files = Vec::<(String, BTreeMap<String, String>)>::new();
    let mut suspicious_assets = Vec::<String>::new();
    let mut text_secret_hits = Vec::<String>::new();
    let mut scanned_text_assets = 0usize;

    for i in 0..entry_count {
        let mut entry = zip.by_index(i).map_err(|e| e.to_string())?;
        if entry.enclosed_name().is_none() {
            unsafe_paths += 1;
        }
        let name = entry.name().to_string();
        let uncompressed = entry.size();

        if name == "BundleConfig.pb" {
            has_bundle_config = true;
        } else if name == "base/manifest/AndroidManifest.xml" {
            has_base_manifest = true;
        } else if name == "AndroidManifest.xml" {
            has_apk_manifest = true;
        } else if name == "BUNDLE-METADATA/com.android.tools.build.obfuscation/proguard.map" {
            has_r8_map = true;
        } else if name.starts_with("BUNDLE-METADATA/com.android.tools.build.debugsymbols/") {
            has_debug_symbols = true;
        }
        if name.ends_with("/flutter_assets/kernel_blob.bin") {
            has_kernel_blob = true;
        }

        // Modules: `<mod>/manifest/AndroidManifest.xml`
        let parts: Vec<&str> = name.split('/').collect();
        if parts.len() == 3 && parts[1] == "manifest" && parts[2] == "AndroidManifest.xml" {
            modules_set.insert(parts[0].to_string());
        }

        // Signature block: `META-INF/*.RSA|EC|DSA`
        if signer.is_none()
            && signer_err.is_none()
            && name.starts_with("META-INF/")
            && !name[9..].contains('/')
            && (name.ends_with(".RSA") || name.ends_with(".EC") || name.ends_with(".DSA"))
            && uncompressed <= 1024 * 1024
        {
            let mut buf = Vec::with_capacity(uncompressed as usize);
            if entry.read_to_end(&mut buf).is_ok() {
                match parse_pkcs7_signer_certificate(&buf) {
                    Ok(cert) => signer = Some(cert),
                    Err(e) => signer_err = Some(format!("Không đọc được {name}: {e}")),
                }
            }
        }

        // Native libraries (`<mod>/lib/<abi>/*.so` or `lib/<abi>/*.so`)
        if name.ends_with(".so") {
            let abi_opt = if parts.len() == 4 && parts[1] == "lib" {
                Some(parts[2])
            } else if parts.len() == 3 && parts[0] == "lib" {
                Some(parts[1])
            } else {
                None
            };
            if let Some(abi) = abi_opt {
                *abis.entry(abi.to_string()).or_default() += 1;
                *abi_bytes.entry(abi.to_string()).or_default() += uncompressed;
                let file_name = *parts.last().unwrap_or(&"");
                if file_name == "libflutter.so" {
                    libflutter_abis.insert(abi.to_string());
                } else if file_name == "libapp.so" {
                    libapp_abis.insert(abi.to_string());
                }
                // Check 16 KB ELF page alignment for 64-bit ABIs
                let mut prefix = [0u8; 16 * 1024];
                let mut read_total = 0usize;
                while read_total < prefix.len() {
                    match entry.read(&mut prefix[read_total..]) {
                        Ok(0) => break,
                        Ok(n) => read_total += n,
                        Err(_) => break,
                    }
                }
                let elf = parse_elf_header(&prefix[..read_total]);
                let align_label = match elf.as_ref().and_then(|e| e.min_load_alignment()) {
                    Some(a) if a >= SIXTEEN_KB => format!("{}KB", a / 1024),
                    Some(a) => {
                        if matches!(abi, "arm64-v8a" | "x86_64") {
                            unaligned_64_libs.push(format!("{name} (align {}B)", a));
                        }
                        format!("{}B (!)", a)
                    }
                    None => "?".into(),
                };
                if native_libs_sample.len() < 40 {
                    native_libs_sample.push(format!(
                        "{name} · {} · align {align_label}",
                        format_bytes(uncompressed)
                    ));
                }
            }
        }

        // Suspicious secret filenames
        if is_suspicious_secret_asset(&name) {
            suspicious_assets.push(name.clone());
        }

        // Bundled .env files inside flutter_assets
        if let Some((_, asset_rel)) = name.split_once("/assets/flutter_assets/") {
            let base_lower = asset_rel.rsplit('/').next().unwrap_or("").to_lowercase();
            if (base_lower.starts_with(".env") || base_lower.ends_with(".env"))
                && uncompressed <= 1024 * 1024
            {
                let mut buf = Vec::new();
                if entry.read_to_end(&mut buf).is_ok() {
                    let parsed = parse_env_text(&String::from_utf8_lossy(&buf));
                    env_files.push((asset_rel.to_string(), parsed));
                }
            }
        } else if (name.contains("/assets/") || name.starts_with("assets/"))
            && scanned_text_assets < 250
            && uncompressed > 0
            && uncompressed <= 256 * 1024
            && (name.ends_with(".json")
                || name.ends_with(".txt")
                || name.ends_with(".yaml")
                || name.ends_with(".yml")
                || name.ends_with(".properties")
                || name.ends_with(".pem"))
        {
            scanned_text_assets += 1;
            let mut buf = Vec::new();
            if entry.read_to_end(&mut buf).is_ok()
                && contains_private_key_material(&String::from_utf8_lossy(&buf))
            {
                text_secret_hits.push(name);
            }
        }
    }

    let is_aab = has_base_manifest || has_bundle_config;
    let mut modules: Vec<String> = modules_set.into_iter().collect();
    if let Some(pos) = modules.iter().position(|m| m == "base") {
        let base = modules.remove(pos);
        modules.insert(0, base);
    }

    // Build structured B01..B12 + E00..E06 check report
    let mut checks = Vec::new();

    // B01: Validity
    if is_aab && has_bundle_config && has_base_manifest && unsafe_paths == 0 {
        checks.push(BundleCheckItem {
            id: "B01".into(),
            status: CheckStatus::Pass,
            title: "Cấu trúc gói AAB hợp lệ".into(),
            detail: format!(
                "{} module ({}) · {} mục · {}",
                modules.len(),
                modules.join(", "),
                entry_count,
                format_bytes(file_size)
            ),
        });
    } else if has_apk_manifest && unsafe_paths == 0 {
        checks.push(BundleCheckItem {
            id: "B01".into(),
            status: CheckStatus::Info,
            title: "Tệp APK (không phải AAB)".into(),
            detail: format!(
                "Có AndroidManifest.xml · {} mục · {}. Google Play yêu cầu nộp .aab.",
                entry_count,
                format_bytes(file_size)
            ),
        });
    } else {
        checks.push(BundleCheckItem {
            id: "B01".into(),
            status: CheckStatus::Fail,
            title: "Cấu trúc gói không hợp lệ".into(),
            detail: format!(
                "BundleConfig: {has_bundle_config} · Manifest: {has_base_manifest} · Đường dẫn bất thường: {unsafe_paths}"
            ),
        });
    }

    // B04: Signature
    if let Some(err) = signer_err {
        checks.push(BundleCheckItem {
            id: "B04".into(),
            status: CheckStatus::Fail,
            title: "Chữ ký số".into(),
            detail: err,
        });
    } else if let Some(cert) = &signer {
        let norm_exp = normalize_fingerprint(expected_sha256);
        let status = if cert.is_android_debug || (!norm_exp.is_empty() && norm_exp != cert.sha256) {
            CheckStatus::Fail
        } else {
            CheckStatus::Pass
        };
        let extra = if cert.is_android_debug {
            "CẢNH BÁO: Ký bằng Android Debug keystore — CH Play sẽ từ chối!"
        } else if !norm_exp.is_empty() && norm_exp != cert.sha256 {
            "KHÔNG KHỚP với SHA-256 kỳ vọng!"
        } else if !norm_exp.is_empty() {
            "Khớp chính xác SHA-256 kỳ vọng."
        } else {
            "Chứng chỉ release hợp lệ."
        };
        checks.push(BundleCheckItem {
            id: "B04".into(),
            status,
            title: "Chữ ký số (PKCS#7)".into(),
            detail: format!(
                "{} · {} · SHA-256 {}",
                extra, cert.subject_line, cert.sha256
            ),
        });
    } else {
        checks.push(BundleCheckItem {
            id: "B04".into(),
            status: if is_aab {
                CheckStatus::Fail
            } else {
                CheckStatus::Warn
            },
            title: "Chữ ký số".into(),
            detail: if is_aab {
                "Không tìm thấy chữ ký META-INF/*.RSA|EC|DSA — gói AAB chưa được ký.".into()
            } else {
                "Không có chữ ký v1 trong META-INF (APK có thể chỉ ký v2/v3).".into()
            },
        });
    }

    // B06: Flutter release build check
    if !libflutter_abis.is_empty() || has_kernel_blob {
        if has_kernel_blob {
            checks.push(BundleCheckItem {
                id: "B06".into(),
                status: CheckStatus::Fail,
                title: "Flutter Release AOT".into(),
                detail: "Phát hiện kernel_blob.bin (build debug/JIT) trong flutter_assets!".into(),
            });
        } else if libflutter_abis != libapp_abis {
            checks.push(BundleCheckItem {
                id: "B06".into(),
                status: CheckStatus::Warn,
                title: "Flutter Release AOT".into(),
                detail: format!(
                    "ABI libflutter ({:?}) lệch ABI libapp ({:?}).",
                    libflutter_abis, libapp_abis
                ),
            });
        } else {
            checks.push(BundleCheckItem {
                id: "B06".into(),
                status: CheckStatus::Pass,
                title: "Flutter Release AOT".into(),
                detail: format!(
                    "Đã biên dịch AOT release (libapp.so trên {} ABI, không có kernel_blob.bin).",
                    libapp_abis.len()
                ),
            });
        }
    }

    // B07: ABI 64-bit parity
    let has_v7 = abis.contains_key("armeabi-v7a");
    let has_arm64 = abis.contains_key("arm64-v8a");
    let has_x86 = abis.contains_key("x86");
    let has_x86_64 = abis.contains_key("x86_64");
    if (has_v7 && !has_arm64) || (has_x86 && !has_x86_64) {
        checks.push(BundleCheckItem {
            id: "B07".into(),
            status: CheckStatus::Fail,
            title: "Kiến trúc ABI 64-bit".into(),
            detail: format!(
                "Thiếu bản 64-bit tương ứng (hiện có: {}). CH Play bắt buộc arm64-v8a.",
                abis.keys().cloned().collect::<Vec<_>>().join(", ")
            ),
        });
    } else if !abis.is_empty() {
        checks.push(BundleCheckItem {
            id: "B07".into(),
            status: CheckStatus::Pass,
            title: "Kiến trúc ABI 64-bit".into(),
            detail: abis
                .iter()
                .map(|(k, n)| format!("{k} ({n} .so · {})", format_bytes(abi_bytes[k])))
                .collect::<Vec<_>>()
                .join("  |  "),
        });
    }

    // B08: 16 KB page-size alignment check
    if !unaligned_64_libs.is_empty() {
        checks.push(BundleCheckItem {
            id: "B08".into(),
            status: CheckStatus::Warn,
            title: "Căn lề bộ nhớ 16 KB (Android 15+)".into(),
            detail: format!(
                "{} thư viện 64-bit chưa đạt p_align >= 16 KB: {}",
                unaligned_64_libs.len(),
                unaligned_64_libs
                    .iter()
                    .take(4)
                    .cloned()
                    .collect::<Vec<_>>()
                    .join(", ")
            ),
        });
    } else if has_arm64 || has_x86_64 {
        checks.push(BundleCheckItem {
            id: "B08".into(),
            status: CheckStatus::Pass,
            title: "Căn lề bộ nhớ 16 KB (Android 15+)".into(),
            detail: "Tất cả thư viện 64-bit (.so) đều đạt PT_LOAD >= 16 KB.".into(),
        });
    }

    // B12: Mapping & Debug Symbols
    checks.push(BundleCheckItem {
        id: "B12".into(),
        status: if has_r8_map {
            CheckStatus::Pass
        } else {
            CheckStatus::Info
        },
        title: "R8 Mapping & Native Symbols".into(),
        detail: format!(
            "proguard.map: {} · debugsymbols: {}",
            if has_r8_map { "Có" } else { "Không" },
            if has_debug_symbols { "Có" } else { "Không" }
        ),
    });

    // E00/E02: Bundled .env inspection (always masked)
    let mut env_preview = Vec::new();
    let mut non_prod_hits = Vec::new();
    let mut secret_env_keys = Vec::new();
    for (asset, kv) in &env_files {
        for (k, v) in kv {
            env_preview.push(format!("{asset} · {k} = {}", mask_env_value(v)));
            if is_non_prod_url_value(v) {
                non_prod_hits.push(format!("{k} ({asset})"));
            }
            let ku = k.to_uppercase();
            if !v.trim().is_empty()
                && (ku.contains("SECRET")
                    || ku.contains("PRIVATE")
                    || ku.contains("PASSWORD")
                    || ku.contains("SERVICE_ACCOUNT"))
            {
                secret_env_keys.push(format!("{k} ({asset})"));
            }
        }
    }
    if !env_files.is_empty() {
        checks.push(BundleCheckItem {
            id: "E02".into(),
            status: if non_prod_hits.is_empty() {
                CheckStatus::Pass
            } else {
                CheckStatus::Warn
            },
            title: "Kiểm tra môi trường (.env đóng gói)".into(),
            detail: if non_prod_hits.is_empty() {
                format!(
                    "{} tệp .env ({} biến), không thấy URL localhost/staging.",
                    env_files.len(),
                    env_preview.len()
                )
            } else {
                format!(
                    "Cảnh báo URL dev/staging/localhost: {}",
                    non_prod_hits.join(", ")
                )
            },
        });
    }

    // E06: Secret leaks
    if !suspicious_assets.is_empty() || !text_secret_hits.is_empty() || !secret_env_keys.is_empty()
    {
        let mut all = Vec::new();
        all.extend(suspicious_assets);
        all.extend(text_secret_hits);
        all.extend(secret_env_keys);
        checks.push(BundleCheckItem {
            id: "E06".into(),
            status: CheckStatus::Fail,
            title: "Rò rỉ khoá bí mật trong gói".into(),
            detail: format!(
                "Phát hiện {} mục nhạy cảm: {}",
                all.len(),
                all.into_iter().take(6).collect::<Vec<_>>().join(", ")
            ),
        });
    } else {
        checks.push(BundleCheckItem {
            id: "E06".into(),
            status: CheckStatus::Pass,
            title: "An toàn bí mật trong assets".into(),
            detail: "Không phát hiện keystore, private key PEM hay service-account JSON.".into(),
        });
    }

    Ok(BundleReport {
        file_path: path.display().to_string(),
        file_size,
        sha256,
        is_aab,
        entry_count,
        modules,
        abis,
        abi_bytes,
        signer,
        checks,
        env_preview,
        native_libs_sample,
    })
}

/// Installs an `.apk` directly via `adb install -r` or installs an `.aab` using `bundletool` if installed.
pub async fn test_install_bundle(
    bundle_path: PathBuf,
    serial: String,
    bundletool_jar: Option<PathBuf>,
) -> Result<String> {
    let adb = crate::cleaners::find_adb_binary().ok_or("Không tìm thấy lệnh `adb` trên máy.")?;
    let ext = bundle_path
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_lowercase();

    if ext == "apk" {
        let mut cmd = tokio::process::Command::new(&adb);
        if !serial.trim().is_empty() {
            cmd.args(["-s", serial.trim()]);
        }
        cmd.args(["install", "-r", "-d"])
            .arg(&bundle_path)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        #[cfg(windows)]
        cmd.creation_flags(0x08000000);
        let out = cmd.output().await.map_err(|e| format!("adb · {e}"))?;
        let text = format!(
            "{}\n{}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        )
        .trim()
        .to_string();
        return if out.status.success() {
            Ok(format!("Cài thử APK thành công!\n{text}"))
        } else {
            Err(format!("Cài thử APK thất bại:\n{text}"))
        };
    }

    // For .aab, search for bundletool jar
    let jar = bundletool_jar
        .filter(|p| p.is_file())
        .or_else(find_bundletool_jar)
        .ok_or("Cài thử .aab cần `bundletool.jar` (đặt biến môi trường BUNDLETOOL_JAR hoặc cài đặt qua Flutter AMC).")?;
    let apks_out = std::env::temp_dir().join(format!("amc_test_{}.apks", uuid::Uuid::new_v4()));

    let mut build_cmd = crate::tools::build_command("java");
    build_cmd
        .args(["-jar"])
        .arg(&jar)
        .args(["build-apks", "--overwrite", "--connected-device"])
        .arg(format!("--bundle={}", bundle_path.display()))
        .arg(format!("--output={}", apks_out.display()))
        .arg(format!("--adb={}", adb.display()))
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    if !serial.trim().is_empty() {
        build_cmd.arg(format!("--device-id={}", serial.trim()));
    }
    let build_out = build_cmd
        .output()
        .await
        .map_err(|e| format!("java/bundletool · {e}"))?;
    if !build_out.status.success() {
        let _ = fs::remove_file(&apks_out);
        return Err(format!(
            "bundletool build-apks lỗi:\n{}{}",
            String::from_utf8_lossy(&build_out.stdout),
            String::from_utf8_lossy(&build_out.stderr)
        ));
    }

    let mut install_cmd = crate::tools::build_command("java");
    install_cmd
        .args(["-jar"])
        .arg(&jar)
        .args(["install-apks", "--allow-downgrade"])
        .arg(format!("--apks={}", apks_out.display()))
        .arg(format!("--adb={}", adb.display()))
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    if !serial.trim().is_empty() {
        install_cmd.arg(format!("--device-id={}", serial.trim()));
    }
    let install_out = install_cmd
        .output()
        .await
        .map_err(|e| format!("bundletool install · {e}"))?;
    let _ = fs::remove_file(&apks_out);

    let text = format!(
        "{}\n{}",
        String::from_utf8_lossy(&install_out.stdout),
        String::from_utf8_lossy(&install_out.stderr)
    )
    .trim()
    .to_string();
    if install_out.status.success() {
        Ok(format!("Cài thử AAB qua bundletool thành công!\n{text}"))
    } else {
        Err(format!("Cài thử AAB thất bại:\n{text}"))
    }
}

pub fn find_bundletool_jar() -> Option<PathBuf> {
    if let Ok(env_p) = std::env::var("BUNDLETOOL_JAR") {
        let p = PathBuf::from(env_p.trim());
        if p.is_file() {
            return Some(p);
        }
    }
    if let Some(local) = dirs::data_local_dir() {
        for rel in [
            "app_management_center/bundle_check/bundletool-all-1.18.3.jar",
            "amc-rust/bundletool-all-1.18.3.jar",
        ] {
            let p = local.join(rel);
            if p.is_file() {
                return Some(p);
            }
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use zip::write::SimpleFileOptions;

    #[test]
    fn inspects_synthetic_aab_with_16kb_elf_and_env_leak_detection() {
        let path = std::env::temp_dir().join(format!("amc_test_{}.aab", uuid::Uuid::new_v4()));
        {
            let file = fs::File::create(&path).unwrap();
            let mut zw = zip::ZipWriter::new(file);
            let opts = SimpleFileOptions::default();
            zw.start_file("BundleConfig.pb", opts).unwrap();
            zw.write_all(b"cfg").unwrap();
            zw.start_file("base/manifest/AndroidManifest.xml", opts)
                .unwrap();
            zw.write_all(b"manifest").unwrap();

            // 64-bit ELF with 16KB align
            let mut elf = vec![0u8; 64 + 56];
            elf[0..4].copy_from_slice(b"\x7fELF");
            elf[4] = 2;
            elf[5] = 1;
            elf[0x20..0x28].copy_from_slice(&(64u64).to_le_bytes());
            elf[0x36..0x38].copy_from_slice(&(56u16).to_le_bytes());
            elf[0x38..0x3a].copy_from_slice(&(1u16).to_le_bytes());
            elf[64..68].copy_from_slice(&(1u32).to_le_bytes());
            elf[64 + 0x30..64 + 0x38].copy_from_slice(&(16384u64).to_le_bytes());
            zw.start_file("base/lib/arm64-v8a/libflutter.so", opts)
                .unwrap();
            zw.write_all(&elf).unwrap();
            zw.start_file("base/lib/arm64-v8a/libapp.so", opts).unwrap();
            zw.write_all(&elf).unwrap();

            // Bundled .env with staging URL
            zw.start_file("base/assets/flutter_assets/.env", opts)
                .unwrap();
            zw.write_all(b"API_URL=https://api.staging.example.com\nSECRET_KEY=supersecret\n")
                .unwrap();
            zw.finish().unwrap();
        }

        let report = inspect_bundle(path.clone(), "").unwrap();
        assert!(report.is_aab);
        assert_eq!(report.modules, vec!["base"]);
        assert_eq!(report.abis.get("arm64-v8a"), Some(&2));
        // B01 pass, B06 pass, B08 pass, E02 warn (staging URL), E06 fail (SECRET_KEY)
        assert!(
            report
                .checks
                .iter()
                .any(|c| c.id == "B01" && c.status == CheckStatus::Pass)
        );
        assert!(
            report
                .checks
                .iter()
                .any(|c| c.id == "B06" && c.status == CheckStatus::Pass)
        );
        assert!(
            report
                .checks
                .iter()
                .any(|c| c.id == "B08" && c.status == CheckStatus::Pass)
        );
        assert!(
            report
                .checks
                .iter()
                .any(|c| c.id == "E02" && c.status == CheckStatus::Warn)
        );
        assert!(
            report
                .checks
                .iter()
                .any(|c| c.id == "E06" && c.status == CheckStatus::Fail)
        );
        // Masked value never reveals raw secret
        assert!(
            report
                .env_preview
                .iter()
                .all(|line| !line.contains("supersecret"))
        );

        let _ = fs::remove_file(&path);
    }
}
