use crate::Result;
use amc_core::{
    git::{RepoStatus, parse_status_porcelain, scrub_token},
    healer::{PlaybookKind, is_allowed_cache_dir, is_forbidden_path},
    project::{CommandSpec, MAX_CHANGELOG_CHARS, split_pubspec_version, trim_changelog},
};
use base64::{Engine, engine::general_purpose::STANDARD};
use std::{
    fs,
    io::{self, Read},
    path::{Path, PathBuf},
    process::Stdio,
    time::Duration,
};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWriteExt};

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

/// Strips ANSI CSI/OSC color escape sequences from CLI/Fastlane output.
pub fn strip_ansi(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut chars = input.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\x1b' {
            match chars.peek().copied() {
                Some('[') => {
                    chars.next();
                    for ch in chars.by_ref() {
                        if ('@'..='~').contains(&ch) {
                            break;
                        }
                    }
                }
                Some(']') => {
                    chars.next();
                    while let Some(ch) = chars.next() {
                        if ch == '\x07' || (ch == '\x1b' && chars.peek() == Some(&'\\')) {
                            if ch == '\x1b' {
                                chars.next();
                            }
                            break;
                        }
                    }
                }
                Some(_) => {
                    chars.next();
                }
                None => {}
            }
        } else if c != '\x07' && c != '\x08' {
            out.push(c);
        }
    }
    out
}

/// Resolves an executable path across PATH + PATHEXT (including `.bat`/`.cmd` on Windows)
/// and standard Flutter/Ruby/Git/Android SDK install directories, matching Flutter's runner.
pub fn resolve_optional_executable(program: &str) -> Option<PathBuf> {
    let trimmed = program.trim();
    if trimmed.is_empty() {
        return None;
    }
    let direct = Path::new(trimmed);
    if (trimmed.contains('\\') || trimmed.contains('/')) && direct.is_file() {
        return Some(direct.to_path_buf());
    }

    #[cfg(windows)]
    {
        let raw_pathext =
            std::env::var("PATHEXT").unwrap_or_else(|_| ".COM;.EXE;.BAT;.CMD".to_string());
        let exts: Vec<String> = raw_pathext
            .split(';')
            .map(str::trim)
            .filter(|e| !e.is_empty())
            .map(|e| {
                if e.starts_with('.') {
                    e.to_string()
                } else {
                    format!(".{e}")
                }
            })
            .collect();
        let lower = trimmed.to_ascii_lowercase();
        let has_ext = exts
            .iter()
            .any(|ext| lower.ends_with(&ext.to_ascii_lowercase()));
        let names: Vec<String> = if has_ext {
            vec![trimmed.to_string()]
        } else {
            exts.iter().map(|ext| format!("{trimmed}{ext}")).collect()
        };

        if let Ok(path_var) = std::env::var("PATH") {
            for dir in path_var
                .split(';')
                .map(|s| s.trim().trim_matches('"'))
                .filter(|s| !s.is_empty())
            {
                let base = Path::new(dir);
                for name in &names {
                    let cand = base.join(name);
                    if cand.is_file() {
                        return Some(cand);
                    }
                }
            }
        }

        // Well-known Windows fallback locations matching Flutter `release_runner_service.dart`
        let mut fallback_dirs: Vec<PathBuf> = Vec::new();
        match lower.as_str() {
            "bash" | "sh" => {
                fallback_dirs.push(PathBuf::from(r"C:\Program Files\Git\bin"));
                fallback_dirs.push(PathBuf::from(r"C:\Program Files\Git\usr\bin"));
                fallback_dirs.push(PathBuf::from(r"C:\Program Files (x86)\Git\bin"));
            }
            "flutter" => {
                if let Ok(root) = std::env::var("FLUTTER_ROOT") {
                    fallback_dirs.push(PathBuf::from(root.trim_matches('"')).join("bin"));
                }
                fallback_dirs.push(PathBuf::from(r"C:\flutter\bin"));
                fallback_dirs.push(PathBuf::from(r"C:\src\flutter\bin"));
            }
            "dart" => {
                if let Ok(root) = std::env::var("DART_SDK") {
                    fallback_dirs.push(PathBuf::from(root.trim_matches('"')).join("bin"));
                }
                if let Ok(root) = std::env::var("FLUTTER_ROOT") {
                    let b = PathBuf::from(root.trim_matches('"'));
                    fallback_dirs.push(b.join(r"bin\cache\dart-sdk\bin"));
                    fallback_dirs.push(b.join("bin"));
                }
                fallback_dirs.push(PathBuf::from(r"C:\flutter\bin\cache\dart-sdk\bin"));
                fallback_dirs.push(PathBuf::from(r"C:\flutter\bin"));
                fallback_dirs.push(PathBuf::from(r"C:\src\flutter\bin"));
            }
            "fastlane" | "bundle" | "gem" | "ruby" => {
                if let Ok(gem_home) = std::env::var("GEM_HOME") {
                    fallback_dirs.push(PathBuf::from(gem_home.trim_matches('"')).join("bin"));
                }
                if let Ok(local_app) = std::env::var("LOCALAPPDATA") {
                    fallback_dirs.push(
                        PathBuf::from(local_app.trim_matches('"')).join(r"Microsoft\WindowsApps"),
                    );
                }
                if let Ok(entries) = fs::read_dir(r"C:\") {
                    let mut ruby_bins: Vec<PathBuf> = entries
                        .flatten()
                        .map(|e| e.path())
                        .filter(|p| {
                            p.is_dir()
                                && p.file_name()
                                    .and_then(|n| n.to_str())
                                    .is_some_and(|n| n.to_ascii_lowercase().starts_with("ruby"))
                        })
                        .map(|p| p.join("bin"))
                        .collect();
                    ruby_bins.sort();
                    ruby_bins.reverse();
                    fallback_dirs.extend(ruby_bins);
                }
            }
            "adb" => {
                for key in ["ANDROID_HOME", "ANDROID_SDK_ROOT"] {
                    if let Ok(root) = std::env::var(key) {
                        fallback_dirs
                            .push(PathBuf::from(root.trim_matches('"')).join("platform-tools"));
                    }
                }
                if let Ok(local_app) = std::env::var("LOCALAPPDATA") {
                    fallback_dirs.push(
                        PathBuf::from(local_app.trim_matches('"'))
                            .join(r"Android\Sdk\platform-tools"),
                    );
                }
            }
            _ => {}
        }
        for dir in fallback_dirs {
            for name in &names {
                let cand = dir.join(name);
                if cand.is_file() {
                    return Some(cand);
                }
            }
        }
        None
    }

    #[cfg(not(windows))]
    {
        if let Ok(path_var) = std::env::var("PATH") {
            for dir in path_var.split(':').filter(|s| !s.is_empty()) {
                let cand = Path::new(dir).join(trimmed);
                if cand.is_file() {
                    return Some(cand);
                }
            }
        }
        let mut extras = vec![
            PathBuf::from("/opt/homebrew/bin"),
            PathBuf::from("/usr/local/bin"),
        ];
        if let Some(home) = dirs::home_dir() {
            extras.push(home.join(".rbenv/shims"));
            extras.push(home.join(".asdf/shims"));
            extras.push(home.join("flutter/bin"));
        }
        for dir in extras {
            let cand = dir.join(trimmed);
            if cand.is_file() {
                return Some(cand);
            }
        }
        None
    }
}

