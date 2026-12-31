//! Real IMAP TLS Mail Cleaner (mirrors `lib/app/modules/mail_cleaner/services/mail_imap_service.dart`).
//!
//! Features:
//! - Capability inspection (`UIDPLUS`, `MOVE`, `X-GM-EXT-1`) + `\Trash` mailbox discovery
//! - Folder listing & full header scan `(UID RFC822.SIZE ENVELOPE)` with RFC 2047 subject decoding
//! - Recoverable `UID MOVE` to Trash when supported (Gmail)
//! - Safe two-step permanent delete (`UID STORE +FLAGS (\Deleted)` -> optional undo -> `EXPUNGE`)

use crate::Result;
use amc_core::tools_core::{MailHeaderItem, batch_uid_ranges, compress_uid_ranges};
use base64::{Engine, engine::general_purpose::STANDARD};
use std::{
    net::{TcpStream, ToSocketAddrs},
    time::Duration,
};
use zeroize::Zeroizing;

#[derive(Debug, Clone, Default)]
pub struct MailSessionInfo {
    pub host: String,
    pub port: u16,
    pub folder: String,
    pub folders: Vec<String>,
    pub trash_folder: Option<String>,
    pub has_uidplus: bool,
    pub has_move: bool,
    pub is_gmail: bool,
    pub total_in_folder: u32,
    pub flagged_deleted_count: usize,
    pub items: Vec<MailHeaderItem>,
}

impl MailSessionInfo {
    pub fn delete_is_recoverable(&self) -> bool {
        self.has_move && self.trash_folder.is_some()
    }

    pub fn capability_summary(&self) -> String {
        format!(
            "{}:{} · {}{}{}",
            self.host,
            self.port,
            if self.is_gmail { "Gmail · " } else { "" },
            if self.has_move { "MOVE" } else { "NO-MOVE" },
            if self.has_uidplus { " · UIDPLUS" } else { "" }
        )
    }
}

type TlsImapSession = imap::Session<native_tls::TlsStream<TcpStream>>;

fn open_imap(
    host: &str,
    port: u16,
    user: &str,
    password: &Zeroizing<String>,
) -> Result<TlsImapSession> {
    if host.trim().is_empty() || user.trim().is_empty() || password.is_empty() {
        return Err("Nhập đầy đủ máy chủ IMAP, email và mật khẩu.".into());
    }
    let timeout = Duration::from_secs(20);
    let socket = (host.trim(), port)
        .to_socket_addrs()
        .map_err(|_| "Không phân giải được tên miền máy chủ IMAP")?
        .find_map(|addr| TcpStream::connect_timeout(&addr, timeout).ok())
        .ok_or("Không kết nối được tới máy chủ IMAP (kiểm tra mạng/cổng 993)")?;
    socket
        .set_read_timeout(Some(timeout))
        .map_err(|e| e.to_string())?;
    socket
        .set_write_timeout(Some(timeout))
        .map_err(|e| e.to_string())?;
    let tls = native_tls::TlsConnector::new().map_err(|e| e.to_string())?;
    let secure = tls
        .connect(host.trim(), socket)
        .map_err(|_| "Không xác minh được chứng chỉ TLS của máy chủ IMAP")?;
    let mut client = imap::Client::new(secure);
    client
        .read_greeting()
        .map_err(|_| "Máy chủ không phản hồi lời chào IMAP")?;
    client
        .login(user.trim(), password.as_str())
        .map_err(|(e, _)| format!("Đăng nhập IMAP thất bại · {e}"))
}

fn find_trash_folder(mailboxes: &imap::types::ZeroCopy<Vec<imap::types::Name>>) -> Option<String> {
    for m in mailboxes.iter() {
        let is_trash_attr = m
            .attributes()
            .iter()
            .any(|a| format!("{a:?}").to_lowercase().contains("trash"));
        if is_trash_attr {
            return Some(m.name().to_string());
        }
    }
    for m in mailboxes.iter() {
        let lower = m.name().to_lowercase();
        if lower == "trash"
            || lower.ends_with("/trash")
            || lower == "[gmail]/trash"
            || lower.contains("deleted items")
        {
            return Some(m.name().to_string());
        }
    }
    None
}

