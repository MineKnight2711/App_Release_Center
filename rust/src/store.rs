//! Isolated desktop profile (`amc-rust/studio.sqlite3`).
//! Never modifies the Flutter database in place; supports read-only import & schema v3 backup.

use amc_core::{
    api_tool::{ApiToolHistoryEntry, ApiToolSnapshot},
    plan::{
        ActivityEntry, ChecklistItem, DueHistoryEntry, MAX_ACTIVE_REMINDERS, NoteEntry,
        PlanReminder, WorkItem, parse_quick_add, validate_work_item,
    },
    project::ProjectReleaseConfig,
};
use rusqlite::{Connection, OpenFlags, OptionalExtension, params};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
};
use time::{
    Date, Duration, Month, OffsetDateTime, PrimitiveDateTime, Time,
    format_description::well_known::Rfc3339,
};
use uuid::Uuid;

use crate::Result;

pub use amc_core::plan::{PRIORITIES, STATES, TYPES};

#[derive(Debug, Clone)]
pub enum Edit {
    Read,
    Add {
        title: String,
        body: String,
        status: usize,
        priority: usize,
        kind: usize,
        blocked_reason: String,
        due_at_utc: Option<String>,
        due_all_day: bool,
        labels: Vec<String>,
        checklist: Vec<ChecklistItem>,
    },
    QuickAdd {
        raw: String,
        status: usize,
    },
    Update(Box<WorkItem>),
    Move {
        id: String,
        revision: i64,
        target_status: String,
        before_id: Option<String>,
    },
    ToggleCheck {
        id: String,
        revision: i64,
        index: usize,
    },
    AddNote {
        id: String,
        revision: i64,
        body: String,
    },
    Archive {
        id: String,
        revision: i64,
        archived: bool,
    },
    Delete(String),
}

#[derive(Debug, Clone, Default)]
pub struct Board {
    pub tickets: Vec<WorkItem>,
    pub archived_tickets: Vec<WorkItem>,
    pub reminders: Vec<PlanReminder>,
    pub recents: Vec<PathBuf>,
}

pub fn data_dir() -> Result<PathBuf> {
    let dir = dirs::data_local_dir()
        .ok_or("Không tìm thấy thư mục dữ liệu")?
        .join("amc-rust");
    std::fs::create_dir_all(&dir).map_err(err)?;
    Ok(dir)
}

fn db_path() -> Result<PathBuf> {
    Ok(data_dir()?.join("studio.sqlite3"))
}

fn err(e: impl ToString) -> String {
    e.to_string()
}

pub fn now_iso() -> Result<String> {
    OffsetDateTime::now_utc().format(&Rfc3339).map_err(err)
}

