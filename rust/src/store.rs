//! Isolated desktop profile. Never upgrades the Flutter database in place.
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Value, json};
use std::path::PathBuf;
use time::{OffsetDateTime, format_description::well_known::Rfc3339};
use uuid::Uuid;

use crate::Result;

#[derive(Debug, Clone)]
pub struct Ticket {
    pub id: String,
    pub number: i64,
    pub title: String,
    pub status: String,
    pub priority: usize,
    pub kind: usize,
    pub body: String,
    pub revision: i64,
}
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

#[derive(Debug, Clone)]
pub enum Edit {
    Read,
    Add(String, String, usize, usize, usize),
    Update(Ticket),
}
#[derive(Debug, Clone, Default)]
pub struct Board {
    pub tickets: Vec<Ticket>,
    pub recents: Vec<PathBuf>,
}

fn db_path() -> Result<PathBuf> {
    let dir = dirs::data_local_dir()
        .ok_or("Không tìm thấy thư mục dữ liệu")?
        .join("amc-rust");
    std::fs::create_dir_all(&dir).map_err(err)?;
    Ok(dir.join("studio.sqlite3"))
}
fn err(e: impl ToString) -> String {
    e.to_string()
}

pub fn load(project: Option<PathBuf>, edit: Edit) -> Result<Board> {
    let mut db = Connection::open(db_path()?).map_err(err)?;
    query(&mut db, project, edit)
}

