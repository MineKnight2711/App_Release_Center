//! Desktop actions for the isolated vault and Mail host preset helper.
use super::*;
use zeroize::{Zeroize, Zeroizing};

#[derive(Clone)]
pub enum Private {
    Check,
    Exists(Result<bool>),
    Unlock,
    Lock,
    Reveal(usize),
    VaultResult(u64, Result<Arc<vault::Vault>>),
    MailHost(&'static str),
}

impl App {
    pub fn lock(&mut self) {
        self.vault.lock();
        self.sec.editing_item_id = None;
        self.sec.attached_file_name.clear();
        self.sec.last_created_share = None;
        for field in [
            Field::Code,
            Field::Repeat,
            Field::Secret,
            Field::ItemName,
            Field::Username,
            Field::SafeUrl,
            Field::SafeProject,
            Field::SafeNotes,
            Field::FlutterVaultCode,
            Field::NewVaultCode,
            Field::SharePassword,
            Field::OpenSharePass,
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
        }
        Job::none()
    }
}