fn ensure_schema(db: &Connection) -> Result<()> {
    db.execute_batch(
        "CREATE TABLE IF NOT EXISTS projects(
            id TEXT PRIMARY KEY,
            path TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            last_open TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS tickets(
            id TEXT PRIMARY KEY,
            number INTEGER UNIQUE NOT NULL,
            payload TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS tickets_by_project
            ON tickets(json_extract(payload,'$.projectId'), number);
        CREATE TABLE IF NOT EXISTS reminders(
            id TEXT PRIMARY KEY,
            item_id TEXT NOT NULL,
            scheduled_at TEXT NOT NULL,
            eligible_at TEXT NOT NULL,
            offset_minutes INTEGER,
            interval_minutes INTEGER,
            state TEXT NOT NULL,
            revision INTEGER NOT NULL DEFAULT 1
        );
        CREATE INDEX IF NOT EXISTS reminders_due ON reminders(state, eligible_at);
        CREATE INDEX IF NOT EXISTS reminders_item ON reminders(item_id);
        CREATE TABLE IF NOT EXISTS ui_settings(
            id INTEGER PRIMARY KEY CHECK(id=1),
            value TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS project_release_config(
            project_path TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS release_ledger(
            id TEXT PRIMARY KEY,
            created_at TEXT NOT NULL,
            payload TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS git_repo_links(
            repo_key TEXT PRIMARY KEY,
            local_path TEXT NOT NULL,
            notes TEXT NOT NULL DEFAULT ''
        );
        CREATE TABLE IF NOT EXISTS api_tool_store(
            kind TEXT NOT NULL,
            id TEXT NOT NULL,
            collection_id TEXT NOT NULL DEFAULT '',
            data TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            PRIMARY KEY (kind, id)
        );
        CREATE TABLE IF NOT EXISTS api_tool_history(
            id TEXT PRIMARY KEY,
            sent_at TEXT NOT NULL,
            data TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS project_resources(
            id TEXT PRIMARY KEY,
            project_path TEXT NOT NULL,
            kind TEXT NOT NULL,
            title TEXT NOT NULL,
            value TEXT NOT NULL,
            notes TEXT NOT NULL DEFAULT '',
            updated_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS project_resources_by_path
            ON project_resources(project_path, updated_at DESC);",
    )
    .map_err(err)
}

fn parse_work_item(payload: &str) -> Result<WorkItem> {
    serde_json::from_str::<WorkItem>(payload).map_err(err)
}

/// Parses quick-add Vietnamese due tokens (or `YYYY-MM-DD [HH:MM]`) into `(iso_utc, all_day)`.
pub fn parse_due_input(raw: &str, now: OffsetDateTime) -> Option<(String, bool)> {
    let text = raw.trim();
    if text.is_empty() {
        return None;
    }
    // Accept ISO-8601 directly if already valid.
    if let Ok(dt) = OffsetDateTime::parse(text, &Rfc3339) {
        return dt.format(&Rfc3339).ok().map(|s| (s, false));
    }
    // Accept `YYYY-MM-DD` or `YYYY-MM-DD HH:MM`.
    let parts: Vec<&str> = text.split_whitespace().collect();
    if let Some(first) = parts.first()
        && let Some((y, rest)) = first.split_once('-')
        && let Some((m, d)) = rest.split_once('-')
        && let (Ok(year), Ok(month_num), Ok(day)) =
            (y.parse::<i32>(), m.parse::<u8>(), d.parse::<u8>())
        && let Ok(month) = Month::try_from(month_num)
        && let Ok(date) = Date::from_calendar_date(year, month, day)
    {
        let (time_val, all_day) = if let Some(t_str) = parts.get(1) {
            parse_hm(t_str)
                .map(|t| (t, false))
                .unwrap_or((Time::from_hms(23, 59, 59).unwrap(), true))
        } else {
            (Time::from_hms(23, 59, 59).unwrap(), true)
        };
        let dt = PrimitiveDateTime::new(date, time_val).assume_offset(now.offset());
        return dt
            .to_offset(time::UtcOffset::UTC)
            .format(&Rfc3339)
            .ok()
            .map(|s| (s, all_day));
    }

    let lower = text.to_lowercase();
    let today = now.date();
    let mut time_opt: Option<Time> = None;
    let mut date_part = lower.as_str();

    if let Some((left, right)) = lower.rsplit_once(' ')
        && let Some(t) = parse_hm(right)
    {
        time_opt = Some(t);
        date_part = left.trim();
    } else if let Some(t) = parse_hm(&lower) {
        let dt = PrimitiveDateTime::new(today, t).assume_offset(now.offset());
        return dt
            .to_offset(time::UtcOffset::UTC)
            .format(&Rfc3339)
            .ok()
            .map(|s| (s, false));
    }

    let target_date = match date_part {
        "hom nay" | "hôm nay" | "hn" | "today" => Some(today),
        "mai" | "ngay mai" | "ngày mai" | "tomorrow" => Some(today + Duration::days(1)),
        "mot" | "mốt" => Some(today + Duration::days(2)),
        "tuan sau" | "tuần sau" => Some(today + Duration::days(7)),
        "cuoi tuan" | "cuối tuần" | "cn" | "chu nhat" | "chủ nhật" => {
            let days_to_sun = (7 - today.weekday().number_from_monday() as i64).rem_euclid(7);
            let add = if days_to_sun == 0 { 7 } else { days_to_sun };
            Some(today + Duration::days(add))
        }
        s if s.starts_with("thu ")
            || s.starts_with("thứ ")
            || (s.len() == 2 && s.starts_with('t')) =>
        {
            let digit = s.chars().last().and_then(|c| c.to_digit(10))?;
            if !(2..=7).contains(&digit) {
                return None;
            }
            let target_mon = (digit - 1) as i64; // thu 2 = Monday(1) .. thu 7 = Saturday(6)
            let cur_mon = today.weekday().number_from_monday() as i64;
            let mut diff = (target_mon - cur_mon).rem_euclid(7);
            if diff == 0 {
                diff = 7;
            }
            Some(today + Duration::days(diff))
        }
        other => {
            let nums: Vec<&str> = other.split('/').collect();
            if nums.len() == 2 || nums.len() == 3 {
                let d = nums[0].parse::<u8>().ok()?;
                let m = nums[1].parse::<u8>().ok()?;
                let y = if nums.len() == 3 {
                    let raw_y = nums[2].parse::<i32>().ok()?;
                    if raw_y < 100 { 2000 + raw_y } else { raw_y }
                } else {
                    today.year()
                };
                Date::from_calendar_date(y, Month::try_from(m).ok()?, d).ok()
            } else {
                None
            }
        }
    }?;

    let (time_val, all_day) = match time_opt {
        Some(t) => (t, false),
        None => (Time::from_hms(23, 59, 59).unwrap(), true),
    };
    let dt = PrimitiveDateTime::new(target_date, time_val).assume_offset(now.offset());
    dt.to_offset(time::UtcOffset::UTC)
        .format(&Rfc3339)
        .ok()
        .map(|s| (s, all_day))
}

fn parse_hm(s: &str) -> Option<Time> {
    let s = s.trim();
    if let Some((h, m)) = s.split_once(':') {
        let hour: u8 = h.parse().ok()?;
        let min: u8 = m.parse().ok()?;
        return Time::from_hms(hour, min, 0).ok();
    }
    if let Some((h, m)) = s.split_once('h') {
        let hour: u8 = h.parse().ok()?;
        let min: u8 = if m.is_empty() { 0 } else { m.parse().ok()? };
        return Time::from_hms(hour, min, 0).ok();
    }
    None
}

pub fn local_offset() -> time::UtcOffset {
    time::UtcOffset::from_hms(7, 0, 0).unwrap()
}

pub fn local_now() -> OffsetDateTime {
    OffsetDateTime::now_utc().to_offset(local_offset())
}

fn reminder_anchor_utc(due_at_utc: &str, due_all_day: bool) -> Option<OffsetDateTime> {
    let parsed = OffsetDateTime::parse(due_at_utc, &Rfc3339).ok()?;
    if !due_all_day {
        return Some(parsed);
    }
    let offset = local_offset();
    let local_date = parsed.to_offset(offset).date();
    let anchor_local =
        PrimitiveDateTime::new(local_date, Time::from_hms(9, 0, 0).unwrap()).assume_offset(offset);
    Some(anchor_local.to_offset(time::UtcOffset::UTC))
}

pub fn load(project: Option<PathBuf>, edit: Edit) -> Result<Board> {
    let mut db = Connection::open(db_path()?).map_err(err)?;
    query(&mut db, project, edit)
}

fn reconcile_reminders_tx(
    tx: &rusqlite::Transaction<'_>,
    item: &WorkItem,
    due_changed: bool,
) -> Result<()> {
    if item.archived || item.status == "done" {
        tx.execute(
            "UPDATE reminders SET state='cancelled', revision=revision+1
             WHERE item_id=?1 AND state IN ('pending','presented','snoozed','paused')",
            [&item.id],
        )
        .map_err(err)?;
        return Ok(());
    }
    if due_changed {
        let mut stmt = tx
            .prepare(
                "SELECT id, offset_minutes FROM reminders
                 WHERE item_id=?1 AND offset_minutes IS NOT NULL
                   AND state IN ('pending','presented','snoozed','paused')",
            )
            .map_err(err)?;
        let old: Vec<(String, i64)> = stmt
            .query_map([&item.id], |r| Ok((r.get(0)?, r.get(1)?)))
            .map_err(err)?
            .collect::<rusqlite::Result<_>>()
            .map_err(err)?;
        drop(stmt);

        for (rid, offset) in old {
            tx.execute(
                "UPDATE reminders SET state='cancelled', revision=revision+1 WHERE id=?1",
                [&rid],
            )
            .map_err(err)?;
            if let Some(due) = &item.due_at_utc
                && let Some(anchor) = reminder_anchor_utc(due, item.due_all_day)
            {
                let sched = (anchor - Duration::minutes(offset))
                    .format(&Rfc3339)
                    .map_err(err)?;
                tx.execute(
                    "INSERT INTO reminders(id,item_id,scheduled_at,eligible_at,offset_minutes,interval_minutes,state,revision)
                     VALUES (?1,?2,?3,?3,?4,NULL,'pending',1)",
                    params![Uuid::new_v4().to_string(), item.id, sched, offset],
                )
                .map_err(err)?;
            }
        }
    }
    Ok(())
}

fn load_project_items(tx: &rusqlite::Transaction<'_>, project_id: &str) -> Result<Vec<WorkItem>> {
    let mut stmt = tx
        .prepare(
            "SELECT payload FROM tickets
             WHERE json_extract(payload,'$.projectId')=?1
             ORDER BY COALESCE(json_extract(payload,'$.order'), number) ASC, number DESC",
        )
        .map_err(err)?;
    let rows = stmt
        .query_map([project_id], |r| r.get::<_, String>(0))
        .map_err(err)?
        .collect::<rusqlite::Result<Vec<_>>>()
        .map_err(err)?;
    rows.into_iter().map(|p| parse_work_item(&p)).collect()
}

fn load_reminders_tx(
    tx: &rusqlite::Transaction<'_>,
    item_ids: &[String],
) -> Result<Vec<PlanReminder>> {
    if item_ids.is_empty() {
        return Ok(vec![]);
    }
    let mut stmt = tx
        .prepare(
            "SELECT id,item_id,scheduled_at,eligible_at,offset_minutes,interval_minutes,state,revision
             FROM reminders WHERE state IN ('pending','presented','snoozed','paused')
             ORDER BY eligible_at ASC",
        )
        .map_err(err)?;
    let all = stmt
        .query_map([], |r| {
            Ok(PlanReminder {
                id: r.get(0)?,
                item_id: r.get(1)?,
                scheduled_at: r.get(2)?,
                eligible_at: r.get(3)?,
                offset_minutes: r.get(4)?,
                interval_minutes: r.get(5)?,
                state: r.get(6)?,
                revision: r.get(7)?,
            })
        })
        .map_err(err)?
        .collect::<rusqlite::Result<Vec<_>>>()
        .map_err(err)?;
    Ok(all
        .into_iter()
        .filter(|r| item_ids.contains(&r.item_id))
        .collect())
}

fn query(db: &mut Connection, project: Option<PathBuf>, edit: Edit) -> Result<Board> {
    ensure_schema(db)?;
    let tx = db
        .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)
        .map_err(err)?;
    let mut board = Board::default();
    if let Some(project) = project {
        let path = project.to_str().ok_or("Đường dẫn không phải UTF-8")?;
        let now = now_iso()?;
        let project_id: String = tx
            .query_row(
                "INSERT INTO projects VALUES (?1,?2,?3,?4)
                 ON CONFLICT(path) DO UPDATE SET last_open=excluded.last_open
                 RETURNING id",
                params![
                    Uuid::new_v4().to_string(),
                    path,
                    project.file_name().unwrap_or_default().to_string_lossy(),
                    now
                ],
                |r| r.get(0),
            )
            .map_err(err)?;

        let all_before = load_project_items(&tx, &project_id)?;

        match edit {
            Edit::Read => {}
            Edit::QuickAdd { raw, status } => {
                let parsed = parse_quick_add(&raw);
                if parsed.title.trim().is_empty() {
                    return Err("Vui lòng nhập tiêu đề ticket".into());
                }
                let local_now = local_now();
                let (due_at_utc, due_all_day) = parsed
                    .due_token
                    .as_deref()
                    .and_then(|tok| parse_due_input(tok, local_now))
                    .map(|(iso, all)| (Some(iso), all))
                    .unwrap_or((None, false));
                let status_str = STATES.get(status).ok_or("Trạng thái không hợp lệ")?.0;
                let priority_str = PRIORITIES[parsed.priority.unwrap_or(2)];
                let id = Uuid::new_v4().to_string();
                let number: i64 = tx
                    .query_row("SELECT COALESCE(MAX(number),0)+1 FROM tickets", [], |r| {
                        r.get(0)
                    })
                    .map_err(err)?;
                let order = all_before
                    .iter()
                    .filter(|t| !t.archived && t.status == status_str)
                    .count() as i64;
                let item = WorkItem {
                    id: id.clone(),
                    number,
                    project_id: project_id.clone(),
                    title: parsed.title,
                    body: String::new(),
                    status: status_str.into(),
                    priority: priority_str.into(),
                    kind: "task".into(),
                    parent_id: None,
                    order,
                    revision: 1,
                    blocked_reason: String::new(),
                    archived: false,
                    created_at: now.clone(),
                    updated_at: now.clone(),
                    completed_at: (status_str == "done").then(|| now.clone()),
                    due_at_utc,
                    due_all_day,
                    labels: parsed.labels,
                    checklist: vec![],
                    notes: vec![],
                    activity: vec![ActivityEntry {
                        at: now.clone(),
                        text: "Tạo nhanh ticket".into(),
                    }],
                    due_history: vec![],
                };
                validate_work_item(&item, 0)?;
                tx.execute(
                    "INSERT INTO tickets VALUES (?1,?2,?3)",
                    params![id, number, serde_json::to_string(&item).map_err(err)?],
                )
                .map_err(err)?;
            }
            Edit::Add {
                title,
                body,
                status,
                priority,
                kind,
                blocked_reason,
                due_at_utc,
                due_all_day,
                labels,
                checklist,
            } => {
                if priority >= PRIORITIES.len() || kind >= TYPES.len() || status >= STATES.len() {
                    return Err("Thuộc tính không hợp lệ".into());
                }
                let status_str = STATES[status].0;
                let id = Uuid::new_v4().to_string();
                let number: i64 = tx
                    .query_row("SELECT COALESCE(MAX(number),0)+1 FROM tickets", [], |r| {
                        r.get(0)
                    })
                    .map_err(err)?;
                let order = all_before
                    .iter()
                    .filter(|t| !t.archived && t.status == status_str)
                    .count() as i64;
                let item = WorkItem {
                    id: id.clone(),
                    number,
                    project_id: project_id.clone(),
                    title: title.trim().to_string(),
                    body,
                    status: status_str.into(),
                    priority: PRIORITIES[priority].into(),
                    kind: TYPES[kind].into(),
                    parent_id: None,
                    order,
                    revision: 1,
                    blocked_reason: blocked_reason.trim().to_string(),
                    archived: false,
                    created_at: now.clone(),
                    updated_at: now.clone(),
                    completed_at: (status_str == "done").then(|| now.clone()),
                    due_at_utc,
                    due_all_day,
                    labels,
                    checklist,
                    notes: vec![],
                    activity: vec![ActivityEntry {
                        at: now.clone(),
                        text: "Tạo ticket".into(),
                    }],
                    due_history: vec![],
                };
                validate_work_item(&item, 0)?;
                tx.execute(
                    "INSERT INTO tickets VALUES (?1,?2,?3)",
                    params![id, number, serde_json::to_string(&item).map_err(err)?],
                )
                .map_err(err)?;
            }
            Edit::Update(updated) => {
                let mut updated = *updated;
                let existing = all_before
                    .iter()
                    .find(|t| t.id == updated.id && t.revision == updated.revision)
                    .cloned()
                    .ok_or("Công việc đã thay đổi. Hãy tải lại.")?;
                let open_children = all_before
                    .iter()
                    .filter(|t| {
                        !t.archived
                            && t.parent_id.as_deref() == Some(updated.id.as_str())
                            && t.status != "done"
                    })
                    .count();
                updated.title = updated.title.trim().to_string();
                updated.blocked_reason = updated.blocked_reason.trim().to_string();
                validate_work_item(&updated, open_children)?;

                let due_changed = existing.due_at_utc != updated.due_at_utc
                    || existing.due_all_day != updated.due_all_day;
                if due_changed {
                    updated.due_history.push(DueHistoryEntry {
                        from: existing.due_at_utc.clone(),
                        to: updated.due_at_utc.clone(),
                        at: now.clone(),
                    });
                }
                if updated.status == "done" && existing.status != "done" {
                    updated.completed_at = Some(now.clone());
                } else if updated.status != "done" {
                    updated.completed_at = None;
                }
                if updated.status != existing.status {
                    updated.activity.push(ActivityEntry {
                        at: now.clone(),
                        text: format!("Chuyển cột: {} -> {}", existing.status, updated.status),
                    });
                }
                updated.updated_at = now.clone();
                updated.revision = existing.revision + 1;
                tx.execute(
                    "UPDATE tickets SET payload=?1 WHERE id=?2",
                    params![serde_json::to_string(&updated).map_err(err)?, updated.id],
                )
                .map_err(err)?;
                reconcile_reminders_tx(&tx, &updated, due_changed)?;
                reopen_done_parent_if_needed(&tx, &all_before, &updated, &now)?;
            }
            Edit::Move {
                id,
                revision,
                target_status,
                before_id,
            } => {
                let mut moved = all_before
                    .iter()
                    .find(|t| t.id == id && t.revision == revision)
                    .cloned()
                    .ok_or("Công việc đã thay đổi. Hãy tải lại.")?;
                if moved.archived {
                    return Err("Không thể di chuyển ticket đã lưu trữ.".into());
                }
                let open_children = all_before
                    .iter()
                    .filter(|t| {
                        !t.archived
                            && t.parent_id.as_deref() == Some(id.as_str())
                            && t.status != "done"
                    })
                    .count();
                let status_changed = moved.status != target_status;
                moved.status = target_status.clone();
                validate_work_item(&moved, open_children)?;

                let mut lane: Vec<WorkItem> = all_before
                    .iter()
                    .filter(|t| !t.archived && t.status == target_status && t.id != id)
                    .cloned()
                    .collect();
                lane.sort_by_key(|t| (t.order, t.number));
                let insert_at = before_id
                    .as_deref()
                    .and_then(|bid| lane.iter().position(|t| t.id == bid))
                    .unwrap_or(lane.len());
                if status_changed {
                    if target_status == "done" {
                        moved.completed_at = Some(now.clone());
                    } else {
                        moved.completed_at = None;
                    }
                    moved.activity.push(ActivityEntry {
                        at: now.clone(),
                        text: format!("Di chuyển sang {target_status}"),
                    });
                }
                lane.insert(insert_at, moved.clone());

                for (idx, item) in lane.iter_mut().enumerate() {
                    let new_order = idx as i64;
                    if item.id == id || item.order != new_order {
                        item.order = new_order;
                        item.updated_at = now.clone();
                        item.revision += 1;
                        tx.execute(
                            "UPDATE tickets SET payload=?1 WHERE id=?2",
                            params![serde_json::to_string(item).map_err(err)?, item.id],
                        )
                        .map_err(err)?;
                        if item.id == id {
                            reconcile_reminders_tx(&tx, item, false)?;
                            reopen_done_parent_if_needed(&tx, &all_before, item, &now)?;
                        }
                    }
                }
            }
            Edit::ToggleCheck {
                id,
                revision,
                index,
            } => {
                let mut item = all_before
                    .iter()
                    .find(|t| t.id == id && t.revision == revision)
                    .cloned()
                    .ok_or("Công việc đã thay đổi. Hãy tải lại.")?;
                let entry = item
                    .checklist
                    .get_mut(index)
                    .ok_or("Không tìm thấy mục checklist")?;
                entry.done = !entry.done;
                item.updated_at = now.clone();
                item.revision += 1;
                tx.execute(
                    "UPDATE tickets SET payload=?1 WHERE id=?2",
                    params![serde_json::to_string(&item).map_err(err)?, item.id],
                )
                .map_err(err)?;
            }
            Edit::AddNote { id, revision, body } => {
                let text = body.trim();
                if text.is_empty() {
                    return Err("Nhập nội dung ghi chú".into());
                }
                let mut item = all_before
                    .iter()
                    .find(|t| t.id == id && t.revision == revision)
                    .cloned()
                    .ok_or("Công việc đã thay đổi. Hãy tải lại.")?;
                item.notes.push(NoteEntry {
                    body: text.to_string(),
                    at: now.clone(),
                });
                item.updated_at = now.clone();
                item.revision += 1;
                tx.execute(
                    "UPDATE tickets SET payload=?1 WHERE id=?2",
                    params![serde_json::to_string(&item).map_err(err)?, item.id],
                )
                .map_err(err)?;
            }
            Edit::Archive {
                id,
                revision,
                archived,
            } => {
                let mut item = all_before
                    .iter()
                    .find(|t| t.id == id && t.revision == revision)
                    .cloned()
                    .ok_or("Công việc đã thay đổi. Hãy tải lại.")?;
                item.archived = archived;
                item.updated_at = now.clone();
                item.revision += 1;
                tx.execute(
                    "UPDATE tickets SET payload=?1 WHERE id=?2",
                    params![serde_json::to_string(&item).map_err(err)?, item.id],
                )
                .map_err(err)?;
                reconcile_reminders_tx(&tx, &item, false)?;
            }
            Edit::Delete(id) => {
                tx.execute("DELETE FROM reminders WHERE item_id=?1", [&id])
                    .map_err(err)?;
                tx.execute("DELETE FROM tickets WHERE id=?1", [&id])
                    .map_err(err)?;
            }
        }

        let refreshed = load_project_items(&tx, &project_id)?;
        let ids: Vec<String> = refreshed.iter().map(|t| t.id.clone()).collect();
        board.reminders = load_reminders_tx(&tx, &ids)?;
        for item in refreshed {
            if item.archived {
                board.archived_tickets.push(item);
            } else {
                board.tickets.push(item);
            }
        }
    }

    board.recents = tx
        .prepare("SELECT path FROM projects ORDER BY last_open DESC LIMIT 12")
        .map_err(err)?
        .query_map([], |r| r.get::<_, String>(0).map(PathBuf::from))
        .map_err(err)?
        .collect::<rusqlite::Result<_>>()
        .map_err(err)?;
    tx.commit().map_err(err)?;
    Ok(board)
}

fn reopen_done_parent_if_needed(
    tx: &rusqlite::Transaction<'_>,
    all_items: &[WorkItem],
    child: &WorkItem,
    now: &str,
) -> Result<()> {
    if child.status == "done" {
        return Ok(());
    }
    let Some(parent_id) = child.parent_id.as_deref() else {
        return Ok(());
    };
    if let Some(mut parent) = all_items.iter().find(|t| t.id == parent_id).cloned()
        && parent.status == "done"
    {
        parent.status = "inProgress".into();
        parent.completed_at = None;
        parent.updated_at = now.to_string();
        parent.revision += 1;
        tx.execute(
            "UPDATE tickets SET payload=?1 WHERE id=?2",
            params![serde_json::to_string(&parent).map_err(err)?, parent.id],
        )
        .map_err(err)?;
    }
    Ok(())
}

// --- Plan Studio Reminders ---

pub fn add_reminder(
    project: PathBuf,
    item_id: String,
    offset_minutes: Option<i64>,
    interval_minutes: Option<i64>,
) -> Result<Board> {
    let mut db = Connection::open(db_path()?).map_err(err)?;
    add_reminder_db(&mut db, project, item_id, offset_minutes, interval_minutes)
}

fn add_reminder_db(
    db: &mut Connection,
    project: PathBuf,
    item_id: String,
    offset_minutes: Option<i64>,
    interval_minutes: Option<i64>,
) -> Result<Board> {
    ensure_schema(db)?;
    if offset_minutes.is_some() == interval_minutes.is_some() {
        return Err("Chỉ chọn nhắc theo hạn hoặc lặp định kỳ.".into());
    }
    let payload: String = db
        .query_row("SELECT payload FROM tickets WHERE id=?1", [&item_id], |r| {
            r.get(0)
        })
        .optional()
        .map_err(err)?
        .ok_or("Không tìm thấy ticket.")?;
    let item = parse_work_item(&payload)?;
    if item.archived || item.status == "done" {
        return Err("Không thể thêm nhắc hẹn cho ticket đã hoàn tất / lưu trữ.".into());
    }
    let active_count: i64 = db
        .query_row(
            "SELECT COUNT(*) FROM reminders WHERE item_id=?1 AND state IN ('pending','presented','snoozed')",
            [&item_id],
            |r| r.get(0),
        )
        .map_err(err)?;
    if active_count as usize >= MAX_ACTIVE_REMINDERS {
        return Err("Tối đa 3 nhắc hẹn đang hoạt động cho mỗi ticket.".into());
    }
    let now = OffsetDateTime::now_utc();
    let scheduled = if let Some(offset) = offset_minutes {
        let due = item
            .due_at_utc
            .as_deref()
            .ok_or("Ticket chưa có hạn chót để gắn nhắc hẹn theo hạn.")?;
        let anchor = reminder_anchor_utc(due, item.due_all_day).ok_or("Hạn chót không hợp lệ.")?;
        anchor - Duration::minutes(offset.max(0))
    } else {
        let interval = interval_minutes.unwrap_or(60).clamp(1, 525_600);
        now + Duration::minutes(interval)
    };
    let sched_iso = scheduled.format(&Rfc3339).map_err(err)?;
    db.execute(
        "INSERT INTO reminders(id,item_id,scheduled_at,eligible_at,offset_minutes,interval_minutes,state,revision)
         VALUES (?1,?2,?3,?3,?4,?5,'pending',1)",
        params![
            Uuid::new_v4().to_string(),
            item_id,
            sched_iso,
            offset_minutes,
            interval_minutes
        ],
    )
    .map_err(err)?;
    query(db, Some(project), Edit::Read)
}

#[derive(Debug, Clone)]
pub enum ReminderAction {
    Ack,
    Snooze(i64),
    Start,
    Done,
    Cancel,
}

pub fn act_reminder(
    project: PathBuf,
    reminder_id: String,
    action: ReminderAction,
) -> Result<Board> {
    let mut db = Connection::open(db_path()?).map_err(err)?;
    act_reminder_db(&mut db, project, reminder_id, action)
}

fn act_reminder_db(
    db: &mut Connection,
    project: PathBuf,
    reminder_id: String,
    action: ReminderAction,
) -> Result<Board> {
    ensure_schema(db)?;
    let rem: PlanReminder = db
        .query_row(
            "SELECT id,item_id,scheduled_at,eligible_at,offset_minutes,interval_minutes,state,revision
             FROM reminders WHERE id=?1",
            [&reminder_id],
            |r| {
                Ok(PlanReminder {
                    id: r.get(0)?,
                    item_id: r.get(1)?,
                    scheduled_at: r.get(2)?,
                    eligible_at: r.get(3)?,
                    offset_minutes: r.get(4)?,
                    interval_minutes: r.get(5)?,
                    state: r.get(6)?,
                    revision: r.get(7)?,
                })
            },
        )
        .optional()
        .map_err(err)?
        .ok_or("Không tìm thấy nhắc hẹn.")?;

    let now = OffsetDateTime::now_utc();
    match action {
        ReminderAction::Ack => {
            if let Some(interval) = rem.interval_minutes {
                let mut next = OffsetDateTime::parse(&rem.scheduled_at, &Rfc3339).unwrap_or(now);
                let step = Duration::minutes(interval.max(1));
                while next <= now {
                    next += step;
                }
                let next_iso = next.format(&Rfc3339).map_err(err)?;
                db.execute(
                    "UPDATE reminders SET scheduled_at=?1, eligible_at=?1, state='pending', revision=revision+1 WHERE id=?2",
                    params![next_iso, rem.id],
                )
                .map_err(err)?;
            } else {
                db.execute(
                    "UPDATE reminders SET state='acknowledged', revision=revision+1 WHERE id=?1",
                    [&rem.id],
                )
                .map_err(err)?;
            }
        }
        ReminderAction::Snooze(mins) => {
            let mins = mins.clamp(1, 1440);
            let eligible = (now + Duration::minutes(mins))
                .format(&Rfc3339)
                .map_err(err)?;
            db.execute(
                "UPDATE reminders SET eligible_at=?1, state='snoozed', revision=revision+1 WHERE id=?2",
                params![eligible, rem.id],
            )
            .map_err(err)?;
        }
        ReminderAction::Cancel => {
            db.execute(
                "UPDATE reminders SET state='cancelled', revision=revision+1 WHERE id=?1",
                [&rem.id],
            )
            .map_err(err)?;
        }
        ReminderAction::Start | ReminderAction::Done => {
            let target = if matches!(action, ReminderAction::Start) {
                "inProgress"
            } else {
                "done"
            };
            let payload: String = db
                .query_row(
                    "SELECT payload FROM tickets WHERE id=?1",
                    [&rem.item_id],
                    |r| r.get(0),
                )
                .map_err(err)?;
            let item = parse_work_item(&payload)?;
            query(
                db,
                Some(project.clone()),
                Edit::Move {
                    id: item.id,
                    revision: item.revision,
                    target_status: target.into(),
                    before_id: None,
                },
            )?;
            if matches!(action, ReminderAction::Start) {
                db.execute(
                    "UPDATE reminders SET state='acknowledged', revision=revision+1 WHERE id=?1",
                    [&rem.id],
                )
                .map_err(err)?;
            }
        }
    }
    query(db, Some(project), Edit::Read)
}

/// Read-only merge import from Flutter's `<ApplicationSupport>/plan_studio/studio.sqlite`.
/// Never opens the Flutter DB for writing.
pub fn import_from_flutter_plan_db(project: PathBuf) -> Result<(Board, usize)> {
    let candidates = [
        dirs::data_dir().map(|d| d.join("plan_studio").join("studio.sqlite")),
        dirs::data_local_dir().map(|d| d.join("plan_studio").join("studio.sqlite")),
        dirs::data_dir().map(|d| {
            d.join("com.example")
                .join("app_release_center")
                .join("plan_studio")
                .join("studio.sqlite")
        }),
        dirs::data_local_dir().map(|d| {
            d.join("vn.tommyhuyn.amc")
                .join("plan_studio")
                .join("studio.sqlite")
        }),
    ];
    let src_path = candidates
        .into_iter()
        .flatten()
        .find(|p| p.is_file())
        .ok_or("Không tìm thấy tệp plan_studio/studio.sqlite của bản Flutter.")?;

    let src = Connection::open_with_flags(&src_path, OpenFlags::SQLITE_OPEN_READ_ONLY)
        .map_err(|e| format!("Không mở được DB Flutter: {e}"))?;
    let mut dst = Connection::open(db_path()?).map_err(err)?;
    ensure_schema(&dst)?;

    let count = merge_plan_from_conn(&src, &mut dst, &project)?;
    let board = query(&mut dst, Some(project), Edit::Read)?;
    Ok((board, count))
}

fn merge_plan_from_conn(
    src: &Connection,
    dst: &mut Connection,
    current_project: &Path,
) -> Result<usize> {
    let now = now_iso()?;
    let mut src_projects = HashMap::<String, String>::new();
    {
        let mut stmt = src
            .prepare("SELECT id, path, name FROM projects")
            .map_err(err)?;
        let rows = stmt
            .query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, String>(2)?,
                ))
            })
            .map_err(err)?;
        for row in rows {
            let (old_id, path, name) = row.map_err(err)?;
            let mapped_id: String = dst
                .query_row(
                    "INSERT INTO projects(id,path,name,last_open) VALUES (?1,?2,?3,?4)
                     ON CONFLICT(path) DO UPDATE SET name=excluded.name RETURNING id",
                    params![old_id, path, name, now],
                    |r| r.get(0),
                )
                .map_err(err)?;
            src_projects.insert(old_id, mapped_id);
        }
    }

    let current_str = current_project.to_string_lossy().to_string();
    let fallback_project_id: String = dst
        .query_row(
            "INSERT INTO projects(id,path,name,last_open) VALUES (?1,?2,?3,?4)
             ON CONFLICT(path) DO UPDATE SET last_open=excluded.last_open RETURNING id",
            params![
                Uuid::new_v4().to_string(),
                current_str,
                current_project
                    .file_name()
                    .unwrap_or_default()
                    .to_string_lossy(),
                now
            ],
            |r| r.get(0),
        )
        .map_err(err)?;

    let mut imported = 0usize;
    let mut stmt = src.prepare("SELECT payload FROM tickets").map_err(err)?;
    let payloads = stmt
        .query_map([], |r| r.get::<_, String>(0))
        .map_err(err)?
        .collect::<rusqlite::Result<Vec<_>>>()
        .map_err(err)?;

    for raw in payloads {
        let Ok(mut item) = parse_work_item(&raw) else {
            continue;
        };
        let exists: Option<i64> = dst
            .query_row("SELECT 1 FROM tickets WHERE id=?1", [&item.id], |r| {
                r.get(0)
            })
            .optional()
            .map_err(err)?;
        if exists.is_some() {
            continue;
        }
        item.project_id = src_projects
            .get(&item.project_id)
            .cloned()
            .unwrap_or_else(|| fallback_project_id.clone());
        let next_num: i64 = dst
            .query_row("SELECT COALESCE(MAX(number),0)+1 FROM tickets", [], |r| {
                r.get(0)
            })
            .map_err(err)?;
        item.number = next_num;
        dst.execute(
            "INSERT INTO tickets(id,number,payload) VALUES (?1,?2,?3)",
            params![
                item.id,
                item.number,
                serde_json::to_string(&item).map_err(err)?
            ],
        )
        .map_err(err)?;
        imported += 1;
    }
    Ok(imported)
}

pub fn export_plan_backup(path: PathBuf) -> Result<usize> {
    let db = Connection::open(db_path()?).map_err(err)?;
    ensure_schema(&db)?;
    let projects: Vec<Value> = db
        .prepare("SELECT id, path, name FROM projects")
        .map_err(err)?
        .query_map([], |r| {
            Ok(json!({
                "id": r.get::<_, String>(0)?,
                "path": r.get::<_, String>(1)?,
                "name": r.get::<_, String>(2)?
            }))
        })
        .map_err(err)?
        .collect::<rusqlite::Result<_>>()
        .map_err(err)?;
    let tickets: Vec<Value> = db
        .prepare("SELECT payload FROM tickets ORDER BY number ASC")
        .map_err(err)?
        .query_map([], |r| r.get::<_, String>(0))
        .map_err(err)?
        .filter_map(|r| r.ok().and_then(|s| serde_json::from_str::<Value>(&s).ok()))
        .collect();
    let reminders: Vec<Value> = db
        .prepare("SELECT id,item_id,scheduled_at,eligible_at,offset_minutes,interval_minutes,state,revision FROM reminders")
        .map_err(err)?
        .query_map([], |r| {
            Ok(json!({
                "id": r.get::<_, String>(0)?,
                "item_id": r.get::<_, String>(1)?,
                "scheduled_at": r.get::<_, String>(2)?,
                "eligible_at": r.get::<_, String>(3)?,
                "offset_minutes": r.get::<_, Option<i64>>(4)?,
                "interval_minutes": r.get::<_, Option<i64>>(5)?,
                "state": r.get::<_, String>(6)?,
                "revision": r.get::<_, i64>(7)?,
            }))
        })
        .map_err(err)?
        .collect::<rusqlite::Result<_>>()
        .map_err(err)?;
    let count = tickets.len();
    let backup = json!({
        "schemaVersion": 3,
        "projects": projects,
        "tickets": tickets,
        "reminders": reminders
    });
    std::fs::write(path, serde_json::to_string_pretty(&backup).map_err(err)?).map_err(err)?;
    Ok(count)
}

// --- UI Preferences & Read-Only Flutter First-Run Seed ---

#[derive(Debug, Clone, Default)]
pub struct FlutterSeed {
    pub theme_id: Option<usize>,
    pub recents: Vec<PathBuf>,
}

/// Read-only inspection of Flutter's `shared_preferences.json` on first run so
/// the Rust desktop app adopts the user's chosen theme (e.g. `clayDark`) and
/// recent project directories without ever modifying any Flutter file.
pub fn read_flutter_seed() -> FlutterSeed {
    let mut seed = FlutterSeed::default();
    let candidates = [
        dirs::config_dir().map(|d| {
            d.join("com.example")
                .join("App Management Center")
                .join("shared_preferences.json")
        }),
        dirs::data_dir().map(|d| {
            d.join("com.example")
                .join("App Management Center")
                .join("shared_preferences.json")
        }),
        dirs::data_dir().map(|d| {
            d.join("com.example")
                .join("app_release_center")
                .join("shared_preferences.json")
        }),
    ];
    let Some(path) = candidates.into_iter().flatten().find(|p| p.is_file()) else {
        return seed;
    };
    let Ok(raw) = std::fs::read_to_string(path) else {
        return seed;
    };
    let Ok(val) = serde_json::from_str::<Value>(&raw) else {
        return seed;
    };
    if let Some(theme_name) = val["flutter.theme_choice"].as_str() {
        seed.theme_id = crate::theme::theme_id_from_flutter_name(theme_name);
    }
    if let Some(arr) = val["flutter.recent_project_paths"].as_array() {
        for item in arr {
            if let Some(s) = item.as_str() {
                let p = PathBuf::from(s);
                if p.is_dir() && !seed.recents.contains(&p) {
                    seed.recents.push(p);
                }
            }
        }
    }
    seed
}

/// Quick synchronous startup check for saved Rust theme ID (falls back to Flutter seed).
pub fn initial_theme_id() -> usize {
    if let Ok(val) = preferences(None)
        && let Some(tid) = val["theme"].as_u64()
    {
        return (tid as usize) % crate::theme::THEME_COUNT;
    }
    read_flutter_seed().theme_id.unwrap_or(0)
}

pub fn preferences(update: Option<Value>) -> Result<Value> {
    let db = Connection::open(db_path()?).map_err(err)?;
    ui_settings(&db, update)
}

fn ui_settings(db: &Connection, update: Option<Value>) -> Result<Value> {
    ensure_schema(db)?;
    if let Some(value) = update {
        db.execute(
            "INSERT INTO ui_settings(id,value) VALUES (1,?1) ON CONFLICT(id) DO UPDATE SET value=excluded.value",
            [value.to_string()],
        )
        .map_err(err)?;
        Ok(value)
    } else {
        let v: Option<String> = db
            .query_row("SELECT value FROM ui_settings WHERE id=1", [], |r| r.get(0))
            .optional()
            .map_err(err)?;
        serde_json::from_str(v.as_deref().unwrap_or("{}")).map_err(err)
    }
}

// --- Per-Project Resource & Password Catalog ---

pub fn load_project_resources(
    project_path: &Path,
) -> Result<Vec<crate::release_workflow::ProjectResource>> {
    let db = Connection::open(db_path()?).map_err(err)?;
    ensure_schema(&db)?;
    let key = project_path.to_string_lossy().to_string();
    let mut stmt = db
        .prepare(
            "SELECT id, project_path, kind, title, value, notes, updated_at
             FROM project_resources WHERE project_path=?1 ORDER BY updated_at DESC",
        )
        .map_err(err)?;
    let rows = stmt
        .query_map([key], |r| {
            Ok(crate::release_workflow::ProjectResource {
                id: r.get(0)?,
                project_path: r.get(1)?,
                kind: r.get(2)?,
                title: r.get(3)?,
                value: r.get(4)?,
                notes: r.get(5)?,
                updated_at: r.get(6)?,
            })
        })
        .map_err(err)?
        .collect::<rusqlite::Result<Vec<_>>>()
        .map_err(err)?;
    Ok(rows)
}

pub fn save_project_resource(item: &crate::release_workflow::ProjectResource) -> Result<()> {
    let db = Connection::open(db_path()?).map_err(err)?;
    ensure_schema(&db)?;
    db.execute(
        "INSERT INTO project_resources(id, project_path, kind, title, value, notes, updated_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
         ON CONFLICT(id) DO UPDATE SET
           kind=excluded.kind, title=excluded.title, value=excluded.value,
           notes=excluded.notes, updated_at=excluded.updated_at",
        params![
            item.id,
            item.project_path,
            item.kind,
            item.title,
            item.value,
            item.notes,
            item.updated_at
        ],
    )
    .map_err(err)?;
    Ok(())
}

pub fn delete_project_resource(id: &str) -> Result<()> {
    let db = Connection::open(db_path()?).map_err(err)?;
    ensure_schema(&db)?;
    db.execute("DELETE FROM project_resources WHERE id=?1", [id])
        .map_err(err)?;
    Ok(())
}

// --- Release Config per Project ---

pub fn release_config(
    project_path: &Path,
    update: Option<ProjectReleaseConfig>,
) -> Result<ProjectReleaseConfig> {
    let db = Connection::open(db_path()?).map_err(err)?;
    release_config_db(&db, project_path, update)
}

fn release_config_db(
    db: &Connection,
    project_path: &Path,
    update: Option<ProjectReleaseConfig>,
) -> Result<ProjectReleaseConfig> {
    ensure_schema(db)?;
    let key = project_path.to_string_lossy().to_string();
    if let Some(cfg) = update {
        let encoded = serde_json::to_string(&cfg).map_err(err)?;
        db.execute(
            "INSERT INTO project_release_config(project_path,value) VALUES (?1,?2)
             ON CONFLICT(project_path) DO UPDATE SET value=excluded.value",
            params![key, encoded],
        )
        .map_err(err)?;
        Ok(cfg)
    } else {
        let raw: Option<String> = db
            .query_row(
                "SELECT value FROM project_release_config WHERE project_path=?1",
                [&key],
                |r| r.get(0),
            )
            .optional()
            .map_err(err)?;
        match raw {
            Some(s) => serde_json::from_str(&s).map_err(err),
            None => Ok(ProjectReleaseConfig::default()),
        }
    }
}

// --- Persisted Release Error Ledger ---

pub fn load_ledger_payloads() -> Result<Vec<String>> {
    let db = Connection::open(db_path()?).map_err(err)?;
    ensure_schema(&db)?;
    let mut stmt = db
        .prepare("SELECT payload FROM release_ledger ORDER BY created_at DESC LIMIT 500")
        .map_err(err)?;
    let rows = stmt
        .query_map([], |r| r.get::<_, String>(0))
        .map_err(err)?
        .collect::<rusqlite::Result<Vec<_>>>()
        .map_err(err)?;
    Ok(rows)
}

pub fn save_ledger_payload(id: &str, created_at: &str, payload: &str) -> Result<()> {
    let db = Connection::open(db_path()?).map_err(err)?;
    ensure_schema(&db)?;
    db.execute(
        "INSERT INTO release_ledger(id,created_at,payload) VALUES (?1,?2,?3)
         ON CONFLICT(id) DO UPDATE SET payload=excluded.payload",
        params![id, created_at, payload],
    )
    .map_err(err)?;
    db.execute(
        "DELETE FROM release_ledger WHERE id NOT IN (SELECT id FROM release_ledger ORDER BY created_at DESC LIMIT 500)",
        [],
    )
    .map_err(err)?;
    Ok(())
}

// --- Git Manager Local Repo Links ---

pub fn load_git_links() -> Result<HashMap<String, PathBuf>> {
    let db = Connection::open(db_path()?).map_err(err)?;
    git_links_db(&db, None)
}

pub fn set_git_link(
    repo_key: String,
    local_path: Option<PathBuf>,
) -> Result<HashMap<String, PathBuf>> {
    let db = Connection::open(db_path()?).map_err(err)?;
    git_links_db(&db, Some((repo_key, local_path)))
}

fn git_links_db(
    db: &Connection,
    update: Option<(String, Option<PathBuf>)>,
) -> Result<HashMap<String, PathBuf>> {
    ensure_schema(db)?;
    if let Some((key, path_opt)) = update {
        if let Some(p) = path_opt {
            db.execute(
                "INSERT INTO git_repo_links(repo_key,local_path) VALUES (?1,?2)
                 ON CONFLICT(repo_key) DO UPDATE SET local_path=excluded.local_path",
                params![key, p.to_string_lossy().to_string()],
            )
            .map_err(err)?;
        } else {
            db.execute("DELETE FROM git_repo_links WHERE repo_key=?1", [&key])
                .map_err(err)?;
        }
    }
    let mut stmt = db
        .prepare("SELECT repo_key, local_path FROM git_repo_links")
        .map_err(err)?;
    let mut map = HashMap::new();
    for row in stmt
        .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))
        .map_err(err)?
    {
        let (k, v) = row.map_err(err)?;
        map.insert(k, PathBuf::from(v));
    }
    Ok(map)
}