pub fn resolve_executable(program: &str) -> PathBuf {
    resolve_optional_executable(program).unwrap_or_else(|| PathBuf::from(program))
}

/// Builds a `tokio::process::Command` with Windows `.bat`/`.cmd` resolution, no console flash,
/// and UTF-8 / non-interactive Fastlane defaults.
pub fn build_command(program: &str) -> tokio::process::Command {
    let resolved = resolve_executable(program);
    let mut cmd = tokio::process::Command::new(&resolved);
    cmd.env("GIT_TERMINAL_PROMPT", "0")
        .env("GIT_PAGER", "cat")
        .env("FASTLANE_SKIP_SCREEN", "1")
        .env("FASTLANE_SKIP_UPDATE_CHECK", "1")
        .env("FASTLANE_HIDE_CHANGELOG", "1")
        .env("FASTLANE_OPT_OUT_USAGE", "1")
        .env("FASTLANE_DISABLE_COLORS", "1")
        .env("NO_COLOR", "1")
        .env("CLICOLOR", "0")
        .env("TTY_SCREEN_WIDTH", "120")
        .env("TTY_SCREEN_HEIGHT", "40")
        .env("LC_ALL", "en_US.UTF-8")
        .env("LANG", "en_US.UTF-8")
        .kill_on_drop(true);
    #[cfg(windows)]
    cmd.creation_flags(0x08000000);
    cmd
}

pub fn find_bundle_gemfile(dir: &Path) -> Option<PathBuf> {
    let candidates = [dir.join("fastlane/Gemfile"), dir.join("Gemfile")];
    candidates.into_iter().find(|p| p.is_file())
}

