//! Real floating Command Palette modal (`Ctrl+K` / `Ctrl+P`) matching Flutter's
//! `lib/app/views/home_widgets/command_palette.dart`:
//! - Vietnamese diacritic-free subsequence fuzzy scoring
//! - Searches across Recent Projects, Release Actions, Fastlane Lanes, `auto/` Scripts,
//!   all 12 Tools, all 9 Themes, VI/EN Language, Settings tabs, and Shell toggles
//! - Full keyboard navigation (`↑`, `↓`, `Enter`, `Esc`) + MRU priority

use super::*;
use crate::{l10n::Lang, milestone1::M1, milestone4::M4, theme};
use amc_core::security::fold_vietnamese_text;
use iced::widget::{column, mouse_area};

pub(crate) struct PaletteEntry {
    pub id: String,
    pub group: &'static str,
    pub title: String,
    pub subtitle: String,
    pub glyph: char,
    pub accent: Color,
    pub msg: Msg,
}

/// Diacritic-insensitive fuzzy subsequence scorer matching Flutter `_scorePaletteMatch`.
/// Returns `Some(score)` where higher is better, or `None` if query doesn't match.
pub(crate) fn fuzzy_score(query: &str, haystack: &str) -> Option<i32> {
    let q = fold_vietnamese_text(query);
    let q = q.trim();
    if q.is_empty() {
        return Some(0);
    }
    let h = fold_vietnamese_text(haystack);
    if h == q {
        return Some(2000);
    }
    if h.starts_with(q) {
        return Some(1500 - (h.len() as i32).min(300));
    }
    if let Some(pos) = h.find(q) {
        let word_start = pos == 0
            || h.as_bytes()
                .get(pos - 1)
                .is_some_and(|b| !b.is_ascii_alphanumeric());
        return Some((if word_start { 1100 } else { 850 }) - (pos as i32 * 2));
    }

    // Subsequence match rewarding consecutive characters & word boundaries
    let q_chars: Vec<char> = q.chars().filter(|c| !c.is_whitespace()).collect();
    if q_chars.is_empty() {
        return Some(0);
    }
    let h_chars: Vec<char> = h.chars().collect();
    let mut qi = 0usize;
    let mut score = 200i32;
    let mut streak = 0i32;
    let mut prev_match: Option<usize> = None;

    for (hi, &ch) in h_chars.iter().enumerate() {
        if qi < q_chars.len() && ch == q_chars[qi] {
            let word_start = hi == 0 || !h_chars[hi - 1].is_ascii_alphanumeric();
            if word_start {
                score += 45;
            }
            if prev_match == Some(hi.saturating_sub(1)) {
                streak += 1;
                score += 25 * streak;
            } else {
                streak = 0;
                score += 10;
            }
            prev_match = Some(hi);
            qi += 1;
        }
    }
    if qi == q_chars.len() {
        Some(score - (h_chars.len() as i32).min(120))
    } else {
        None
    }
}