// --- API Tool Local Persistence (mirrors D1 schema) ---

pub fn load_api_tool_local() -> Result<(ApiToolSnapshot, Vec<ApiToolHistoryEntry>)> {
    let db = Connection::open(db_path()?).map_err(err)?;
    load_api_tool_db(&db)
}

fn load_api_tool_db(db: &Connection) -> Result<(ApiToolSnapshot, Vec<ApiToolHistoryEntry>)> {
    ensure_schema(db)?;
    let mut snap = ApiToolSnapshot::default();
    let mut stmt = db
        .prepare("SELECT kind, data FROM api_tool_store")
        .map_err(err)?;
    for row in stmt
        .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))
        .map_err(err)?
    {
        let (kind, data) = row.map_err(err)?;
        match kind.as_str() {
            "collection" => {
                if let Ok(v) = serde_json::from_str(&data) {
                    snap.collections.push(v);
                }
            }
            "folder" => {
                if let Ok(v) = serde_json::from_str(&data) {
                    snap.folders.push(v);
                }
            }
            "request" => {
                if let Ok(v) = serde_json::from_str(&data) {
                    snap.requests.push(v);
                }
            }
            "quickRequest" => {
                if let Ok(v) = serde_json::from_str(&data) {
                    snap.quick_requests.push(v);
                }
            }
            _ => {}
        }
    }
    snap.sort_all();

    let mut hstmt = db
        .prepare("SELECT data FROM api_tool_history ORDER BY sent_at DESC LIMIT 50")
        .map_err(err)?;
    let history: Vec<ApiToolHistoryEntry> = hstmt
        .query_map([], |r| r.get::<_, String>(0))
        .map_err(err)?
        .filter_map(|r| r.ok().and_then(|s| serde_json::from_str(&s).ok()))
        .collect();
    Ok((snap, history))
}