/// Decodes RFC 2047 encoded-words (`=?UTF-8?B?...?=` and `=?UTF-8?Q?...?=`).
pub fn decode_rfc2047(raw: &str) -> String {
    let mut out = String::new();
    let mut rest = raw;
    while let Some(start) = rest.find("=?") {
        out.push_str(&rest[..start]);
        let after = &rest[start + 2..];
        let Some(end) = after.find("?=") else {
            out.push_str(&rest[start..]);
            return out;
        };
        let token = &after[..end];
        let parts: Vec<&str> = token.splitn(3, '?').collect();
        if parts.len() == 3 {
            let enc = parts[1].to_ascii_uppercase();
            let payload = parts[2];
            let decoded_bytes = if enc == "B" {
                STANDARD.decode(payload).ok()
            } else if enc == "Q" {
                Some(decode_q_encoding(payload))
            } else {
                None
            };
            if let Some(bytes) = decoded_bytes {
                out.push_str(&String::from_utf8_lossy(&bytes));
            } else {
                out.push_str(&rest[start..start + 2 + end + 2]);
            }
        } else {
            out.push_str(&rest[start..start + 2 + end + 2]);
        }
        rest = &after[end + 2..];
    }
    out.push_str(rest);
    out
}

fn decode_q_encoding(s: &str) -> Vec<u8> {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'_' {
            out.push(b' ');
            i += 1;
        } else if bytes[i] == b'='
            && i + 2 < bytes.len()
            && let Ok(hex) = std::str::from_utf8(&bytes[i + 1..i + 3])
            && let Ok(val) = u8::from_str_radix(hex, 16)
        {
            out.push(val);
            i += 3;
        } else {
            out.push(bytes[i]);
            i += 1;
        }
    }
    out
}

pub fn scan_mailbox(
    host: String,
    port: u16,
    user: String,
    password: Zeroizing<String>,
    folder: String,
    max_messages: u32,
) -> Result<MailSessionInfo> {
    let mut session = open_imap(&host, port, &user, &password)?;
    let caps = session.capabilities().map_err(|e| e.to_string())?;
    let has_uidplus = caps.has_str("UIDPLUS");
    let has_move = caps.has_str("MOVE");
    let is_gmail = caps.has_str("X-GM-EXT-1");

    let mut folders = Vec::new();
    let mut trash_folder = None;
    if let Ok(list) = session.list(Some(""), Some("*")) {
        trash_folder = find_trash_folder(&list);
        for m in list.iter() {
            folders.push(m.name().to_string());
        }
    }
    if folders.is_empty() {
        folders.push("INBOX".into());
    }
    let target_folder = if folder.trim().is_empty() {
        "INBOX".to_string()
    } else {
        folder.trim().to_string()
    };

    let mb = session
        .select(&target_folder)
        .map_err(|e| format!("Không mở được thư mục {target_folder} · {e}"))?;
    let total = mb.exists;
    let flagged_deleted_count = session.uid_search("DELETED").map(|s| s.len()).unwrap_or(0);

    let mut items = Vec::new();
    if total > 0 {
        let count = max_messages.clamp(50, 2000);
        let first = total.saturating_sub(count - 1).max(1);
        let range = format!("{first}:{total}");
        let fetches = session
            .fetch(&range, "(UID RFC822.SIZE ENVELOPE)")
            .map_err(|e| format!("Không đọc được danh sách thư · {e}"))?;
        for f in fetches.iter() {
            let Some(uid) = f.uid else { continue };
            let size_bytes = u64::from(f.size.unwrap_or(0));
            let (subject, sender, date) = if let Some(env) = f.envelope() {
                let subj = env
                    .subject
                    .as_ref()
                    .map(|b| decode_rfc2047(&String::from_utf8_lossy(b)))
                    .unwrap_or_default();
                let from = env
                    .from
                    .as_ref()
                    .and_then(|v| v.first())
                    .map(|addr| {
                        let mbx = addr
                            .mailbox
                            .as_ref()
                            .map(|b| String::from_utf8_lossy(b).into_owned())
                            .unwrap_or_default();
                        let hst = addr
                            .host
                            .as_ref()
                            .map(|b| String::from_utf8_lossy(b).into_owned())
                            .unwrap_or_default();
                        if !mbx.is_empty() && !hst.is_empty() {
                            format!("{mbx}@{hst}")
                        } else {
                            addr.name
                                .as_ref()
                                .map(|b| decode_rfc2047(&String::from_utf8_lossy(b)))
                                .unwrap_or_default()
                        }
                    })
                    .unwrap_or_default();
                let dt = env
                    .date
                    .as_ref()
                    .map(|b| String::from_utf8_lossy(b).into_owned())
                    .unwrap_or_default();
                (subj.trim().to_string(), from, dt)
            } else {
                (String::new(), String::new(), String::new())
            };
            items.push(MailHeaderItem {
                uid,
                subject,
                sender,
                date,
                size_bytes,
                selected: false,
            });
        }
    }
    items.sort_by_key(|a| std::cmp::Reverse(a.size_bytes));
    let _ = session.logout();

    Ok(MailSessionInfo {
        host,
        port,
        folder: target_folder,
        folders,
        trash_folder,
        has_uidplus,
        has_move,
        is_gmail,
        total_in_folder: total,
        flagged_deleted_count,
        items,
    })
}