fn build_spec_command(
    spec: &CommandSpec,
    extra_env: &[(String, String)],
    allow_bundle: bool,
) -> tokio::process::Command {
    let mut command = if allow_bundle
        && spec.program == "fastlane"
        && let Some(gemfile) = find_bundle_gemfile(&spec.directory)
        && resolve_optional_executable("bundle").is_some()
    {
        let mut cmd = build_command("bundle");
        cmd.arg("exec").arg("fastlane").args(&spec.args);
        cmd.env("BUNDLE_GEMFILE", gemfile);
        cmd
    } else {
        let mut cmd = build_command(spec.program);
        cmd.args(&spec.args);
        cmd
    };
    command.current_dir(&spec.directory);
    for (k, v) in extra_env {
        command.env(k, v);
    }
    command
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

#[derive(Debug, Clone)]
pub enum LiveEvent {
    Line(String),
    Prompt(Option<String>),
}

/// Detects interactive confirmation prompts in shell/Fastlane output (even without trailing `\n`).
pub fn detect_yes_no_prompt(line: &str) -> bool {
    let lower = line.trim().to_ascii_lowercase();
    if lower.is_empty() || lower.len() > 200 {
        return false;
    }
    lower.contains("[y/n]")
        || lower.contains("(y/n)")
        || lower.contains("[y/n]:")
        || lower.contains("(yes/no)")
        || lower.contains("continue? (y")
        || lower.contains("proceed? (y")
        || lower.ends_with("(y/n)?")
        || lower.ends_with("[y/n]?")
        || lower.contains("bạn có muốn tiếp tục")
        || lower.contains("nhập y để tiếp tục")
}

/// Kills a child process AND its entire descendant process tree (Gradle, Ruby, Fastlane).
async fn kill_process_tree(child: &mut tokio::process::Child) {
    #[cfg(windows)]
    if let Some(pid) = child.id() {
        let mut killer = tokio::process::Command::new("taskkill");
        killer
            .args(["/F", "/T", "/PID", &pid.to_string()])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .creation_flags(0x08000000);
        let _ = killer.status().await;
    }
    let _ = child.kill().await;
}

async fn stream_pipe(
    mut pipe: impl AsyncRead + Unpin,
    live_tx: tokio::sync::mpsc::UnboundedSender<LiveEvent>,
    sink: std::sync::Arc<std::sync::Mutex<String>>,
) {
    const LIMIT: usize = 512 * 1024;
    let mut buf = [0u8; 2048];
    let mut pending = String::new();
    let mut total = 0usize;
    while let Ok(n) = pipe.read(&mut buf).await {
        if n == 0 {
            break;
        }
        let chunk = String::from_utf8_lossy(&buf[..n]);
        if total < LIMIT {
            let keep = chunk.len().min(LIMIT - total);
            if let Ok(mut guard) = sink.lock() {
                guard.push_str(&chunk[..chunk.floor_char_boundary(keep)]);
            }
            total += keep;
        }
        pending.push_str(&chunk);
        while let Some(pos) = pending.find(['\n', '\r']) {
            let line = pending[..pos].trim_end_matches('\r').to_string();
            let advance = if pending.as_bytes().get(pos) == Some(&b'\r')
                && pending.as_bytes().get(pos + 1) == Some(&b'\n')
            {
                pos + 2
            } else {
                pos + 1
            };
            pending.drain(..advance);
            if !line.is_empty() {
                let clean = strip_ansi(&line);
                if !clean.is_empty() {
                    let is_prompt = detect_yes_no_prompt(&clean);
                    let _ = live_tx.send(LiveEvent::Line(clean.clone()));
                    if is_prompt {
                        let _ = live_tx.send(LiveEvent::Prompt(Some(clean)));
                    }
                }
            }
        }
        // Flush prompt without trailing newline immediately so user can answer live
        if !pending.is_empty() && detect_yes_no_prompt(&strip_ansi(&pending)) {
            let prompt_line = strip_ansi(&std::mem::take(&mut pending));
            let _ = live_tx.send(LiveEvent::Line(prompt_line.clone()));
            let _ = live_tx.send(LiveEvent::Prompt(Some(prompt_line)));
        }
    }
    if !pending.trim().is_empty() {
        let clean = strip_ansi(pending.trim_end());
        if !clean.is_empty() {
            let _ = live_tx.send(LiveEvent::Line(clean));
        }
    }
}

/// Executes a release command with real-time line streaming, live interactive stdin piping,
/// Yes/No prompt detection, and full Windows process-tree cancellation.
pub async fn execute_streaming(
    spec: CommandSpec,
    extra_env: Vec<(String, String)>,
    initial_stdin: Option<String>,
    mut stdin_rx: tokio::sync::mpsc::UnboundedReceiver<String>,
    mut cancel_rx: tokio::sync::watch::Receiver<bool>,
    live_tx: tokio::sync::mpsc::UnboundedSender<LiveEvent>,
) -> Result<String> {
    let _ = live_tx.send(LiveEvent::Line(format!("$ {}", spec.title())));
    let mut command = build_spec_command(&spec, &extra_env, true);
    command
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    let mut child = command
        .spawn()
        .map_err(|e| format!("{} · {e}", spec.program))?;
    let mut child_stdin = child.stdin.take();
    if let (Some(init), Some(stdin_pipe)) = (initial_stdin, child_stdin.as_mut()) {
        let _ = stdin_pipe.write_all(init.as_bytes()).await;
        let _ = stdin_pipe.write_all(b"\n").await;
        let _ = stdin_pipe.flush().await;
    }

    let stdin_task = tokio::spawn(async move {
        if let Some(mut pipe) = child_stdin {
            while let Some(line) = stdin_rx.recv().await {
                if pipe.write_all(line.as_bytes()).await.is_err() {
                    break;
                }
                if pipe.write_all(b"\n").await.is_err() {
                    break;
                }
                let _ = pipe.flush().await;
            }
        }
    });

    let sink = std::sync::Arc::new(std::sync::Mutex::new(String::new()));
    let out_task = tokio::spawn(stream_pipe(
        child.stdout.take().unwrap(),
        live_tx.clone(),
        sink.clone(),
    ));
    let err_task = tokio::spawn(stream_pipe(
        child.stderr.take().unwrap(),
        live_tx.clone(),
        sink.clone(),
    ));

    let timeout = Duration::from_secs(if spec.program == "git" { 120 } else { 3600 });
    let wait_res = tokio::select! {
        res = tokio::time::timeout(timeout, child.wait()) => {
            match res {
                Ok(Ok(status)) => Ok(status),
                Ok(Err(e)) => Err(e.to_string()),
                Err(_) => {
                    kill_process_tree(&mut child).await;
                    Err("Quá thời gian chờ lệnh".to_string())
                }
            }
        }
        _ = async {
            while !*cancel_rx.borrow() {
                if cancel_rx.changed().await.is_err() {
                    std::future::pending::<()>().await;
                }
            }
        } => {
            kill_process_tree(&mut child).await;
            let _ = live_tx.send(LiveEvent::Prompt(None));
            let _ = live_tx.send(LiveEvent::Line("■ Đã dừng tiến trình theo yêu cầu.".into()));
            stdin_task.abort();
            let _ = out_task.await;
            let _ = err_task.await;
            return Err(format!("{}   ·   Đã dừng bởi người dùng", spec.title()));
        }
    };

    stdin_task.abort();
    let _ = out_task.await;
    let _ = err_task.await;
    let _ = live_tx.send(LiveEvent::Prompt(None));

    let status = wait_res?;
    let collected = sink.lock().map(|g| g.clone()).unwrap_or_default();
    let summary = format!("{}   ·   {status}\n\n{collected}", spec.title());
    if status.success() {
        Ok(summary)
    } else {
        Err(summary)
    }
}

#[derive(Debug, Clone)]
pub struct KeystoreResult {
    pub keystore_path: String,
    pub key_alias: String,
    pub store_password: String,
    pub key_password: String,
    pub summary: String,
}

fn upsert_properties_file(path: &Path, entries: &[(&str, &str)]) -> Result<()> {
    let existing = fs::read_to_string(path).unwrap_or_default();
    let mut lines: Vec<String> = existing.lines().map(String::from).collect();
    for &(k, v) in entries {
        let prefix = format!("{k}=");
        let replacement = format!("{k}={v}");
        if let Some(slot) = lines
            .iter_mut()
            .find(|l| l.trim_start().starts_with(&prefix))
        {
            *slot = replacement;
        } else {
            lines.push(replacement);
        }
    }
    let mut out = lines.join("\n");
    out.push('\n');
    fs::write(path, out).map_err(|e| format!("Không ghi được {} · {e}", path.display()))
}

fn ensure_gitignore_entries(path: &Path, entries: &[&str]) {
    let existing = fs::read_to_string(path).unwrap_or_default();
    let mut lines: Vec<String> = existing.lines().map(String::from).collect();
    let mut changed = false;
    for &entry in entries {
        if !lines.iter().any(|l| l.trim() == entry) {
            lines.push(entry.to_string());
            changed = true;
        }
    }
    if changed {
        let mut out = lines.join("\n");
        out.push('\n');
        let _ = fs::write(path, out);
    }
}

fn generate_strong_keystore_password() -> String {
    use ring::rand::{SecureRandom, SystemRandom};
    const ALPHABET: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789";
    let mut bytes = [0u8; 18];
    if SystemRandom::new().fill(&mut bytes).is_err() {
        return uuid::Uuid::new_v4().simple().to_string()[..16].to_string();
    }
    bytes
        .iter()
        .map(|b| ALPHABET[(*b as usize) % ALPHABET.len()] as char)
        .collect()
}

/// Generates an Android release keystore (`.jks`) matching Flutter `AndroidKeystoreGenerationService`:
/// creates `android/fastlane/keys/<alias>.jks`, updates `android/key.properties`, `android/env.properties`,
/// and `.gitignore` protections.
pub async fn generate_android_keystore_detailed(
    project_dir: PathBuf,
    key_alias: String,
    store_password: String,
    force_recreate: bool,
) -> Result<KeystoreResult> {
    let android_dir = project_dir.join("android");
    if !android_dir.is_dir() {
        return Err("Dự án không có thư mục android/.".into());
    }
    let alias = {
        let a = key_alias.trim();
        if a.is_empty() { "release" } else { a }
    };
    let safe_name: String = alias
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                c
            } else {
                '_'
            }
        })
        .collect();
    let file_name = format!(
        "{}.jks",
        if safe_name.is_empty() {
            "release"
        } else {
            &safe_name
        }
    );
    let keys_dir = android_dir.join("fastlane/keys");
    fs::create_dir_all(&keys_dir).map_err(|e| e.to_string())?;
    let jks_path = keys_dir.join(&file_name);
    if jks_path.exists() {
        if !force_recreate {
            return Err(format!(
                "android/fastlane/keys/{file_name} đã tồn tại. Bật 'Tạo lại JKS dù đã có' để ghi đè."
            ));
        }
        fs::remove_file(&jks_path).map_err(|e| e.to_string())?;
    }
    let password = {
        let p = store_password.trim();
        if p.is_empty() {
            generate_strong_keystore_password()
        } else if p.len() < 6 {
            return Err("Mật khẩu JKS phải có ít nhất 6 ký tự.".into());
        } else {
            p.to_string()
        }
    };

    let mut cmd = build_command("keytool");
    cmd.args([
        "-genkeypair",
        "-v",
        "-keystore",
        &jks_path.to_string_lossy(),
        "-storetype",
        "JKS",
        "-keyalg",
        "RSA",
        "-keysize",
        "2048",
        "-validity",
        "10000",
        "-alias",
        alias,
        "-storepass",
        &password,
        "-keypass",
        &password,
        "-dname",
        "CN=AMC Release, OU=Mobile, O=AMC, L=HCMC, S=HCMC, C=VN",
    ])
    .current_dir(&project_dir)
    .stdin(Stdio::null())
    .stdout(Stdio::piped())
    .stderr(Stdio::piped());

    let out = cmd
        .output()
        .await
        .map_err(|e| format!("Không chạy được keytool (kiểm tra JDK) · {e}"))?;
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr);
        return Err(format!("keytool thất bại · {}", stderr.trim()));
    }

    let env_rel = format!("fastlane/keys/{file_name}");
    let key_props_rel = format!("../fastlane/keys/{file_name}");
    let _ = upsert_properties_file(
        &android_dir.join("env.properties"),
        &[
            ("KEY_ALIAS", alias),
            ("ANDROID_JKS_PATH", &env_rel),
            ("STORE_PASSWORD", &password),
            ("KEY_PASSWORD", &password),
        ],
    );
    let _ = upsert_properties_file(
        &android_dir.join("key.properties"),
        &[
            ("keyAlias", alias),
            ("storeFile", &key_props_rel),
            ("storePassword", &password),
            ("keyPassword", &password),
        ],
    );
    ensure_gitignore_entries(
        &android_dir.join(".gitignore"),
        &["/env.properties", "/key.properties"],
    );
    ensure_gitignore_entries(
        &keys_dir.join(".gitignore"),
        &["*.jks", "*.keystore", "!.gitkeep"],
    );

    let full_path = jks_path.to_string_lossy().to_string();
    Ok(KeystoreResult {
        summary: format!(
            "Đã tạo keystore {full_path} (alias: {alias}) & cập nhật android/key.properties."
        ),
        keystore_path: full_path,
        key_alias: alias.to_string(),
        store_password: password.clone(),
        key_password: password,
    })
}

