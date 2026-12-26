//! Deterministic offline replay. No credentials, profile writes or remote calls.
use crate::{App, Duration, Instant, Job, Msg, Page, Product, Report, window};
use amc_core::market::Price;
use std::{collections::VecDeque, path::PathBuf};

pub fn fixture(p: Product) -> Report {
    let today = time::OffsetDateTime::now_utc();
    let buy = match p {
        Product::Bullion => 132000000,
        Product::Ring => 131800000,
        _ => 18730,
    };
    let price = |i: i64| {
        let primary = if p.is_gold() {
            buy - i * 50000
        } else {
            buy + (i % 14) * 40 - 200
        };
        Price {
            primary,
            secondary: Some(primary + if p.is_gold() { 4000000 } else { 360 }),
        }
    };
    let daily = (0..365)
        .rev()
        .map(|i| {
            (
                (today - time::Duration::days(i)).date().to_string(),
                price(i),
            )
        })
        .collect();
    let intraday = ["09:00", "09:05", "09:30"]
        .into_iter()
        .map(|t| (t.into(), price(0)))
        .collect();
    Report {
        latest: price(0),
        checked_at: today.unix_timestamp(),
        daily,
        intraday,
    }
}

pub fn drives() -> Vec<crate::tools::Drive> {
    let drives = if cfg!(windows) {
        [
            ("C:\\", 912.4, 176.2),
            ("E:\\", 107.4, 9.1),
            ("F:\\", 1024., 301.4),
        ]
    } else {
        [
            ("/", 460., 125.),
            ("/Volumes/Data", 320., 121.),
            ("/Volumes/Backup", 1024., 241.),
        ]
    };
    drives
        .into_iter()
        .map(|(root, total, free)| crate::tools::Drive {
            root: root.into(),
            total: (total * 1073741824.) as u64,
            free: (free * 1073741824.) as u64,
        })
        .collect()
}

// Keep one subscription alive for the entire benchmark. Re-subscribing on
// every click can miss the first redraw. Disarm before handing it to Iced so
// the measurement message itself cannot cause a redraw loop.
static ARMED: std::sync::Mutex<Option<(window::Id, Instant)>> = std::sync::Mutex::new(None);
pub fn observe(event: iced::Event, _: iced::event::Status, id: window::Id) -> Option<Msg> {
    if let iced::Event::Window(window::Event::RedrawRequested(t)) = event {
        let mut armed = ARMED.lock().unwrap();
        if armed.is_some_and(|(target, start)| id == target && t >= start) {
            *armed = None;
            return Some(Msg::Frame(id, t));
        }
    }
    None
}
pub struct Bench {
    path: PathBuf,
    settled: bool,
    prepared: bool,
    todo: VecDeque<(&'static str, Msg)>,
    waiting: Option<(&'static str, window::Id, Instant)>,
    log: Vec<serde_json::Value>,
}
impl Bench {
    pub fn new(path: PathBuf) -> Self {
        let mut todo = VecDeque::new();
        for i in 0..=20 {
            todo.push_back((
                if i == 0 {
                    "tools.first"
                } else {
                    "tools.repeat"
                },
                Msg::Go(Page::Tools),
            ));
            todo.push_back((
                if i == 0 { "gold.first" } else { "gold.repeat" },
                Msg::Go(Page::Prices),
            ));
            todo.push_back(("period", Msg::Period(if i % 2 == 0 { 7 } else { 30 })));
            if i < 20 {
                todo.push_back(("projects", Msg::Go(Page::Projects)));
            }
        }
        for i in 0..=20 {
            todo.push_back((
                if i == 0 {
                    "popup.first"
                } else {
                    "popup.repeat"
                },
                Msg::Popup,
            ));
            if i > 0 {
                todo.push_back(("popup.toTools", Msg::Go(Page::Tools)));
                todo.push_back(("popup.expand", Msg::Expand));
            }
            todo.push_back(("popup.hide", Msg::Popup));
        }
        Self {
            path,
            settled: std::env::args_os().any(|s| s == "--settled"),
            prepared: false,
            todo,
            waiting: None,
            log: Vec::new(),
        }
    }
    pub fn finish(&self, ok: bool) -> Job {
        let data = serde_json::json!({"platform":std::env::consts::OS,"complete":ok,"settled":self.settled,"widgetPrepared":self.prepared,"samples":self.log});
        use std::io::Write;
        if let Err(e) = std::fs::File::create_new(&self.path)
            .and_then(|mut file| file.write_all(&serde_json::to_vec_pretty(&data).unwrap()))
        {
            eprintln!("{} · {e}", self.path.display());
            std::process::exit(1)
        }
        if !ok {
            std::process::exit(2)
        }
        iced::exit()
    }
}

pub fn next(ms: u64) -> Job {
    Job::perform(tokio::time::sleep(Duration::from_millis(ms)), |_| Msg::Tick)
}

impl App {
    pub fn advance(&mut self) -> Job {
        let Some(b) = self.bench.as_mut() else {
            return Job::none();
        };
        let Some((name, msg)) = b.todo.pop_front() else {
            return b.finish(true);
        };
        if name == "popup.first" {
            b.prepared = self.popup.is_some();
        }
        let start = Instant::now();
        let task = self.update(msg);
        let id = if matches!(name, "popup.first" | "popup.repeat") {
            self.popup.unwrap()
        } else {
            self.main
        };
        *ARMED.lock().unwrap() = Some((id, start));
        self.bench.as_mut().unwrap().waiting = Some((name, id, start));
        Job::batch([
            task,
            Job::perform(tokio::time::sleep(Duration::from_secs(6)), |_| Msg::Timeout),
        ])
    }
    pub fn frame(&mut self, id: window::Id, t: Instant) -> Job {
        let Some(b) = self.bench.as_mut() else {
            return Job::none();
        };
        if let Some((name, expected, start)) = b.waiting
            && expected == id
            && t >= start
        {
            b.waiting = None;
            b.log.push(serde_json::json!({"name":name,"redrawUs":t.duration_since(start).as_micros(),"handledUs":start.elapsed().as_micros()}));
            let pause = b.settled && b.todo.front().is_some_and(|(n, _)| *n == "popup.first");
            return next(if pause { 2100 } else { 295 });
        }
        Job::none()
    }
    pub fn timeout(&mut self) -> Job {
        if let Some(b) = &self.bench
            && let Some((_, _, start)) = b.waiting
            && start.elapsed() >= Duration::from_secs(6)
        {
            return b.finish(false);
        }
        Job::none()
    }
}
