//! Release Error Ledger & Auto-Healer state.
//! Persists sanitized diagnostics (never raw logs or secrets) to isolated SQLite.

use amc_core::{
    healer::{Diagnosis, PlaybookKind, classify_error},
    project::CommandSpec,
};
use serde_json::json;
use std::path::{Path, PathBuf};
use uuid::Uuid;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    Resolved,
    Excluded,
    Open,
}

impl Status {
    fn as_str(self) -> &'static str {
        match self {
            Self::Resolved => "resolved",
            Self::Excluded => "excluded",
            Self::Open => "open",
        }
    }
    fn parse(s: &str) -> Self {
        match s {
            "resolved" => Self::Resolved,
            "excluded" => Self::Excluded,
            _ => Self::Open,
        }
    }
}

#[derive(Debug, Clone)]
pub struct Entry {
    pub id: String,
    pub timestamp: String,
    pub project: PathBuf,
    pub command: String,
    pub platform: String,
    pub rule_id: String,
    pub category_code: String,
    pub reason: String,
    pub summary: String,
    pub status: Status,
    pub playbook: Option<PlaybookKind>,
    pub conflict_code: Option<i64>,
    pub last_heal_note: Option<String>,
    pub snapshot_dir: Option<PathBuf>,
}

#[derive(Default)]
pub struct Ledger {
    pub items: Vec<Entry>,
    pub current: bool,
    pub platform: Option<&'static str>,
    pub status: Option<Status>,
}

impl Ledger {
    pub fn load_persisted(&mut self) {
        let Ok(payloads) = crate::store::load_ledger_payloads() else {
            return;
        };
        self.items.clear();
        for raw in payloads {
            if let Ok(v) = serde_json::from_str::<serde_json::Value>(&raw) {
                let playbook = v["playbook"]
                    .as_str()
                    .and_then(|s| serde_json::from_str::<PlaybookKind>(&format!("\"{s}\"")).ok());
                self.items.push(Entry {
                    id: v["id"].as_str().unwrap_or_default().to_string(),
                    timestamp: v["timestamp"].as_str().unwrap_or_default().to_string(),
                    project: PathBuf::from(v["project"].as_str().unwrap_or_default()),
                    command: v["command"].as_str().unwrap_or_default().to_string(),
                    platform: v["platform"].as_str().unwrap_or("—").to_string(),
                    rule_id: v["ruleId"].as_str().unwrap_or_default().to_string(),
                    category_code: v["categoryCode"]
                        .as_str()
                        .unwrap_or("BUILD_UNKNOWN")
                        .to_string(),
                    reason: v["reason"].as_str().unwrap_or("Lệnh thất bại").to_string(),
                    summary: v["summary"].as_str().unwrap_or_default().to_string(),
                    status: Status::parse(v["status"].as_str().unwrap_or("open")),
                    playbook,
                    conflict_code: v["conflictCode"].as_i64(),
                    last_heal_note: v["lastHealNote"].as_str().map(str::to_string),
                    snapshot_dir: v["snapshotDir"].as_str().map(PathBuf::from),
                });
            }
        }
    }

    fn persist_entry(entry: &Entry) {
        let payload = json!({
            "id": entry.id,
            "timestamp": entry.timestamp,
            "project": entry.project.to_string_lossy(),
            "command": entry.command,
            "platform": entry.platform,
            "ruleId": entry.rule_id,
            "categoryCode": entry.category_code,
            "reason": entry.reason,
            "summary": entry.summary,
            "status": entry.status.as_str(),
            "playbook": entry.playbook.and_then(|p| serde_json::to_value(p).ok()),
            "conflictCode": entry.conflict_code,
            "lastHealNote": entry.last_heal_note,
            "snapshotDir": entry.snapshot_dir.as_ref().map(|p| p.to_string_lossy().into_owned()),
        });
        let _ =
            crate::store::save_ledger_payload(&entry.id, &entry.timestamp, &payload.to_string());
    }