pub fn save_api_tool_snapshot(snapshot: &ApiToolSnapshot) -> Result<()> {
    let mut db = Connection::open(db_path()?).map_err(err)?;
    save_api_tool_db(&mut db, snapshot)
}

fn save_api_tool_db(db: &mut Connection, snapshot: &ApiToolSnapshot) -> Result<()> {
    ensure_schema(db)?;
    let now = now_iso()?;
    let tx = db.transaction().map_err(err)?;
    tx.execute("DELETE FROM api_tool_store", []).map_err(err)?;
    for c in &snapshot.collections {
        tx.execute(
            "INSERT INTO api_tool_store(kind,id,collection_id,data,updated_at) VALUES ('collection',?1,?1,?2,?3)",
            params![c.id, serde_json::to_string(c).map_err(err)?, now],
        )
        .map_err(err)?;
    }
    for f in &snapshot.folders {
        tx.execute(
            "INSERT INTO api_tool_store(kind,id,collection_id,data,updated_at) VALUES ('folder',?1,?2,?3,?4)",
            params![f.id, f.collection_id, serde_json::to_string(f).map_err(err)?, now],
        )
        .map_err(err)?;
    }
    for r in &snapshot.requests {
        tx.execute(
            "INSERT INTO api_tool_store(kind,id,collection_id,data,updated_at) VALUES ('request',?1,?2,?3,?4)",
            params![r.id, r.collection_id, serde_json::to_string(r).map_err(err)?, now],
        )
        .map_err(err)?;
    }
    for q in &snapshot.quick_requests {
        tx.execute(
            "INSERT INTO api_tool_store(kind,id,collection_id,data,updated_at) VALUES ('quickRequest',?1,?2,?3,?4)",
            params![q.id, q.collection_id, serde_json::to_string(q).map_err(err)?, now],
        )
        .map_err(err)?;
    }
    tx.commit().map_err(err)
}