/// Generates an Android release keystore (`.jks`) via `keytool` without overwriting unless forced.
pub async fn generate_android_keystore(
    project_dir: PathBuf,
    key_alias: String,
    store_password: String,
    force_recreate: bool,
) -> Result<String> {
    generate_android_keystore_detailed(project_dir, key_alias, store_password, force_recreate)
        .await
        .map(|r| r.summary)
}

/// Safely creates baseline Android CI/CD templates (`android/fastlane/Fastfile` & `auto/release.sh`)
/// without clobbering existing project scripts.
pub fn scaffold_android_cicd(project_dir: &Path, fallback_mode: bool) -> Result<String> {
    let mut created = Vec::new();
    let fastlane_dir = project_dir.join("android/fastlane");
    fs::create_dir_all(&fastlane_dir).map_err(|e| e.to_string())?;
    let fastfile = fastlane_dir.join("Fastfile");
    if !fastfile.exists() {
        let content = if fallback_mode {
            "default_platform(:android)\n\nplatform :android do\n  desc \"Build & Upload AAB to Google Play\"\n  lane :upload_to_chplay do\n    sh(\"flutter\", \"build\", \"appbundle\", \"--release\")\n    upload_to_play_store(\n      track: ENV.fetch(\"PLAY_TRACK\", \"production\"),\n      aab: \"../build/app/outputs/bundle/release/app-release.aab\",\n      skip_upload_images: ENV[\"UPLOAD_PLAY_IMAGES\"] != \"1\",\n      skip_upload_screenshots: ENV[\"UPLOAD_PLAY_IMAGES\"] != \"1\"\n    )\n  end\nend\n"
        } else {
            "default_platform(:android)\n\nplatform :android do\n  desc \"Build release AAB\"\n  lane :build_aab do\n    sh(\"flutter\", \"build\", \"appbundle\", \"--release\")\n  end\n\n  desc \"Upload AAB to Google Play\"\n  lane :upload_to_chplay do\n    upload_to_play_store(\n      track: ENV.fetch(\"PLAY_TRACK\", \"production\"),\n      aab: \"../build/app/outputs/bundle/release/app-release.aab\",\n      skip_upload_images: ENV[\"UPLOAD_PLAY_IMAGES\"] != \"1\",\n      skip_upload_screenshots: ENV[\"UPLOAD_PLAY_IMAGES\"] != \"1\"\n    )\n  end\nend\n"
        };
        fs::write(&fastfile, content).map_err(|e| e.to_string())?;
        created.push("android/fastlane/Fastfile");
    }
    let auto_dir = project_dir.join("auto");
    fs::create_dir_all(&auto_dir).map_err(|e| e.to_string())?;
    let release_sh = auto_dir.join("release.sh");
    if !release_sh.exists() {
        let content = "#!/usr/bin/env bash\nset -euo pipefail\nflutter pub get\nflutter build appbundle --release\ncd android && fastlane android upload_to_chplay\n";
        fs::write(&release_sh, content).map_err(|e| e.to_string())?;
        created.push("auto/release.sh");
    }
    if created.is_empty() {
        Ok("Dự án đã có sẵn android/fastlane/Fastfile và auto/release.sh (không ghi đè).".into())
    } else {
        Ok(format!(
            "Đã khởi tạo bộ Android CI/CD ({}): {}",
            if fallback_mode {
                "Dự phòng"
            } else {
                "Thích ứng"
            },
            created.join(", ")
        ))
    }
}

pub async fn execute(spec: CommandSpec) -> Result<String> {
    execute_with_options(spec, vec![], None, None).await
}

pub async fn execute_with_options(
    spec: CommandSpec,
    extra_env: Vec<(String, String)>,
    stdin_input: Option<String>,
    cancel: Option<tokio::sync::watch::Receiver<bool>>,
) -> Result<String> {
    execute_with_options_inner(spec, extra_env, stdin_input, cancel, true).await
}

pub async fn execute_with_options_no_bundle(
    spec: CommandSpec,
    extra_env: Vec<(String, String)>,
    stdin_input: Option<String>,
    cancel: Option<tokio::sync::watch::Receiver<bool>>,
) -> Result<String> {
    execute_with_options_inner(spec, extra_env, stdin_input, cancel, false).await
}

async fn execute_with_options_inner(
    spec: CommandSpec,
    extra_env: Vec<(String, String)>,
    stdin_input: Option<String>,
    cancel: Option<tokio::sync::watch::Receiver<bool>>,
    allow_bundle: bool,
) -> Result<String> {
    let mut command = build_spec_command(&spec, &extra_env, allow_bundle);
    command
        .stdin(if stdin_input.is_some() {
            Stdio::piped()
        } else {
            Stdio::null()
        })
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    let mut child = command
        .spawn()
        .map_err(|e| format!("{} · {e}", spec.program))?;
    if let Some(input) = stdin_input
        && let Some(mut child_in) = child.stdin.take()
    {
        let _ = child_in.write_all(input.as_bytes()).await;
        let _ = child_in.write_all(b"\n").await;
        let _ = child_in.shutdown().await;
    }
    let out = child.stdout.take().unwrap();
    let err = child.stderr.take().unwrap();
    let timeout = Duration::from_secs(if spec.program == "git" { 60 } else { 3600 });

    let run = async {
        tokio::try_join!(child.wait(), read_output(out), read_output(err))
            .map_err(|e| e.to_string())
    };

    let (status, stdout, stderr) = if let Some(mut rx) = cancel {
        tokio::select! {
            res = tokio::time::timeout(timeout, run) => {
                res.map_err(|_| "Quá thời gian chờ lệnh".to_string())??
            }
            _ = async {
                while !*rx.borrow() {
                    if rx.changed().await.is_err() {
                        std::future::pending::<()>().await;
                    }
                }
            } => {
                let _ = child.kill().await;
                return Err(format!("{}   ·   Đã dừng bởi người dùng", spec.title()));
            }
        }
    } else {
        tokio::time::timeout(timeout, run)
            .await
            .map_err(|_| "Quá thời gian chờ lệnh".to_string())??
    };

    let output = format!("{}   ·   {status}\n\n{stdout}\n{stderr}", spec.title());
    if status.success() {
        Ok(output)
    } else {
        Err(output)
    }
}

