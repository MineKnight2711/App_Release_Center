//! Session-only release failures. Never retain the actual build output or credentials.
use amc_core::project::CommandSpec;
use std::path::{Path, PathBuf};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Status {
    Resolved,
    Excluded,
    Open,
}

pub struct Entry {
    pub project: PathBuf,
    pub command: String,
    pub platform: &'static str,
    pub reason: &'static str,
    pub status: Status,
}
#[derive(Default)]
pub struct Ledger {
    pub items: Vec<Entry>,
    pub current: bool,
    pub platform: Option<&'static str>,
    pub status: Option<Status>,
}

impl Ledger {
    pub fn record(&mut self, project: &Path, spec: &CommandSpec, err: Option<&str>) {
        if spec.program == "git" {
            return;
        }
        let command = spec.title();
        let Some(err) = err else {
            for entry in self.items.iter_mut().filter(|v| {
                v.project == project && v.command == command && v.status == Status::Open
            }) {
                entry.status = Status::Resolved;
            }
            return;
        };
        let kind = format!(
            "{} {}",
            spec.directory
                .file_name()
                .unwrap_or_default()
                .to_string_lossy(),
            command
        )
        .to_lowercase();
        let platform = if kind.contains("android") || kind.contains("play_store") {
            "Android"
        } else if kind.contains("ios") || kind.contains("app_store") {
            "iOS"
        } else {
            "—"
        };
        let text = err.to_lowercase();
        let (reason, status) = if [
            "provisioning profile",
            "code signing",
            "keystore",
            "signing certificate",
        ]
        .iter()
        .any(|word| text.contains(word))
        {
            ("Chữ ký ứng dụng", Status::Excluded)
        } else if [
            "permission denied",
            "unauthorized",
            "access denied",
            "forbidden",
        ]
        .iter()
        .any(|word| text.contains(word))
        {
            ("Quyền truy cập", Status::Excluded)
        } else if text.contains("timeout") || text.contains("quá thời gian") {
            ("Hết thời gian chờ", Status::Open)
        } else if text.contains("gradle") {
            ("Gradle", Status::Open)
        } else if text.contains("xcodebuild") {
            ("Xcode", Status::Open)
        } else {
            ("Lệnh thất bại", Status::Open)
        };
        if self.items.len() >= 250 {
            self.items.remove(0);
        }
        self.items.push(Entry {
            project: project.to_path_buf(),
            command,
            platform,
            reason,
            status,
        });
    }
    pub fn matches(&self, e: &Entry, project: Option<&Path>, query: &str) -> bool {
        (!self.current || Some(e.project.as_path()) == project)
            && self.platform.is_none_or(|p| p == e.platform)
            && self.status.is_none_or(|s| s == e.status)
            && (query.is_empty()
                || format!(
                    "{} {} {} {}",
                    e.command,
                    e.project.display(),
                    e.platform,
                    e.reason
                )
                .to_lowercase()
                .contains(query))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn failures_are_scoped_and_secrets_are_not_kept() {
        let mut ledger = Ledger::default();
        let project = Path::new("example");
        let spec = CommandSpec {
            program: "fastlane",
            directory: "android".into(),
            args: vec!["build".into()],
            description: String::new(),
        };
        ledger.record(project, &spec, Some("Gradle failed with sensitive-token"));
        ledger.record(project, &spec, Some("keystore not found"));
        ledger.record(Path::new("another"), &spec, None);
        assert!(ledger.items[0].status == Status::Open);
        ledger.record(project, &spec, None);
        assert!(
            ledger.items[0].status == Status::Resolved
                && ledger.items[1].status == Status::Excluded
        );
        ledger.current = true;
        assert!(!ledger.matches(&ledger.items[0], Some(project), "sensitive-token"));
        assert!(ledger.matches(&ledger.items[0], Some(project), "gradle"));
        assert!(!ledger.matches(&ledger.items[0], None, "gradle"));
    }
}
