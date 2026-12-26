use super::*;
use crate::icons as ic;
use iced::{
    Background, Border, Font, font,
    widget::{image, responsive},
};
mod developer;
mod personal;
mod prices;
mod projects;
mod shell;
mod workspace;
use iced::{
    Alignment, Color, Element, Fill, Length, Point, Rectangle, Renderer, mouse,
    widget::{
        Column, Row, Space, button, canvas, column, container, row, scrollable, space, text,
        text_input,
    },
};

type El<'a> = Element<'a, Msg>;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Page {
    Projects,
    Tools,
    Prices,
    Git,
    Plan,
    Http,
    Bundle,
    Disk,
    Hash,
    Account,
    Monitor,
    Ledger,
    Mail,
    Safe,
    Guard,
    Finance,
}
use Page::*;

impl Page {
    pub fn label(self) -> &'static str {
        match self {
            Projects => "Dự án",
            Tools => "Trung tâm công cụ",
            Prices => "Giá vàng & xăng",
            Git => "Git Manager",
            Plan => "Plan Studio",
            Http => "API Tool",
            Bundle => "Kiểm tra AAB",
            Disk => "Dọn ổ cứng & thiết bị",
            Hash => "Kiểm tra tệp",
            Account => "Cài đặt",
            Monitor => "API Monitor",
            Ledger => "Sổ lỗi Release",
            Mail => "Dọn hộp thư",
            Safe => "Két sắt",
            Guard => "Khoá ứng dụng",
            Finance => "FlowFin",
        }
    }
}

fn action<'a>(label: impl Into<String>, msg: Msg) -> iced::widget::Button<'a, Msg> {
    button(text(label.into()).size(15))
        .padding([9, 14])
        .on_press(msg)
}
fn choice<'a>(label: impl Into<String>, active: bool, msg: Msg) -> iced::widget::Button<'a, Msg> {
    let btn = action(label, msg);
    if active {
        btn
    } else {
        btn.style(button::secondary)
    }
}
fn tile<'a>(content: impl Into<El<'a>>) -> iced::widget::Container<'a, Msg> {
    container(content)
        .padding(18)
        .width(Fill)
        .style(container::rounded_box)
}
fn line<'a>(s: impl Into<String>) -> iced::widget::Text<'a> {
    text(s.into()).size(14)
}
fn spacer() -> Space {
    space().width(Fill)
}

