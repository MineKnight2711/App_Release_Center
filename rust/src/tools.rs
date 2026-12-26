use crate::Result;
use amc_core::project::CommandSpec;
use std::{
    fs,
    io::{self, Read},
    path::{Path, PathBuf},
    process::Stdio,
    time::Duration,
};
use tokio::io::{AsyncRead, AsyncReadExt};

pub const GIT: &[(&str, &[&str])] = &[
    ("Trạng thái", &["status", "-sb"]),
    ("Lịch sử", &["log", "--oneline", "--decorate", "-40"]),
    ("Nhánh", &["branch", "-avv"]),
    ("Thay đổi", &["diff", "--no-ext-diff", "--no-textconv"]),
    (
        "Đã stage",
        &["diff", "--cached", "--no-ext-diff", "--no-textconv"],
    ),
    ("Stash", &["stash", "list"]),
];

pub fn git(dir: &Path, i: usize) -> CommandSpec {
    CommandSpec {
        directory: dir.to_owned(),
        program: "git",
        args: GIT[i].1.iter().map(|s| s.to_string()).collect(),
        description: String::new(),
    }
}

// Drain both pipes even after the display limit, so a noisy command cannot deadlock.
async fn read_output(mut pipe: impl AsyncRead + Unpin) -> io::Result<String> {
    const LIMIT: usize = 256 * 1024;
    let mut data = Vec::new();
    let mut buf = [0; 8192];
    let mut truncated = false;
    loop {
        let n = pipe.read(&mut buf).await?;
        if n == 0 {
            break;
        }
        let keep = n.min(LIMIT - data.len());
        data.extend_from_slice(&buf[..keep]);
        truncated |= keep < n;
    }
    let mut text = String::from_utf8_lossy(&data).into_owned();
    if truncated {
        text.push_str("\n… Chỉ hiển thị 256 KiB đầu tiên.")
    }
    Ok(text)
}

pub async fn execute(spec: CommandSpec) -> Result<String> {
    let mut command = tokio::process::Command::new(spec.program);
    command
        .args(&spec.args)
        .current_dir(&spec.directory)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .env("GIT_TERMINAL_PROMPT", "0")
        .env("GIT_PAGER", "cat")
        .kill_on_drop(true);
    #[cfg(windows)]
    command.creation_flags(0x08000000);
    let mut child = command
        .spawn()
        .map_err(|e| format!("{} · {e}", spec.program))?;
    let out = child.stdout.take().unwrap();
    let err = child.stderr.take().unwrap();
    let task = async { tokio::try_join!(child.wait(), read_output(out), read_output(err)) };
    let (status, stdout, stderr) = tokio::time::timeout(
        Duration::from_secs(if spec.program == "git" { 60 } else { 3600 }),
        task,
    )
    .await
    .map_err(|_| "Quá thời gian chờ lệnh")?
    .map_err(|e| e.to_string())?;
    let output = format!("{}   ·   {status}\n\n{stdout}\n{stderr}", spec.title());
    if status.success() {
        Ok(output)
    } else {
        Err(output)
    }
}

pub fn bundle(path: PathBuf) -> Result<String> {
    let file = fs::File::open(&path).map_err(|e| e.to_string())?;
    let mut zip = zip::ZipArchive::new(file).map_err(|e| e.to_string())?;
    let mut sizes = std::collections::BTreeMap::<String, u64>::new();
    let mut libs = vec![];
    let mut manifest = false;
    let mut config = false;
    let mut unsafe_paths = 0;
    for i in 0..zip.len() {
        let entry = zip.by_index_raw(i).map_err(|e| e.to_string())?;
        if entry.enclosed_name().is_none() {
            unsafe_paths += 1;
        }
        let name = entry.name();
        manifest |= matches!(
            name,
            "base/manifest/AndroidManifest.xml" | "AndroidManifest.xml"
        );
        config |= name == "BundleConfig.pb";
        if name.ends_with(".so") {
            libs.push(format!(
                "{}   ·   {:.2} MiB",
                name,
                entry.size() as f64 / 1048576.
            ));
        }
        let key = name.split('/').next().unwrap_or_default().to_string();
        let sum = sizes.entry(key).or_default();
        *sum = sum.saturating_add(entry.size());
    }
    let parts = sizes
        .iter()
        .take(100)
        .map(|(name, size)| format!("{name}   ·   {:.2} MiB", *size as f64 / 1048576.))
        .collect::<Vec<_>>()
        .join("\n");
    Ok(format!(
        "{}\n{} mục · Manifest {} · BundleConfig {} · Đường dẫn bất thường {}\n\nDung lượng giải nén\n{parts}\n\n{} thư viện native (tối đa 150 mục)\n{}",
        path.display(),
        zip.len(),
        manifest,
        config,
        unsafe_paths,
        libs.len(),
        libs.into_iter().take(150).collect::<Vec<_>>().join("\n")
    ))
}