    pub fn record(
        &mut self,
        project: &Path,
        spec: &CommandSpec,
        err: Option<&str>,
        persist: bool,
    ) -> Option<Entry> {
        if spec.program == "git" {
            return None;
        }
        let command = spec.title();
        let Some(err_text) = err else {
            for entry in self.items.iter_mut().filter(|v| {
                v.project == project && v.command == command && v.status == Status::Open
            }) {
                entry.status = Status::Resolved;
                if persist {
                    Self::persist_entry(entry);
                }
            }
            return None;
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
        let platform = if kind.contains("android")
            || kind.contains("play_store")
            || kind.contains("chplay")
        {
            "Android"
        } else if kind.contains("ios") || kind.contains("app_store") || kind.contains("testflight")
        {
            "iOS"
        } else {
            "—"
        };
        let is_upload =
            kind.contains("upload") || kind.contains("deploy") || kind.contains("chplay");
        let diag: Diagnosis = classify_error(err_text, platform, is_upload);
        let status = if diag.excluded {
            Status::Excluded
        } else {
            Status::Open
        };
        let entry = Entry {
            id: Uuid::new_v4().to_string(),
            timestamp: crate::store::now_iso().unwrap_or_default(),
            project: project.to_path_buf(),
            command,
            platform: platform.into(),
            rule_id: diag.rule_id,
            category_code: diag.category.short_code().into(),
            reason: diag.title,
            summary: diag.exclusion_reason.unwrap_or(diag.summary),
            status,
            playbook: diag.playbook,
            conflict_code: diag.conflict_code,
            last_heal_note: None,
            snapshot_dir: None,
        };
        if self.items.len() >= 500 {
            self.items.pop();
        }
        if persist {
            Self::persist_entry(&entry);
        }
        self.items.insert(0, entry.clone());
        Some(entry)
    }

    pub fn record_heal_result(
        &mut self,
        entry_id: &str,
        note: String,
        snapshot_dir: Option<PathBuf>,
        resolved: bool,
        persist: bool,
    ) {
        if let Some(entry) = self.items.iter_mut().find(|e| e.id == entry_id) {
            entry.last_heal_note = Some(note);
            if snapshot_dir.is_some() {
                entry.snapshot_dir = snapshot_dir;
            }
            if resolved {
                entry.status = Status::Resolved;
            }
            if persist {
                Self::persist_entry(entry);
            }
        }
    }

    pub fn matches(&self, e: &Entry, project: Option<&Path>, query: &str) -> bool {
        (!self.current || Some(e.project.as_path()) == project)
            && self.platform.is_none_or(|p| p == e.platform)
            && self.status.is_none_or(|s| s == e.status)
            && (query.is_empty()
                || format!(
                    "{} {} {} {} {} {}",
                    e.command,
                    e.project.display(),
                    e.platform,
                    e.reason,
                    e.rule_id,
                    e.category_code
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
        ledger.record(
            project,
            &spec,
            Some("Execution failed for task with sensitive-token"),
            false,
        );
        ledger.record(project, &spec, Some("keystore not found"), false);
        ledger.record(Path::new("another"), &spec, None, false);
        // Newest is inserted at index 0 (keystore -> Excluded), index 1 is Gradle -> Open.
        assert_eq!(ledger.items[0].status, Status::Excluded);
        assert_eq!(ledger.items[1].status, Status::Open);
        ledger.record(project, &spec, None, false);
        assert_eq!(ledger.items[1].status, Status::Resolved);
        assert_eq!(ledger.items[0].status, Status::Excluded);
        ledger.current = true;
        assert!(!ledger.matches(&ledger.items[1], Some(project), "sensitive-token"));
        assert!(ledger.matches(&ledger.items[1], Some(project), "gradle"));
        assert!(!ledger.matches(&ledger.items[1], None, "gradle"));
    }
}
