use regex::Regex;
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fs, io,
    path::{Path, PathBuf},
    sync::LazyLock,
};

const ORDER: [&str; 7] = [
    "release.sh",
    "control_ver_code.sh",
    "control_ver_name.sh",
    "commit.sh",
    "merge.sh",
    "deploy.sh",
    "check_play_images.dart",
];

pub const PLAY_TRACKS: [&str; 4] = ["internal", "alpha", "beta", "production"];
pub const MAX_CHANGELOG_CHARS: usize = 500;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CommandSpec {
    pub directory: PathBuf,
    pub program: &'static str,
    pub args: Vec<String>,
    pub description: String,
}

impl CommandSpec {
    pub fn title(&self) -> String {
        format!("{} {}", self.program, self.args.join(" "))
    }
}

#[derive(Debug, Default, Clone)]
pub struct Project {
    pub path: PathBuf,
    pub version: String,
    pub version_name: String,
    pub version_code: Option<i64>,
    pub application_id: String,
    pub bundle_id: String,
    pub android_flavor: String,
    pub commands: Vec<CommandSpec>,
    pub legacy_distribution: bool,
    pub play: bool,
    pub has_ios: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ProjectReleaseConfig {
    #[serde(default = "default_track")]
    pub track: String,
    #[serde(default)]
    pub play_console_url: String,
    #[serde(default)]
    pub app_store_connect_url: String,
    #[serde(default)]
    pub upload_listing_images: bool,
    #[serde(default = "default_true")]
    pub validate_listing_images: bool,
    #[serde(default = "default_release_prompt")]
    pub custom_prompt: String,
    #[serde(default)]
    pub gemini_api_key: String,
    #[serde(default)]
    pub auto_heal_enabled: bool,
}

fn default_track() -> String {
    "production".into()
}
fn default_true() -> bool {
    true
}
pub fn default_release_prompt() -> String {
    "Write concise Vietnamese Google Play release notes for app users. Start with a warm thank-you sentence using the app name.".into()
}

impl Default for ProjectReleaseConfig {
    fn default() -> Self {
        Self {
            track: default_track(),
            play_console_url: String::new(),
            app_store_connect_url: String::new(),
            upload_listing_images: false,
            validate_listing_images: true,
            custom_prompt: default_release_prompt(),
            gemini_api_key: String::new(),
            auto_heal_enabled: true,
        }
    }
}

pub fn split_pubspec_version(raw: &str) -> (String, Option<i64>) {
    let trimmed = raw.trim();
    if let Some((name, code)) = trimmed.split_once('+') {
        (name.trim().to_string(), code.trim().parse::<i64>().ok())
    } else {
        (trimmed.to_string(), None)
    }
}

pub fn trim_changelog(notes: &str) -> String {
    let cleaned = notes.trim();
    if cleaned.chars().count() <= MAX_CHANGELOG_CHARS {
        return cleaned.to_string();
    }
    let mut out: String = cleaned.chars().take(MAX_CHANGELOG_CHARS - 1).collect();
    out.push('…');
    out
}

pub fn write_play_changelog(
    project_dir: &Path,
    version_code: Option<i64>,
    notes: &str,
) -> io::Result<Vec<PathBuf>> {
    let trimmed = trim_changelog(notes);
    if trimmed.is_empty() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "Nội dung release note đang trống",
        ));
    }
    let dir = project_dir.join("android/fastlane/metadata/android/vi/changelogs");
    fs::create_dir_all(&dir)?;
    let mut written = Vec::new();
    let default_file = dir.join("default.txt");
    fs::write(&default_file, &trimmed)?;
    written.push(default_file);
    if let Some(code) = version_code {
        let code_file = dir.join(format!("{code}.txt"));
        fs::write(&code_file, &trimmed)?;
        written.push(code_file);
    }
    Ok(written)
}

fn read_optional(path: &Path) -> io::Result<String> {
    match fs::read_to_string(path) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(String::new()),
        r => r,
    }
}

fn detect_application_id(path: &Path) -> String {
    static APP_ID_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"(?m)^\s*applicationId\s*(?:=)?\s*["']([^"']+)["']"#).unwrap()
    });
    static NS_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"(?m)^\s*namespace\s*(?:=)?\s*["']([^"']+)["']"#).unwrap());
    for rel in ["android/app/build.gradle.kts", "android/app/build.gradle"] {
        if let Ok(content) = read_optional(&path.join(rel))
            && !content.is_empty()
        {
            if let Some(c) = APP_ID_RE.captures(&content) {
                return c[1].to_string();
            }
            if let Some(c) = NS_RE.captures(&content) {
                return c[1].to_string();
            }
        }
    }
    String::new()
}

fn detect_android_flavor(path: &Path) -> String {
    if let Ok(content) = read_optional(&path.join("android/env.properties")) {
        for line in content.lines() {
            let trimmed = line.trim();
            if let Some(val) = trimmed.strip_prefix("ANDROID_FLAVOR=") {
                return val.trim().trim_matches(['"', '\'']).to_string();
            }
        }
    }
    String::new()
}