pub fn append_api_tool_history(entry: &ApiToolHistoryEntry) -> Result<Vec<ApiToolHistoryEntry>> {
    let db = Connection::open(db_path()?).map_err(err)?;
    append_api_tool_history_db(&db, entry)
}

fn append_api_tool_history_db(
    db: &Connection,
    entry: &ApiToolHistoryEntry,
) -> Result<Vec<ApiToolHistoryEntry>> {
    ensure_schema(db)?;
    db.execute(
        "INSERT OR REPLACE INTO api_tool_history(id,sent_at,data) VALUES (?1,?2,?3)",
        params![
            entry.id,
            entry.sent_at,
            serde_json::to_string(entry).map_err(err)?
        ],
    )
    .map_err(err)?;
    db.execute(
        "DELETE FROM api_tool_history WHERE id NOT IN (SELECT id FROM api_tool_history ORDER BY sent_at DESC LIMIT 50)",
        [],
    )
    .map_err(err)?;
    let (_, history) = load_api_tool_db(db)?;
    Ok(history)
}

#[cfg(test)]
mod tests {
    use super::*;
    use amc_core::api_tool::{ApiToolCollection, ApiToolRequest};

    #[test]
    fn independent_projects_move_reorder_and_conflicts() {
        let mut db = Connection::open_in_memory().unwrap();
        let path = Some(PathBuf::from("a"));
        let b1 = query(
            &mut db,
            path.clone(),
            Edit::Add {
                title: "Task 1".into(),
                body: "Body 1".into(),
                status: 0,
                priority: 1,
                kind: 0,
                blocked_reason: String::new(),
                due_at_utc: None,
                due_all_day: false,
                labels: vec!["ui".into()],
                checklist: vec![ChecklistItem {
                    text: "Step A".into(),
                    done: false,
                }],
            },
        )
        .unwrap();
        assert_eq!(b1.tickets.len(), 1);
        assert!(
            query(&mut db, Some(PathBuf::from("b")), Edit::Read)
                .unwrap()
                .tickets
                .is_empty()
        );
        let t1 = b1.tickets[0].clone();
        // Cannot move to done while checklist item is unchecked.
        assert!(
            query(
                &mut db,
                path.clone(),
                Edit::Move {
                    id: t1.id.clone(),
                    revision: t1.revision,
                    target_status: "done".into(),
                    before_id: None,
                },
            )
            .is_err()
        );
        // Toggle checklist item, then move to done succeeds.
        let b2 = query(
            &mut db,
            path.clone(),
            Edit::ToggleCheck {
                id: t1.id.clone(),
                revision: t1.revision,
                index: 0,
            },
        )
        .unwrap();
        let t1_checked = b2.tickets[0].clone();
        let b3 = query(
            &mut db,
            path.clone(),
            Edit::Move {
                id: t1_checked.id.clone(),
                revision: t1_checked.revision,
                target_status: "done".into(),
                before_id: None,
            },
        )
        .unwrap();
        assert_eq!(b3.tickets[0].status, "done");
        assert!(b3.tickets[0].completed_at.is_some());
        // Optimistic lock rejects stale revision.
        assert!(query(&mut db, path, Edit::Update(Box::new(t1))).is_err());
    }

