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

pub struct Bench {
    path: PathBuf,
    todo: VecDeque<(&'static str, Msg)>,
    waiting: Option<(&'static str, window::Id, Instant)>,
    log: Vec<serde_json::Value>,
}
impl Bench {
    pub fn waiting(&self) -> bool {
        self.waiting.is_some()
    }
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
            todo,
            waiting: None,
            log: Vec::new(),
        }
    }
    pub fn finish(&self, ok: bool) -> Job {
        let data =
            serde_json::json!({"platform":std::env::consts::OS,"complete":ok,"samples":self.log});
        if let Err(e) = std::fs::write(&self.path, serde_json::to_vec_pretty(&data).unwrap()) {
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
        let start = Instant::now();
        let task = self.update(msg);
        let id = if matches!(name, "popup.first" | "popup.repeat") {
            self.popup.unwrap()
        } else {
            self.main
        };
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
            return next(295);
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