fn detect_bundle_id(path: &Path) -> String {
    static BUNDLE_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"PRODUCT_BUNDLE_IDENTIFIER\s*=\s*"?([A-Za-z0-9._-]+)"?\s*;"#).unwrap()
    });
    if let Ok(content) = read_optional(&path.join("ios/Runner.xcodeproj/project.pbxproj")) {
        for c in BUNDLE_RE.captures_iter(&content) {
            let id = &c[1];
            if !id.contains("Tests") && !id.starts_with("$(") {
                return id.to_string();
            }
        }
    }
    String::new()
}

pub fn inspect(path: &Path) -> io::Result<Project> {
    if !path.is_dir() {
        return Err(io::Error::new(
            io::ErrorKind::NotFound,
            "Không tìm thấy thư mục dự án",
        ));
    }
    let auto = path.join("auto");
    let mut names = Vec::new();
    if auto.is_dir() {
        for result in fs::read_dir(&auto)? {
            let entry = result?;
            if !entry.file_type()?.is_file() {
                continue;
            }
            let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
                continue;
            };
            if matches!(
                name.to_ascii_lowercase().rsplit_once('.'),
                Some((_, "sh" | "dart"))
            ) {
                names.push(name);
            }
        }
    }
    names.sort_by_key(|s| {
        (
            ORDER.iter().position(|v| v == s).unwrap_or(ORDER.len()),
            s.to_lowercase(),
        )
    });
    let mut commands = names
        .iter()
        .map(|s| CommandSpec {
            program: if s.to_lowercase().ends_with(".dart") {
                "dart"
            } else {
                "bash"
            },
            directory: path.to_owned(),
            args: vec![format!("auto/{s}")],
            description: String::new(),
        })
        .collect::<Vec<_>>();
    for platform in ["android", "ios"] {
        let directory = path.join(platform);
        let file = read_optional(&directory.join("fastlane/Fastfile"))?;
        commands.extend(lanes(&file, &directory));
    }
    let data = read_optional(&auto.join("deploy.sh"))?
        .lines()
        .filter(|s| !s.trim_start().starts_with('#'))
        .collect::<Vec<_>>()
        .join("\n");
    let version = read_optional(&path.join("pubspec.yaml"))?
        .lines()
        .find_map(|s| s.strip_prefix("version:"))
        .unwrap_or("")
        .split('#')
        .next()
        .unwrap_or("")
        .trim()
        .trim_matches(['\'', '"'])
        .to_string();
    let (version_name, version_code) = split_pubspec_version(&version);
    let application_id = detect_application_id(path);
    let android_flavor = detect_android_flavor(path);
    let bundle_id = detect_bundle_id(path);
    let has_ios = path.join("ios").is_dir();
    Ok(Project {
        path: path.to_owned(),
        version,
        version_name,
        version_code,
        application_id,
        bundle_id,
        android_flavor,
        commands,
        legacy_distribution: data.contains("deploy_firebase_dis")
            || data.contains("firebase appdistribution"),
        play: data.contains("upload_to_chplay")
            || auto.join("check_play_images.dart").is_file()
            || path.join("android/fastlane/Fastfile").is_file(),
        has_ios,
    })
}

fn lanes(file: &str, directory: &Path) -> Vec<CommandSpec> {
    static PATTERN: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"^\s*(?:(default_platform|platform|lane)\s*\(?\s*:(\w+)(?:\s*\)|\s+do\b)|desc\s+['"](.+)['"]\s*$)"#).unwrap()
    });
    let mut entries = BTreeMap::new();
    let mut platform = "";
    let mut description = "";
    for line in file.lines() {
        let Some(c) = PATTERN.captures(line) else {
            continue;
        };
        if let Some(d) = c.get(3) {
            description = d.as_str();
            continue;
        }
        let name = c.get(2).unwrap().as_str();
        if &c[1] != "lane" {
            platform = name;
            continue;
        }
        let args = [platform, name]
            .iter()
            .filter(|a| !a.is_empty())
            .map(|a| a.to_string())
            .collect();
        entries.entry((name, platform)).or_insert(CommandSpec {
            program: "fastlane",
            args,
            directory: directory.to_owned(),
            description: description.to_string(),
        });
        description = "";
    }
    entries.into_values().collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_fastlane_platform_and_ignores_duplicates() {
        let lanes = lanes(
            "default_platform(:ios)\n desc 'Store'\n lane :ship do\nlane :ship do\n# lane :skip do\nplatform :android do\n lane :beta do",
            Path::new("ios"),
        );
        assert_eq!(lanes.len(), 2);
        assert_eq!(lanes[0].title(), "fastlane android beta");
        assert_eq!(lanes[1].description, "Store");
        assert_eq!(lanes[1].title(), "fastlane ios ship");
    }

    #[test]
    fn splits_version_and_trims_changelog() {
        assert_eq!(
            split_pubspec_version("2.5.1+142"),
            ("2.5.1".into(), Some(142))
        );
        assert_eq!(split_pubspec_version("1.0.0"), ("1.0.0".into(), None));
        let long = "a".repeat(600);
        let trimmed = trim_changelog(&long);
        assert_eq!(trimmed.chars().count(), MAX_CHANGELOG_CHARS);
        assert!(trimmed.ends_with('…'));
    }
}
