#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]
mod bench;
mod capture;
mod icons;
mod net;
mod store;
mod tools;
mod view;

use amc_core::{
    market::{Product, Report},
    project::{self, CommandSpec, Project},
};
use iced::{Size, Subscription, Task, Theme, window};
use std::{
    collections::{HashMap, HashSet},
    path::PathBuf,
    sync::Arc,
    time::{Duration, Instant},
};
use store::{Board, Edit, Ticket};
use view::Page;

type Result<T> = std::result::Result<T, String>;
type Job = Task<Msg>;
type Output = Result<Arc<str>>;

fn main() -> iced::Result {
    iced::daemon(App::new, App::update, App::view)
        .font(include_bytes!("../assets/amc-icons.otf").as_slice())
        .title(|app: &App, id| {
            if id == app.main {
                format!("AMC   /   {}", app.page.label())
            } else {
                "AMC   /   Giá vàng & xăng".into()
            }
        })
        .theme(|app: &App, _| {
            if app.dark {
                view::theme()
            } else {
                Theme::Light
            }
        })
        .subscription(App::events)
        .default_font(iced::Font::with_name(if cfg!(windows) {
            "Segoe UI Variable"
        } else if cfg!(target_os = "macos") {
            "Helvetica Neue"
        } else {
            "DejaVu Sans"
        }))
        .run()
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
enum Field {
    Email,
    Password,
    Name,
    Title,
    Body,
    Filter,
    Url,
    Headers,
    Request,
    Search,
    ReleaseNote,
}
#[derive(Debug, Clone)]
enum Msg {
    Idle,
    Pin(Page),
    ExpandRail,
    ToggleLeft,
    ToggleRight,
    Flow(usize),
    Options(usize),
    Upload(usize),
    CopyPath,
    Palette,
    CloseTool,
    PinPopup,
    DragPopup,
    Closed(window::Id),
    Go(Page),
    Type(Field, String),
    Theme,
    Popup,
    Expand,
    Select(Product),
    Period(usize),
    Refresh,
    Prices(u64, Product, Result<Report>),
    Login(bool),
    Session(Result<(String, String)>),
    Logout,
    LoggedOut(Result<()>),
    Account(&'static str),
    Pick,
    Picked(Option<PathBuf>),
    Open(PathBuf),
    Opened(Result<(Project, Board)>),
    Board(Result<Board>),
    Edit(Option<Ticket>),
    Status(Ticket, usize),
    Save,
    Reload,
    Run(CommandSpec),
    Confirm,
    Cancel,
    Git(usize),
    PickFile(Page),
    File(Page, Option<PathBuf>),
    Disk,
    Method(&'static str),
    Send,
    Done(Page, u64, Output),
    Copy,
    Tick,
    Capture(PathBuf, usize),
    SaveImage(PathBuf, usize, window::Screenshot),
    Frame(window::Id, Instant),
    Timeout,
}

struct App {
    main: window::Id,
    popup: Option<window::Id>,
    shown: bool,
    page: Page,
    pins: Vec<Page>,
    opened: Vec<Page>,
    wide: bool,
    left: bool,
    right: bool,
    flow: usize,
    options: usize,
    upload: usize,
    topmost: bool,
    dark: bool,
    demo: bool,
    fields: HashMap<Field, String>,
    pending: HashSet<Page>,
    output: HashMap<Page, Arc<str>>,
    board: Board,
    edit: Option<Ticket>,
    project: Option<Project>,
    confirm: Option<CommandSpec>,
    method: &'static str,
    client: reqwest::Client,
    token: String,
    user: String,
    epoch: u64,
    product: Product,
    period: usize,
    quotes: HashMap<Product, (Instant, Report)>,
    loading: HashSet<Product>,
    failures: HashMap<Product, String>,
    bench: Option<bench::Bench>,
}

fn background<T: Send + 'static>(
    work: impl FnOnce() -> Result<T> + Send + 'static,
    finish: fn(Result<T>) -> Msg,
) -> Job {
    Task::perform(
        async move {
            tokio::task::spawn_blocking(work)
                .await
                .map_err(|e| e.to_string())?
        },
        finish,
    )
}

impl App {
    fn new() -> (Self, Job) {
        let snapshots = std::env::args_os().any(|a| a == "--screenshots");
        let (main, open) = window::open(window::Settings {
            size: if snapshots {
                Size::new(1463., 866.)
            } else {
                Size::new(1280., 720.)
            },
            min_size: Some(Size::new(950., 620.)),
            position: window::Position::Centered,
            ..Default::default()
        });
        let args: Vec<_> = std::env::args_os().collect();
        let bench = args
            .windows(2)
            .find(|v| v[0] == "--benchmark")
            .map(|v| bench::Bench::new(PathBuf::from(&v[1])));
        let captures = args
            .windows(2)
            .find(|v| v[0] == "--screenshots")
            .map(|v| PathBuf::from(&v[1]));
        let demo = captures.is_some() || bench.is_some() || args.iter().any(|a| a == "--demo");
        let mut app = Self {
            main,
            popup: None,
            shown: false,
            page: Page::Projects,
            pins: vec![
                Page::Git,
                Page::Plan,
                Page::Http,
                Page::Monitor,
                Page::Disk,
                Page::Safe,
                Page::Bundle,
            ],
            opened: vec![],
            wide: false,
            left: true,
            right: true,
            flow: 0,
            options: 0,
            upload: 0,
            topmost: true,
            dark: true,
            demo,
            fields: HashMap::new(),
            output: HashMap::new(),
            pending: HashSet::new(),
            project: None,
            board: Board::default(),
            edit: None,
            confirm: None,
            method: "GET",
            client: net::client(),
            token: String::new(),
            user: String::new(),
            epoch: 0,
            product: Product::Bullion,
            period: 30,
            quotes: HashMap::new(),
            loading: HashSet::new(),
            failures: HashMap::new(),
            bench,
        };
        let start = if demo {
            app.project = Some(Project {
                path: PathBuf::from("AMC/demo_app"),
                version: "1.4.2+42".into(),
                play: true,
                ..Default::default()
            });
            app.quotes
                .insert(app.product, (Instant::now(), bench::fixture(app.product)));
            if let Some(path) = captures {
                capture::later(path, 0)
            } else if app.bench.is_some() {
                bench::next(950)
            } else {
                Task::none()
            }
        } else {
            app.pending.insert(Page::Projects);
            background(|| store::load(None, Edit::Read), Msg::Board)
        };
        (app, Task::batch([open.map(|_| Msg::Idle), start]))
    }
    fn events(&self) -> Subscription<Msg> {
        let closed = window::close_events().map(Msg::Closed);
        let keys = iced::event::listen_with(|event, _, _| match event {
            iced::Event::Keyboard(iced::keyboard::Event::KeyPressed {
                key: iced::keyboard::Key::Character(c),
                modifiers,
                ..
            }) if modifiers.command() && c.eq_ignore_ascii_case("k") => Some(Msg::Palette),
            _ => None,
        });
        let mut subs = vec![closed, keys];
        if self.bench.as_ref().is_some_and(bench::Bench::waiting) {
            subs.push(iced::event::listen_raw(|event, _, id| match event {
                iced::Event::Window(window::Event::RedrawRequested(t)) => Some(Msg::Frame(id, t)),
                _ => None,
            }));
        } else if !self.demo && !self.token.is_empty() && (self.shown || self.page == Page::Prices)
        {
            subs.push(iced::time::every(Duration::from_secs(60)).map(|_| Msg::Refresh));
        }
        Subscription::batch(subs)
    }
    fn value(&self, field: Field) -> &str {
        self.fields
            .get(&field)
            .map(String::as_str)
            .unwrap_or_default()
    }
    fn take(&mut self, f: Field) -> String {
        self.fields.remove(&f).unwrap_or_default()
    }
    fn busy(&self, p: Page) -> bool {
        self.pending.contains(&p)
    }
    fn note(&mut self, p: Page, s: impl Into<Arc<str>>) {
        self.output.insert(p, s.into());
    }
    fn prices(&mut self, force: bool) -> Job {
        let p = self.product;
        if self.demo {
            self.quotes
                .entry(p)
                .or_insert_with(|| (Instant::now(), bench::fixture(p)));
            return Job::none();
        }
        if self.token.is_empty()
            || self.loading.contains(&p)
            || (!force
                && self
                    .quotes
                    .get(&p)
                    .is_some_and(|(t, _)| t.elapsed() < Duration::from_secs(60)))
        {
            return Job::none();
        }
        let epoch = self.epoch;
        self.failures.remove(&p);
        self.loading.insert(p);
        Job::perform(
            net::market(self.client.clone(), self.token.clone(), p),
            move |r| Msg::Prices(epoch, p, r),
        )
    }
    fn toggle(&mut self) -> Job {
        self.shown = !self.shown;
        if let Some(id) = self.popup {
            return window::set_mode(
                id,
                if self.shown {
                    window::Mode::Windowed
                } else {
                    window::Mode::Hidden
                },
            );
        }
        let (id, task) = window::open(window::Settings {
            size: Size::new(318., 192.),
            level: if self.topmost {
                window::Level::AlwaysOnTop
            } else {
                window::Level::Normal
            },
            decorations: false,
            resizable: false,
            ..Default::default()
        });
        self.popup = Some(id);
        task.map(|_| Msg::Idle)
    }
    fn board(&mut self, edit: Edit) -> Job {
        if self.demo || self.busy(Page::Projects) {
            return Job::none();
        }
        let Some(path) = self.project.as_ref().map(|p| p.path.clone()) else {
            return Job::none();
        };
        self.pending.insert(Page::Projects);
        self.pending.insert(Page::Plan);
        background(move || store::load(Some(path), edit), Msg::Board)
    }
    fn run(&mut self, page: Page, spec: CommandSpec) -> Job {
        if !self.pending.insert(page) {
            return Job::none();
        }
        let epoch = self.epoch;
        Job::perform(tools::execute(spec), move |v| {
            Msg::Done(page, epoch, v.map(Arc::from))
        })
    }
    fn update(&mut self, msg: Msg) -> Job {
        use Page::*;
        match msg {
            Msg::Idle => {}
            Msg::Pin(page) => {
                if self.pins.contains(&page) {
                    self.pins.retain(|p| *p != page)
                } else {
                    self.pins.push(page)
                }
            }
            Msg::ExpandRail => self.wide = !self.wide,
            Msg::ToggleLeft => {
                if self.page != Projects {
                    self.page = Projects;
                    self.left = true
                } else {
                    self.left = !self.left
                }
            }
            Msg::ToggleRight => {
                if self.page != Projects {
                    self.page = Projects;
                    self.right = true
                } else {
                    self.right = !self.right
                }
            }
            Msg::Flow(i) => {
                self.flow = i;
                self.page = Projects;
                self.confirm = None;
            }
            Msg::Options(i) => {
                self.options = i;
                self.right = true
            }
            Msg::Upload(i) => self.upload = i,
            Msg::Palette => {
                self.page = Tools;
                return iced::widget::operation::focus("tool-search");
            }
            Msg::CopyPath => return iced::clipboard::write(self.path()),
            Msg::CloseTool => {
                self.opened.retain(|p| *p != self.page);
                self.page = Tools;
            }
            Msg::DragPopup => {
                if let Some(id) = self.popup {
                    return window::drag(id);
                }
            }
            Msg::PinPopup => {
                self.topmost = !self.topmost;
                if let Some(id) = self.popup {
                    return window::set_level(
                        id,
                        if self.topmost {
                            window::Level::AlwaysOnTop
                        } else {
                            window::Level::Normal
                        },
                    );
                }
            }
            Msg::Closed(id) if id == self.main => {
                return self
                    .bench
                    .as_ref()
                    .map_or_else(iced::exit, |b| b.finish(false));
            }
            Msg::Closed(id) => {
                if Some(id) == self.popup {
                    self.popup = None;
                    self.shown = false;
                }
            }
            Msg::Go(page) => {
                self.confirm = None;
                self.page = page;
                if !matches!(page, Projects | Tools | Account) && !self.opened.contains(&page) {
                    self.opened.push(page);
                }
                if page == Prices {
                    return self.prices(false);
                }
                if page == Git && !self.output.contains_key(&Git) {
                    return self.update(Msg::Git(0));
                }
            }
            Msg::Theme => self.dark = !self.dark,
            Msg::Type(f, v) => {
                self.fields.insert(f, v);
            }
            Msg::Select(p) => {
                self.product = p;
                return self.prices(false);
            }
            Msg::Period(n) => self.period = n,
            Msg::Refresh => return self.prices(true),
            Msg::Prices(epoch, p, r) if epoch == self.epoch => {
                self.loading.remove(&p);
                match r {
                    Ok(data) => {
                        self.quotes.insert(p, (Instant::now(), data));
                    }
                    Err(e) => {
                        self.failures.insert(p, e);
                    }
                }
            }
            Msg::Prices(..) => {}
            Msg::Popup => {
                let task = self.toggle();
                return if self.shown {
                    Job::batch([task, self.prices(false)])
                } else {
                    task
                };
            }
            Msg::Expand => {
                self.page = Prices;
                self.confirm = None;
                return Job::batch([
                    window::minimize(self.main, false),
                    window::gain_focus(self.main),
                    self.prices(false),
                ]);
            }
            Msg::Login(register) => {
                if self.demo || !self.pending.insert(Account) {
                    return Job::none();
                }
                let name = register.then(|| self.value(Field::Name).to_owned());
                let email = self.value(Field::Email).trim().to_owned();
                let password = self.take(Field::Password);
                if email.is_empty()
                    || password.is_empty()
                    || name.as_ref().is_some_and(|v| v.trim().is_empty())
                {
                    self.pending.remove(&Account);
                    self.note(Account, "Điền email, mật khẩu và tên nếu tạo tài khoản.");
                    return Job::none();
                }
                return Job::perform(
                    net::login(self.client.clone(), email, password, name),
                    Msg::Session,
                );
            }
            Msg::Session(r) => {
                self.pending.remove(&Account);
                match r {
                    Ok((t, u)) => {
                        self.token = t;
                        self.user = u;
                        self.output.remove(&Account);
                        self.page = Prices;
                        return self.prices(false);
                    }
                    Err(e) => self.note(Account, e),
                }
            }
            Msg::Logout => {
                if !self.pending.insert(Account) {
                    return Job::none();
                }
                self.epoch += 1;
                self.user.clear();
                self.quotes.clear();
                self.failures.clear();
                self.loading.clear();
                self.output.remove(&Account);
                let close = if self.shown {
                    self.toggle()
                } else {
                    Job::none()
                };
                return Job::batch([
                    close,
                    Job::perform(
                        net::logout(self.client.clone(), std::mem::take(&mut self.token)),
                        Msg::LoggedOut,
                    ),
                ]);
            }
            Msg::LoggedOut(res) => {
                self.pending.remove(&Account);
                if let Err(e) = res {
                    self.note(
                        Account,
                        format!("Đã xóa phiên cục bộ. Lỗi đăng xuất máy chủ · {e}"),
                    );
                }
            }
            Msg::Account(path) => {
                if !self.pending.insert(Account) {
                    return Job::none();
                }
                let epoch = self.epoch;
                return Job::perform(
                    net::account(self.client.clone(), self.token.clone(), path),
                    move |v| Msg::Done(Account, epoch, v.map(Arc::from)),
                );
            }
            Msg::Pick => {
                return Job::perform(
                    async {
                        rfd::AsyncFileDialog::new()
                            .pick_folder()
                            .await
                            .map(|f| f.path().to_owned())
                    },
                    Msg::Picked,
                );
            }
            Msg::Picked(Some(path)) => return self.update(Msg::Open(path)),
            Msg::Picked(None) | Msg::File(_, None) => {}
            Msg::Open(path) => {
                if self.demo || self.busy(Git) || self.busy(Disk) || !self.pending.insert(Projects)
                {
                    return Job::none();
                }
                self.confirm = None;
                return background(
                    move || {
                        let p = project::inspect(&path).map_err(|e| e.to_string())?;
                        Ok((p, store::load(Some(path), Edit::Read)?))
                    },
                    Msg::Opened,
                );
            }
            Msg::Opened(result) => {
                self.pending.remove(&Projects);
                match result {
                    Ok((p, b)) => {
                        if self.project.as_ref().map(|v| &v.path) != Some(&p.path) {
                            let _ = self.update(Msg::Edit(None));
                        }
                        self.project = Some(p);
                        self.board = b;
                        for page in [Projects, Plan, Git, Disk] {
                            self.output.remove(&page);
                        }
                    }
                    Err(e) => self.note(Projects, e),
                }
            }
            Msg::Board(r) => {
                self.pending.remove(&Projects);
                let changed = self.pending.remove(&Plan);
                match r {
                    Ok(b) => {
                        self.board = b;
                        if changed {
                            self.output.remove(&Plan);
                            let _ = self.update(Msg::Edit(None));
                        }
                    }
                    Err(e) => self.note(if changed { Plan } else { Projects }, e),
                }
            }
            Msg::Edit(ticket) => {
                self.fields.insert(
                    Field::Title,
                    ticket.as_ref().map(|t| t.title.clone()).unwrap_or_default(),
                );
                self.fields.insert(
                    Field::Body,
                    ticket.as_ref().map(|t| t.body.clone()).unwrap_or_default(),
                );
                self.edit = ticket;
            }
            Msg::Save => {
                let title = self.value(Field::Title).to_owned();
                let body = self.value(Field::Body).to_owned();
                return self.board(if let Some(t) = self.edit.clone() {
                    Edit::Update(Ticket { title, body, ..t })
                } else {
                    Edit::Add(title, body)
                });
            }
            Msg::Status(mut t, i) => {
                t.status = store::STATES[i].0.into();
                self.edit = Some(t);
                return Job::none();
            }
            Msg::Reload => return self.board(Edit::Read),
            Msg::Run(spec) => self.confirm = Some(spec),
            Msg::Cancel => self.confirm = None,
            Msg::Confirm => {
                if let Some(s) = self.confirm.take() {
                    return self.run(Projects, s);
                }
            }
            Msg::Git(i) => {
                if !self.demo
                    && !self.busy(Projects)
                    && let Some(p) = &self.project
                {
                    return self.run(Git, tools::git(&p.path, i));
                }
            }
            Msg::PickFile(p) => {
                return Job::perform(
                    async move {
                        let mut dialog = rfd::AsyncFileDialog::new();
                        if p == Bundle {
                            dialog = dialog.add_filter("Android", &["aab", "apk", "zip"])
                        }
                        dialog.pick_file().await.map(|f| f.path().to_owned())
                    },
                    move |f| Msg::File(p, f),
                );
            }
            Msg::Disk => {
                if let Some(p) = &self.project {
                    return self.update(Msg::File(Disk, Some(p.path.clone())));
                }
            }
            Msg::File(page, Some(path)) => {
                if !self.pending.insert(page) {
                    return Job::none();
                }
                let epoch = self.epoch;
                return Job::perform(
                    async move {
                        tokio::task::spawn_blocking(move || match page {
                            Bundle => tools::bundle(path),
                            Disk => tools::disk(path),
                            _ => tools::digest(path),
                        })
                        .await
                        .map_err(|e| e.to_string())?
                    },
                    move |r| Msg::Done(page, epoch, r.map(Arc::from)),
                );
            }
            Msg::Method(m) => self.method = m,
            Msg::Send => {
                let page = self.page;
                if !self.pending.insert(page) {
                    return Job::none();
                }
                let epoch = self.epoch;
                return Job::perform(
                    net::send(
                        self.method,
                        self.value(Field::Url).into(),
                        self.value(Field::Headers).into(),
                        self.value(Field::Request).into(),
                    ),
                    move |r| Msg::Done(page, epoch, r.map(Arc::from)),
                );
            }
            Msg::Done(page, epoch, r) => {
                self.pending.remove(&page);
                if page != Account || epoch == self.epoch {
                    self.note(page, r.unwrap_or_else(Arc::from));
                }
            }
            Msg::Copy => {
                if let Some(s) = self.output.get(&self.page) {
                    return iced::clipboard::write(s.to_string());
                }
            }
            Msg::Tick => return self.advance(),
            Msg::Capture(path, step) => return self.capture(path, step),
            Msg::SaveImage(path, step, shot) => return self.save_image(path, step, shot),
            Msg::Frame(id, t) => return self.frame(id, t),
            Msg::Timeout => return self.timeout(),
        }
        Job::none()
    }
}