#[derive(Debug, Clone)]
pub enum MailCleanupAction {
    MoveToTrash { trash_folder: String },
    FlagDeleted,
    ClearDeletedFlags,
    ExpungeForever,
}

pub fn execute_mail_cleanup(
    host: String,
    port: u16,
    user: String,
    password: Zeroizing<String>,
    folder: String,
    uids: Vec<u32>,
    action: MailCleanupAction,
) -> Result<String> {
    let mut session = open_imap(&host, port, &user, &password)?;
    session
        .select(&folder)
        .map_err(|e| format!("Không mở được thư mục {folder} · {e}"))?;

    let batches = batch_uid_ranges(&compress_uid_ranges(&uids), 1800);
    let summary = match action {
        MailCleanupAction::MoveToTrash { trash_folder } => {
            if uids.is_empty() {
                return Err("Chưa chọn thư nào để chuyển vào Thùng rác.".into());
            }
            for seq in &batches {
                session
                    .uid_mv(seq, &trash_folder)
                    .map_err(|e| format!("Chuyển vào Thùng rác thất bại · {e}"))?;
            }
            format!(
                "Đã chuyển {} thư vào Thùng rác ({trash_folder}).",
                uids.len()
            )
        }
        MailCleanupAction::FlagDeleted => {
            if uids.is_empty() {
                return Err("Chưa chọn thư nào để đánh dấu xóa.".into());
            }
            for seq in &batches {
                session
                    .uid_store(seq, "+FLAGS (\\Deleted)")
                    .map_err(|e| format!("Đánh dấu \\Deleted thất bại · {e}"))?;
            }
            format!(
                "Bước 1/2: Đã đánh dấu \\Deleted cho {} thư (có thể hoàn tác trước khi Xóa vĩnh viễn).",
                uids.len()
            )
        }
        MailCleanupAction::ClearDeletedFlags => {
            let deleted_uids: Vec<u32> = session
                .uid_search("DELETED")
                .map_err(|e| e.to_string())?
                .into_iter()
                .collect();
            if deleted_uids.is_empty() {
                "Không có thư nào đang bị đánh dấu \\Deleted.".into()
            } else {
                let del_batches = batch_uid_ranges(&compress_uid_ranges(&deleted_uids), 1800);
                for seq in &del_batches {
                    session
                        .uid_store(seq, "-FLAGS (\\Deleted)")
                        .map_err(|e| format!("Bỏ đánh dấu thất bại · {e}"))?;
                }
                format!(
                    "Đã hoàn tác: gỡ dấu \\Deleted khỏi {} thư.",
                    deleted_uids.len()
                )
            }
        }
        MailCleanupAction::ExpungeForever => {
            session
                .expunge()
                .map_err(|e| format!("EXPUNGE thất bại · {e}"))?;
            "Bước 2/2: Đã EXPUNGE — xóa vĩnh viễn toàn bộ thư mang cờ \\Deleted trong thư mục."
                .into()
        }
    };
    let _ = session.logout();
    Ok(summary)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decodes_rfc2047_base64_and_q_subjects() {
        let b64 = "=?UTF-8?B?W0FNQ10gVGjDtG5nIGLDoW8gY+G6rXAgbmjhuq10?=";
        assert_eq!(decode_rfc2047(b64), "[AMC] Thông báo cập nhật");
        let q = "=?UTF-8?Q?Hello_World_=21?=";
        assert_eq!(decode_rfc2047(q), "Hello World !");
    }
}