    #[test]
    fn quick_add_and_reminders_enforce_max_and_recurrence() {
        let mut db = Connection::open_in_memory().unwrap();
        let path = PathBuf::from("proj");
        let b = query(
            &mut db,
            Some(path.clone()),
            Edit::QuickAdd {
                raw: "Deploy patch !p0 #release ^mai 10:30".into(),
                status: 1,
            },
        )
        .unwrap();
        let item = &b.tickets[0];
        assert_eq!(item.title, "Deploy patch");
        assert_eq!(item.priority, "P0");
        assert_eq!(item.labels, vec!["release"]);
        assert!(item.due_at_utc.is_some());

        // Add 3 reminders, 4th must fail.
        add_reminder_db(&mut db, path.clone(), item.id.clone(), Some(0), None).unwrap();
        add_reminder_db(&mut db, path.clone(), item.id.clone(), Some(15), None).unwrap();
        let b_rem =
            add_reminder_db(&mut db, path.clone(), item.id.clone(), None, Some(60)).unwrap();
        assert_eq!(b_rem.reminders.len(), 3);
        assert!(add_reminder_db(&mut db, path.clone(), item.id.clone(), Some(60), None).is_err());

        // Ack recurring reminder advances it instead of completing it.
        let rec = b_rem
            .reminders
            .iter()
            .find(|r| r.interval_minutes == Some(60))
            .unwrap()
            .clone();
        let after_ack =
            act_reminder_db(&mut db, path, rec.id.clone(), ReminderAction::Ack).unwrap();
        let updated_rec = after_ack.reminders.iter().find(|r| r.id == rec.id).unwrap();
        assert_eq!(updated_rec.state, "pending");
        assert_eq!(updated_rec.revision, rec.revision + 1);
    }

