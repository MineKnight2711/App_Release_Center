#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]
mod aab_check;
mod bench;
mod capture;
mod cleaners;
mod icons;
mod l10n;
mod ledger;
mod mail_cleaner;
mod milestone1;
mod milestone2;
mod milestone3;
mod milestone4;
mod net;
mod os_bridge;
mod private;
mod release_workflow;
mod repos;
mod secret_store;
mod share_crypto;
mod store;
mod theme;
mod tools;
mod vault;
mod view;

use amc_core::{
    market::{Product, Report},
    plan::WorkItem,
    project::{self, CommandSpec, Project},
};
use iced::{Size, Subscription, Task, Theme, window};
use std::{
    collections::{HashMap, HashSet},
    path::PathBuf,
    sync::Arc,
    time::{Duration, Instant},
};
use store::{Board, Edit};
use view::Page;

type Result<T> = std::result::Result<T, String>;
type Job = Task<Msg>;
type Output = Result<Arc<str>>;

fn main() -> iced::Result {
    iced::daemon(App::new, App::update, App::view)
        .font(include_bytes!("../assets/amc-icons.otf").as_slice())
        .title(|app: &App, id| {
            l10n::set_lang(app.m4.lang);
            if id == app.main {
                format!("AMC   /   {}", app.page.label())
            } else {
                format!(
                    "AMC   /   {}",
                    l10n::tr("Giá vàng & xăng", "Gold & Fuel Prices")
                )
            }
        })
        .theme(|app: &App, id| {
            let p = theme::palette_for(app.m4.theme_id, app.glass);
            theme::set_active(p);
            #[cfg(not(target_os = "windows"))]
            if Some(id) == app.popup {
                return theme::iced_theme_transparent(app.m4.theme_id, app.glass);
            }
            let _ = id;
            theme::iced_theme(app.m4.theme_id, app.glass)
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
    TeamName,
    InviteCode,
    Title,
    Body,
    Filter,
    Url,
    Headers,
    Request,
    Search,
    PaletteQuery,
    ReleaseNote,
    Code,
    Repeat,
    Secret,
    ItemName,
    Username,
    Host,
    MailUser,
    MailPassword,
    FlowEmail,
    FlowPassword,
    ParamKey,
    ParamValue,
    Bearer,
    RequestName,
    MonitorUrl,
    RepoSearch,
    LedgerSearch,
    CollectionFilter,
    // Milestone 1 fields
    PlayConsoleUrl,
    AppStoreUrl,
    GeminiKey,
    CustomPrompt,
    StdinInput,
    LogFilter,
    RecentFilter,
    PullRemote,
    PullBranch,
    JksAlias,
    JksPassword,
    WorkflowNextName,
    WorkflowNextCode,
    CredJksPath,
    CredJksGenPass,
    CredKeyAlias,
    CredStorePass,
    CredKeyPass,
    CredIosKeyId,
    CredIosIssuerId,
    CredIosTeamId,
    ResTitle,
    ResValue,
    ResNotes,
    ResSearch,
    GitHubPat,
    GitCommitMsg,
    GitNewBranch,
    PrTitle,
    PrHead,
    PrBase,
    PrBody,
    QuickAdd,
    BlockedReason,
    Labels,
    DueInput,
    CheckItem,
    TicketNote,
    NewCollectionName,
    NewEnvName,
    EnvVars,
    AuthUser,
    AuthPass,
    ApiKeyName,
    ApiKeyValue,
    // Milestone 2 fields (Safe, E2E Share, QA Vault)
    SafeSearch,
    SafeUrl,
    SafeProject,
    SafeNotes,
    FlutterVaultCode,
    NewVaultCode,
    SharePassword,
    ShareMessage,
    OpenShareUrl,
    OpenSharePass,
    QaPassphrase,
    QaApp,
    QaEnv,
    QaRole,
    QaUser,
    QaPass,
    QaNotes,
    // Milestone 3 fields (Cleaners, AAB, FlowFin, Billing, Analytics)
    AdbHostPort,
    MailFolder,
    MailSearch,
    ExpectedSha256,
    FlowSearch,
    FlowAmount,
    FlowDate,
    FlowNote,
    FlowWalletName,
    FlowWalletInit,
    ProLicenseKey,
    AdminKeyNote,
    AdminGrantEmail,
    BankBin,
    BankShort,
    BankAccNum,
    BankAccName,
    BankSupport,
    // Milestone 4 fields (App Guard, Telegram, AMC Relay)
    GuardPassword,
    GuardNewPassword,
    GuardAppName,
    QuitGuardPass,
    TelegramBotToken,
    TelegramChatId,
    RelayUrl,
    RelayToken,
}

#[derive(Clone)]
enum Msg {
    Private(private::Private),
    M1(milestone1::M1),
    M2(milestone2::M2),
    M3(milestone3::M3),
    M4(milestone4::M4),
    Rw(release_workflow::Rw),
    VaultTick,
    Idle,
    FlowEnv(usize),
    FlowSignIn,
    FlowSession(Result<net::FlowSession>),
    FlowFetch(&'static str),
    SelectRepo(usize),
    OpenLink(&'static str),
    Deployed,
    CloneRepo(usize),
    Pin(Page),
    ExpandRail,
    ToggleLeft,
    ToggleRight,
    Flow(usize),
    Options(usize),
    Upload(usize),
    CopyPath,
    Palette,
    PaletteClose,
    PaletteMove(isize),
    PaletteExecute(usize),
    ToggleAccountMenu,
    TogglePbOptionsDrawer,
    TogglePbProjectMenu,
    TogglePbOverflowMenu,
    TogglePbConsole,
    TrayPoll,
    HideToTray,
    ConfirmQuitGuard,
    CancelQuitGuard,
    ClosePopovers,
    DismissToast,
    ToastTick,
    AskDeleteTicket(String),
    ConfirmDeleteTicket,
    CancelDeleteTicket,
    EscapeKey,
    ShortcutSend,
    ShortcutSave,
    ShortcutLock,
    CloseTool,
    CloseToolPage(Page),
    PinPopup,
    DragPopup,
    DragMain,
    ResizeMain(window::Direction),
    MinimizeMain,
    MaximizeMain,
    WindowMaximized(bool),
    WindowFocused(bool),
    WindowResized(window::Id),
    CloseMain,
    AuthMode(bool),
    AuthRegisterTarget(bool),
    AuthTogglePassword,
    AuthSubmit,
    AuthTeamSubmit,
    AuthTeamDone(Result<net::AuthSession>),
    AuthContinueOffline,
    OpenLoginGate,
    Closed(window::Id),
    Go(Page),
    Type(Field, String),
    Settings(usize),
    GlassLevel(usize, u8),
    GlassPreset(u8, u8),
    Popup,
    PreparePopup(u64),
    Expand,
    Select(Product),
    Period(usize),
    Refresh,
    Prices(u64, Product, Result<Report>),
    Session(Result<net::AuthSession>),
    Logout,
    LoggedOut(Result<()>),
    Pick,
    Picked(Option<PathBuf>),
    Open(PathBuf),
    Opened(Result<(Project, Board)>),
    Board(Result<Board>),
    Edit(Option<WorkItem>),
    Status(usize),
    Priority(usize),
    TicketType(usize),
    BoardFilter(usize),
    ClearFilters,
    GitFilter(usize),
    MaintenanceFilter(usize),
    GitStatus(usize, bool),
    NewTicket(usize),
    Collapse(usize),
    DriveList(Vec<tools::Drive>),
    ChooseDisk,
    DiskPath(Option<PathBuf>),
    RefreshDisks,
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
    ApiTab(usize),
    NewRequest,
    SaveRequest,
    MethodMenu,
    ReleaseDone(Arc<CommandSpec>, Output),
    PreferencesLoaded(Result<serde_json::Value>),
    PreferencesSaved(Result<()>),
    OnlyCurrent,
    FilterPlatform(&'static str),
    FilterLedger(Option<ledger::Status>),
    Done(Page, u64, Output),
    Copy,
    Tick,
    Capture(PathBuf, usize),
    SaveImage(PathBuf, usize, window::Screenshot),
    Frame(window::Id, Instant),
    Timeout,
}

impl std::fmt::Debug for Msg {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        std::mem::discriminant(self).fmt(f)
    }
}

struct App {
    ledger: ledger::Ledger,
    vault: vault::State,
    release: milestone1::ReleaseState,
    git_mgr: milestone1::GitState,
    plan_ui: milestone1::PlanState,
    api: milestone1::ApiState,
    sec: milestone2::SecurityState,
    m3: milestone3::Milestone3State,
    m4: milestone4::Milestone4State,
    rw: release_workflow::ReleaseWorkflowState,
    auth: net::AuthSession,
    auth_ready: bool,
    auth_offline: bool,
    auth_register: bool,
    auth_join_invite: bool,
    auth_show_password: bool,
    auth_error: String,
    flutter_seed: store::FlutterSeed,
    flow_session: Option<net::FlowSession>,
    flow_env: usize,
    main: window::Id,
    popup: Option<window::Id>,
    is_maximized: bool,
    is_focused: bool,
    palette_open: bool,
    palette_index: usize,
    palette_mru: Vec<String>,
    account_menu_open: bool,
    pb_options_drawer: bool,
    pb_project_menu: bool,
    pb_overflow_menu: bool,
    pb_console_open: bool,
    quit_guard_open: bool,
    quit_guard_error: String,
    tray_handle: Option<os_bridge::TrayHandle>,
    tray_rx: Option<tokio::sync::mpsc::UnboundedReceiver<os_bridge::TrayEvent>>,
    confirm_delete_ticket: Option<String>,
    toast: Option<(String, bool, Instant)>,
    prepare_generation: u64,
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
    settings: usize,
    glass_light: bool,
    glass: [u8; 2],
    demo: bool,
    fields: HashMap<Field, String>,
    pending: HashSet<Page>,
    output: HashMap<Page, Arc<str>>,
    board: Board,
    edit: Option<WorkItem>,
    editing: bool,
    stage: usize,
    priority: usize,
    kind: usize,
    filters: [usize; 3],
    preferences_changed: bool,
    saving_preferences: bool,
    git_filter: [usize; 3],
    repo_status: [[usize; 2]; 21],
    collapsed: [bool; 6],
    drives: Vec<tools::Drive>,
    scan_path: Option<PathBuf>,
    project: Option<Project>,
    confirm: Option<CommandSpec>,
    repo: Option<usize>,
    deployed_only: bool,
    method: &'static str,
    tab: usize,
    history: Vec<net::Request>,
    methods: bool,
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

fn extract_ico_png(ico: &[u8]) -> Option<&[u8]> {
    if ico.len() < 6 {
        return None;
    }
    let count = u16::from_le_bytes([ico[4], ico[5]]) as usize;
    if ico.len() < 6 + count * 16 {
        return None;
    }
    for i in 0..count {
        let e = 6 + i * 16;
        let size = u32::from_le_bytes([ico[e + 8], ico[e + 9], ico[e + 10], ico[e + 11]]) as usize;
        let off = u32::from_le_bytes([ico[e + 12], ico[e + 13], ico[e + 14], ico[e + 15]]) as usize;
        let frame = ico.get(off..off.checked_add(size)?)?;
        if frame.starts_with(b"\x89PNG\r\n\x1a\n") {
            return Some(frame);
        }
    }
    None
}

fn app_window_icon_rgba() -> Option<&'static (Vec<u8>, u32, u32)> {
    static RAW: std::sync::LazyLock<Option<(Vec<u8>, u32, u32)>> = std::sync::LazyLock::new(|| {
        let ico_bytes = include_bytes!("../../windows/runner/resources/app_icon.ico");
        let png_bytes = extract_ico_png(ico_bytes)
            .unwrap_or(include_bytes!("../../assets/images/amc_logo.png"));
        let img = image::load_from_memory_with_format(png_bytes, image::ImageFormat::Png).ok()?;
        let resized = img.resize_exact(128, 128, image::imageops::FilterType::Lanczos3);
        Some((resized.to_rgba8().into_raw(), 128, 128))
    });
    RAW.as_ref()
}

fn app_window_icon() -> Option<window::Icon> {
    let (rgba, w, h) = app_window_icon_rgba()?;
    window::icon::from_rgba(rgba.clone(), *w, *h).ok()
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
                Size::new(1440., 860.)
            },
            min_size: Some(Size::new(950., 620.)),
            decorations: false,
            resizable: true,
            position: window::Position::Centered,
            icon: app_window_icon(),
            #[cfg(target_os = "windows")]
            platform_specific: window::settings::PlatformSpecific {
                corner_preference: window::settings::platform::CornerPreference::Round,
                undecorated_shadow: true,
                ..Default::default()
            },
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
        let mut ledger = ledger::Ledger::default();
        let mut m4 = milestone4::Milestone4State::default();
        let flutter_seed = if demo {
            store::FlutterSeed::default()
        } else {
            ledger.load_persisted();
            m4.theme_id = store::initial_theme_id();
            store::read_flutter_seed()
        };
        let initial_glass_light = theme::palette_for(m4.theme_id, [26, 65]).is_light;
        let (tray_handle, tray_rx) = if demo {
            (None, None)
        } else {
            match os_bridge::start_system_tray() {
                Some((handle, rx)) => (Some(handle), Some(rx)),
                None => (None, None),
            }
        };
        let mut app = Self {
            ledger,
            vault: vault::State::default(),
            release: milestone1::ReleaseState::default(),
            git_mgr: milestone1::GitState::default(),
            plan_ui: milestone1::PlanState::default(),
            api: milestone1::ApiState::default(),
            sec: milestone2::SecurityState::default(),
            m3: milestone3::Milestone3State::default(),
            m4,
            rw: release_workflow::ReleaseWorkflowState::default(),
            auth: net::AuthSession::default(),
            auth_ready: demo,
            auth_offline: false,
            auth_register: false,
            auth_join_invite: false,
            auth_show_password: false,
            auth_error: String::new(),
            flutter_seed,
            flow_session: None,
            flow_env: 0,
            main,
            popup: None,
            is_maximized: false,
            is_focused: true,
            palette_open: false,
            palette_index: 0,
            palette_mru: Vec::new(),
            account_menu_open: false,
            pb_options_drawer: false,
            pb_project_menu: false,
            pb_overflow_menu: false,
            pb_console_open: false,
            quit_guard_open: false,
            quit_guard_error: String::new(),
            tray_handle,
            tray_rx,
            confirm_delete_ticket: None,
            toast: None,
            prepare_generation: 0,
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
            settings: 0,
            glass_light: initial_glass_light,
            glass: [26, 65],
            demo,
            fields: HashMap::new(),
            output: HashMap::new(),
            pending: HashSet::new(),
            project: None,
            board: Board::default(),
            edit: None,
            editing: false,
            stage: 0,
            priority: 2,
            kind: 0,
            filters: [0; 3],
            preferences_changed: false,
            saving_preferences: false,
            git_filter: [0; 3],
            repo_status: [[0; 2]; 21],
            collapsed: [false; 6],
            drives: if demo { bench::drives() } else { vec![] },
            scan_path: None,
            confirm: None,
            repo: Some(0),
            deployed_only: false,
            method: "GET",
            tab: 0,
            history: vec![],
            methods: false,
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
        app.fields
            .insert(Field::Host, "pro216.emailserver.vn".into());
        app.fields
            .insert(Field::RelayUrl, net::DEFAULT_RELAY_URL.into());
        app.fields.insert(Field::TeamName, "Nhóm release".into());
        app.sync_release_config_to_fields();
        let start = if demo {
            app.project = Some(Project {
                path: PathBuf::from("AMC/demo_app"),
                version: "1.4.2+42".into(),
                version_name: "1.4.2".into(),
                version_code: Some(42),
                application_id: "vn.tommyhuyn.demo".into(),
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
            Job::batch([
                background(|| store::load(None, Edit::Read), Msg::Board),
                background(|| store::preferences(None), Msg::PreferencesLoaded),
                background(store::load_git_links, |r| {
                    Msg::M1(milestone1::M1::GitLinksLoaded(r))
                }),
                background(store::load_api_tool_local, |r| {
                    Msg::M1(milestone1::M1::ApiLocalLoaded(r))
                }),
                app.hydrate_os_secrets(),
                app.boot_os_integrations(),
            ])
        };
        (app, Task::batch([open.map(|_| Msg::Idle), start]))
    }

    fn events(&self) -> Subscription<Msg> {
        use iced::keyboard::{self, key::Named};
        let closed = window::close_events().map(Msg::Closed);
        let keys_and_win = iced::event::listen_with(|event, _, id| match event {
            iced::Event::Window(window::Event::Focused) => Some(Msg::WindowFocused(true)),
            iced::Event::Window(window::Event::Unfocused) => Some(Msg::WindowFocused(false)),
            iced::Event::Window(window::Event::Resized(_)) => Some(Msg::WindowResized(id)),
            iced::Event::Keyboard(keyboard::Event::KeyPressed { key, modifiers, .. }) => {
                match key {
                    keyboard::Key::Character(c)
                        if modifiers.command()
                            && (c.eq_ignore_ascii_case("k") || c.eq_ignore_ascii_case("p")) =>
                    {
                        Some(Msg::Palette)
                    }
                    keyboard::Key::Character(c)
                        if modifiers.command() && c.eq_ignore_ascii_case("s") =>
                    {
                        Some(Msg::ShortcutSave)
                    }
                    keyboard::Key::Character(c)
                        if modifiers.command() && c.eq_ignore_ascii_case("l") =>
                    {
                        Some(Msg::ShortcutLock)
                    }
                    keyboard::Key::Named(Named::Enter) if modifiers.command() => {
                        Some(Msg::ShortcutSend)
                    }
                    keyboard::Key::Named(Named::Escape) => Some(Msg::EscapeKey),
                    _ => None,
                }
            }
            _ => None,
        });
        let mut subs = vec![closed, keys_and_win];
        if self.palette_open {
            subs.push(iced::event::listen_with(|event, _, _| match event {
                iced::Event::Keyboard(keyboard::Event::KeyPressed {
                    key: keyboard::Key::Named(Named::ArrowUp),
                    ..
                }) => Some(Msg::PaletteMove(-1)),
                iced::Event::Keyboard(keyboard::Event::KeyPressed {
                    key: keyboard::Key::Named(Named::ArrowDown),
                    ..
                }) => Some(Msg::PaletteMove(1)),
                _ => None,
            }));
        }
        if self.toast.is_some() {
            subs.push(iced::time::every(Duration::from_millis(500)).map(|_| Msg::ToastTick));
        }
        if self.release.live_rx.is_some() {
            subs.push(
                iced::time::every(Duration::from_millis(60))
                    .map(|_| Msg::M1(milestone1::M1::ReleasePoll)),
            );
        }
        if self.tray_rx.is_some() {
            subs.push(iced::time::every(Duration::from_millis(250)).map(|_| Msg::TrayPoll));
        }
        if self.page == Page::Bundle {
            subs.push(iced::event::listen_with(|event, _, _| match event {
                iced::Event::Window(window::Event::FileDropped(path)) => {
                    Some(Msg::File(Page::Bundle, Some(path)))
                }
                _ => None,
            }))
        }
        if self.bench.is_some() {
            subs.push(iced::event::listen_raw(bench::observe));
        } else {
            if !self.demo && !self.token.is_empty() && (self.shown || self.page == Page::Prices) {
                subs.push(iced::time::every(Duration::from_secs(60)).map(|_| Msg::Refresh));
            }
            if !self.demo && !self.board.reminders.is_empty() && !self.plan_ui.reminders_paused {
                subs.push(
                    iced::time::every(Duration::from_secs(15))
                        .map(|_| Msg::M1(milestone1::M1::CheckDueReminders)),
                );
            }
            if !self.demo && self.m4.relay_polling {
                subs.push(
                    iced::time::every(Duration::from_secs(30))
                        .map(|_| Msg::M4(milestone4::M4::RelayHeartbeat)),
                );
            }
        }
        if self.vault.session.is_some() {
            subs.push(iced::time::every(Duration::from_secs(1)).map(|_| Msg::VaultTick))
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
    pub fn push_toast(&mut self, msg: impl Into<String>, is_error: bool) {
        self.toast = Some((
            msg.into(),
            is_error,
            Instant::now() + Duration::from_millis(2600),
        ));
    }

    fn should_minimize_to_tray(&self) -> bool {
        !self.demo
            && self.tray_handle.is_some()
            && (self.m4.relay_polling
                || self.shown
                || (!self.board.reminders.is_empty() && !self.plan_ui.reminders_paused))
    }

    fn needs_guard_quit_veto(&self) -> bool {
        !self.demo
            && self.m4.guard_cfg.enabled
            && self.m4.guard_cfg.credential.is_some()
            && !self.m4.guard_unlocked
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
        self.create_popup()
    }

    fn create_popup(&mut self) -> Job {
        let (id, task) = window::open(window::Settings {
            visible: self.shown,
            size: Size::new(324., 198.),
            level: if self.topmost {
                window::Level::AlwaysOnTop
            } else {
                window::Level::Normal
            },
            decorations: false,
            transparent: !cfg!(target_os = "windows"),
            resizable: false,
            icon: app_window_icon(),
            #[cfg(target_os = "windows")]
            platform_specific: window::settings::PlatformSpecific {
                skip_taskbar: true,
                undecorated_shadow: true,
                corner_preference: window::settings::platform::CornerPreference::Round,
                ..Default::default()
            },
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
        if page == Page::Projects {
            return self.run_release_command(spec, None);
        }
        if !self.pending.insert(page) {
            return Job::none();
        }
        let epoch = self.epoch;
        Job::perform(tools::execute(spec), move |v| {
            Msg::Done(page, epoch, v.map(Arc::from))
        })
    }

    fn request(&self) -> net::Request {
        net::Request {
            method: self.method,
            fields: self
                .fields
                .iter()
                .filter(|(key, _)| net::Request::FIELDS.contains(key))
                .map(|(k, s)| (*k, s.clone()))
                .collect(),
        }
    }

    fn save_request(&mut self) {
        let req = self.request();
        if self.value(Field::Url).trim().is_empty() {
            return;
        }
        self.history.retain(|prev| prev != &req);
        self.history.insert(0, req);
        self.history.truncate(50);
    }

    fn save_preferences(&mut self) -> Job {
        if self.demo || self.saving_preferences || !self.preferences_changed {
            return Job::none();
        }
        self.saving_preferences = true;
        self.preferences_changed = false;
        let data = serde_json::json!({
            "wide": self.wide,
            "pins": self.pins.iter().map(|p| p.label()).collect::<Vec<_>>(),
            "repos": repos::REPOS.iter().enumerate().map(|(i, r)| (r.url.to_string(), serde_json::json!(self.repo_status[i]))).collect::<serde_json::Map<_, _>>(),
            "glass": self.glass,
            "glassLight": self.glass_light,
            "topmost": self.topmost,
            "theme": self.m4.theme_id,
            "lang": self.m4.lang.code()
        });
        background(
            move || store::preferences(Some(data)).map(|_| ()),
            Msg::PreferencesSaved,
        )
    }

    fn update(&mut self, msg: Msg) -> Job {
        let previous = self.page;
        if previous == Page::Safe && matches!(&msg, Msg::Type(..) | Msg::Private(_)) {
            self.vault.last = Some(Instant::now())
        }
        let price_change = matches!(
            &msg,
            Msg::Prices(..) | Msg::Select(_) | Msg::Period(_) | Msg::Refresh
        );
        let changed = matches!(
            &msg,
            Msg::Pin(_)
                | Msg::ExpandRail
                | Msg::GitStatus(..)
                | Msg::GlassLevel(..)
                | Msg::GlassPreset(..)
                | Msg::PinPopup
                | Msg::M4(milestone4::M4::SetTheme(_) | milestone4::M4::SetLang(_))
        );
        let mut job = self.dispatch(msg);
        if changed && !self.demo {
            self.preferences_changed = true;
            job = Job::batch([job, self.save_preferences()]);
        }
        if previous != self.page || price_change {
            self.prepare_generation = self.prepare_generation.wrapping_add(1);
        }
        if previous != self.page {
            if previous == Page::Finance {
                use zeroize::Zeroize;
                self.take(Field::FlowPassword).zeroize();
            }
            if previous == Page::Safe {
                self.lock()
            }
            if previous == Page::Guard && self.m4.guard_cfg.credential.is_some() {
                self.m4.guard_unlocked = false;
            }
            if previous == Page::Mail && !self.m3.mail_save_creds {
                use zeroize::Zeroize;
                self.take(Field::MailPassword).zeroize();
            }
            if self.page == Page::Safe {
                return Job::batch([
                    job,
                    self.private(private::Private::Check),
                    self.m2(milestone2::M2::SafeScanFlutterVaults),
                ]);
            }
        }
        if (previous != self.page || price_change)
            && self.page == Page::Prices
            && self.popup.is_none()
            && self.quotes.contains_key(&self.product)
        {
            let generation = self.prepare_generation;
            return Job::batch([
                job,
                Job::perform(tokio::time::sleep(Duration::from_millis(1200)), move |_| {
                    Msg::PreparePopup(generation)
                }),
            ]);
        }
        job
    }

    fn dispatch(&mut self, msg: Msg) -> Job {
        use Page::*;
        match msg {
            Msg::Idle => {}
            Msg::M1(m) => return self.m1(m),
            Msg::M2(m) => return self.m2(m),
            Msg::M3(m) => return self.m3(m),
            Msg::M4(m) => return self.m4(m),
            Msg::Rw(r) => return self.rw(r),
            Msg::FlowEnv(env) => {
                if self.flow_session.is_none() && !self.busy(Finance) {
                    self.flow_env = env;
                    self.output.remove(&Finance);
                    {
                        use zeroize::Zeroize;
                        self.take(Field::FlowPassword).zeroize();
                    }
                }
            }
            Msg::FlowSignIn => {
                if self.demo || !self.pending.insert(Finance) {
                    return Job::none();
                }
                return Job::perform(
                    net::flow_login(
                        self.client.clone(),
                        self.flow_env,
                        self.value(Field::FlowEmail).to_string(),
                        zeroize::Zeroizing::new(self.take(Field::FlowPassword)),
                    ),
                    Msg::FlowSession,
                );
            }
            Msg::FlowSession(r) => {
                self.pending.remove(&Finance);
                match r {
                    Ok(session) => {
                        let save = self.save_flow_session_secret(Some(&session), session.env);
                        self.flow_session = Some(session);
                        return Job::batch([save, self.m3(milestone3::M3::FlowRefreshAll)]);
                    }
                    Err(e) => self.note(Finance, e),
                }
            }
            Msg::FlowFetch(path) => {
                if self.demo || !self.pending.insert(Finance) {
                    return Job::none();
                }
                let mut clear_job = Job::none();
                let session = if path == "/v1/auth/logout" {
                    self.output.remove(&Finance);
                    self.m3.flow_bootstrap = Default::default();
                    self.m3.flow_stats = Default::default();
                    self.m3.flow_txs = Default::default();
                    clear_job = self.save_flow_session_secret(None, self.flow_env);
                    self.flow_session.take()
                } else {
                    self.flow_session.clone()
                };
                return Job::batch([
                    clear_job,
                    Job::perform(
                        net::flow_get(self.client.clone(), self.flow_env, path, session),
                        |r| Msg::Done(Finance, 0, r.map(Arc::from)),
                    ),
                ]);
            }
            Msg::Private(event) => return self.private(event),
            Msg::VaultTick => {
                if self
                    .vault
                    .last
                    .is_some_and(|t| t.elapsed() >= Duration::from_secs(120))
                {
                    self.lock()
                }
            }
            Msg::SelectRepo(i) => {
                self.repo = Some(i);
                self.output.remove(&Git);
                self.git_mgr.prs.clear();
                self.git_mgr.repo_access = None;
                self.git_mgr.status = None;
                return self.m1(milestone1::M1::GitInspect);
            }
            Msg::Deployed => self.deployed_only = !self.deployed_only,
            Msg::OpenLink(url) => return self.m1(milestone1::M1::OpenUrl(url.to_string())),
            Msg::CloneRepo(i) => {
                if self.demo || self.busy(Git) {
                    return Job::none();
                }
                let url = repos::REPOS[i].url;
                return Job::perform(
                    async move {
                        let Some(parent) = rfd::AsyncFileDialog::new()
                            .set_title("Chọn thư mục cha để clone")
                            .pick_folder()
                            .await
                        else {
                            return Msg::Idle;
                        };
                        let name = url.rsplit('/').next().unwrap().trim_end_matches(".git");
                        let root = parent.path().join(name);
                        if root.exists() {
                            return Msg::Done(Git, 0, Err("Thư mục đích đã tồn tại".into()));
                        }
                        let spec = CommandSpec {
                            program: "git",
                            directory: parent.path().to_owned(),
                            args: vec!["clone".into(), "--".into(), url.into(), name.into()],
                            description: String::new(),
                        };
                        Msg::Run(spec)
                    },
                    |m| m,
                );
            }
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
                self.account_menu_open = false;
                if self.palette_open {
                    self.palette_open = false;
                    return Job::none();
                }
                self.palette_open = true;
                self.palette_index = 0;
                self.fields.remove(&Field::PaletteQuery);
                return iced::widget::operation::focus("cmd-palette-input");
            }
            Msg::PaletteClose => {
                self.palette_open = false;
            }
            Msg::PaletteMove(delta) => {
                let len = self.palette_entries().len();
                if len > 0 {
                    let cur = self.palette_index.min(len - 1) as isize;
                    self.palette_index = (cur + delta).rem_euclid(len as isize) as usize;
                }
            }
            Msg::PaletteExecute(idx) => {
                let entries = self.palette_entries();
                self.palette_open = false;
                if let Some(entry) = entries.into_iter().nth(idx) {
                    self.palette_mru.retain(|id| id != &entry.id);
                    self.palette_mru.insert(0, entry.id);
                    self.palette_mru.truncate(16);
                    return self.update(entry.msg);
                }
            }
            Msg::ToggleAccountMenu => {
                self.palette_open = false;
                self.pb_project_menu = false;
                self.pb_overflow_menu = false;
                self.account_menu_open = !self.account_menu_open;
            }
            Msg::TogglePbOptionsDrawer => {
                self.pb_project_menu = false;
                self.pb_overflow_menu = false;
                self.account_menu_open = false;
                self.pb_options_drawer = !self.pb_options_drawer;
            }
            Msg::TogglePbProjectMenu => {
                self.pb_overflow_menu = false;
                self.pb_options_drawer = false;
                self.account_menu_open = false;
                self.pb_project_menu = !self.pb_project_menu;
            }
            Msg::TogglePbOverflowMenu => {
                self.pb_project_menu = false;
                self.account_menu_open = false;
                self.pb_overflow_menu = !self.pb_overflow_menu;
            }
            Msg::TogglePbConsole => {
                self.pb_console_open = !self.pb_console_open;
            }
            Msg::TrayPoll => {
                let mut events = Vec::new();
                if let Some(rx) = self.tray_rx.as_mut() {
                    while let Ok(ev) = rx.try_recv() {
                        events.push(ev);
                    }
                }
                let mut jobs = Vec::new();
                for ev in events {
                    match ev {
                        os_bridge::TrayEvent::Restore => {
                            jobs.push(window::set_mode(self.main, window::Mode::Windowed));
                            jobs.push(window::minimize(self.main, false));
                            jobs.push(window::gain_focus(self.main));
                        }
                        os_bridge::TrayEvent::ToggleReminders => {
                            jobs.push(self.m1(milestone1::M1::ToggleRemindersPaused));
                        }
                        os_bridge::TrayEvent::Quit => {
                            if self.needs_guard_quit_veto() {
                                self.quit_guard_open = true;
                                self.quit_guard_error.clear();
                                jobs.push(window::set_mode(self.main, window::Mode::Windowed));
                                jobs.push(window::minimize(self.main, false));
                                jobs.push(window::gain_focus(self.main));
                            } else {
                                self.tray_handle = None;
                                return iced::exit();
                            }
                        }
                    }
                }
                if !jobs.is_empty() {
                    return Job::batch(jobs);
                }
            }
            Msg::HideToTray => {
                self.quit_guard_open = false;
                self.quit_guard_error.clear();
                {
                    use zeroize::Zeroize;
                    self.take(Field::QuitGuardPass).zeroize();
                }
                if self.tray_handle.is_some() {
                    return window::set_mode(self.main, window::Mode::Hidden);
                }
                return window::minimize(self.main, true);
            }
            Msg::CancelQuitGuard => {
                self.quit_guard_open = false;
                self.quit_guard_error.clear();
                {
                    use zeroize::Zeroize;
                    self.take(Field::QuitGuardPass).zeroize();
                }
            }
            Msg::ConfirmQuitGuard => {
                use zeroize::Zeroizing;
                let pw = Zeroizing::new(self.take(Field::QuitGuardPass));
                let verified = self
                    .m4
                    .guard_cfg
                    .credential
                    .as_ref()
                    .is_none_or(|c| os_bridge::verify_guard_password(c, &pw));
                if verified {
                    self.m4.guard_unlocked = true;
                    self.quit_guard_open = false;
                    self.quit_guard_error.clear();
                    self.tray_handle = None;
                    return iced::exit();
                }
                self.quit_guard_error =
                    l10n::tr("Sai mật khẩu App Guard.", "Incorrect App Guard password.").into();
            }
            Msg::ClosePopovers => {
                self.account_menu_open = false;
                self.palette_open = false;
                self.pb_project_menu = false;
                self.pb_overflow_menu = false;
            }
            Msg::DismissToast => {
                self.toast = None;
            }
            Msg::ToastTick => {
                if self
                    .toast
                    .as_ref()
                    .is_some_and(|(_, _, exp)| Instant::now() >= *exp)
                {
                    self.toast = None;
                }
            }
            Msg::AskDeleteTicket(id) => {
                self.confirm_delete_ticket = Some(id);
            }
            Msg::CancelDeleteTicket => {
                self.confirm_delete_ticket = None;
            }
            Msg::ConfirmDeleteTicket => {
                if let Some(id) = self.confirm_delete_ticket.take() {
                    return self.m1(milestone1::M1::DeleteTicket(id));
                }
            }
            Msg::EscapeKey => {
                if self.quit_guard_open {
                    self.quit_guard_open = false;
                    self.quit_guard_error.clear();
                    self.fields.remove(&Field::QuitGuardPass);
                } else if self.rw.cred_dialog != release_workflow::StoreCredDialog::None {
                    self.rw.cred_dialog = release_workflow::StoreCredDialog::None;
                    self.rw.cred_error.clear();
                } else if self.palette_open {
                    self.palette_open = false;
                } else if self.rw.dialog_open && !self.rw.running {
                    self.rw.dialog_open = false;
                    self.rw.target_picker = false;
                } else if self.pb_project_menu || self.pb_overflow_menu || self.pb_options_drawer {
                    self.pb_project_menu = false;
                    self.pb_overflow_menu = false;
                    self.pb_options_drawer = false;
                } else if self.account_menu_open {
                    self.account_menu_open = false;
                } else if self.confirm_delete_ticket.is_some() {
                    self.confirm_delete_ticket = None;
                } else if self.confirm.is_some() {
                    self.confirm = None;
                } else if self.methods {
                    self.methods = false;
                } else if self.page == Plan && (self.editing || self.edit.is_some()) {
                    self.open_editor_for_ticket(None);
                } else if self.page == Ledger {
                    self.page = Tools;
                }
            }
            Msg::ShortcutSend => {
                if matches!(self.page, Http | Monitor) && !self.palette_open {
                    return self.update(Msg::Send);
                }
            }
            Msg::ShortcutSave => {
                if self.palette_open {
                    return Job::none();
                }
                if self.page == Http {
                    self.push_toast("Đã lưu request vào bộ sưu tập.", false);
                    return self.update(Msg::SaveRequest);
                }
                if self.page == Plan && (self.editing || self.edit.is_some()) {
                    return self.update(Msg::Save);
                }
            }
            Msg::ShortcutLock => {
                if self.page == Safe && self.vault.session.is_some() {
                    self.lock();
                    self.push_toast("Đã khóa Két sắt.", false);
                }
            }
            Msg::CopyPath => {
                let p = self.path();
                if !p.is_empty() {
                    self.push_toast("Đã sao chép đường dẫn dự án.", false);
                    return iced::clipboard::write(p);
                }
            }
            Msg::CloseTool => {
                self.opened.retain(|p| *p != self.page);
                self.page = Tools;
            }
            Msg::CloseToolPage(target) => {
                self.opened.retain(|p| *p != target);
                if self.page == target {
                    self.page = Tools;
                }
            }
            Msg::DragPopup => {
                if let Some(id) = self.popup {
                    return window::drag(id);
                }
            }
            Msg::DragMain => return window::drag(self.main),
            Msg::ResizeMain(dir) => return window::drag_resize(self.main, dir),
            Msg::MinimizeMain => return window::minimize(self.main, true),
            Msg::MaximizeMain => {
                return Task::batch([
                    window::toggle_maximize(self.main),
                    window::is_maximized(self.main).map(Msg::WindowMaximized),
                ]);
            }
            Msg::WindowMaximized(max) => self.is_maximized = max,
            Msg::WindowFocused(focused) => self.is_focused = focused,
            Msg::WindowResized(id) => {
                if id == self.main {
                    return window::is_maximized(self.main).map(Msg::WindowMaximized);
                }
            }
            Msg::CloseMain => {
                if let Some(b) = &self.bench {
                    return b.finish(false);
                }
                if self.needs_guard_quit_veto() {
                    self.quit_guard_open = true;
                    self.quit_guard_error.clear();
                    return Job::none();
                }
                if self.should_minimize_to_tray() {
                    return window::set_mode(self.main, window::Mode::Hidden);
                }
                self.tray_handle = None;
                return iced::exit();
            }
            Msg::AuthMode(reg) => {
                self.auth_register = reg;
                self.auth_error.clear();
            }
            Msg::AuthRegisterTarget(invite) => {
                self.auth_join_invite = invite;
                self.auth_error.clear();
            }
            Msg::AuthTogglePassword => {
                self.auth_show_password = !self.auth_show_password;
            }
            Msg::AuthContinueOffline => {
                self.auth_offline = true;
                self.auth_error.clear();
            }
            Msg::OpenLoginGate => {
                self.account_menu_open = false;
                self.palette_open = false;
                self.pb_project_menu = false;
                self.pb_overflow_menu = false;
                self.auth_offline = false;
                self.auth_ready = true;
                self.auth_error.clear();
            }
            Msg::AuthSubmit => {
                if self.demo || !self.pending.insert(Account) {
                    return Job::none();
                }
                self.auth_error.clear();
                let email = self.value(Field::Email).trim().to_owned();
                let password = self.value(Field::Password).to_owned();
                if email.is_empty() || password.is_empty() {
                    self.pending.remove(&Account);
                    self.auth_error = "Phải nhập email và mật khẩu.".into();
                    return Job::none();
                }
                if !self.auth_register {
                    let pw = self.take(Field::Password);
                    return Job::perform(
                        net::login(self.client.clone(), email, pw, None),
                        Msg::Session,
                    );
                }
                let display_name = self.value(Field::Name).trim().to_owned();
                if self.auth_join_invite {
                    let invite_code = self.value(Field::InviteCode).trim().to_owned();
                    if invite_code.is_empty() {
                        self.pending.remove(&Account);
                        self.auth_error = "Phải nhập mã mời.".into();
                        return Job::none();
                    }
                    let pw = self.take(Field::Password);
                    return Job::perform(
                        net::register_with_team(
                            self.client.clone(),
                            email,
                            pw,
                            display_name,
                            None,
                            Some(invite_code),
                        ),
                        Msg::Session,
                    );
                } else {
                    let team_name = self.value(Field::TeamName).trim().to_owned();
                    if team_name.is_empty() {
                        self.pending.remove(&Account);
                        self.auth_error = "Phải nhập tên nhóm.".into();
                        return Job::none();
                    }
                    let pw = self.take(Field::Password);
                    return Job::perform(
                        net::register_with_team(
                            self.client.clone(),
                            email,
                            pw,
                            display_name,
                            Some(team_name),
                            None,
                        ),
                        Msg::Session,
                    );
                }
            }
            Msg::AuthTeamSubmit => {
                if self.demo || self.token.is_empty() || !self.pending.insert(Account) {
                    return Job::none();
                }
                self.auth_error.clear();
                let session = self.auth.clone();
                if self.auth_join_invite {
                    let code = self.value(Field::InviteCode).trim().to_owned();
                    if code.is_empty() {
                        self.pending.remove(&Account);
                        self.auth_error = "Phải nhập mã mời.".into();
                        return Job::none();
                    }
                    return Job::perform(
                        net::join_team_invite(self.client.clone(), session, code),
                        Msg::AuthTeamDone,
                    );
                } else {
                    let team_name = self.value(Field::TeamName).trim().to_owned();
                    if team_name.is_empty() {
                        self.pending.remove(&Account);
                        self.auth_error = "Phải nhập tên nhóm.".into();
                        return Job::none();
                    }
                    return Job::perform(
                        net::create_team(self.client.clone(), session, team_name),
                        Msg::AuthTeamDone,
                    );
                }
            }
            Msg::AuthTeamDone(res) => {
                self.pending.remove(&Account);
                match res {
                    Ok(session) => {
                        self.auth = session;
                        self.auth_error.clear();
                        return self.m3(milestone3::M3::BillingLoad);
                    }
                    Err(e) => self.auth_error = e,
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
                self.tray_handle = None;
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
                self.account_menu_open = false;
                self.palette_open = false;
                self.pb_project_menu = false;
                self.pb_overflow_menu = false;
                if page != Projects {
                    self.pb_options_drawer = false;
                }
                if page == Account {
                    self.settings = 0;
                }
                self.confirm = None;
                self.page = page;
                if !matches!(page, Projects | Tools | Account | Ledger)
                    && !self.opened.contains(&page)
                {
                    self.opened.push(page);
                }
                if page == Disk && self.drives.is_empty() {
                    return self.update(Msg::RefreshDisks);
                }
                if page == Prices {
                    return self.prices(false);
                }
                if page == Git && self.active_git_dir().is_some() && self.git_mgr.status.is_none() {
                    return self.m1(milestone1::M1::GitInspect);
                }
                if page == Plan {
                    self.refresh_due_banner();
                }
                if page == Finance
                    && self.flow_session.is_some()
                    && self.m3.flow_bootstrap.wallets.is_empty()
                {
                    return self.m3(milestone3::M3::FlowRefreshAll);
                }
            }
            Msg::GlassLevel(index, n) => self.glass[index] = n.min(100),
            Msg::GlassPreset(t, g) => self.glass = [t.min(100), g.min(100)],
            Msg::Settings(i) => {
                self.account_menu_open = false;
                self.palette_open = false;
                self.pb_project_menu = false;
                self.pb_overflow_menu = false;
                self.pb_options_drawer = false;
                self.settings = i;
                self.page = Account;
                if i == 1 && !self.token.is_empty() && self.m3.billing.entitlement.tier.is_empty() {
                    return self.m3(milestone3::M3::BillingLoad);
                }
                if i == 4 && !self.token.is_empty() && self.m3.analytics_report.is_none() {
                    return self.m3(milestone3::M3::AnalyticsLoad);
                }
            }
            Msg::Type(f, v) => {
                if f == Field::PaletteQuery {
                    self.palette_index = 0;
                }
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
            Msg::PreparePopup(generation) => {
                if generation == self.prepare_generation
                    && self.page == Prices
                    && self.popup.is_none()
                    && !self.shown
                    && self.quotes.contains_key(&self.product)
                {
                    return self.create_popup();
                }
            }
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
            Msg::Session(r) => {
                self.pending.remove(&Account);
                self.auth_ready = true;
                match r {
                    Ok(session) => {
                        let tok_save = self.persist_os_secret(
                            secret_store::KEY_AMC_SESSION,
                            Some(session.token.clone()),
                        );
                        self.token = session.token.clone();
                        self.user = session.email.clone();
                        self.auth = session;
                        self.auth_offline = false;
                        self.auth_error.clear();
                        self.output.remove(&Account);
                        let billing = self.m3(milestone3::M3::BillingLoad);
                        let extra = if self.page == Prices {
                            self.prices(false)
                        } else {
                            self.page = Projects;
                            Job::none()
                        };
                        return Job::batch([tok_save, billing, extra]);
                    }
                    Err(e) => {
                        self.auth_error = e.clone();
                        self.note(Account, e);
                    }
                }
            }
            Msg::Logout => {
                self.account_menu_open = false;
                self.palette_open = false;
                self.pb_project_menu = false;
                self.pb_overflow_menu = false;
                self.pb_options_drawer = false;
                if !self.pending.insert(Account) {
                    return Job::none();
                }
                self.epoch += 1;
                self.user.clear();
                self.auth = net::AuthSession::default();
                self.auth_offline = false;
                self.auth_error.clear();
                self.m3.billing = Default::default();
                self.api.team_mode = false;
                self.api.read_only = false;
                self.quotes.clear();
                self.failures.clear();
                self.loading.clear();
                self.output.remove(&Account);
                self.output.remove(&Http);
                self.history.clear();
                self.fields.retain(|f, _| !net::Request::FIELDS.contains(f));
                let close = if self.shown {
                    self.toggle()
                } else {
                    Job::none()
                };
                return Job::batch([
                    close,
                    self.persist_os_secret(secret_store::KEY_AMC_SESSION, None),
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
            Msg::Pick => {
                self.pb_project_menu = false;
                self.pb_overflow_menu = false;
                if self.demo {
                    return Job::none();
                }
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
                self.pb_project_menu = false;
                self.pb_overflow_menu = false;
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
                            self.open_editor_for_ticket(None);
                            self.rw.play_snapshot = Default::default();
                            self.rw.app_store_snapshot = Default::default();
                        }
                        let path = p.path.clone();
                        self.project = Some(p);
                        self.board = b;
                        self.refresh_due_banner();
                        self.repo = None;
                        self.git_mgr.status = None;
                        for page in [Projects, Plan, Git, Disk] {
                            self.output.remove(&page);
                        }
                        let cfg_job = self.load_project_release_config(path.clone());
                        let res_job = self.load_project_resources(path);
                        if self.page == Git {
                            return Job::batch([
                                cfg_job,
                                res_job,
                                self.m1(milestone1::M1::GitInspect),
                            ]);
                        }
                        return Job::batch([cfg_job, res_job]);
                    }
                    Err(e) => self.note(Projects, e),
                }
            }
            Msg::Board(r) => {
                self.pending.remove(&Projects);
                let changed = self.pending.remove(&Plan);
                match r {
                    Ok(mut b) => {
                        if b.recents.is_empty() && !self.flutter_seed.recents.is_empty() {
                            b.recents = self.flutter_seed.recents.clone();
                        }
                        self.board = b;
                        self.refresh_due_banner();
                        if changed {
                            self.output.remove(&Plan);
                            self.plan_ui.notice.clear();
                            self.open_editor_for_ticket(None);
                        }
                    }
                    Err(e) => self.note(if changed { Plan } else { Projects }, e),
                }
            }
            Msg::Edit(ticket) => self.open_editor_for_ticket(ticket),
            Msg::Save => return self.save_current_ticket(),
            Msg::Status(i) => self.stage = i,
            Msg::Priority(n) => self.priority = n,
            Msg::TicketType(n) => self.kind = n,
            Msg::BoardFilter(i) => self.filters[i] = (self.filters[i] + 1) % [4, 5, 3][i],
            Msg::ClearFilters => {
                self.filters = [0; 3];
                self.plan_ui.due_filter = 0;
                self.fields.remove(&Field::Filter);
            }
            Msg::MaintenanceFilter(index) => {
                self.git_filter[1] = if self.git_filter[1] == index {
                    0
                } else {
                    index
                }
            }
            Msg::GitFilter(i) => self.git_filter[i] = (self.git_filter[i] + 1) % [6, 5, 4][i],
            Msg::GitStatus(i, deploy) => {
                let idx = usize::from(deploy);
                self.repo_status[i][idx] = if deploy && repos::REPOS[i].deployed {
                    if self.repo_status[i][idx] == 2 { 0 } else { 2 }
                } else {
                    (self.repo_status[i][idx] + 1) % if deploy { 3 } else { 4 }
                };
            }
            Msg::NewTicket(i) => {
                self.open_editor_for_ticket(None);
                self.editing = true;
                self.stage = i;
            }
            Msg::Collapse(i) => self.collapsed[i] = !self.collapsed[i],
            Msg::Reload => return self.board(Edit::Read),
            Msg::Run(spec) => {
                self.page = Projects;
                self.confirm = Some(spec);
            }
            Msg::Cancel => self.confirm = None,
            Msg::Confirm => {
                if let Some(s) = self.confirm.take() {
                    return self.run(Projects, s);
                }
            }
            Msg::Git(i) => {
                if !self.demo
                    && !self.busy(Projects)
                    && let Some(dir) = self.active_git_dir()
                {
                    return self.run(Git, tools::git(&dir, i));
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
            Msg::DriveList(drives) => self.drives = drives,
            Msg::RefreshDisks => {
                if !self.demo {
                    return Job::perform(
                        async {
                            tokio::task::spawn_blocking(tools::drives)
                                .await
                                .unwrap_or_default()
                        },
                        Msg::DriveList,
                    );
                }
            }
            Msg::ChooseDisk => {
                if !self.demo {
                    return Job::perform(
                        async {
                            rfd::AsyncFileDialog::new()
                                .pick_folder()
                                .await
                                .map(|f| f.path().to_owned())
                        },
                        Msg::DiskPath,
                    );
                }
            }
            Msg::DiskPath(path) => {
                if path.is_some() && !self.busy(Disk) {
                    self.scan_path = path;
                    self.output.remove(&Disk);
                }
            }
            Msg::Disk => {
                if self.demo {
                    return Job::none();
                }
                if let Some(path) = self
                    .scan_path
                    .clone()
                    .or_else(|| self.project.as_ref().map(|p| p.path.clone()))
                {
                    return self.update(Msg::File(Disk, Some(path)));
                } else {
                    return self.update(Msg::ChooseDisk);
                }
            }
            Msg::File(page, Some(path)) => {
                if page == Bundle {
                    return self.m3(milestone3::M3::BundleInspect(path));
                }
                if !self.pending.insert(page) {
                    return Job::none();
                }
                let epoch = self.epoch;
                return Job::perform(
                    async move {
                        tokio::task::spawn_blocking(move || match page {
                            Disk => tools::disk(path),
                            _ => tools::digest(path),
                        })
                        .await
                        .map_err(|e| e.to_string())?
                    },
                    move |r| Msg::Done(page, epoch, r.map(Arc::from)),
                );
            }
            Msg::ApiTab(i) => self.tab = i,
            Msg::MethodMenu => self.methods = !self.methods,
            Msg::Method(m) => {
                self.method = m;
                self.methods = false
            }
            Msg::SaveRequest => {
                self.save_request();
                return self.m1(milestone1::M1::ApiSaveCurrentRequest);
            }
            Msg::NewRequest => {
                self.api.selected_request = None;
                self.fields.retain(|f, _| !net::Request::FIELDS.contains(f));
                self.method = "GET";
                self.api.auth_type = 0;
                self.api.body_mode = 0;
                self.methods = false;
                self.output.remove(&Http);
            }
            Msg::Send => {
                let page = self.page;
                if page == Monitor {
                    if !self.pending.insert(page) {
                        return Job::none();
                    }
                    let epoch = self.epoch;
                    let mut req = net::Request::empty();
                    req.fields
                        .insert(Field::Url, self.value(Field::MonitorUrl).to_string());
                    return Job::perform(req.execute(), move |r| {
                        Msg::Done(page, epoch, r.map(Arc::from))
                    });
                }
                self.save_request();
                let req = self.build_current_api_request();
                return self.send_api_tool_request(req);
            }
            Msg::ReleaseDone(spec, r) => {
                self.drain_release_stream();
                self.pending.remove(&Projects);
                self.release.cancel_tx = None;
                self.release.stdin_tx = None;
                self.release.live_rx = None;
                self.release.yes_no_prompt = None;
                if let Some(project) = &self.project {
                    self.ledger.record(
                        &project.path,
                        &spec,
                        r.as_ref().err().map(String::as_str),
                        !self.demo,
                    );
                }
                match r {
                    Ok(out) => {
                        self.release.exit_code = Some(0);
                        self.release.step_progress = 1.0;
                        self.release.step_label = format!("Hoàn tất {}", spec.title());
                        self.note(Projects, out);
                    }
                    Err(e) => {
                        self.release.exit_code = Some(1);
                        self.release.step_progress = 1.0;
                        self.release.step_label = format!("Lỗi khi chạy {}", spec.title());
                        self.push_log_line(format!("ERROR: {}", e.lines().next().unwrap_or(&e)));
                        self.note(Projects, e);
                    }
                }
            }
            Msg::PreferencesLoaded(Ok(data)) => {
                if !self.saving_preferences && !self.preferences_changed {
                    self.wide = data["wide"].as_bool().unwrap_or(self.wide);
                    self.glass_light = data["glassLight"].as_bool().unwrap_or(self.glass_light);
                    self.topmost = data["topmost"].as_bool().unwrap_or(self.topmost);
                    if let Some(tid) = data["theme"].as_u64() {
                        self.m4.theme_id = (tid as usize) % theme::THEME_COUNT;
                    } else if let Some(tid) = self.flutter_seed.theme_id {
                        self.m4.theme_id = tid % theme::THEME_COUNT;
                    }
                    self.glass_light = theme::palette_for(self.m4.theme_id, self.glass).is_light;
                    if let Some(lc) = data["lang"].as_str() {
                        self.m4.lang = l10n::Lang::from_code(lc);
                    }
                    if let Ok(v) = serde_json::from_value::<[u8; 2]>(data["glass"].clone()) {
                        self.glass = v.map(|n| n.min(100));
                    }
                    if let Some(names) = data["pins"].as_array() {
                        let pages = [
                            Git, Http, Monitor, Bundle, Ledger, Disk, Mail, Safe, Guard, Plan,
                            Finance, Prices,
                        ];
                        self.pins.clear();
                        for n in names {
                            if let Some(p) = pages.iter().find(|p| Some(p.label()) == n.as_str())
                                && !self.pins.contains(p)
                            {
                                self.pins.push(*p);
                            }
                        }
                    }
                    for (i, r) in repos::REPOS.iter().enumerate() {
                        if let Ok([a, b]) =
                            serde_json::from_value::<[usize; 2]>(data["repos"][r.url].clone())
                            && a < 4
                            && b < 3
                        {
                            self.repo_status[i] = [a, b];
                        }
                    }
                }
            }
            Msg::PreferencesSaved(result) => {
                self.saving_preferences = false;
                if let Err(e) = result {
                    self.note(Account, format!("Không lưu được cài đặt · {e}"))
                }
                return self.save_preferences();
            }
            Msg::PreferencesLoaded(Err(e)) => {
                self.note(Account, format!("Không đọc được cài đặt · {e}"))
            }
            Msg::OnlyCurrent => self.ledger.current = !self.ledger.current,
            Msg::FilterPlatform(p) => {
                self.ledger.platform = (self.ledger.platform != Some(p)).then_some(p)
            }
            Msg::FilterLedger(status) => self.ledger.status = status,
            Msg::Done(page, epoch, r) => {
                self.pending.remove(&page);
                if !matches!(page, Account | Http) || epoch == self.epoch {
                    self.note(page, r.unwrap_or_else(Arc::from));
                }
            }
            Msg::Copy => {
                if let Some(text) = self.output.get(&self.page).map(|s| s.to_string()) {
                    self.push_toast("Đã sao chép kết quả vào clipboard.", false);
                    return iced::clipboard::write(text);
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

#[cfg(test)]
mod headless_ui_tests {
    use super::*;
    use amc_core::{
        api_tool::{ApiToolQuickRequest, ApiToolRequest},
        git::{FileChange, GitHubUser, PullRequestSummary, RepoAccess, RepoStatus},
        plan::{ChecklistItem, PlanReminder},
    };
    use std::path::Path;

    /// Constructs an `App` purely in memory (never opens an OS window) and exercises
    /// all 16 pages plus Milestone 1 views, sub-tabs, editors, and banners.
    #[test]
    fn headless_view_tree_renders_all_pages_and_milestone1_states() {
        assert!(
            app_window_icon().is_some(),
            "Embedded app_icon.ico PNG frame must decode into a valid runtime window icon"
        );
        let (rgba, w, h) = app_window_icon_rgba().expect("app_icon.ico RGBA");
        assert_eq!((*w, *h), (128, 128));
        assert_eq!(
            rgba[3], 0,
            "Runtime taskbar icon must keep transparent rounded corners from app_icon.ico"
        );
        let main = window::Id::unique();
        let mut app = App {
            ledger: ledger::Ledger::default(),
            vault: vault::State::default(),
            release: milestone1::ReleaseState::default(),
            git_mgr: milestone1::GitState::default(),
            plan_ui: milestone1::PlanState::default(),
            api: milestone1::ApiState::default(),
            sec: milestone2::SecurityState::default(),
            m3: milestone3::Milestone3State::default(),
            m4: milestone4::Milestone4State::default(),
            rw: release_workflow::ReleaseWorkflowState::default(),
            auth: net::AuthSession {
                token: "tok".into(),
                email: "dev@amc.test".into(),
                display_name: "Dev".into(),
                team_id: Some("team-1".into()),
                team_name: "AMC Team".into(),
                team_role: "admin".into(),
            },
            auth_ready: true,
            auth_offline: false,
            auth_register: false,
            auth_join_invite: false,
            auth_show_password: false,
            auth_error: String::new(),
            flutter_seed: store::FlutterSeed::default(),
            flow_session: None,
            flow_env: 0,
            main,
            popup: None,
            is_maximized: false,
            is_focused: true,
            palette_open: false,
            palette_index: 0,
            palette_mru: Vec::new(),
            account_menu_open: false,
            pb_options_drawer: false,
            pb_project_menu: false,
            pb_overflow_menu: false,
            pb_console_open: false,
            quit_guard_open: false,
            quit_guard_error: String::new(),
            tray_handle: None,
            tray_rx: None,
            confirm_delete_ticket: None,
            toast: None,
            prepare_generation: 0,
            shown: false,
            page: Page::Projects,
            pins: vec![Page::Git, Page::Plan, Page::Http],
            opened: vec![],
            wide: false,
            left: true,
            right: true,
            flow: 0,
            options: 0,
            upload: 0,
            topmost: true,
            settings: 0,
            glass_light: false,
            glass: [26, 65],
            demo: true,
            fields: HashMap::new(),
            pending: HashSet::new(),
            output: HashMap::new(),
            project: Some(Project {
                path: PathBuf::from("AMC/demo_app"),
                version: "2.1.0+21".into(),
                version_name: "2.1.0".into(),
                version_code: Some(21),
                application_id: "vn.tommyhuyn.demo".into(),
                bundle_id: "vn.tommyhuyn.demo".into(),
                play: true,
                has_ios: true,
                ..Default::default()
            }),
            board: Board::default(),
            edit: None,
            editing: false,
            stage: 0,
            priority: 1,
            kind: 0,
            filters: [0; 3],
            preferences_changed: false,
            saving_preferences: false,
            git_filter: [0; 3],
            repo_status: [[0; 2]; 21],
            collapsed: [false; 6],
            drives: bench::drives(),
            scan_path: None,
            confirm: None,
            repo: Some(0),
            deployed_only: false,
            method: "POST",
            tab: 0,
            history: vec![],
            methods: true,
            client: net::client(),
            token: "tok".into(),
            user: "dev@amc.test".into(),
            epoch: 0,
            product: Product::Bullion,
            period: 30,
            quotes: HashMap::from([(
                Product::Bullion,
                (Instant::now(), bench::fixture(Product::Bullion)),
            )]),
            loading: HashSet::new(),
            failures: HashMap::new(),
            bench: None,
        };

        // Populate rich Milestone 1 states: Error Ledger, Git Status + PRs, Plan Ticket + Reminder, API Tool Quick Request.
        let spec = CommandSpec {
            directory: PathBuf::from("AMC/demo_app/android"),
            program: "fastlane",
            args: vec!["android".into(), "upload_to_chplay".into()],
            description: "Upload".into(),
        };
        app.ledger.record(
            Path::new("AMC/demo_app"),
            &spec,
            Some("Version code 21 has already been used"),
            false,
        );
        app.git_mgr.status = Some(RepoStatus {
            branch: "feat/rust".into(),
            upstream: "origin/feat/rust".into(),
            ahead: 1,
            behind: 0,
            head_sha: "abc1234".into(),
            origin_url: "https://github.com/escovietnam-vn/autobis_app".into(),
            default_branch: "main".into(),
            merge_in_progress: true,
            files: vec![FileChange {
                path: "lib/main.dart".into(),
                index_status: 'M',
                worktree_status: ' ',
            }],
            branches: vec!["main".into(), "feat/rust".into()],
            stashes: vec!["stash@{0}: wip".into()],
            recent_commits: vec!["abc1234 init".into()],
        });
        app.git_mgr.gh_user = Some(GitHubUser {
            login: "tommy".into(),
            scopes: vec!["repo".into()],
        });
        app.git_mgr.repo_access = Some(RepoAccess {
            can_push: true,
            is_private: true,
            default_branch: "main".into(),
        });
        app.git_mgr.prs = vec![PullRequestSummary {
            number: 7,
            html_url: "https://github.com/escovietnam-vn/autobis_app/pull/7".into(),
            title: "Port desktop to Rust".into(),
            head: "feat/rust".into(),
            base: "main".into(),
            draft: false,
            user: "tommy".into(),
            already_existed: false,
        }];
        let ticket = WorkItem {
            id: "t-1".into(),
            number: 1,
            project_id: "p-1".into(),
            title: "Ship Milestone 1".into(),
            body: "Full verify".into(),
            status: "blocked".into(),
            priority: "P0".into(),
            kind: "task".into(),
            parent_id: None,
            order: 0,
            revision: 1,
            blocked_reason: "Waiting QA".into(),
            archived: false,
            created_at: "2026-12-26T00:00:00Z".into(),
            updated_at: "2026-12-26T00:00:00Z".into(),
            completed_at: None,
            due_at_utc: Some("2026-12-25T10:00:00Z".into()),
            due_all_day: false,
            labels: vec!["rust".into()],
            checklist: vec![ChecklistItem {
                text: "Verify clippy".into(),
                done: false,
            }],
            notes: vec![],
            activity: vec![],
            due_history: vec![],
        };
        let rem = PlanReminder {
            id: "r-1".into(),
            item_id: "t-1".into(),
            scheduled_at: "2026-12-25T10:00:00Z".into(),
            eligible_at: "2026-12-25T10:00:00Z".into(),
            offset_minutes: Some(0),
            interval_minutes: None,
            state: "pending".into(),
            revision: 1,
        };
        app.board.tickets.push(ticket.clone());
        app.board.reminders.push(rem);
        app.refresh_due_banner();
        assert_eq!(app.plan_ui.due_banner.len(), 1);
        app.open_editor_for_ticket(Some(ticket));

        app.api.confirm_quick = Some(ApiToolQuickRequest {
            id: "q-1".into(),
            name: "Reset staging".into(),
            collection_id: "default".into(),
            request: ApiToolRequest {
                id: "req-1".into(),
                method: "DELETE".into(),
                url: "https://example.com/reset".into(),
                ..Default::default()
            },
            requires_confirmation: true,
            updated_at: String::new(),
        });

        let all_pages = [
            Page::Projects,
            Page::Tools,
            Page::Prices,
            Page::Git,
            Page::Plan,
            Page::Http,
            Page::Monitor,
            Page::Bundle,
            Page::Ledger,
            Page::Disk,
            Page::Mail,
            Page::Safe,
            Page::Guard,
            Page::Finance,
            Page::Account,
            Page::Hash,
        ];
        for p in all_pages {
            app.page = p;
            let _ = app.view(main);
        }
        // Exercise Projects sub-tabs & Options tabs
        app.page = Page::Projects;
        for f in 0..4 {
            app.flow = f;
            for o in 0..6 {
                app.options = o;
                let _ = app.view(main);
            }
        }
        // Exercise Git Manager sub-tabs
        app.page = Page::Git;
        for gt in 0..4 {
            app.git_mgr.active_tab = gt;
            let _ = app.view(main);
        }
        // Exercise API Tool sidebar & request tabs & auth types
        app.page = Page::Http;
        for st in 0..4 {
            app.api.sidebar_tab = st;
            for rt in 0..4 {
                app.tab = rt;
                for at in 0..4 {
                    app.api.auth_type = at;
                    let _ = app.view(main);
                }
            }
        }
        // Exercise Settings sub-tabs
        app.page = Page::Account;
        for s in 0..5 {
            app.settings = s;
            let _ = app.view(main);
        }
        // Exercise Milestone 2: Safe Vault tabs (locked personal, E2E share with created link, Team QA Vault locked & unlocked)
        app.page = Page::Safe;
        app.sec.shares.push(amc_core::security::ShareSummary {
            id: "HGW-FZJe6hd71He22BrlUA".into(),
            item_id: "item-1".into(),
            status: "active".into(),
            password_protected: true,
            max_views: Some(1),
            views: 0,
            failed_attempts: 0,
            created_at: "2026-12-26T00:00:00Z".into(),
            expires_at: "2026-12-27T00:00:00Z".into(),
            last_viewed_at: None,
            url: "https://amc-api.test/s/HGW-FZJe6hd71He22BrlUA".into(),
        });
        app.sec.last_created_share = Some(net::CreatedShare {
            share: app.sec.shares[0].clone(),
            full_link: "https://amc-api.test/s/HGW-FZJe6hd71He22BrlUA#secret".into(),
            password: "Open-Sesame-42".into(),
        });
        app.sec.qa_snapshot.accounts.insert(
            "acc-1".into(),
            amc_core::security::QaAccountDoc {
                app: "VNeCheck".into(),
                environment: "Staging".into(),
                role: "Admin".into(),
                access: "readWrite".into(),
                updated_at: "2026-12-26T00:00:00Z".into(),
                updated_by: "dev@amc.test".into(),
                secret: "qav1:a:b:c".into(),
            },
        );
        for st in 0..3 {
            app.sec.safe_tab = st;
            let _ = app.view(main);
        }
        app.sec.qa_key = Some(zeroize::Zeroizing::new([7u8; 32]));
        app.sec.safe_tab = 2;
        let _ = app.view(main);

        // Exercise Milestone 3: Disk Cleaner + ADB Mobile Cleaner, Mail Cleaner, AAB Report, FlowFin, Pro Billing + Admin & Analytics
        app.page = Page::Disk;
        app.m3.disk_items.push(amc_core::tools_core::DiskCleanItem {
            id: "d-1".into(),
            name: "Gradle Caches".into(),
            category: "Android".into(),
            path: r"C:\Users\dev\.gradle\caches".into(),
            bytes: 1_500_000_000,
            contents_only: false,
            safe_default: true,
            selected: true,
        });
        app.m3.disk_confirm_clean = true;
        app.m3.cleaner_tab = 0;
        let _ = app.view(main);
        app.m3.cleaner_tab = 1;
        app.m3.adb_devices.push(amc_core::tools_core::AdbDevice {
            serial: "R58N12345".into(),
            state: "device".into(),
            model: "Galaxy S24".into(),
            product: "e1q".into(),
            connection: "usb".into(),
        });
        app.m3.adb_selected_serial = "R58N12345".into();
        app.m3
            .adb_snapshot
            .apps
            .push(amc_core::tools_core::AndroidAppEntry {
                package_name: "vn.tommyhuyn.demo".into(),
                apk_path: "/data/app/base.apk".into(),
                total_bytes: 85_000_000,
                cache_bytes: 12_000_000,
            });
        app.m3
            .adb_snapshot
            .large_files
            .push(amc_core::tools_core::AndroidFileEntry {
                path: "/storage/emulated/0/Download/video.mp4".into(),
                bytes: 120_000_000,
                selected: true,
            });
        for t in 0..2 {
            app.m3.adb_tab = t;
            let _ = app.view(main);
        }

        app.page = Page::Mail;
        app.m3.mail_info = Some(mail_cleaner::MailSessionInfo {
            host: "imap.gmail.com".into(),
            port: 993,
            folder: "INBOX".into(),
            folders: vec!["INBOX".into(), "[Gmail]/Trash".into()],
            trash_folder: Some("[Gmail]/Trash".into()),
            has_uidplus: true,
            has_move: true,
            is_gmail: true,
            total_in_folder: 250,
            flagged_deleted_count: 3,
            items: vec![amc_core::tools_core::MailHeaderItem {
                uid: 42,
                subject: "[Alert] Monthly build digest".into(),
                sender: "ci@example.com".into(),
                date: "Sat, 26 Dec 2026".into(),
                size_bytes: 2_400_000,
                selected: true,
            }],
        });
        for gm in 0..2 {
            app.m3.mail_group_mode = gm;
            let _ = app.view(main);
        }

        app.page = Page::Bundle;
        app.m3.bundle_report = Some(amc_core::tools_core::BundleReport {
            file_path: "build/app-release.aab".into(),
            file_size: 42_000_000,
            sha256: "abcdef0123456789".into(),
            is_aab: true,
            entry_count: 420,
            modules: vec!["base".into()],
            abis: std::collections::BTreeMap::from([("arm64-v8a".into(), 6)]),
            abi_bytes: std::collections::BTreeMap::from([("arm64-v8a".into(), 18_000_000)]),
            signer: Some(amc_core::tools_core::BundleSignerInfo {
                subject_line: "CN=AMC Release, O=AMC".into(),
                common_name: "AMC Release".into(),
                sha256: "AA:BB:CC:DD".into(),
                sha1: "11:22:33".into(),
                is_android_debug: false,
                not_before: Some("2025-01-01 00:00Z".into()),
                not_after: Some("2050-01-01 00:00Z".into()),
            }),
            checks: vec![amc_core::tools_core::BundleCheckItem {
                id: "B01".into(),
                status: amc_core::tools_core::CheckStatus::Pass,
                title: "Cấu trúc gói AAB hợp lệ".into(),
                detail: "1 module (base)".into(),
            }],
            env_preview: vec![".env · API_URL = http••••om".into()],
            native_libs_sample: vec!["base/lib/arm64-v8a/libapp.so · 12 MB · align 16KB".into()],
        });
        app.m3.bundle_confirm_install = true;
        let _ = app.view(main);

        app.page = Page::Finance;
        app.flow_session = Some(net::FlowSession {
            env: 0,
            access: zeroize::Zeroizing::new("acc".into()),
            refresh: zeroize::Zeroizing::new("ref".into()),
        });
        app.m3
            .flow_bootstrap
            .wallets
            .push(amc_core::tools_core::FlowWallet {
                id: "w-1".into(),
                name: "MB Bank".into(),
                wallet_type: "bank".into(),
                currency: "VND".into(),
                initial_balance_minor: 5_000_000,
                include_in_total: true,
                archived: false,
                version: 1,
            });
        app.m3
            .flow_txs
            .items
            .push(amc_core::tools_core::FlowTransaction {
                id: "tx-1".into(),
                tx_type: "expense".into(),
                amount_minor: 65_000,
                currency: "VND".into(),
                wallet_id: "w-1".into(),
                to_wallet_id: None,
                category_id: None,
                local_date: "2026-12-26".into(),
                note: "Cà phê sáng".into(),
                version: 1,
            });
        for ft in 0..3 {
            app.m3.flow_tab = ft;
            let _ = app.view(main);
        }

        app.page = Page::Account;
        app.m3.billing = amc_core::tools_core::BillingStatus {
            entitlement: amc_core::tools_core::BillingEntitlement {
                tier: "founder_lifetime".into(),
                source: "founder".into(),
                note: "Founder".into(),
                granted_at: "2026-01-01T00:00:00Z".into(),
                expires_at: None,
            },
            payment_config: amc_core::tools_core::VietQrPaymentConfig {
                bank_bin: "970422".into(),
                bank_short_name: "MB".into(),
                account_number: "0123456789".into(),
                account_name: "AMC OWNER".into(),
                support_contact: "@amc".into(),
            },
            is_admin: true,
            transfer_code: "AMCPRO DEV 1A2B".into(),
        };
        app.settings = 1;
        let _ = app.view(main);
        app.m3.analytics_report = Some(amc_core::tools_core::AnalyticsFeaturesReport {
            days: 30,
            timezone: "UTC".into(),
            generated_at: "2026-12-26T00:00:00Z".into(),
            active_users: 14,
            features: vec![amc_core::tools_core::AnalyticsFeatureRow {
                id: "bundle.check".into(),
                name: "Kiểm tra AAB".into(),
                tracked: true,
                applicable: true,
                eligible_users: 12,
                users: 9,
                opens: 45,
                uses: 32,
                completed: 30,
                failed: 2,
                cancelled: 0,
                returning_users: 6,
            }],
            last_received_at: Some("2026-12-26T07:00:00Z".into()),
        });
        app.settings = 4;
        let _ = app.view(main);

        // Exercise Milestone 4: All 9 themes × VI/EN + App Guard locked/unlocked + Telegram/Notifications/Remote
        app.m4.os_probe = os_bridge::AppGuardOsProbe {
            service_installed: true,
            service_running: true,
            service_detail: "AmcAppGuard SYSTEM service: ĐANG CHẠY".into(),
            remote_unlock_installed: true,
            remote_unlock_detail: "Remote Unlock ready".into(),
        };
        app.m4.guard_cfg.credential = Some(os_bridge::hash_guard_password("1234").unwrap());
        app.m4.guard_cfg.enabled = true;
        app.m4.guard_cfg.apps.push(os_bridge::GuardedAppRule {
            id: "g-1".into(),
            name: "Telegram".into(),
            exe_name: "telegram.exe".into(),
            path: r"C:\Apps\telegram.exe".into(),
            enabled: true,
        });
        app.m4.relay_pairing = Some(net::RelayPairing {
            pairing_id: "p-1".into(),
            pairing_code: "123456".into(),
            pairing_url: "https://amc-relay.test/?pairing=p-1&code=123456".into(),
            expires_at: "2026-12-26T12:00:00Z".into(),
        });
        app.m4.relay_devices.push(net::RelayDevice {
            id: "dev-1".into(),
            display_name: "Pixel 9".into(),
            platform: "Android".into(),
            linked_at: "2026-12-26T00:00:00Z".into(),
            scopes: vec!["run".into(), "power".into()],
        });
        app.m4.relay_commands.push(net::RelayCommand {
            id: "cmd-1".into(),
            command_type: "power".into(),
            status: "queued".into(),
            action: "lock".into(),
            lane: "control".into(),
        });

        let popup_id = window::Id::unique();
        app.popup = Some(popup_id);
        app.shown = true;
        app.quotes.insert(
            Product::Ron95,
            (Instant::now(), bench::fixture(Product::Ron95)),
        );

        for lang in [l10n::Lang::Vi, l10n::Lang::En] {
            app.m4.lang = lang;
            for tid in 0..theme::THEME_COUNT {
                app.m4.theme_id = tid;
                let _ = theme::iced_theme(tid, app.glass);
                // Render Floating Gold & Fuel Widget in every theme
                app.product = Product::Bullion;
                let _ = app.view(popup_id);
                app.product = Product::Ron95;
                let _ = app.view(popup_id);
                app.page = Page::Prices;
                let _ = app.view(main);
                app.page = Page::Account;
                app.settings = 0;
                let _ = app.view(main);
                app.settings = 3;
                let _ = app.view(main);
                app.page = Page::Tools;
                let _ = app.view(main);
                app.page = Page::Guard;
                app.m4.guard_unlocked = false;
                let _ = app.view(main);
                app.m4.guard_unlocked = true;
                let _ = app.view(main);
                app.page = Page::Projects;
                for o in 3..6 {
                    app.options = o;
                    let _ = app.view(main);
                }
            }
        }

        // Exercise Chặng E: Guided Release Workflow Modal (Target picker + 8-step), Doctor & Resources
        app.rw.dialog_open = true;
        app.rw.target_picker = true;
        let _ = app.view(main);
        app.rw.target_picker = false;
        app.rw.selected_target = "android";
        app.rw.preflight = Some(release_workflow::PreflightReport {
            branch: "main".into(),
            track: "production".into(),
            local_raw: "2.1.0+21".into(),
            store_code: Some(20),
            next_name: "2.1.0".into(),
            next_code: 22,
            dirty_files: 1,
            supports_split: true,
            has_play_json: true,
            notes: vec!["✓ Preflight ok".into()],
        });
        let _ = app.view(main);
        app.rw.selected_target = "ios";
        let _ = app.view(main);
        app.rw.dialog_open = false;
        app.rw.cred_dialog = release_workflow::StoreCredDialog::Android;
        let _ = app.view(main);
        app.rw.cred_dialog = release_workflow::StoreCredDialog::Ios;
        let _ = app.view(main);
        app.rw.cred_dialog = release_workflow::StoreCredDialog::None;
        app.rw.doctor = Some(release_workflow::DoctorSnapshot {
            checked_at: "2026-12-27".into(),
            checks: vec![release_workflow::DoctorCheck {
                name: "Flutter SDK",
                program: "flutter",
                installed: true,
                version: "Flutter 3.29".into(),
                hint: "",
            }],
        });
        app.rw.resources.push(release_workflow::ProjectResource {
            id: "r-1".into(),
            project_path: "AMC/demo_app".into(),
            kind: "Figma".into(),
            title: "Design System".into(),
            value: "https://figma.com/file/demo".into(),
            notes: "v2".into(),
            updated_at: "2026-12-27".into(),
        });

        // Exercise Command Palette, Account Popover & Toast overlays
        app.demo = true;
        app.page = Page::Projects;
        app.m4.theme_id = 4;
        app.palette_open = true;
        app.fields.insert(Field::PaletteQuery, "clay".into());
        assert!(!app.palette_entries().is_empty());
        let _ = app.view(main);
        app.palette_open = false;
        app.account_menu_open = true;
        app.push_toast("Đã sao chép thử!", false);
        let _ = app.view(main);
        app.account_menu_open = false;
        app.toast = None;

        // Exercise Chặng F: Pro Basic minimal workspace (Light 7 & Dark 8), slide-over drawer, menus, slim console, Quit Guard modal & veto logic
        for pb_tid in [7usize, 8usize] {
            app.m4.theme_id = pb_tid;
            app.page = Page::Projects;
            app.pb_options_drawer = true;
            app.pb_project_menu = true;
            app.pb_overflow_menu = true;
            app.pb_console_open = true;
            for flow_tab in 1..=3 {
                app.flow = flow_tab;
                let _ = app.view(main);
            }
            app.page = Page::Tools;
            let _ = app.view(main);
        }
        app.pb_options_drawer = false;
        app.pb_project_menu = false;
        app.pb_overflow_menu = false;
        app.pb_console_open = false;

        // Exercise Quit Guard modal & App Guard quit-veto + close-to-tray conditions
        app.demo = false;
        app.auth_offline = true;
        app.m4.guard_cfg.enabled = true;
        app.m4.guard_unlocked = false;
        assert!(app.needs_guard_quit_veto());
        app.m4.guard_unlocked = true;
        assert!(!app.needs_guard_quit_veto());
        // Without an OS tray handle in headless tests, should_minimize_to_tray stays false
        assert!(!app.should_minimize_to_tray());
        app.quit_guard_open = true;
        app.quit_guard_error = "Sai mật khẩu App Guard.".into();
        let _ = app.view(main);
        app.quit_guard_open = false;
        app.quit_guard_error.clear();

        // Exercise Auth Gate views: Loading, Login (Sign In & Register), Team Setup
        app.demo = false;
        app.auth_offline = false;
        app.m4.theme_id = 4; // Clay Dark
        app.auth_ready = false;
        let _ = app.view(main);

        app.auth_ready = true;
        app.token.clear();
        app.auth_error = "Sai mật khẩu".into();
        app.auth_register = false;
        let _ = app.view(main);
        app.auth_register = true;
        app.auth_join_invite = false;
        let _ = app.view(main);
        app.auth_join_invite = true;
        let _ = app.view(main);

        // Team Setup Gate when signed in without team
        app.token = "tok".into();
        app.auth.team_id = None;
        app.auth_join_invite = false;
        let _ = app.view(main);
        app.auth_join_invite = true;
        let _ = app.view(main);
    }
}