// --- Git Manager Structured Operations (with HTTPS PAT injection & token scrubbing) ---

async fn run_git_raw(dir: &Path, args: &[&str], pat: &str, use_auth: bool) -> Result<String> {
    let mut full_args: Vec<String> = Vec::new();
    if use_auth && !pat.trim().is_empty() {
        let encoded = STANDARD.encode(format!("x-access-token:{}", pat.trim()));
        full_args.push("-c".into());
        full_args.push(format!("http.extraHeader=AUTHORIZATION: basic {encoded}"));
    }
    full_args.extend(args.iter().map(|s| s.to_string()));
    let mut command = build_command("git");
    command
        .args(&full_args)
        .current_dir(dir)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .env("LC_ALL", "C");

    let mut child = command.spawn().map_err(|e| format!("git · {e}"))?;
    let out = child.stdout.take().unwrap();
    let err = child.stderr.take().unwrap();
    let (status, stdout, stderr) = tokio::time::timeout(Duration::from_secs(60), async {
        tokio::try_join!(child.wait(), read_output(out), read_output(err))
    })
    .await
    .map_err(|_| "Quá thời gian chờ git".to_string())?
    .map_err(|e| e.to_string())?;

    let clean_out = scrub_token(&stdout, pat);
    let clean_err = scrub_token(&stderr, pat);
    if status.success() {
        Ok(clean_out)
    } else {
        Err(format!("{clean_out}\n{clean_err}").trim().to_string())
    }
}

pub async fn git_inspect_repo(dir: PathBuf) -> Result<RepoStatus> {
    let porcelain = run_git_raw(
        &dir,
        &["status", "--porcelain=v1", "-b", "-uall"],
        "",
        false,
    )
    .await?;
    let mut st = parse_status_porcelain(&porcelain);
    st.head_sha = run_git_raw(&dir, &["rev-parse", "--short", "HEAD"], "", false)
        .await
        .unwrap_or_default()
        .trim()
        .to_string();
    st.origin_url = run_git_raw(&dir, &["remote", "get-url", "origin"], "", false)
        .await
        .unwrap_or_default()
        .trim()
        .to_string();
    st.default_branch = run_git_raw(
        &dir,
        &["symbolic-ref", "--short", "refs/remotes/origin/HEAD"],
        "",
        false,
    )
    .await
    .ok()
    .map(|s| s.trim().trim_start_matches("origin/").to_string())
    .filter(|s| !s.is_empty())
    .unwrap_or_else(|| "main".into());
    st.merge_in_progress = dir.join(".git/MERGE_HEAD").exists();
    if let Ok(branches) = run_git_raw(
        &dir,
        &["for-each-ref", "--format=%(refname:short)", "refs/heads"],
        "",
        false,
    )
    .await
    {
        st.branches = branches
            .lines()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string)
            .collect();
    }
    if let Ok(stashes) = run_git_raw(&dir, &["stash", "list"], "", false).await {
        st.stashes = stashes
            .lines()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string)
            .collect();
    }
    if let Ok(commits) =
        run_git_raw(&dir, &["log", "--oneline", "--decorate", "-25"], "", false).await
    {
        st.recent_commits = commits
            .lines()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string)
            .collect();
    }
    Ok(st)
}

#[derive(Debug, Clone)]
pub enum GitOp {
    Fetch,
    Pull,
    Push,
    StageAll,
    UnstageAll,
    StageFile(String),
    UnstageFile(String),
    Commit(String),
    Checkout(String),
    CreateBranch(String),
    Merge(String),
    AbortMerge,
    StashPush(String),
    StashPop,
    DiffFile(String, bool),
}

pub async fn git_run_op(
    dir: PathBuf,
    op: GitOp,
    pat: String,
) -> Result<(String, Option<RepoStatus>)> {
    let origin = run_git_raw(&dir, &["remote", "get-url", "origin"], "", false)
        .await
        .unwrap_or_default();
    let is_http = origin.trim().starts_with("http://") || origin.trim().starts_with("https://");

    let summary = match op {
        GitOp::Fetch => {
            let out = run_git_raw(&dir, &["fetch", "--prune", "origin"], &pat, is_http).await?;
            format!("Fetch hoàn tất.\n{out}")
        }
        GitOp::Pull => {
            let out = run_git_raw(&dir, &["pull", "origin"], &pat, is_http).await?;
            format!("Pull hoàn tất.\n{out}")
        }
        GitOp::Push => {
            let branch = run_git_raw(&dir, &["rev-parse", "--abbrev-ref", "HEAD"], "", false)
                .await?
                .trim()
                .to_string();
            let out = run_git_raw(&dir, &["push", "-u", "origin", &branch], &pat, is_http).await?;
            format!("Push nhánh {branch} hoàn tất.\n{out}")
        }
        GitOp::StageAll => {
            run_git_raw(&dir, &["add", "-A"], "", false).await?;
            "Đã stage toàn bộ thay đổi.".into()
        }
        GitOp::UnstageAll => {
            run_git_raw(&dir, &["reset", "HEAD"], "", false).await?;
            "Đã bỏ stage toàn bộ.".into()
        }
        GitOp::StageFile(f) => {
            run_git_raw(&dir, &["add", "--", &f], "", false).await?;
            format!("Đã stage: {f}")
        }
        GitOp::UnstageFile(f) => {
            if run_git_raw(&dir, &["reset", "HEAD", "--", &f], "", false)
                .await
                .is_err()
            {
                run_git_raw(&dir, &["rm", "--cached", "-r", "--", &f], "", false).await?;
            }
            format!("Đã bỏ stage: {f}")
        }
        GitOp::Commit(msg) => {
            if msg.trim().is_empty() {
                return Err("Vui lòng nhập commit message.".into());
            }
            let out = run_git_raw(&dir, &["commit", "-m", msg.trim()], "", false).await?;
            format!("Commit thành công.\n{out}")
        }
        GitOp::Checkout(branch) => {
            let out = run_git_raw(&dir, &["checkout", branch.trim()], "", false).await?;
            format!("Đã chuyển sang nhánh {branch}.\n{out}")
        }
        GitOp::CreateBranch(branch) => {
            if branch.trim().is_empty() {
                return Err("Nhập tên nhánh mới.".into());
            }
            let out = run_git_raw(&dir, &["checkout", "-b", branch.trim()], "", false).await?;
            format!("Đã tạo và chuyển sang nhánh {branch}.\n{out}")
        }
        GitOp::Merge(branch) => {
            let out = run_git_raw(&dir, &["merge", branch.trim()], "", false).await?;
            format!("Merge {branch} hoàn tất.\n{out}")
        }
        GitOp::AbortMerge => {
            let out = run_git_raw(&dir, &["merge", "--abort"], "", false).await?;
            format!("Đã hủy merge.\n{out}")
        }
        GitOp::StashPush(msg) => {
            let out = if msg.trim().is_empty() {
                run_git_raw(&dir, &["stash", "push", "-u"], "", false).await?
            } else {
                run_git_raw(&dir, &["stash", "push", "-u", "-m", msg.trim()], "", false).await?
            };
            format!("Đã stash thay đổi.\n{out}")
        }
        GitOp::StashPop => {
            let out = run_git_raw(&dir, &["stash", "pop"], "", false).await?;
            format!("Đã khôi phục stash gần nhất.\n{out}")
        }
        GitOp::DiffFile(f, staged) => {
            let diff = if staged {
                run_git_raw(
                    &dir,
                    &["diff", "--cached", "--no-ext-diff", "--", &f],
                    "",
                    false,
                )
                .await
                .unwrap_or_default()
            } else {
                run_git_raw(&dir, &["diff", "--no-ext-diff", "--", &f], "", false)
                    .await
                    .unwrap_or_default()
            };
            let content = if diff.trim().is_empty() {
                let p = dir.join(&f);
                match fs::read(&p) {
                    Ok(bytes) if bytes.len() <= 128 * 1024 => {
                        format!(
                            "(File mới / untracked: {f})\n\n{}",
                            String::from_utf8_lossy(&bytes)
                        )
                    }
                    _ => format!("Không có diff hiển thị cho {f}."),
                }
            } else {
                diff
            };
            return Ok((content, None));
        }
    };

    let status = git_inspect_repo(dir).await.ok();
    Ok((summary, status))
}

