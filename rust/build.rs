//! Embeds `windows/runner/resources/app_icon.ico` into the Windows `.exe` as a
//! native Win32 resource (`RT_GROUP_ICON` ID 1 + `RT_ICON` frames) with zero
//! external crates so `--locked` stays intact and Explorer / Taskbar / Alt+Tab
//! always show the AMC icon.

use std::{env, fs, path::PathBuf};

fn main() {
    let target_os = env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    let target_env = env::var("CARGO_CFG_TARGET_ENV").unwrap_or_default();
    if target_os != "windows" || target_env != "msvc" {
        return;
    }

    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let ico_path = manifest_dir.join("../windows/runner/resources/app_icon.ico");
    println!("cargo:rerun-if-changed={}", ico_path.display());

    let Ok(ico_bytes) = fs::read(&ico_path) else {
        println!(
            "cargo:warning=AMC icon not found at {}; skipping Windows resource embed",
            ico_path.display()
        );
        return;
    };

    match build_icon_res(&ico_bytes) {
        Ok(res_bytes) => {
            let out_dir = PathBuf::from(env::var("OUT_DIR").unwrap());
            let res_path = out_dir.join("amc_icon.res");
            if let Err(e) = fs::write(&res_path, res_bytes) {
                println!("cargo:warning=Failed to write {}: {e}", res_path.display());
                return;
            }
            println!("cargo:rustc-link-arg-bins={}", res_path.display());
        }
        Err(e) => {
            println!("cargo:warning=Failed to build Windows icon resource: {e}");
        }
    }
}

fn read_u16(bytes: &[u8], off: usize) -> Result<u16, String> {
    let slice = bytes
        .get(off..off + 2)
        .ok_or_else(|| format!("Unexpected EOF reading u16 at {off}"))?;
    Ok(u16::from_le_bytes([slice[0], slice[1]]))
}

fn read_u32(bytes: &[u8], off: usize) -> Result<u32, String> {
    let slice = bytes
        .get(off..off + 4)
        .ok_or_else(|| format!("Unexpected EOF reading u32 at {off}"))?;
    Ok(u32::from_le_bytes([slice[0], slice[1], slice[2], slice[3]]))
}

/// Writes a Win32 32-bit `.res` binary file containing all `RT_ICON` (3)
/// entries and `RT_GROUP_ICON` (14) ID 1 from a standard `.ico` file.
fn build_icon_res(ico: &[u8]) -> Result<Vec<u8>, String> {
    if ico.len() < 6 {
        return Err("ICO file too short".into());
    }
    let reserved = read_u16(ico, 0)?;
    let ico_type = read_u16(ico, 2)?;
    let count = read_u16(ico, 4)? as usize;
    if reserved != 0 || ico_type != 1 || count == 0 {
        return Err(format!(
            "Invalid ICO header (reserved={reserved}, type={ico_type}, count={count})"
        ));
    }
    if ico.len() < 6 + count * 16 {
        return Err("ICO directory truncated".into());
    }

    let mut out = Vec::with_capacity(ico.len() + 512);
    // 1. Mandatory 32-byte empty 32-bit RES header marker
    push_res_entry(&mut out, 0, 0, 0, 0, &[]);

    // 2. Build GRPICONDIR (6 bytes header + 14 bytes per icon) & emit each RT_ICON
    let mut grp = Vec::with_capacity(6 + count * 14);
    grp.extend_from_slice(&0u16.to_le_bytes());
    grp.extend_from_slice(&1u16.to_le_bytes());
    grp.extend_from_slice(&(count as u16).to_le_bytes());

    for i in 0..count {
        let entry_off = 6 + i * 16;
        let bytes_in_res = read_u32(ico, entry_off + 8)? as usize;
        let image_off = read_u32(ico, entry_off + 12)? as usize;
        let end = image_off
            .checked_add(bytes_in_res)
            .ok_or("ICO image offset overflow")?;
        let frame = ico
            .get(image_off..end)
            .ok_or_else(|| format!("ICO frame {i} out of bounds"))?;
        let icon_id = (i + 1) as u16;

        // RT_ICON = 3
        push_res_entry(&mut out, 3, icon_id, 0x1010, 0x0409, frame);

        // GRPICONDIRENTRY: first 12 bytes identical to ICONDIRENTRY, then u16 icon_id
        grp.extend_from_slice(&ico[entry_off..entry_off + 12]);
        grp.extend_from_slice(&icon_id.to_le_bytes());
    }

    // 3. Emit RT_GROUP_ICON = 14 with lowest numeric ID = 1 (Explorer/Taskbar default icon)
    push_res_entry(&mut out, 14, 1, 0x1030, 0x0409, &grp);

    Ok(out)
}

fn push_res_entry(
    out: &mut Vec<u8>,
    type_id: u16,
    name_id: u16,
    mem_flags: u16,
    lang_id: u16,
    data: &[u8],
) {
    // 32-byte RESOURCEHEADER for numeric TYPE + numeric NAME
    out.extend_from_slice(&(data.len() as u32).to_le_bytes()); // DataSize
    out.extend_from_slice(&32u32.to_le_bytes()); // HeaderSize
    out.extend_from_slice(&0xFFFFu16.to_le_bytes());
    out.extend_from_slice(&type_id.to_le_bytes());
    out.extend_from_slice(&0xFFFFu16.to_le_bytes());
    out.extend_from_slice(&name_id.to_le_bytes());
    out.extend_from_slice(&0u32.to_le_bytes()); // DataVersion
    out.extend_from_slice(&mem_flags.to_le_bytes()); // MemoryFlags
    out.extend_from_slice(&lang_id.to_le_bytes()); // LanguageId
    out.extend_from_slice(&0u32.to_le_bytes()); // Version
    out.extend_from_slice(&0u32.to_le_bytes()); // Characteristics
    out.extend_from_slice(data);
    while !out.len().is_multiple_of(4) {
        out.push(0);
    }
}