impl App {
    pub(crate) fn palette_entries(&self) -> Vec<PaletteEntry> {
        let p = pal();
        let query = self.value(Field::PaletteQuery).trim();
        let mut raw = Vec::<PaletteEntry>::with_capacity(64);

        // 1. Recent Projects
        for path in self.board.recents.iter().take(8) {
            let name = path
                .file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .into_owned();
            raw.push(PaletteEntry {
                id: format!("proj:{}", path.display()),
                group: tr("Dự án gần đây", "Recent Projects"),
                title: name,
                subtitle: path.display().to_string(),
                glyph: ic::FOLDER,
                accent: p.blue,
                msg: Msg::Open(path.clone()),
            });
        }

        // 2. Release & Core Actions
        raw.push(PaletteEntry {
            id: "act:pick-project".into(),
            group: tr("Dự án & Release", "Projects & Release"),
            title: tr("Chọn thư mục dự án…", "Open project folder…").into(),
            subtitle: tr(
                "Mở dự án Flutter / Android / iOS",
                "Open Flutter / Android / iOS project",
            )
            .into(),
            glyph: ic::DRIVE_FOLDER_UPLOAD,
            accent: p.blue,
            msg: Msg::Pick,
        });
        raw.push(PaletteEntry {
            id: "act:run-release".into(),
            group: tr("Dự án & Release", "Projects & Release"),
            title: tr(
                "Chạy luồng Release (8 bước)",
                "Run Guided Release (8 steps)",
            )
            .into(),
            subtitle: tr(
                "Preflight → Bump version → Changelog → Build AAB → Upload CH Play",
                "Preflight → Bump version → Changelog → Build AAB → Upload CH Play",
            )
            .into(),
            glyph: ic::ROCKET_LAUNCH,
            accent: p.green,
            msg: Msg::Rw(crate::release_workflow::Rw::OpenDialog),
        });
        raw.push(PaletteEntry {
            id: "act:doctor".into(),
            group: tr("Dự án & Release", "Projects & Release"),
            title: tr("Chạy CI/CD Doctor", "Run CI/CD Doctor").into(),
            subtitle: tr(
                "Quét Flutter, Git, Java, Ruby, Fastlane, ADB",
                "Probe toolchain",
            )
            .into(),
            glyph: ic::SECURITY,
            accent: p.info,
            msg: Msg::Rw(crate::release_workflow::Rw::RunDoctor),
        });
        raw.push(PaletteEntry {
            id: "act:ai-notes".into(),
            group: tr("Dự án & Release", "Projects & Release"),
            title: tr("Tạo Release Note bằng AI", "Generate AI Release Notes").into(),
            subtitle: "Gemini 3.5 Flash / Workers AI".into(),
            glyph: ic::AUTO_AWESOME,
            accent: p.yellow,
            msg: Msg::M1(M1::GenerateAiNotes),
        });
        raw.push(PaletteEntry {
            id: "act:ledger".into(),
            group: tr("Dự án & Release", "Projects & Release"),
            title: tr(
                "Mở Sổ lỗi Release & Auto-Healer",
                "Open Release Error Ledger",
            )
            .into(),
            subtitle: tr(
                "Lịch sử lỗi build/upload & tự sửa",
                "Build/upload failures & playbooks",
            )
            .into(),
            glyph: ic::TROUBLESHOOT,
            accent: p.yellow,
            msg: Msg::Go(Ledger),
        });

        // 3. Active Project Fastlane Lanes & Scripts
        if let Some(proj) = &self.project {
            for cmd in &proj.commands {
                let is_fl = cmd.program == "fastlane";
                raw.push(PaletteEntry {
                    id: format!("cmd:{}", cmd.title()),
                    group: if is_fl {
                        "Fastlane"
                    } else {
                        tr("Script tự động", "Auto Scripts")
                    },
                    title: cmd.title(),
                    subtitle: if cmd.description.is_empty() {
                        cmd.directory.display().to_string()
                    } else {
                        cmd.description.clone()
                    },
                    glyph: if is_fl { ic::CODE } else { ic::TERMINAL },
                    accent: if is_fl { p.info } else { p.green },
                    msg: Msg::Run(cmd.clone()),
                });
            }
        }

        // 4. All 12 Tools + Home
        for page in [
            Projects, Tools, Git, Http, Monitor, Bundle, Disk, Mail, Safe, Guard, Plan, Finance,
            Prices, Hash,
        ] {
            let (glyph, _, desc, col) = page.info();
            raw.push(PaletteEntry {
                id: format!("page:{page:?}"),
                group: tr("Công cụ", "Tools"),
                title: page.label().into(),
                subtitle: desc.into(),
                glyph,
                accent: col,
                msg: Msg::Go(page),
            });
        }

        // 5. All 9 Themes
        let theme_names = match self.m4.lang {
            Lang::Vi => &theme::THEME_NAMES_VI,
            Lang::En => &theme::THEME_NAMES_EN,
        };
        for (tid, &name) in theme_names.iter().enumerate() {
            raw.push(PaletteEntry {
                id: format!("theme:{tid}"),
                group: tr("Giao diện (Theme)", "Themes"),
                title: format!("{}: {name}", tr("Đổi theme", "Switch theme")),
                subtitle: if self.m4.theme_id == tid {
                    tr("Đang sử dụng", "Active").into()
                } else {
                    tr("Áp dụng ngay không cần khởi động lại", "Apply immediately").into()
                },
                glyph: ic::AUTO_AWESOME,
                accent: p.info,
                msg: Msg::M4(M4::SetTheme(tid)),
            });
        }

        // 6. Language, Settings & Layout Toggles
        let next_lang = match self.m4.lang {
            Lang::Vi => Lang::En,
            Lang::En => Lang::Vi,
        };
        raw.push(PaletteEntry {
            id: "set:lang".into(),
            group: tr("Cài đặt", "Settings"),
            title: tr(
                "Chuyển ngôn ngữ sang English",
                "Switch language to Tiếng Việt",
            )
            .into(),
            subtitle: tr("Song ngữ VI / EN tức thì", "Instant VI / EN switching").into(),
            glyph: ic::PUBLIC,
            accent: p.blue,
            msg: Msg::M4(M4::SetLang(next_lang)),
        });
        for (idx, title_vi, title_en) in [
            (
                0,
                "Cài đặt · Giao diện & Kính",
                "Settings · Appearance & Glass",
            ),
            (
                1,
                "Cài đặt · Gói Pro & Thanh toán",
                "Settings · Pro Billing & VietQR",
            ),
            (
                2,
                "Cài đặt · Thanh bên & Ghim công cụ",
                "Settings · Sidebar & Pins",
            ),
            (
                3,
                "Cài đặt · Bảo mật & Tự khởi động",
                "Settings · Security & Autostart",
            ),
            (
                4,
                "Cài đặt · Thống kê tính năng",
                "Settings · Feature Analytics",
            ),
        ] {
            raw.push(PaletteEntry {
                id: format!("set:{idx}"),
                group: tr("Cài đặt", "Settings"),
                title: tr(title_vi, title_en).into(),
                subtitle: tr("Mở mục cài đặt", "Open settings section").into(),
                glyph: ic::SETTINGS,
                accent: p.muted,
                msg: Msg::Settings(idx),
            });
        }
        raw.push(PaletteEntry {
            id: "view:rail".into(),
            group: tr("Hiển thị", "View"),
            title: tr(
                "Thu gọn / Mở rộng thanh điều hướng",
                "Toggle Activity Rail width",
            )
            .into(),
            subtitle: "86px ↔ 216px".into(),
            glyph: ic::VERTICAL_SPLIT,
            accent: p.muted,
            msg: Msg::ExpandRail,
        });
        raw.push(PaletteEntry {
            id: "view:left".into(),
            group: tr("Hiển thị", "View"),
            title: tr("Ẩn / Hiện cột Dự án", "Toggle Projects sidebar").into(),
            subtitle: tr("Mở rộng không gian trung tâm", "Expand center workspace").into(),
            glyph: ic::VERTICAL_SPLIT,
            accent: p.muted,
            msg: Msg::ToggleLeft,
        });
        raw.push(PaletteEntry {
            id: "view:right".into(),
            group: tr("Hiển thị", "View"),
            title: tr("Ẩn / Hiện cột Tùy chọn", "Toggle Options sidebar").into(),
            subtitle: tr(
                "Release, Thiết lập, Telegram, Relay",
                "Release, Setup, Telegram, Relay",
            )
            .into(),
            glyph: ic::TUNE,
            accent: p.muted,
            msg: Msg::ToggleRight,
        });

        // Score, apply MRU boost, filter, and sort
        let mut scored: Vec<(i32, usize, PaletteEntry)> = raw
            .into_iter()
            .enumerate()
            .filter_map(|(idx, item)| {
                let hay = format!("{} {} {}", item.title, item.subtitle, item.group);
                let mut score = fuzzy_score(query, &hay)?;
                if let Some(pos) = self.palette_mru.iter().position(|id| id == &item.id) {
                    score += (120 - (pos as i32 * 10)).max(20);
                }
                Some((score, idx, item))
            })
            .collect();

        scored.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
        scored.into_iter().take(24).map(|(_, _, e)| e).collect()
    }