pub struct CollectedCommits {
    pub git_range: String,
    pub formatted: String,
    pub subjects: Vec<String>,
}

/// Collects commits since last tag (`git describe --tags --abbrev=0`) matching Flutter.
pub async fn collect_release_commits(dir: PathBuf) -> CollectedCommits {
    let last_tag = run_git_raw(&dir, &["describe", "--tags", "--abbrev=0"], "", false)
        .await
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());

    let (range_label, log_out) = if let Some(tag) = last_tag {
        let range = format!("{tag}..HEAD");
        let out = run_git_raw(
            &dir,
            &[
                "log",
                &range,
                "-n",
                "80",
                "--date=short",
                "--pretty=format:%x1e%h%x1f%ad%x1f%s%x1f%b",
            ],
            "",
            false,
        )
        .await
        .unwrap_or_default();
        (range, out)
    } else {
        let out = run_git_raw(
            &dir,
            &[
                "log",
                "-n",
                "20",
                "--date=short",
                "--pretty=format:%x1e%h%x1f%ad%x1f%s%x1f%b",
            ],
            "",
            false,
        )
        .await
        .unwrap_or_default();
        ("HEAD~20..HEAD".into(), out)
    };

    let mut formatted = String::new();
    let mut subjects = Vec::new();
    for rec in log_out.split('\x1e').filter(|s| !s.trim().is_empty()) {
        let parts: Vec<&str> = rec.split('\x1f').collect();
        let hash = parts.first().copied().unwrap_or("").trim();
        let date = parts.get(1).copied().unwrap_or("").trim();
        let subj = parts.get(2).copied().unwrap_or("").trim();
        let body = parts.get(3).copied().unwrap_or("").trim();
        if !subj.is_empty() {
            if subjects.len() < 12 {
                subjects.push(subj.to_string());
            }
            formatted.push_str(&format!("- [{hash} {date}] {subj}\n"));
            if !body.is_empty() {
                let brief = body.lines().take(3).collect::<Vec<_>>().join(" ");
                formatted.push_str(&format!("  {brief}\n"));
            }
        }
    }
    if formatted.len() > 30_000 {
        formatted.truncate(formatted.floor_char_boundary(30_000));
    }
    CollectedCommits {
        git_range: range_label,
        formatted,
        subjects,
    }
}

// --- Safe Tier-1 Auto-Healer Executor with Snapshot & Rollback ---

pub struct HealOutcome {
    pub summary: String,
    pub snapshot_dir: Option<PathBuf>,
}

fn backup_file(project_dir: &Path, rel_path: &str, snap_dir: &Path) -> Result<()> {
    if is_forbidden_path(rel_path) {
        return Err(format!(
            "Workspace Guard chặn truy cập tệp bí mật: {rel_path}"
        ));
    }
    let src = project_dir.join(rel_path);
    if !src.is_file() {
        return Ok(());
    }
    let dst = snap_dir.join(rel_path);
    if let Some(parent) = dst.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    fs::copy(&src, &dst).map_err(|e| e.to_string())?;
    Ok(())
}