impl App {
    fn input(&self, f: Field, hint: &'static str) -> El<'_> {
        text_input(hint, self.value(f))
            .padding(11)
            .on_input(move |v| Msg::Type(f, v))
            .secure(matches!(f, Field::Password | Field::FlowPassword))
            .into()
    }
    fn other(&self) -> El<'_> {
        let top = row![
            text(self.page.label()).size(21),
            spacer(),
            choice("Đóng", false, Msg::CloseTool)
        ];
        let mut content = Column::new().spacing(14).width(Fill);
        if self.busy(self.page) {
            content = content.push(line("Đang xử lý…"))
        }
        content = content.push(match self.page {
            Projects | Tools | Prices | Monitor | Http | Git | Bundle | Ledger | Mail | Guard
            | Safe | Account | Disk => unreachable!(),
            Finance => unreachable!(),
            Plan if self.project.is_none() => tile(
                column![
                    text(if self.demo {
                        "Chạy lại AMC không kèm --demo để dùng dự án thật."
                    } else {
                        "Chọn một thư mục dự án trước."
                    }),
                    action("Dự án", Msg::Go(Projects))
                ]
                .spacing(14),
            )
            .into(),

            Plan => self.board_editor(),

            Hash => tile(
                column![
                    text("Tính mã kiểm tra tệp trên máy."),
                    action("Chọn tệp", Msg::PickFile(self.page))
                ]
                .spacing(14),
            )
            .into(),
        });
        if let Some(s) = self.output.get(&self.page) {
            let display = if s.len() > 24000 {
                format!(
                    "{}\n… Sao chép để xem phần còn lại.",
                    &s[..s.floor_char_boundary(24000)]
                )
            } else {
                s.to_string()
            };
            content = content.push(tile(
                column![
                    row![
                        text("Kết quả").size(19),
                        spacer(),
                        action("Sao chép", Msg::Copy)
                    ],
                    line(display)
                ]
                .spacing(14),
            ))
        }
        container(
            column![
                top,
                scrollable(container(content).padding([4, 8]).width(Fill)).height(Fill)
            ]
            .spacing(18),
        )
        .padding(24)
        .width(Fill)
        .into()
    }
    pub fn path(&self) -> String {
        self.project
            .as_ref()
            .map(|p| p.path.display().to_string())
            .unwrap_or_default()
    }
    fn board_editor(&self) -> El<'_> {
        let mut editor = column![
            line(self.path()),
            self.input(Field::Title, "Tiêu đề"),
            self.input(Field::Body, "Mô tả")
        ]
        .spacing(10);
        let mut states = Row::new().spacing(4);
        for (i, (_, title)) in store::STATES.iter().enumerate() {
            states = states.push(choice(*title, self.stage == i, Msg::Status(i)).padding(7));
        }
        let mut tags = Row::new().spacing(5);
        for (i, name) in store::PRIORITIES.iter().enumerate() {
            tags = tags.push(choice(*name, self.priority == i, Msg::Priority(i)).padding(6));
        }
        tags = tags.push(space().width(10));
        for (i, name) in ["Task", "Kế hoạch", "Ghi chú"].iter().enumerate() {
            tags = tags.push(choice(*name, self.kind == i, Msg::TicketType(i)).padding(6));
        }
        editor = editor.push(tags).push(states);
        editor = editor.push(
            row![
                action(
                    if self.edit.is_some() {
                        "Lưu"
                    } else {
                        "Thêm việc"
                    },
                    Msg::Save
                ),
                choice("Bỏ bản nháp", false, Msg::Edit(None)),
                choice("Tải lại", false, Msg::Reload)
            ]
            .spacing(7),
        );
        tile(editor).into()
    }
    fn account(&self) -> El<'_> {
        if self.demo {
            return text("Chế độ mẫu không dùng tài khoản.").into();
        }
        if self.token.is_empty() {
            tile(
                column![
                    text("AMC Cloud").size(22),
                    line("Phiên chỉ được giữ trong bộ nhớ đến khi thoát ứng dụng."),
                    self.input(Field::Email, "Email"),
                    self.input(Field::Password, "Mật khẩu"),
                    self.input(Field::Name, "Tên hiển thị khi đăng ký"),
                    row![
                        action("Đăng nhập", Msg::Login(false)),
                        choice("Tạo tài khoản", false, Msg::Login(true))
                    ]
                    .spacing(12)
                ]
                .spacing(12),
            )
            .into()
        } else {
            tile(
                column![
                    text(self.user.as_str()),
                    row![
                        action("Gói dịch vụ", Msg::Account("/v1/billing/status")),
                        action(
                            "Thống kê 30 ngày",
                            Msg::Account("/v1/analytics/features?days=30")
                        ),
                        choice("Đăng xuất", false, Msg::Logout)
                    ]
                    .spacing(9)
                ]
                .spacing(14),
            )
            .into()
        }
    }
}

const BASE: Color = iced::color!(0x12151c);
const PANEL: Color = iced::color!(0x1a1f29);
const STRONG: Color = iced::color!(0x212836);
const HIGH: Color = iced::color!(0x262e3d);
const LINE: Color = iced::color!(0x2c3441);
const BORDER: Color = iced::color!(0x3a4553);
const BLUE: Color = iced::color!(0x5b8def);
const INFO: Color = iced::color!(0x6fa8ff);
const GREEN: Color = iced::color!(0x3dbe8b);
const YELLOW: Color = iced::color!(0xffc444);
const FG: Color = iced::color!(0xe6eaf2);
const MUTED: Color = iced::color!(0x94a0b4);
const FAINT: Color = iced::color!(0x6b7688);
const NONE: Color = Color::TRANSPARENT;

