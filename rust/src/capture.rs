//! Render real widgets against offline data for comparison with Flutter captures.
use super::*;
const SCREENS: [&str; 16] = [
    "projects", "tools", "gold", "popup", "git", "api", "monitor", "aab", "ledger", "plan", "disk",
    "mail", "safe", "guard", "flowfin", "settings",
];
pub fn later(path: PathBuf, step: usize) -> Job {
    Job::perform(tokio::time::sleep(Duration::from_millis(650)), move |_| {
        Msg::Capture(path.clone(), step)
    })
}
impl App {
    pub fn capture(&self, path: PathBuf, step: usize) -> Job {
        let id = if step == 3 {
            self.popup.unwrap()
        } else {
            self.main
        };
        window::screenshot(id).map(move |img| Msg::SaveImage(path.clone(), step, img))
    }
    pub fn save_image(&mut self, path: PathBuf, step: usize, shot: window::Screenshot) -> Job {
        std::fs::create_dir_all(&path).expect("Cannot create capture directory");
        let file = std::fs::File::create_new(path.join(format!("{}.png", SCREENS[step])))
            .expect("Use an empty capture directory");
        let mut encoder = png::Encoder::new(
            std::io::BufWriter::new(file),
            shot.size.width,
            shot.size.height,
        );
        encoder.set_color(png::ColorType::Rgba);
        encoder.set_depth(png::BitDepth::Eight);
        encoder
            .write_header()
            .unwrap()
            .write_image_data(&shot.rgba)
            .unwrap();
        let next = match step {
            0 => Msg::Go(Page::Tools),
            1 => Msg::Go(Page::Prices),
            2 => Msg::Popup,
            3 => {
                let hide = self.toggle();
                return Job::batch([hide, self.update(Msg::Go(Page::Git)), later(path, 4)]);
            }
            4 => Msg::Go(Page::Http),
            5 => Msg::Go(Page::Monitor),
            6 => Msg::Go(Page::Bundle),
            7 => Msg::Go(Page::Ledger),
            8 => Msg::Go(Page::Plan),
            9 => Msg::Go(Page::Disk),
            10 => Msg::Go(Page::Mail),
            11 => Msg::Go(Page::Safe),
            12 => Msg::Go(Page::Guard),
            13 => Msg::Go(Page::Finance),
            14 => Msg::Go(Page::Account),
            _ => return iced::exit(),
        };
        Job::batch([self.update(next), later(path, step + 1)])
    }
}