    #[test]
    fn restores_release_config_git_links_and_api_tools() {
        let mut db = Connection::open_in_memory().unwrap();
        let p = Path::new("C:/work/demo");
        let cfg = ProjectReleaseConfig {
            track: "beta".into(),
            play_console_url: "https://play.google.com/console/app".into(),
            upload_listing_images: true,
            ..Default::default()
        };
        release_config_db(&db, p, Some(cfg.clone())).unwrap();
        assert_eq!(release_config_db(&db, p, None).unwrap(), cfg);

        let links =
            git_links_db(&db, Some(("github.com/a/b".into(), Some(p.to_path_buf())))).unwrap();
        assert_eq!(links.get("github.com/a/b"), Some(&p.to_path_buf()));

        let snap = ApiToolSnapshot {
            collections: vec![ApiToolCollection {
                id: "c1".into(),
                name: "Core".into(),
                ..Default::default()
            }],
            requests: vec![ApiToolRequest {
                id: "r1".into(),
                name: "Health".into(),
                method: "GET".into(),
                url: "https://example.com/health".into(),
                collection_id: "c1".into(),
                ..Default::default()
            }],
            ..Default::default()
        };
        save_api_tool_db(&mut db, &snap).unwrap();
        let (loaded, _) = load_api_tool_db(&db).unwrap();
        assert_eq!(loaded.collections.len(), 1);
        assert_eq!(loaded.requests[0].name, "Health");
    }