    pub(super) fn command_palette_overlay(&self) -> El<'_> {
        let p = pal();
        let entries = self.palette_entries();
        let selected = self.palette_index.min(entries.len().saturating_sub(1));

        let search_bar = surface(
            row![
                icon(ic::SEARCH, 18., p.blue),
                text_input(
                    tr(
                        "Gõ lệnh, dự án, công cụ, theme (hỗ trợ không dấu)…",
                        "Type a command, project, tool, or theme…"
                    ),
                    self.value(Field::PaletteQuery)
                )
                .id("cmd-palette-input")
                .on_input(|v| Msg::Type(Field::PaletteQuery, v))
                .on_submit(Msg::PaletteExecute(selected))
                .size(14)
                .padding([10, 6])
                .style(|_, _| text_input::Style {
                    background: Color::TRANSPARENT.into(),
                    border: Border::default(),
                    icon: pal().muted,
                    placeholder: pal().faint,
                    value: pal().fg,
                    selection: pal().blue.scale_alpha(0.35),
                })
                .width(Fill),
                surface(label("Esc", 10.5, p.muted, true), p.strong, p.line, 5.).padding([3, 7]),
            ]
            .spacing(8)
            .align_y(Alignment::Center),
            p.well(),
            p.blue.scale_alpha(0.55),
            10.,
        )
        .padding([2, 10])
        .width(Fill);

