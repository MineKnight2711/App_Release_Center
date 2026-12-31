//! Plan Studio data models, validation invariants, quick-add parser, and reminders.
//! Matches Flutter `lib/app/modules/plan_studio/` JSON schemas (schemaVersion 3).

use regex::Regex;
use serde::{Deserialize, Serialize};
use std::sync::LazyLock;

pub const PRIORITIES: [&str; 4] = ["P0", "P1", "P2", "P3"];
pub const TYPES: [&str; 3] = ["task", "plan", "note"];
pub const STATES: [(&str, &str); 6] = [
    ("backlog", "Chưa xử lý"),
    ("ready", "Sẵn sàng"),
    ("inProgress", "Đang làm"),
    ("blocked", "Bị chặn"),
    ("review", "Chờ kiểm tra"),
    ("done", "Hoàn tất"),
];

pub const MAX_ACTIVE_REMINDERS: usize = 3;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ChecklistItem {
    pub text: String,
    #[serde(default)]
    pub done: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct NoteEntry {
    pub body: String,
    pub at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ActivityEntry {
    pub at: String,
    pub text: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct DueHistoryEntry {
    pub from: Option<String>,
    pub to: Option<String>,
    pub at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct WorkItem {
    pub id: String,
    pub number: i64,
    pub project_id: String,
    pub title: String,
    #[serde(default)]
    pub body: String,
    pub status: String,
    pub priority: String,
    #[serde(rename = "type")]
    pub kind: String,
    #[serde(default)]
    pub parent_id: Option<String>,
    #[serde(default)]
    pub order: i64,
    #[serde(default = "one")]
    pub revision: i64,
    #[serde(default)]
    pub blocked_reason: String,
    #[serde(default)]
    pub archived: bool,
    #[serde(default)]
    pub created_at: String,
    #[serde(default)]
    pub updated_at: String,
    #[serde(default)]
    pub completed_at: Option<String>,
    #[serde(default)]
    pub due_at_utc: Option<String>,
    #[serde(default)]
    pub due_all_day: bool,
    #[serde(default)]
    pub labels: Vec<String>,
    #[serde(default)]
    pub checklist: Vec<ChecklistItem>,
    #[serde(default)]
    pub notes: Vec<NoteEntry>,
    #[serde(default)]
    pub activity: Vec<ActivityEntry>,
    #[serde(default)]
    pub due_history: Vec<DueHistoryEntry>,
}

fn one() -> i64 {
    1
}

impl WorkItem {
    pub fn code(&self) -> String {
        format!("MPS-{:03}", self.number.max(0))
    }

    pub fn priority_index(&self) -> usize {
        PRIORITIES
            .iter()
            .position(|p| *p == self.priority)
            .unwrap_or(2)
    }

    pub fn kind_index(&self) -> usize {
        TYPES.iter().position(|t| *t == self.kind).unwrap_or(0)
    }

    pub fn status_index(&self) -> usize {
        STATES
            .iter()
            .position(|(id, _)| *id == self.status)
            .unwrap_or(0)
    }

    pub fn checklist_done_count(&self) -> usize {
        self.checklist.iter().filter(|c| c.done).count()
    }
}

/// Validates Flutter Plan Studio ticket invariants before save/move.
pub fn validate_work_item(item: &WorkItem, open_children_count: usize) -> Result<(), String> {
    if item.title.trim().is_empty() {
        return Err("Vui lòng nhập tiêu đề".into());
    }
    if !STATES.iter().any(|(id, _)| *id == item.status) {
        return Err("Trạng thái không hợp lệ".into());
    }
    if !PRIORITIES.contains(&item.priority.as_str()) {
        return Err("Độ ưu tiên không hợp lệ".into());
    }
    if !TYPES.contains(&item.kind.as_str()) {
        return Err("Loại ticket không hợp lệ".into());
    }
    if item.status == "blocked" && item.blocked_reason.trim().is_empty() {
        return Err("Trạng thái Bị chặn cần nhập lý do chặn.".into());
    }
    if matches!(item.status.as_str(), "review" | "done") && item.checklist.iter().any(|c| !c.done) {
        return Err(
            "Hoàn thành toàn bộ checklist trước khi chuyển sang Chờ kiểm tra / Hoàn tất.".into(),
        );
    }
    if item.kind == "plan" && item.status == "done" && open_children_count > 0 {
        return Err(format!(
            "Kế hoạch vẫn còn {open_children_count} task con chưa hoàn tất."
        ));
    }
    Ok(())
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DueState {
    Overdue,
    Today,
    Soon,
    ThisWeek,
    Later,
    None,
    DoneOnTime,
    DoneLate,
}

impl DueState {
    pub fn label(self) -> &'static str {
        match self {
            Self::Overdue => "Quá hạn",
            Self::Today => "Hôm nay",
            Self::Soon => "Sắp đến hạn",
            Self::ThisWeek => "Tuần này",
            Self::Later => "Sắp tới",
            Self::None => "",
            Self::DoneOnTime => "Đúng hạn",
            Self::DoneLate => "Xong trễ",
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PlanReminder {
    pub id: String,
    pub item_id: String,
    pub scheduled_at: String,
    pub eligible_at: String,
    pub offset_minutes: Option<i64>,
    pub interval_minutes: Option<i64>,
    pub state: String,
    pub revision: i64,
}

impl PlanReminder {
    pub fn is_active(&self) -> bool {
        matches!(self.state.as_str(), "pending" | "presented" | "snoozed")
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct QuickAddParsed {
    pub title: String,
    pub priority: Option<usize>,
    pub labels: Vec<String>,
    pub due_token: Option<String>,
}

/// Parses quick-add syntax: `!p0..p3`, `#tag`, and `^<due expression>`.
pub fn parse_quick_add(raw: &str) -> QuickAddParsed {
    static PRIO_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)\B!p([0-3])\b").unwrap());
    static TAG_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?i)(?:^|\s)#([A-Za-z0-9_-]{1,32})").unwrap());
    static DUE_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?i)\^((?:hom\s+nay|hn|ngay\s+mai|mai|mot|tuan\s+sau|cuoi\s+tuan|chu\s+nhat|cn|thu\s+[2-7]|t[2-7]|\d{1,2}/\d{1,2}(?:/\d{2,4})?)(?:\s+\d{1,2}(?::\d{2}|h(?:\d{2})?))?|\d{1,2}(?::\d{2}|h(?:\d{2})?))").unwrap()
    });

    let mut priority = None;
    if let Some(cap) = PRIO_RE.captures(raw) {
        priority = cap[1].parse::<usize>().ok();
    }
    let mut labels = Vec::new();
    for cap in TAG_RE.captures_iter(raw) {
        let tag = cap[1].to_lowercase();
        if !labels.contains(&tag) {
            labels.push(tag);
        }
    }
    let due_token = DUE_RE.captures(raw).map(|c| c[1].trim().to_string());

    let mut title = PRIO_RE.replace_all(raw, " ").into_owned();
    title = DUE_RE.replace_all(&title, " ").into_owned();
    title = TAG_RE.replace_all(&title, " ").into_owned();
    let collapsed = title.split_whitespace().collect::<Vec<_>>().join(" ");

    QuickAddParsed {
        title: collapsed,
        priority,
        labels,
        due_token,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn quick_add_extracts_priority_labels_and_due() {
        let parsed = parse_quick_add("Fix payment crash !p0 #billing #urgent #billing ^mai 15:30");
        assert_eq!(parsed.title, "Fix payment crash");
        assert_eq!(parsed.priority, Some(0));
        assert_eq!(parsed.labels, vec!["billing", "urgent"]);
        assert_eq!(parsed.due_token.as_deref(), Some("mai 15:30"));
    }

    #[test]
    fn validates_blocked_and_checklist_invariants() {
        let mut item = WorkItem {
            id: "1".into(),
            number: 1,
            project_id: "p".into(),
            title: "Ship release".into(),
            body: String::new(),
            status: "blocked".into(),
            priority: "P1".into(),
            kind: "task".into(),
            parent_id: None,
            order: 0,
            revision: 1,
            blocked_reason: String::new(),
            archived: false,
            created_at: String::new(),
            updated_at: String::new(),
            completed_at: None,
            due_at_utc: None,
            due_all_day: false,
            labels: vec![],
            checklist: vec![ChecklistItem {
                text: "Sign AAB".into(),
                done: false,
            }],
            notes: vec![],
            activity: vec![],
            due_history: vec![],
        };
        assert!(validate_work_item(&item, 0).is_err());
        item.blocked_reason = "Waiting for Apple review".into();
        assert!(validate_work_item(&item, 0).is_ok());
        item.status = "done".into();
        assert!(validate_work_item(&item, 0).is_err());
        item.checklist[0].done = true;
        assert!(validate_work_item(&item, 0).is_ok());
    }
}
