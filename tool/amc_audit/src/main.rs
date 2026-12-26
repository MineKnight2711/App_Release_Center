//! Local comparison only. No server or external resources.
use base64::{Engine as _, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    env,
    error::Error,
    fs,
    io::{BufReader, Write},
    path::Path,
};
type Result<T> = std::result::Result<T, Box<dyn Error>>;

const SCREENS: [(&str, &str); 16] = [
    ("projects", "Dự án"),
    ("tools", "Trung tâm công cụ"),
    ("gold", "Giá vàng & xăng"),
    ("popup", "Widget nổi"),
    ("git", "Git Manager"),
    ("api", "API Tool"),
    ("monitor", "API Monitor"),
    ("aab", "Kiểm tra AAB"),
    ("ledger", "Sổ lỗi Release"),
    ("plan", "Plan Studio"),
    ("disk", "Dọn ổ cứng"),
    ("mail", "Dọn hộp thư"),
    ("safe", "Két sắt"),
    ("guard", "Khoá ứng dụng"),
    ("flowfin", "FlowFin"),
    ("settings", "Cài đặt"),
];

fn main() -> Result<()> {
    let args = env::args_os().skip(1).collect::<Vec<_>>();
    match args.as_slice() {
        [report] => summarize(&serde_json::from_slice(&fs::read(report)?)?),
        [flutter, rust, out] => compare(Path::new(flutter), Path::new(rust), Path::new(out)),
        _ => Err("Expected <times.json> or <flutter-dir> <rust-dir> <new-local.html>".into()),
    }
}

fn summarize(data: &Value) -> Result<()> {
    let samples = data["samples"].as_array().ok_or("Missing samples")?;
    if data["complete"] != true || samples.len() != 165 {
        return Err("Incomplete benchmark. Expected 165 actions".into());
    }
    let mut times = BTreeMap::<&str, Vec<u64>>::new();
    for sample in samples {
        let name = sample["name"].as_str().ok_or("Missing action")?;
        let value = sample["handledUs"].as_u64().ok_or("Missing handledUs")?;
        times.entry(name).or_default().push(value);
    }
    let expected = [
        ("tools.first", 1),
        ("gold.first", 1),
        ("period", 21),
        ("projects", 20),
        ("tools.repeat", 20),
        ("gold.repeat", 20),
        ("popup.first", 1),
        ("popup.hide", 21),
        ("popup.repeat", 20),
        ("popup.toTools", 20),
        ("popup.expand", 20),
    ];
    if expected
        .iter()
        .any(|(k, n)| times.get(k).map(Vec::len) != Some(*n))
    {
        return Err("Unexpected counts per action".into());
    }
    println!(
        "{} · widgetPrepared={} · handledUs / 1000",
        data["platform"], data["widgetPrepared"]
    );
    println!("| Action | n | p50 ms | p95 ms | max ms |\n|---|---:|---:|---:|---:|");
    for (name, mut row) in times {
        row.sort_unstable();
        let n = row.len();
        let p = |pct: usize| row[(n * pct).div_ceil(100) - 1] as f64 / 1000.;
        println!(
            "| {name} | {n} | {:.2} | {:.2} | {:.2} |",
            p(50),
            p(95),
            p(100)
        );
    }
    Ok(())
}

struct Shot {
    pixels: Vec<u8>,
    w: usize,
    h: usize,
    channels: usize,
    url: String,
}

impl Shot {
    fn load(file: &Path) -> Result<Self> {
        let bytes = fs::read(file)?;
        let mut decoder = png::Decoder::new(BufReader::new(std::io::Cursor::new(&bytes)));
        decoder.set_transformations(png::Transformations::normalize_to_color8());
        let mut reader = decoder.read_info()?;
        let mut pixels = vec![0; reader.output_buffer_size().ok_or("Oversize PNG")?];
        let info = reader.next_frame(&mut pixels)?;
        let channels = match info.color_type {
            png::ColorType::Rgb => 3,
            png::ColorType::Rgba => 4,
            _ => return Err("Expected RGB/RGBA screenshot".into()),
        };
        if info.width == 0 || info.height == 0 {
            return Err("Empty image".into());
        }
        Ok(Self {
            pixels,
            w: info.width as usize,
            h: info.height as usize,
            channels,
            url: format!("data:image/png;base64,{}", STANDARD.encode(&bytes)),
        })
    }
    fn rgb(&self, x: usize, y: usize) -> &[u8] {
        let start = (y * self.w + x) * self.channels;
        &self.pixels[start..start + 3]
    }
    fn diff(&self, other: &Self) -> (f64, f64) {
        let (w, h) = (self.w.min(other.w), self.h.min(other.h));
        let (mut changed, mut large) = (0usize, 0usize);
        for y in 0..h {
            for x in 0..w {
                let a = self.rgb(x, y);
                let b = other.rgb(x, y);
                if a != b {
                    changed += 1;
                    if a.iter().zip(b).any(|(i, j)| i.abs_diff(*j) > 12) {
                        large += 1
                    }
                }
            }
        }
        let unit = 100. / (w * h) as f64;
        (changed as f64 * unit, large as f64 * unit)
    }
}

fn compare(flutter: &Path, rust: &Path, out: &Path) -> Result<()> {
    let mut pages = vec![];
    println!("| Màn hình | Flutter | Rust | Khác RGB | Lệch trên 12 |\n|---|---|---|---:|---:|");
    for (key, name) in SCREENS {
        let load = |dir: &Path| {
            Shot::load(&dir.join(format!("{key}.png")))
                .map_err(|e| format!("{} · {key}.png · {e}", dir.display()))
        };
        let a = load(flutter)?;
        let b = load(rust)?;
        let (changed, large) = a.diff(&b);
        let left = format!("{}×{}", a.w, a.h);
        let right = format!("{}×{}", b.w, b.h);
        println!("| {name} | {left} | {right} | {changed:.2}% | {large:.2}% |");
        let detail = format!(
            "Flutter {left} · Rust {right}   /   Khác RGB {changed:.2}%   /   Lệch trên 12 mức {large:.2}%"
        );
        pages.push(json!([name, a.url, b.url, detail]));
    }
    let html = include_str!("compare.html").replace("PAIRS_DATA", &serde_json::to_string(&pages)?);
    fs::File::create_new(out)?.write_all(html.as_bytes())?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn thresholds_ignore_alpha_keep_original_coordinates() {
        let a = Shot {
            pixels: vec![0, 0, 0, 255, 12, 3, 2, 117, 0, 0, 0, 0],
            w: 3,
            h: 1,
            channels: 4,
            url: String::new(),
        };
        let b = Shot {
            pixels: vec![0, 13, 0, 0, 3, 2],
            w: 2,
            h: 1,
            channels: 3,
            url: String::new(),
        };
        assert_eq!(a.diff(&b), (100., 50.));
        assert_eq!(a.diff(&a), (0., 0.));
    }
    #[test]
    fn reject_incomplete_runs() {
        assert!(summarize(&json!({"complete":true,"samples":[]})).is_err());
        assert!(summarize(&json!({"complete":false,"samples":vec![1;165]})).is_err());
    }
}