        let mut list = Column::new().spacing(4).width(Fill);
        if entries.is_empty() {
            list = list.push(
                container(label(
                    tr("Không tìm thấy lệnh phù hợp.", "No matching commands."),
                    13.,
                    p.muted,
                    false,
                ))
                .padding(24)
                .center_x(Fill),
            );
        } else {
            for (idx, item) in entries.iter().enumerate() {
                let is_sel = idx == selected;
                let row_inner = row![
                    surface(
                        container(icon(item.glyph, 16., item.accent)).center(30),
                        item.accent.scale_alpha(0.14),
                        item.accent.scale_alpha(0.38),
                        7.
                    ),
                    column![
                        label(&item.title, 13., p.fg, is_sel),
                        label(cut(&item.subtitle, 64), 11., p.muted, false),
                    ]
                    .spacing(1)
                    .width(Fill),
                    surface(
                        label(item.group, 10., if is_sel { p.blue } else { p.muted }, true),
                        if is_sel {
                            p.blue.scale_alpha(0.15)
                        } else {
                            p.well()
                        },
                        if is_sel {
                            p.blue.scale_alpha(0.5)
                        } else {
                            p.line
                        },
                        6.
                    )
                    .padding([2, 7]),
                ]
                .spacing(10)
                .align_y(Alignment::Center);

                list = list.push(
                    btn(
                        row_inner,
                        Some(Msg::PaletteExecute(idx)),
                        if is_sel {
                            p.blue.scale_alpha(if p.is_light { 0.14 } else { 0.20 })
                        } else {
                            NONE
                        },
                        if is_sel {
                            p.blue.scale_alpha(0.65)
                        } else {
                            NONE
                        },
                        9.,
                    )
                    .padding([7, 10])
                    .width(Fill),
                );
            }
        }

        let footer_hints = row![
            label(
                tr(
                    "↑↓ Di chuyển   ·   Enter Thực thi   ·   Esc Đóng",
                    "↑↓ Navigate   ·   Enter Run   ·   Esc Close"
                ),
                11.,
                p.faint,
                false
            ),
            spacer(),
            label(
                format!("{} {}", entries.len(), tr("kết quả", "results")),
                11.,
                p.muted,
                true
            )
        ]
        .align_y(Alignment::Center);

        let modal = container(card_3d(
            container(
                column![
                    search_bar,
                    scrolling(list).height(Length::Fixed(360.)),
                    divider(),
                    footer_hints
                ]
                .spacing(10),
            )
            .padding(14)
            .width(Fill),
            true,
            15.,
        ))
        .max_width(640)
        .width(Fill);

        let scrim = mouse_area(
            container(space().width(Fill).height(Fill))
                .style(|_| container::Style {
                    background: Some(Color::BLACK.scale_alpha(0.52).into()),
                    ..Default::default()
                })
                .width(Fill)
                .height(Fill),
        )
        .on_press(Msg::PaletteClose);

        let positioned = container(iced::widget::opaque(modal))
            .padding(iced::Padding {
                top: 72.,
                right: 24.,
                bottom: 24.,
                left: 24.,
            })
            .center_x(Fill)
            .width(Fill);

        iced::widget::stack![scrim, positioned]
            .width(Fill)
            .height(Fill)
            .into()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fuzzy_matcher_handles_vietnamese_diacritics_and_subsequences() {
        assert!(fuzzy_score("vang", "Giá vàng & xăng").is_some());
        assert!(fuzzy_score("cai dat", "Cài đặt · Gói Pro").is_some());
        assert!(fuzzy_score("cd", "Cài đặt").is_some());
        assert!(fuzzy_score("clay toi", "Đổi theme: Clay Tối").is_some());
        assert!(fuzzy_score("zzzz", "Giá vàng").is_none());
        let exact = fuzzy_score("clay", "Clay Tối").unwrap();
        let sub = fuzzy_score("ct", "Clay Tối").unwrap();
        assert!(exact > sub);
    }
}
