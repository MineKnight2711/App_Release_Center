//! Render real widgets against offline data for comparison with Flutter captures.
use super::*;
const SCREENS: [&str; 4] = ["projects", "tools", "gold", "popup"];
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
            _ => return iced::exit(),
        };
        Job::batch([self.update(next), later(path, step + 1)])
    }
}