fn query(db: &mut Connection, project: Option<PathBuf>, edit: Edit) -> Result<Board> {
    db.execute_batch("CREATE TABLE IF NOT EXISTS projects(id TEXT PRIMARY KEY,path TEXT NOT NULL UNIQUE,name TEXT NOT NULL,last_open TEXT NOT NULL);
 CREATE TABLE IF NOT EXISTS tickets(id TEXT PRIMARY KEY,number INTEGER UNIQUE NOT NULL,payload TEXT NOT NULL);
 CREATE INDEX IF NOT EXISTS tickets_by_project ON tickets(json_extract(payload,'$.projectId'),number);").map_err(err)?;
    let tx = db
        .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)
        .map_err(err)?;
    let mut board = Board::default();
    if let Some(project) = project {
        let path = project.to_str().ok_or("Đường dẫn không phải UTF-8")?;
        let now = OffsetDateTime::now_utc().format(&Rfc3339).map_err(err)?;
        let project_id:String=tx.query_row("INSERT INTO projects VALUES (?1,?2,?3,?4) ON CONFLICT(path) DO UPDATE SET last_open=excluded.last_open RETURNING id",
    params![Uuid::new_v4().to_string(),path, project.file_name().unwrap_or_default().to_string_lossy(),now],|r|r.get(0)).map_err(err)?;
        match edit {
            Edit::Read => {}
            Edit::Add(title, body, status, priority, kind) => {
                if priority >= PRIORITIES.len() || kind >= TYPES.len() || status >= STATES.len() {
                    return Err("Thuộc tính không hợp lệ".into());
                }
                if title.trim().is_empty() {
                    return Err("Vui lòng nhập tiêu đề".into());
                }
                let id = Uuid::new_v4().to_string();
                let number: i64 = tx
                    .query_row("SELECT COALESCE(MAX(number),0)+1 FROM tickets", [], |r| {
                        r.get(0)
                    })
                    .map_err(err)?;
                let item = json!({"id":id,"number":number,"projectId":project_id,"title":title.trim(),"body":body,
        "status":STATES[status].0,"priority":PRIORITIES[priority],"type":TYPES[kind],"order":number,"revision":1,"blockedReason":"",
        "archived":false,"createdAt":now,"updatedAt":now,"labels":[],"checklist":[],"notes":[],"activity":[],"versions":[],"dueHistory":[],"dueAllDay":false});
                tx.execute(
                    "INSERT INTO tickets VALUES (?1,?2,?3)",
                    params![id, number, item.to_string()],
                )
                .map_err(err)?;
            }
            Edit::Update(t) => {
                if t.title.trim().is_empty() || !STATES.iter().any(|(k, _)| *k == t.status) {
                    return Err("Nội dung không hợp lệ".into());
                }
                let row:Option<String>=tx.query_row("SELECT payload FROM tickets WHERE id=?1 AND json_extract(payload,'$.projectId')=?2 AND json_extract(payload,'$.revision')=?3",
        params![t.id,project_id,t.revision],|r|r.get(0)).optional().map_err(err)?;
                let mut item: Value =
                    serde_json::from_str(&row.ok_or("Công việc đã thay đổi. Hãy tải lại.")?)
                        .map_err(err)?;
                if t.status == "done" && item["status"] != "done" {
                    item["completedAt"] = json!(now)
                }
                if t.status != "done" {
                    item["completedAt"] = Value::Null
                }
                item["title"] = json!(t.title.trim());
                item["body"] = json!(t.body);
                item["status"] = json!(t.status);
                item["priority"] = json!(PRIORITIES.get(t.priority).ok_or("Ưu tiên không hợp lệ")?);
                item["type"] = json!(TYPES.get(t.kind).ok_or("Loại không hợp lệ")?);
                item["updatedAt"] = json!(now);
                item["revision"] = json!(t.revision + 1);
                tx.execute(
                    "UPDATE tickets SET payload=?1 WHERE id=?2",
                    params![item.to_string(), t.id],
                )
                .map_err(err)?;
            }
        }
        let mut stmt=tx.prepare("SELECT id,number,json_extract(payload,'$.title'),json_extract(payload,'$.body'),json_extract(payload,'$.status'),json_extract(payload,'$.revision'),json_extract(payload,'$.priority'),json_extract(payload,'$.type') FROM tickets WHERE json_extract(payload,'$.projectId')=?1 AND json_extract(payload,'$.archived')=0 ORDER BY number DESC").map_err(err)?;
        board.tickets = stmt
            .query_map([project_id], |r| {
                let priority = r.get::<_, Option<String>>(6)?;
                let kind = r.get::<_, Option<String>>(7)?;
                Ok(Ticket {
                    id: r.get(0)?,
                    number: r.get(1)?,
                    title: r.get(2)?,
                    body: r.get(3)?,
                    status: r.get(4)?,
                    revision: r.get(5)?,
                    priority: PRIORITIES
                        .iter()
                        .position(|v| Some(*v) == priority.as_deref())
                        .unwrap_or(2),
                    kind: TYPES
                        .iter()
                        .position(|v| Some(*v) == kind.as_deref())
                        .unwrap_or(0),
                })
            })
            .map_err(err)?
            .collect::<rusqlite::Result<_>>()
            .map_err(err)?;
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

#[test]
fn independent_projects_and_conflicts() {
    let mut db = Connection::open_in_memory().unwrap();
    let path = Some(PathBuf::from("a"));
    let row = query(
        &mut db,
        path.clone(),
        Edit::Add("abc".into(), "def".into(), 0, 3, 1),
    )
    .unwrap()
    .tickets
    .remove(0);
    assert!(
        query(&mut db, Some(PathBuf::from("b")), Edit::Read)
            .unwrap()
            .tickets
            .is_empty()
    );
    assert_eq!((row.priority, row.kind), (3, 1));
    let new = Ticket {
        priority: 1,
        kind: 2,
        status: "done".into(),
        ..row.clone()
    };
    assert_eq!(
        query(&mut db, path.clone(), Edit::Update(new))
            .unwrap()
            .tickets[0]
            .revision,
        2
    );
    let saved = query(&mut db, path.clone(), Edit::Read)
        .unwrap()
        .tickets
        .remove(0);
    assert_eq!((saved.priority, saved.kind), (1, 2));
    assert!(query(&mut db, path, Edit::Update(row)).is_err());
}
pub fn preferences(update: Option<Value>) -> Result<Value> {
    let db = Connection::open(db_path()?).map_err(err)?;
    ui_settings(&db, update)
}
fn ui_settings(db: &Connection, update: Option<Value>) -> Result<Value> {
    db.execute_batch("CREATE TABLE IF NOT EXISTS ui_settings(id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL);").map_err(err)?;
    if let Some(value) = update {
        db.execute("INSERT INTO ui_settings(id,value) VALUES (1,?1) ON CONFLICT(id) DO UPDATE SET value=excluded.value",[value.to_string()]).map_err(err)?;
        Ok(value)
    } else {
        let v: Option<String> = db
            .query_row("SELECT value FROM ui_settings WHERE id=1", [], |r| r.get(0))
            .optional()
            .map_err(err)?;
        serde_json::from_str(v.as_deref().unwrap_or("{}")).map_err(err)
    }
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