pub async fn execute_playbook(
    project_dir: PathBuf,
    playbook: PlaybookKind,
    conflict_code: Option<i64>,
) -> Result<HealOutcome> {
    let snap_root = crate::store::data_dir()?
        .join("snapshots")
        .join(format!("snap_{}", uuid::Uuid::new_v4()));

    match playbook {
        PlaybookKind::AndroidDuplicateVersionCode | PlaybookKind::IosDuplicateBuildNumber => {
            let pubspec_rel = "pubspec.yaml";
            if is_forbidden_path(pubspec_rel) {
                return Err("Bị chặn bởi Workspace Guard".into());
            }
            let pubspec_path = project_dir.join(pubspec_rel);
            let raw = fs::read_to_string(&pubspec_path).map_err(|e| e.to_string())?;
            fs::create_dir_all(&snap_root).map_err(|e| e.to_string())?;
            backup_file(&project_dir, pubspec_rel, &snap_root)?;

            let mut updated_lines = Vec::new();
            let mut old_code = 0i64;
            let mut next_code = 0i64;
            let mut replaced = false;
            for line in raw.lines() {
                if !replaced && let Some(rest) = line.strip_prefix("version:") {
                    let (ver_part, comment) = match rest.split_once('#') {
                        Some((a, b)) => (a.trim(), Some(b)),
                        None => (rest.trim(), None),
                    };
                    let unquoted = ver_part.trim_matches(['"', '\'']);
                    let (vname, vcode) = split_pubspec_version(unquoted);
                    old_code = vcode.unwrap_or(1);
                    next_code = old_code.max(conflict_code.unwrap_or(old_code)) + 1;
                    let suffix = comment.map(|c| format!(" #{c}")).unwrap_or_default();
                    updated_lines.push(format!("version: {vname}+{next_code}{suffix}"));
                    replaced = true;
                } else {
                    updated_lines.push(line.to_string());
                }
            }
            if !replaced {
                return Err("Không tìm thấy dòng version: trong pubspec.yaml".into());
            }
            fs::write(&pubspec_path, format!("{}\n", updated_lines.join("\n")))
                .map_err(|e| e.to_string())?;

            // Copy changelog if exists for Android
            let old_cl = project_dir.join(format!(
                "android/fastlane/metadata/android/vi/changelogs/{old_code}.txt"
            ));
            let def_cl =
                project_dir.join("android/fastlane/metadata/android/vi/changelogs/default.txt");
            let new_cl = project_dir.join(format!(
                "android/fastlane/metadata/android/vi/changelogs/{next_code}.txt"
            ));
            if old_cl.is_file() {
                let _ = fs::copy(&old_cl, &new_cl);
            } else if def_cl.is_file() {
                let _ = fs::copy(&def_cl, &new_cl);
            }

            Ok(HealOutcome {
                summary: format!(
                    "Đã tăng versionCode trong pubspec.yaml: {old_code} -> {next_code} (đã lưu snapshot để rollback)."
                ),
                snapshot_dir: Some(snap_root),
            })
        }
        PlaybookKind::GradleCleanCache => {
            if is_allowed_cache_dir("android/.gradle") {
                let cache = project_dir.join("android/.gradle");
                if cache.is_dir() {
                    let _ = fs::remove_dir_all(&cache);
                }
            }
            let gradlew = if cfg!(windows) {
                "gradlew.bat"
            } else {
                "./gradlew"
            };
            let _ = execute(CommandSpec {
                directory: project_dir.join("android"),
                program: gradlew,
                args: vec!["--stop".into()],
                description: "Dừng Gradle daemon".into(),
            })
            .await;
            let out = execute(CommandSpec {
                directory: project_dir,
                program: "flutter",
                args: vec!["pub".into(), "get".into()],
                description: "flutter pub get".into(),
            })
            .await?;
            Ok(HealOutcome {
                summary: format!(
                    "Đã xóa android/.gradle, dừng daemon và chạy flutter pub get.\n{out}"
                ),
                snapshot_dir: None,
            })
        }
        PlaybookKind::GradleDaemonOom => {
            let rel = "android/gradle.properties";
            if is_forbidden_path(rel) {
                return Err("Workspace Guard chặn tệp".into());
            }
            let path = project_dir.join(rel);
            fs::create_dir_all(&snap_root).map_err(|e| e.to_string())?;
            backup_file(&project_dir, rel, &snap_root)?;
            let raw = fs::read_to_string(&path).unwrap_or_default();
            let jvm_line =
                "org.gradle.jvmargs=-Xmx4G -XX:MaxMetaspaceSize=1G -Dfile.encoding=UTF-8";
            let mut found = false;
            let mut out_lines: Vec<String> = raw
                .lines()
                .map(|l| {
                    if l.trim_start().starts_with("org.gradle.jvmargs=") {
                        found = true;
                        jvm_line.to_string()
                    } else {
                        l.to_string()
                    }
                })
                .collect();
            if !found {
                out_lines.push(jvm_line.to_string());
            }
            fs::write(&path, format!("{}\n", out_lines.join("\n"))).map_err(|e| e.to_string())?;
            let gradlew = if cfg!(windows) {
                "gradlew.bat"
            } else {
                "./gradlew"
            };
            let _ = execute(CommandSpec {
                directory: project_dir.join("android"),
                program: gradlew,
                args: vec!["--stop".into()],
                description: "Dừng Gradle daemon".into(),
            })
            .await;
            Ok(HealOutcome {
                summary: "Đã cập nhật org.gradle.jvmargs=-Xmx4G trong android/gradle.properties và dừng daemon.".into(),
                snapshot_dir: Some(snap_root),
            })
        }
        PlaybookKind::GradleWrapperChmod => {
            #[cfg(windows)]
            {
                let _ = project_dir;
                Ok(HealOutcome {
                    summary: "Windows không cần chmod +x cho gradlew.".into(),
                    snapshot_dir: None,
                })
            }
            #[cfg(not(windows))]
            {
                let out = execute(CommandSpec {
                    directory: project_dir,
                    program: "chmod",
                    args: vec!["+x".into(), "android/gradlew".into()],
                    description: "chmod +x android/gradlew".into(),
                })
                .await?;
                Ok(HealOutcome {
                    summary: format!("Đã cấp quyền +x cho android/gradlew.\n{out}"),
                    snapshot_dir: None,
                })
            }
        }
        PlaybookKind::FlutterCleanPubGet => {
            let _ = execute(CommandSpec {
                directory: project_dir.clone(),
                program: "flutter",
                args: vec!["clean".into()],
                description: "flutter clean".into(),
            })
            .await?;
            let out = execute(CommandSpec {
                directory: project_dir,
                program: "flutter",
                args: vec!["pub".into(), "get".into()],
                description: "flutter pub get".into(),
            })
            .await?;
            Ok(HealOutcome {
                summary: format!("Đã chạy flutter clean & flutter pub get.\n{out}"),
                snapshot_dir: None,
            })
        }
        PlaybookKind::FastlaneBundleInstall => {
            let out = execute(CommandSpec {
                directory: project_dir.join("android"),
                program: "bundle",
                args: vec!["install".into()],
                description: "bundle install".into(),
            })
            .await?;
            Ok(HealOutcome {
                summary: format!("Đã chạy bundle install.\n{out}"),
                snapshot_dir: None,
            })
        }
        PlaybookKind::FastlaneTrimChangelog => {
            let root = project_dir.join("android/fastlane/metadata/android");
            let mut trimmed_count = 0usize;
            if root.is_dir() {
                fs::create_dir_all(&snap_root).map_err(|e| e.to_string())?;
                for locale_entry in fs::read_dir(&root).into_iter().flatten().flatten() {
                    let cl_dir = locale_entry.path().join("changelogs");
                    if !cl_dir.is_dir() {
                        continue;
                    }
                    for f in fs::read_dir(&cl_dir).into_iter().flatten().flatten() {
                        let p = f.path();
                        if p.extension().and_then(|e| e.to_str()) == Some("txt")
                            && let Ok(text) = fs::read_to_string(&p)
                            && text.chars().count() > MAX_CHANGELOG_CHARS
                        {
                            if let Ok(rel) = p.strip_prefix(&project_dir) {
                                let _ =
                                    backup_file(&project_dir, &rel.to_string_lossy(), &snap_root);
                            }
                            fs::write(&p, trim_changelog(&text)).map_err(|e| e.to_string())?;
                            trimmed_count += 1;
                        }
                    }
                }
            }
            Ok(HealOutcome {
                summary: format!("Đã rút gọn {trimmed_count} tệp changelog về <= 500 ký tự."),
                snapshot_dir: (trimmed_count > 0).then_some(snap_root),
            })
        }
        PlaybookKind::TransientNetworkRetry => {
            tokio::time::sleep(Duration::from_secs(5)).await;
            Ok(HealOutcome {
                summary: "Đã chờ 5 giây sau lỗi mạng tạm thời — sẵn sàng chạy lại lệnh.".into(),
                snapshot_dir: None,
            })
        }
        PlaybookKind::PodInstallSync
        | PlaybookKind::PodRepoUpdate
        | PlaybookKind::PodUtf8
        | PlaybookKind::IosCleanPubPod => {
            if !cfg!(target_os = "macos") {
                return Err("Playbook CocoaPods/iOS chỉ chạy trên macOS.".into());
            }
            let utf8 = vec![
                ("LANG".into(), "en_US.UTF-8".into()),
                ("LC_ALL".into(), "en_US.UTF-8".into()),
            ];
            if matches!(playbook, PlaybookKind::IosCleanPubPod) {
                let _ = execute(CommandSpec {
                    directory: project_dir.clone(),
                    program: "flutter",
                    args: vec!["clean".into()],
                    description: "flutter clean".into(),
                })
                .await?;
            }
            if matches!(
                playbook,
                PlaybookKind::PodInstallSync | PlaybookKind::IosCleanPubPod
            ) {
                let _ = execute(CommandSpec {
                    directory: project_dir.clone(),
                    program: "flutter",
                    args: vec!["pub".into(), "get".into()],
                    description: "flutter pub get".into(),
                })
                .await?;
            }
            if matches!(playbook, PlaybookKind::PodRepoUpdate) {
                let _ = execute_with_options(
                    CommandSpec {
                        directory: project_dir.join("ios"),
                        program: "pod",
                        args: vec!["repo".into(), "update".into()],
                        description: "pod repo update".into(),
                    },
                    utf8.clone(),
                    None,
                    None,
                )
                .await?;
            }
            let args = if matches!(playbook, PlaybookKind::PodUtf8) {
                vec!["install".into()]
            } else {
                vec!["install".into(), "--repo-update".into()]
            };
            let out = execute_with_options(
                CommandSpec {
                    directory: project_dir.join("ios"),
                    program: "pod",
                    args,
                    description: "pod install".into(),
                },
                utf8,
                None,
                None,
            )
            .await?;
            Ok(HealOutcome {
                summary: format!("Đã chạy playbook iOS ({}).\n{out}", playbook.id()),
                snapshot_dir: None,
            })
        }
    }
}