    #[test]
    fn restores_only_the_latest_layout() {
        let db = Connection::open_in_memory().unwrap();
        assert_eq!(ui_settings(&db, None).unwrap(), json!({}));
        ui_settings(&db, Some(json!({"wide":true}))).unwrap();
        let value = json!({"wide":false,"pins":["Plan Studio","Git Manager"]});
        ui_settings(&db, Some(value.clone())).unwrap();
        assert_eq!(ui_settings(&db, None).unwrap(), value);
    }

    #[test]
    fn imports_flutter_plan_db_read_only_without_duplicating() {
        let flutter_db = Connection::open_in_memory().unwrap();
        flutter_db
            .execute_batch(
                "CREATE TABLE projects(id TEXT PRIMARY KEY, path TEXT UNIQUE NOT NULL, name TEXT NOT NULL);
                 CREATE TABLE tickets(id TEXT PRIMARY KEY, number INTEGER UNIQUE NOT NULL, payload TEXT NOT NULL);",
            )
            .unwrap();
        flutter_db
            .execute(
                "INSERT INTO projects VALUES ('p1', 'C:/work/app', 'app')",
                [],
            )
            .unwrap();
        let item = json!({
            "id": "fl-1",
            "number": 7,
            "projectId": "p1",
            "title": "Imported from Flutter",
            "body": "Keep labels",
            "status": "inProgress",
            "priority": "P1",
            "type": "task",
            "order": 0,
            "revision": 3,
            "blockedReason": "",
            "archived": false,
            "createdAt": "2026-12-20T00:00:00Z",
            "updatedAt": "2026-12-20T00:00:00Z",
            "labels": ["flutter"],
            "checklist": [{"text": "Verify", "done": true}],
            "notes": [],
            "activity": [],
            "dueHistory": [],
            "dueAllDay": false
        });
        flutter_db
            .execute(
                "INSERT INTO tickets VALUES ('fl-1', 7, ?1)",
                [item.to_string()],
            )
            .unwrap();

        let mut rust_db = Connection::open_in_memory().unwrap();
        ensure_schema(&rust_db).unwrap();
        let n1 = merge_plan_from_conn(&flutter_db, &mut rust_db, Path::new("C:/work/app")).unwrap();
        let n2 = merge_plan_from_conn(&flutter_db, &mut rust_db, Path::new("C:/work/app")).unwrap();
        assert_eq!(n1, 1);
        assert_eq!(n2, 0);
        let board = query(&mut rust_db, Some(PathBuf::from("C:/work/app")), Edit::Read).unwrap();
        assert_eq!(board.tickets.len(), 1);
        assert_eq!(board.tickets[0].title, "Imported from Flutter");
        assert_eq!(board.tickets[0].labels, vec!["flutter"]);
    }
}