fn regular(path: &Path) -> io::Result<Option<fs::Metadata>> {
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

pub fn disk(root: PathBuf) -> Result<String> {
    let mut sizes = Vec::new();
    let mut errors = 0;
    for entry in fs::read_dir(root).map_err(|e| e.to_string())? {
        let Ok(entry) = entry else {
            errors += 1;
            continue;
        };
        let mut stack = vec![entry.path()];
        let mut bytes = 0u64;
        while let Some(path) = stack.pop() {
            match regular(&path) {
                Ok(Some(meta)) if meta.is_dir() => match fs::read_dir(path) {
                    Ok(dir) => {
                        for item in dir {
                            if let Ok(e) = item {
                                stack.push(e.path())
                            } else {
                                errors += 1
                            }
                        }
                    }
                    Err(_) => errors += 1,
                },
                Ok(Some(meta)) => bytes = bytes.saturating_add(meta.len()),
                Ok(None) => {}
                Err(_) => errors += 1,
            }
        }
        sizes.push((bytes, entry.file_name().to_string_lossy().into_owned()));
    }
    sizes.sort_unstable_by_key(|a| std::cmp::Reverse(a.0));
    Ok(format!(
        "Tổng {:.2} MiB · {} mục · {} lỗi truy cập\nBỏ qua liên kết. Hiển thị 100 mục lớn nhất.\n\n{}",
        sizes.iter().map(|s| s.0 as f64).sum::<f64>() / 1048576.,
        sizes.len(),
        errors,
        sizes
            .iter()
            .take(100)
            .map(|(b, n)| format!("{:>10.2} MiB     {n}", *b as f64 / 1048576.))
            .collect::<Vec<_>>()
            .join("\n")
    ))
}

pub fn digest(path: PathBuf) -> Result<String> {
    let mut input = fs::File::open(&path).map_err(|e| e.to_string())?;
    let mut ctx = ring::digest::Context::new(&ring::digest::SHA256);
    let mut buf = [0u8; 65536];
    loop {
        let len = input.read(&mut buf).map_err(|e| e.to_string())?;
        if len == 0 {
            break;
        }
        ctx.update(&buf[..len]);
    }
    let hash: String = ctx
        .finish()
        .as_ref()
        .iter()
        .map(|x| format!("{x:02x}"))
        .collect();
    Ok(format!("{}\nSHA-256\n{hash}", path.display()))
}

#[test]
fn catalog_fixture() {
    let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
    fs::create_dir_all(dir.join("auto")).unwrap();
    fs::write(dir.join("pubspec.yaml"), "version: '1.2+3'  # current").unwrap();
    fs::write(
        dir.join("auto/deploy.sh"),
        "# deploy_firebase_dis\nupload_to_chplay",
    )
    .unwrap();
    fs::write(dir.join("auto/release.sh"), "").unwrap();
    let p = amc_core::project::inspect(&dir).unwrap();
    assert_eq!(p.version, "1.2+3");
    assert!(p.play && !p.legacy_distribution);
    assert_eq!(p.commands[0].title(), "bash auto/release.sh");
    fs::remove_dir_all(dir).unwrap();
}
#[derive(Clone, Debug)]
pub struct Drive {
    pub root: PathBuf,
    pub total: u64,
    pub free: u64,
}
pub fn drives() -> Vec<Drive> {
    let disks = sysinfo::Disks::new_with_refreshed_list();
    disks
        .iter()
        .filter(|d| d.total_space() > 0)
        .map(|d| Drive {
            root: d.mount_point().into(),
            total: d.total_space(),
            free: d.available_space(),
        })
        .collect()
}