pub fn theme() -> Theme {
    Theme::custom(
        "AMC Console",
        iced::theme::Palette {
            background: BASE,
            text: FG,
            primary: BLUE,
            success: GREEN,
            danger: iced::color!(0xe5556e),
            warning: YELLOW,
        },
    )
}
fn edge(color: Color, r: f32) -> Border {
    Border {
        color,
        width: if color == NONE { 0. } else { 1. },
        radius: r.into(),
    }
}
fn surface<'a>(
    e: impl Into<El<'a>>,
    bg: Color,
    border: Color,
    r: f32,
) -> iced::widget::Container<'a, Msg> {
    container(e).style(move |_| container::Style {
        background: Some(bg.into()),
        border: edge(border, r),
        ..Default::default()
    })
}
fn shaded<'a>(
    content: impl Into<El<'a>>,
    start: Color,
    end: Color,
    border: Color,
    radius: f32,
) -> iced::widget::Container<'a, Msg> {
    // A full-window gradient forces tiny-skia to rasterize every visible
    // pixel during navigation. The software-only build uses its midpoint.
    if !cfg!(feature = "gpu") {
        let mid = Color::from_rgba(
            (start.r + end.r) * 0.5,
            (start.g + end.g) * 0.5,
            (start.b + end.b) * 0.5,
            (start.a + end.a) * 0.5,
        );
        return surface(content, mid, border, radius);
    }
    container(content).style(move |_| container::Style {
        background: Some(
            iced::gradient::Linear::new(iced::Degrees(122.))
                .add_stop(0., start)
                .add_stop(1., end)
                .into(),
        ),
        border: edge(border, radius),
        ..Default::default()
    })
}
fn face(bold: bool) -> Font {
    Font {
        family: font::Family::Name(if cfg!(windows) {
            "Segoe UI Variable"
        } else if cfg!(target_os = "macos") {
            "Helvetica Neue"
        } else {
            "DejaVu Sans"
        }),
        weight: if bold {
            font::Weight::Bold
        } else {
            font::Weight::Normal
        },
        ..Default::default()
    }
}
fn label<'a>(s: impl Into<String>, size: f32, c: Color, bold: bool) -> iced::widget::Text<'a> {
    text(s.into()).font(face(bold)).color(c).size(size)
}
fn icon<'a>(ch: char, sz: f32, color: Color) -> iced::widget::Text<'a> {
    text(ch.to_string())
        .size(sz)
        .font(Font::with_name("Material Icons"))
        .color(color)
        .line_height(iced::widget::text::LineHeight::Relative(1.))
}
fn btn<'a>(
    content: impl Into<El<'a>>,
    msg: Option<Msg>,
    bg: Color,
    border: Color,
    r: f32,
) -> iced::widget::Button<'a, Msg> {
    button(content)
        .on_press_maybe(msg)
        .padding(0)
        .style(move |_, state| button::Style {
            background: Some(Background::Color(match state {
                button::Status::Hovered => BORDER,
                button::Status::Pressed => BLUE.scale_alpha(0.5),
                _ => bg,
            })),
            border: edge(border, r),
            text_color: FG,
            ..Default::default()
        })
}
fn mini<'a>(
    glyph: char,
    color: Color,
    size: f32,
    msg: Option<Msg>,
) -> iced::widget::Button<'a, Msg> {
    btn(
        container(icon(glyph, 17., color)).center(size),
        msg,
        NONE,
        NONE,
        6.,
    )
}
fn token<'a>(
    glyph: char,
    name: impl Into<String>,
    active: bool,
    msg: Option<Msg>,
) -> iced::widget::Button<'a, Msg> {
    let color = if active { BLUE } else { MUTED };
    btn(
        container(
            row![icon(glyph, 15., color), label(name, 11.8, color, active)]
                .spacing(6)
                .align_y(Alignment::Center),
        )
        .center_y(32)
        .center_x(Fill),
        msg,
        if active { BLUE.scale_alpha(0.15) } else { NONE },
        if active { BLUE.scale_alpha(0.65) } else { NONE },
        7.,
    )
    .width(Fill)
}
fn heading<'a>(symbol: char, name: impl Into<String>) -> Row<'a, Msg> {
    row![icon(symbol, 17., BLUE), label(name, 13.5, FG, true)]
        .spacing(8)
        .align_y(Alignment::Center)
}
fn gap(h: f32) -> Space {
    space().height(h)
}
fn divider<'a>() -> El<'a> {
    surface(gap(1.), LINE, NONE, 0.).width(Fill).into()
}
fn cut(s: &str, n: usize) -> String {
    if s.chars().count() <= n {
        s.into()
    } else {
        format!("{}…", s.chars().take(n).collect::<String>())
    }
}
fn scrolling<'a>(inner: impl Into<El<'a>>) -> iced::widget::Scrollable<'a, Msg> {
    scrollable(inner).direction(iced::widget::scrollable::Direction::Vertical(
        iced::widget::scrollable::Scrollbar::hidden(),
    ))
}
fn entry_style(_: &Theme, _: text_input::Status) -> text_input::Style {
    text_input::Style {
        background: STRONG.into(),
        border: edge(STRONG, 8.),
        icon: MUTED,
        placeholder: MUTED,
        value: FG,
        selection: BLUE.scale_alpha(0.4),
    }
}
