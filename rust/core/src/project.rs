use regex::Regex;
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
    pub commands: Vec<CommandSpec>,
    pub legacy_distribution: bool,
    pub play: bool,
}

fn read_optional(path: &Path) -> io::Result<String> {
    match fs::read_to_string(path) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(String::new()),
        r => r,
    }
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
    Ok(Project {
        path: path.to_owned(),
        version,
        commands,
        legacy_distribution: data.contains("deploy_firebase_dis")
            || data.contains("firebase appdistribution"),
        play: data.contains("upload_to_chplay") || auto.join("check_play_images.dart").is_file(),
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
