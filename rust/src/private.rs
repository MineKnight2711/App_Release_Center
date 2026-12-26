//! Desktop actions for the isolated vault and read-only IMAP inspection.
use super::*;
use std::net::{TcpStream, ToSocketAddrs};
use zeroize::{Zeroize, Zeroizing};

#[derive(Clone)]
pub enum Private {
    Check,
    Exists(Result<bool>),
    Unlock,
    Lock,
    Reveal(usize),
    Save,
    VaultResult(u64, Result<Arc<vault::Vault>>),
    MailHost(&'static str),
    Connect,
}

impl App {
    pub fn lock(&mut self) {
        self.vault.lock();
        for field in [
            Field::Code,
            Field::Repeat,
            Field::Secret,
            Field::ItemName,
            Field::Username,
        ] {
            self.take(field).zeroize();
        }
        self.output.remove(&Page::Safe);
    }
    pub fn private(&mut self, msg: Private) -> Job {
        use Field::*;
        use Page::*;
        use Private::*;
        if self.demo {
            return Job::none();
        }
        match msg {
            Check => return background(vault::exists, |r| Msg::Private(Exists(r))),
            Exists(r) => match r {
                Ok(v) => self.vault.exists = Some(v),
                Err(e) => self.note(Safe, e),
            },
            Unlock => {
                if self
                    .vault
                    .blocked
                    .is_some_and(|until| Instant::now() < until)
                {
                    self.note(Safe, "Két tạm khóa. Vui lòng đợi rồi thử lại.");
                    return Job::none();
                }
                let Some(exists) = self.vault.exists else {
                    return Job::none();
                };
                if self.busy(Safe) {
                    return Job::none();
                }
                let code = Zeroizing::new(self.take(Code));
                let repeat = Zeroizing::new(self.take(Repeat));
                if !exists && (code != repeat || code.chars().count() < 8) {
                    self.note(Safe, "Hai mã phải trùng nhau và có ít nhất 8 ký tự.");
                    return Job::none();
                }
                self.pending.insert(Safe);
                let generation = self.vault.generation;
                return Job::perform(
                    async move {
                        tokio::task::spawn_blocking(move || vault::unlock(code, !exists))
                            .await
                            .map_err(|e| e.to_string())?
                    },
                    move |r| Msg::Private(VaultResult(generation, r)),
                );
            }
            Lock => self.lock(),
            Reveal(i) => {
                self.vault.visible = if self.vault.visible == Some(i) {
                    None
                } else {
                    Some(i)
                }
            }
            Save => {
                let Some(session) = self.vault.session.take() else {
                    return Job::none();
                };
                let name = self.take(ItemName);
                let account = self.take(Username);
                let value = Zeroizing::new(self.take(Secret));
                if name.trim().is_empty() || value.is_empty() {
                    self.vault.session = Some(session);
                    self.note(Safe, "Cần tiêu đề và mật khẩu.");
                    return Job::none();
                }
                self.pending.insert(Safe);
                let generation = self.vault.generation;
                return Job::perform(
                    async move {
                        tokio::task::spawn_blocking(move || session.add(name, account, value))
                            .await
                            .map_err(|e| e.to_string())?
                    },
                    move |r| Msg::Private(VaultResult(generation, r)),
                );
            }
            VaultResult(generation, result) => {
                self.pending.remove(&Safe);
                if generation != self.vault.generation || self.page != Safe {
                    return Job::none();
                }
                match result {
                    Ok(v) => {
                        self.output.remove(&Safe);
                        self.vault.session = Some(v);
                        self.vault.exists = Some(true);
                        self.vault.last = Some(Instant::now());
                        self.vault.visible = None;
                        self.vault.failures = 0;
                        self.vault.blocked = None;
                    }
                    Err(e) => {
                        self.vault.failed();
                        self.note(Safe, e);
                        return self.private(Check);
                    }
                }
            }
            MailHost(host) => {
                self.fields.insert(Host, host.into());
                self.take(MailPassword).zeroize();
            }
            Connect => {
                if !self.pending.insert(Mail) {
                    return Job::none();
                }
                let host = self.value(Host).trim().to_owned();
                let user = self.value(MailUser).trim().to_owned();
                let code = Zeroizing::new(self.take(MailPassword));
                return background(
                    move || inspect_mail(host, user, code),
                    |r| Msg::Done(Mail, 0, r.map(Arc::from)),
                );
            }
        }
        Job::none()
    }
}

fn inspect_mail(host: String, user: String, password: Zeroizing<String>) -> Result<String> {
    if host.is_empty() || user.is_empty() || password.is_empty() {
        return Err("Nhập máy chủ, email và mật khẩu.".into());
    }
    let timeout = Duration::from_secs(15);
    let socket = (host.as_str(), 993)
        .to_socket_addrs()
        .map_err(|_| "Không tìm thấy máy chủ")?
        .find_map(|addr| TcpStream::connect_timeout(&addr, timeout).ok())
        .ok_or("Không kết nối được IMAP")?;
    socket
        .set_read_timeout(Some(timeout))
        .map_err(|e| e.to_string())?;
    socket
        .set_write_timeout(Some(timeout))
        .map_err(|e| e.to_string())?;
    let tls = native_tls::TlsConnector::new().map_err(|e| e.to_string())?;
    let secure = tls
        .connect(&host, socket)
        .map_err(|_| "Không xác minh được kết nối TLS")?;
    let mut client = imap::Client::new(secure);
    client
        .read_greeting()
        .map_err(|_| "Máy chủ không phản hồi IMAP")?;
    let mut session = client
        .login(user, password.as_str())
        .map_err(|_| "Không đăng nhập được IMAP")?;
    let count = session
        .examine("INBOX")
        .map_err(|_| "Không mở được INBOX")?
        .exists;
    let mut result = format!("INBOX · {count} thư");
    if count > 0 {
        let first = count.saturating_sub(499).max(1);
        let rows = session
            .fetch(format!("{first}:{count}"), "(UID RFC822.SIZE)")
            .map_err(|_| "Không đọc được dung lượng thư")?;
        let mut sizes = rows
            .iter()
            .filter_map(|r| Some((r.size?, r.uid?)))
            .collect::<Vec<_>>();
        sizes.sort_unstable_by_key(|v| std::cmp::Reverse(v.0));
        result.push_str(&format!(
            "\n{} thư gần nhất · {:.2} MiB",
            sizes.len(),
            sizes.iter().map(|r| r.0 as u64).sum::<u64>() as f64 / 1048576.
        ));
        for (size, uid) in sizes.iter().take(12) {
            result.push_str(&format!(
                "\nUID {uid}   ·   {:.2} MiB",
                *size as f64 / 1048576.
            ));
        }
    }
    let _ = session.logout();
    Ok(result)
}