pub fn rollback_snapshot(project_dir: &Path, snapshot_dir: &Path) -> Result<usize> {
    if !snapshot_dir.is_dir() {
        return Err("Không tìm thấy thư mục snapshot để rollback.".into());
    }
    let mut restored = 0usize;
    let mut stack = vec![snapshot_dir.to_path_buf()];
    while let Some(dir) = stack.pop() {
        for entry in fs::read_dir(&dir).map_err(|e| e.to_string())? {
            let entry = entry.map_err(|e| e.to_string())?;
            let path = entry.path();
            if path.is_dir() {
                stack.push(path);
            } else if path.is_file()
                && let Ok(rel) = path.strip_prefix(snapshot_dir)
            {
                let rel_s = rel.to_string_lossy();
                if is_forbidden_path(&rel_s) {
                    continue;
                }
                let target = project_dir.join(rel);
                if let Some(parent) = target.parent() {
                    let _ = fs::create_dir_all(parent);
                }
                fs::copy(&path, &target).map_err(|e| e.to_string())?;
                restored += 1;
            }
        }
    }
    Ok(restored)
}

// --- Existing disk / digest / drives utilities ---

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

#[cfg(test)]
mod tests {
    use super::*;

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
        assert_eq!(p.version_code, Some(3));
        assert!(p.play && !p.legacy_distribution);
        assert_eq!(p.commands[0].title(), "bash auto/release.sh");
        fs::remove_dir_all(dir).unwrap();
    }

    #[tokio::test]
    async fn duplicate_version_code_playbook_bumps_and_rolls_back() {
        let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        fs::create_dir_all(dir.join("android/fastlane/metadata/android/vi/changelogs")).unwrap();
        fs::write(dir.join("pubspec.yaml"), "name: demo\nversion: 1.4.0+10\n").unwrap();
        fs::write(
            dir.join("android/fastlane/metadata/android/vi/changelogs/10.txt"),
            "Note 10",
        )
        .unwrap();

        let outcome = execute_playbook(
            dir.clone(),
            PlaybookKind::AndroidDuplicateVersionCode,
            Some(12),
        )
        .await
        .unwrap();
        let bumped = fs::read_to_string(dir.join("pubspec.yaml")).unwrap();
        assert!(bumped.contains("version: 1.4.0+13"));
        assert!(
            dir.join("android/fastlane/metadata/android/vi/changelogs/13.txt")
                .is_file()
        );

        let snap = outcome.snapshot_dir.unwrap();
        let count = rollback_snapshot(&dir, &snap).unwrap();
        assert_eq!(count, 1);
        let restored = fs::read_to_string(dir.join("pubspec.yaml")).unwrap();
        assert!(restored.contains("version: 1.4.0+10"));

        let _ = fs::remove_dir_all(&snap);
        let _ = fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn live_streaming_runner_pipes_stdin_and_detects_prompts() {
        assert!(detect_yes_no_prompt("Continue? [y/N]: "));
        assert!(detect_yes_no_prompt("Bạn có muốn tiếp tục (y/n)?"));
        assert!(!detect_yes_no_prompt("Building release AAB..."));

        let (stdin_tx, stdin_rx) = tokio::sync::mpsc::unbounded_channel();
        let (_cancel_tx, cancel_rx) = tokio::sync::watch::channel(false);
        let (live_tx, mut live_rx) = tokio::sync::mpsc::unbounded_channel();

        #[cfg(windows)]
        let spec = CommandSpec {
            directory: std::env::temp_dir(),
            program: "cmd",
            args: vec![
                "/V:ON".into(),
                "/C".into(),
                "set /p ANS=Proceed? (y/n): & echo ANSWER=!ANS!".into(),
            ],
            description: "stream test".into(),
        };
        #[cfg(not(windows))]
        let spec = CommandSpec {
            directory: std::env::temp_dir(),
            program: "sh",
            args: vec![
                "-c".into(),
                "printf 'Proceed? (y/n): '; read ANS; echo ANSWER=$ANS".into(),
            ],
            description: "stream test".into(),
        };

        let _ = stdin_tx.send("yes_live".into());
        drop(stdin_tx);

        let res = execute_streaming(spec, vec![], None, stdin_rx, cancel_rx, live_tx)
            .await
            .unwrap();
        assert!(res.contains("ANSWER=yes_live"));

        let mut saw_line = false;
        while let Ok(ev) = live_rx.try_recv() {
            if let LiveEvent::Line(s) = ev
                && s.contains("ANSWER=yes_live")
            {
                saw_line = true;
            }
        }
        assert!(saw_line, "Expected live streamed line before exit");
    }

    #[tokio::test]
    async fn strip_ansi_and_resolve_executable_handles_windows_batch_wrappers() {
        assert_eq!(
            strip_ansi("\x1b[32mSTORE_CODE_ONLY:103\x1b[0m"),
            "STORE_CODE_ONLY:103"
        );
        #[cfg(windows)]
        {
            assert!(
                resolve_optional_executable("cmd").is_some(),
                "cmd.exe must resolve via PATH+PATHEXT"
            );
            // Verify executing a real `.bat` wrapper works through `build_command` on Windows
            let tmp = std::env::temp_dir().join(format!("amc_bat_{}", uuid::Uuid::new_v4()));
            fs::create_dir_all(&tmp).unwrap();
            let bat = tmp.join("echo_store.bat");
            fs::write(&bat, "@ECHO OFF\r\necho STORE_CODE_ONLY:%1\r\n").unwrap();
            let mut cmd = build_command(&bat.to_string_lossy());
            cmd.arg("109").stdin(Stdio::null());
            let out = cmd.output().await.unwrap();
            let _ = fs::remove_dir_all(&tmp);
            assert!(out.status.success());
            assert!(String::from_utf8_lossy(&out.stdout).contains("STORE_CODE_ONLY:109"));
        }
    }
}
