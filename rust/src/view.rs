use super::*;
use crate::icons as ic;
use iced::{
    Background, Border, Font, font,
    widget::{image, responsive},
};
mod auth;
mod developer;
mod material;
mod palette;
mod personal;
mod prices;
mod pro_basic;
mod projects;
mod shell;
mod workspace;
use iced::{
    Alignment, Color, Element, Fill, Length, Point, Rectangle, Renderer, mouse,
    widget::{
        Column, Row, Space, button, canvas, column, container, mouse_area, row, scrollable, space,
        text, text_input, tooltip,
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
        use crate::l10n::tr;
        match self {
            Projects => tr("Dự án", "Projects"),
            Tools => tr("Trung tâm công cụ", "Tools Hub"),
            Prices => tr("Giá vàng & xăng", "Gold & Fuel Prices"),
            Git => "Git Manager",
            Plan => "Plan Studio",
            Http => "API Tool",
            Bundle => tr("Kiểm tra AAB", "AAB Inspector"),
            Disk => tr("Dọn ổ cứng & thiết bị", "Disk & Device Cleaner"),
            Hash => tr("Kiểm tra tệp", "File Checksum"),
            Account => tr("Cài đặt", "Settings"),
            Monitor => "API Monitor",
            Ledger => tr("Sổ lỗi Release", "Release Ledger"),
            Mail => tr("Dọn hộp thư", "Mail Cleaner"),
            Safe => tr("Két sắt", "Vault"),
            Guard => tr("Khoá ứng dụng", "App Guard"),
            Finance => "FlowFin",
        }
    }
}

fn action<'a>(label_str: impl Into<String>, msg: Msg) -> iced::widget::Button<'a, Msg> {
    let text_str = label_str.into();
    button(label(text_str, 12.8, pal().on_accent, true))
        .padding([8, 14])
        .on_press(msg)
        .style(move |_, status| {
            let p = pal();
            let bg = match status {
                button::Status::Hovered => {
                    mix(p.blue, Color::WHITE, if p.is_light { 0.14 } else { 0.16 })
                }
                button::Status::Pressed => mix(p.blue, Color::BLACK, 0.14),
                button::Status::Disabled => p.line,
                button::Status::Active => p.blue,
            };
            button::Style {
                background: Some(Background::Color(bg)),
                text_color: p.on_accent,
                border: edge(
                    if p.has_glow {
                        p.blue
                    } else {
                        p.blue.scale_alpha(0.45)
                    },
                    8.,
                ),
                shadow: if p.is_clay || p.has_glow {
                    let (oy, blur) = match status {
                        button::Status::Hovered => (5.0, if p.has_glow { 14.0 } else { 12.0 }),
                        button::Status::Pressed => (1.0, 3.0),
                        _ => (3.0, if p.has_glow { 10.0 } else { 8.0 }),
                    };
                    iced::Shadow {
                        color: if p.has_glow {
                            p.blue.scale_alpha(0.28)
                        } else {
                            p.clay_shadow_dark
                        },
                        offset: iced::Vector::new(0., oy),
                        blur_radius: blur,
                    }
                } else {
                    iced::Shadow::default()
                },
                ..Default::default()
            }
        })
}
fn choice<'a>(
    label_str: impl Into<String>,
    active: bool,
    msg: Msg,
) -> iced::widget::Button<'a, Msg> {
    let text_str = label_str.into();
    let fg = if active { pal().blue } else { pal().fg };
    button(label(text_str, 12.4, fg, active))
        .padding([7, 13])
        .on_press(msg)
        .style(move |_, status| {
            let p = pal();
            let base_bg = if active {
                p.blue.scale_alpha(if p.is_light { 0.14 } else { 0.19 })
            } else if p.is_clay {
                p.strong
            } else {
                p.panel_alt
            };
            let bg = match status {
                button::Status::Hovered => {
                    if active {
                        p.blue.scale_alpha(if p.is_light { 0.22 } else { 0.28 })
                    } else {
                        p.high
                    }
                }
                button::Status::Pressed => p.blue.scale_alpha(0.28),
                button::Status::Disabled => p.panel,
                button::Status::Active => base_bg,
            };
            let b_col = if active {
                p.blue.scale_alpha(0.75)
            } else if matches!(status, button::Status::Hovered) {
                p.border
            } else {
                p.line
            };
            button::Style {
                background: Some(Background::Color(bg)),
                text_color: if active { p.blue } else { p.fg },
                border: edge(b_col, 8.),
                shadow: if p.is_clay && !active {
                    let (oy, blur) = match status {
                        button::Status::Hovered => (4.0, 9.0),
                        button::Status::Pressed => (1.0, 2.5),
                        _ => (2.5, 6.0),
                    };
                    iced::Shadow {
                        color: p.clay_shadow_dark.scale_alpha(0.62),
                        offset: iced::Vector::new(0., oy),
                        blur_radius: blur,
                    }
                } else {
                    iced::Shadow::default()
                },
                ..Default::default()
            }
        })
}
fn tile<'a>(content: impl Into<El<'a>>) -> iced::widget::Container<'a, Msg> {
    let p = pal();
    let card = shaded(
        container(content).padding(16).width(Fill),
        if p.is_clay || p.is_glass {
            p.clay_surface_top
        } else {
            p.panel
        },
        if p.is_clay || p.is_glass {
            p.clay_surface_bottom
        } else {
            p.panel
        },
        if p.is_clay || p.is_glass || p.has_corner_brackets {
            p.card_border
        } else {
            p.line
        },
        12.,
    )
    .width(Fill);
    container(material::decorate_material(card, 12., false, 0.9)).width(Fill)
}
pub(super) fn card_3d<'a>(content: impl Into<El<'a>>, active: bool, r: f32) -> El<'a> {
    let p = pal();
    let base = shaded(
        content,
        if p.is_clay || p.is_glass {
            p.clay_surface_top
        } else {
            p.panel
        },
        if p.is_clay || p.is_glass {
            p.clay_surface_bottom
        } else {
            p.panel_alt
        },
        if active {
            p.blue.scale_alpha(0.65)
        } else if p.is_clay || p.is_glass || p.has_corner_brackets {
            p.card_border
        } else {
            p.line
        },
        r,
    )
    .width(Fill);
    material::decorate_material(base, r, active, 0.9)
}
pub(super) fn panel_box<'a>(content: impl Into<El<'a>>, r: f32) -> El<'a> {
    let p = pal();
    let base = surface(
        content,
        if p.is_clay { p.panel } else { p.panel_alt },
        if p.is_glass {
            p.glass_rim_top.scale_alpha(0.55)
        } else {
            p.line
        },
        r,
    )
    .width(Fill)
    .height(Fill);
    if p.is_glass || p.has_scanlines || p.has_corner_brackets {
        material::decorate_material(base, r, false, 0.7)
    } else {
        base.into()
    }
}
fn line<'a>(s: impl Into<String>) -> iced::widget::Text<'a> {
    text(s.into()).font(face(false)).color(pal().fg).size(13.5)
}
fn spacer() -> Space {
    space().width(Fill)
}
pub(super) fn mix(a: Color, b: Color, t: f32) -> Color {
    let t = t.clamp(0., 1.);
    Color::from_rgba(
        a.r + (b.r - a.r) * t,
        a.g + (b.g - a.g) * t,
        a.b + (b.b - a.b) * t,
        a.a + (b.a - a.a) * t,
    )
}
pub(super) fn amc_logo() -> image::Handle {
    static LOGO: std::sync::LazyLock<image::Handle> = std::sync::LazyLock::new(|| {
        image::Handle::from_bytes(include_bytes!("../../assets/images/amc_logo.png").as_slice())
    });
    LOGO.clone()
}
pub(super) fn tip<'a>(target: impl Into<El<'a>>, hint: impl Into<String>) -> El<'a> {
    let text_str = hint.into();
    tooltip(
        target,
        surface(
            label(text_str, 11.2, pal().fg, false),
            pal().strong,
            pal().border,
            6.,
        )
        .padding([4, 8]),
        tooltip::Position::Bottom,
    )
    .delay(Duration::from_millis(380))
    .gap(5.)
    .into()
}
pub(super) fn wrap_resize_edges<'a>(content: impl Into<El<'a>>, is_maximized: bool) -> El<'a> {
    if is_maximized {
        return content.into();
    }
    let edge_handle = |dir: window::Direction, cursor: mouse::Interaction, w: Length, h: Length| {
        mouse_area(space().width(w).height(h))
            .on_press(Msg::ResizeMain(dir))
            .interaction(cursor)
    };
    let top_row = row![
        edge_handle(
            window::Direction::NorthWest,
            mouse::Interaction::ResizingDiagonallyDown,
            8.into(),
            6.into()
        ),
        edge_handle(
            window::Direction::North,
            mouse::Interaction::ResizingVertically,
            Fill,
            4.into()
        ),
        edge_handle(
            window::Direction::NorthEast,
            mouse::Interaction::ResizingDiagonallyUp,
            8.into(),
            6.into()
        ),
    ];
    let bottom_row = row![
        edge_handle(
            window::Direction::SouthWest,
            mouse::Interaction::ResizingDiagonallyUp,
            8.into(),
            6.into()
        ),
        edge_handle(
            window::Direction::South,
            mouse::Interaction::ResizingVertically,
            Fill,
            5.into()
        ),
        edge_handle(
            window::Direction::SouthEast,
            mouse::Interaction::ResizingDiagonallyDown,
            8.into(),
            6.into()
        ),
    ];
    let left_edge = edge_handle(
        window::Direction::West,
        mouse::Interaction::ResizingHorizontally,
        5.into(),
        Fill,
    );
    let right_edge = edge_handle(
        window::Direction::East,
        mouse::Interaction::ResizingHorizontally,
        5.into(),
        Fill,
    );

    iced::widget::stack![
        content.into(),
        container(top_row).align_top(Fill).width(Fill),
        container(bottom_row).align_bottom(Fill).width(Fill),
        container(left_edge)
            .padding(iced::Padding {
                top: 8.,
                bottom: 8.,
                ..Default::default()
            })
            .align_left(Fill)
            .height(Fill),
        container(right_edge)
            .padding(iced::Padding {
                top: 8.,
                bottom: 8.,
                ..Default::default()
            })
            .align_right(Fill)
            .height(Fill),
    ]
    .width(Fill)
    .height(Fill)
    .into()
}
pub(super) fn windows_caption_buttons<'a>(
    compact: bool,
    is_maximized: bool,
    is_focused: bool,
) -> El<'a> {
    let p = pal();
    let glyph_alpha = if is_focused { 1.0 } else { 0.48 };
    let cap_btn = |glyph: &'static str, hint: &'static str, is_close: bool, msg: Msg| {
        let b = button(
            container(label(
                glyph,
                if is_close { 14. } else { 12.5 },
                p.muted.scale_alpha(glyph_alpha),
                false,
            ))
            .center(Fill),
        )
        .width(36)
        .height(30)
        .padding(0)
        .on_press(msg)
        .style(move |_, status| {
            let p = pal();
            let (bg, fg) = match (is_close, status) {
                (true, button::Status::Hovered) => (iced::color!(0xe81123), Color::WHITE),
                (true, button::Status::Pressed) => (iced::color!(0xc40f1e), Color::WHITE),
                (false, button::Status::Hovered) => (p.fg.scale_alpha(0.09), p.fg),
                (false, button::Status::Pressed) => (p.fg.scale_alpha(0.16), p.fg),
                _ => (Color::TRANSPARENT, p.muted.scale_alpha(glyph_alpha)),
            };
            button::Style {
                background: Some(Background::Color(bg)),
                text_color: fg,
                border: Border {
                    radius: 6.0.into(),
                    ..Default::default()
                },
                ..Default::default()
            }
        });
        tip(b, hint)
    };
    let mut r = Row::new().spacing(2).align_y(Alignment::Center);
    if !compact {
        let sep_color = if p.is_glass {
            p.glass_rim_top.scale_alpha(0.5)
        } else {
            p.line.scale_alpha(0.75)
        };
        r = r
            .push(space().width(4))
            .push(
                container(space().width(1).height(20)).style(move |_| container::Style {
                    background: Some(sep_color.into()),
                    ..Default::default()
                }),
            )
            .push(space().width(4));
    }
    r.push(cap_btn(
        "—",
        tr("Thu nhỏ", "Minimize"),
        false,
        Msg::MinimizeMain,
    ))
    .push(cap_btn(
        if is_maximized { "❐" } else { "□" },
        if is_maximized {
            tr("Khôi phục", "Restore")
        } else {
            tr("Phóng to", "Maximize")
        },
        false,
        Msg::MaximizeMain,
    ))
    .push(cap_btn("×", tr("Đóng", "Close"), true, Msg::CloseMain))
    .into()
}

impl App {
    fn input(&self, f: Field, hint: &'static str) -> El<'_> {
        text_input(hint, self.value(f))
            .padding([9, 12])
            .size(13)
            .style(entry_style)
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
        use crate::milestone1::M1;
        let mut editor = column![
            row![
                label(
                    self.edit
                        .as_ref()
                        .map(|t| format!("Chỉnh sửa {}", t.code()))
                        .unwrap_or_else(|| "Tạo ticket mới".into()),
                    13.5,
                    pal().fg,
                    true
                ),
                spacer(),
                label(self.path(), 11., pal().muted, false)
            ],
            row![
                self.input(Field::Title, "Tiêu đề"),
                self.input(Field::Labels, "Nhãn (cách nhau bằng dấu phẩy)")
            ]
            .spacing(8),
            self.input(Field::Body, "Mô tả")
        ]
        .spacing(8);

        if store::STATES[self.stage].0 == "blocked" {
            editor = editor.push(self.input(Field::BlockedReason, "Lý do bị chặn (bắt buộc)…"));
        }

        let due_row = row![
            self.input(Field::DueInput, "Hạn: 2026-12-30 15:00 / mai / tuan sau"),
            choice("Hôm nay", false, Msg::M1(M1::SetDuePreset("hom nay"))).padding(6),
            choice("Mai", false, Msg::M1(M1::SetDuePreset("mai"))).padding(6),
            choice("Tuần sau", false, Msg::M1(M1::SetDuePreset("tuan sau"))).padding(6),
            choice(
                "Cả ngày",
                self.plan_ui.due_all_day,
                Msg::M1(M1::ToggleDueAllDay)
            )
            .padding(6),
            choice("Xóa hạn", false, Msg::M1(M1::SetDuePreset(""))).padding(6),
        ]
        .spacing(5)
        .align_y(Alignment::Center);
        editor = editor.push(due_row);

        let mut states = Row::new().spacing(4);
        for (i, (_, title)) in store::STATES.iter().enumerate() {
            states = states.push(choice(*title, self.stage == i, Msg::Status(i)).padding(6));
        }
        let mut tags = Row::new().spacing(5);
        for (i, name) in store::PRIORITIES.iter().enumerate() {
            tags = tags.push(choice(*name, self.priority == i, Msg::Priority(i)).padding(6));
        }
        tags = tags.push(space().width(10));
        for (i, name) in ["Task", "Kế hoạch", "Ghi chú"].iter().enumerate() {
            tags = tags.push(choice(*name, self.kind == i, Msg::TicketType(i)).padding(6));
        }
        editor = editor.push(tags.wrap()).push(states.wrap());

        // Checklist section
        let mut checks = column![
            row![
                self.input(Field::CheckItem, "Thêm mục checklist…"),
                choice("＋ Mục", false, Msg::M1(M1::AddDraftCheck)).padding(7)
            ]
            .spacing(6)
            .align_y(Alignment::Center)
        ]
        .spacing(5);
        for (idx, c) in self.plan_ui.checklist_draft.iter().enumerate() {
            checks = checks.push(
                row![
                    btn(
                        label(
                            format!("{} {}", if c.done { "☑" } else { "☐" }, c.text),
                            12.,
                            if c.done { pal().green } else { pal().fg },
                            false
                        ),
                        Some(Msg::M1(M1::ToggleDraftCheck(idx))),
                        NONE,
                        NONE,
                        5.,
                    )
                    .width(Fill),
                    mini(
                        ic::CLOSE,
                        pal().muted,
                        20.,
                        Some(Msg::M1(M1::RemoveDraftCheck(idx)))
                    )
                ]
                .align_y(Alignment::Center),
            );
        }
        editor = editor.push(checks);

        // Existing ticket reminders + notes + archive/delete
        if let Some(t) = &self.edit {
            let ticket_rems: Vec<_> = self
                .board
                .reminders
                .iter()
                .filter(|r| r.item_id == t.id && r.is_active())
                .collect();
            let mut rem_row = row![
                label(
                    format!("Nhắc hẹn ({}/3):", ticket_rems.len()),
                    11.5,
                    pal().muted,
                    true
                ),
                choice(
                    "Đúng hạn",
                    false,
                    Msg::M1(M1::AddReminder {
                        item_id: t.id.clone(),
                        offset_minutes: Some(0),
                        interval_minutes: None
                    })
                )
                .padding(5),
                choice(
                    "-15p",
                    false,
                    Msg::M1(M1::AddReminder {
                        item_id: t.id.clone(),
                        offset_minutes: Some(15),
                        interval_minutes: None
                    })
                )
                .padding(5),
                choice(
                    "-1g",
                    false,
                    Msg::M1(M1::AddReminder {
                        item_id: t.id.clone(),
                        offset_minutes: Some(60),
                        interval_minutes: None
                    })
                )
                .padding(5),
                choice(
                    "Lặp 60p",
                    false,
                    Msg::M1(M1::AddReminder {
                        item_id: t.id.clone(),
                        offset_minutes: None,
                        interval_minutes: Some(60)
                    })
                )
                .padding(5)
            ]
            .spacing(5)
            .align_y(Alignment::Center);
            for r in ticket_rems {
                rem_row = rem_row.push(
                    choice(
                        format!("× {}", &r.scheduled_at[..r.scheduled_at.len().min(16)]),
                        false,
                        Msg::M1(M1::ActReminder(r.id.clone(), store::ReminderAction::Cancel)),
                    )
                    .padding(5),
                );
            }
            editor = editor.push(rem_row.wrap());

            // Notes
            let mut notes_col = column![
                row![
                    self.input(Field::TicketNote, "Ghi chú nhanh (lưu kèm thời gian)…"),
                    choice("Thêm ghi chú", false, Msg::M1(M1::AddTicketNote)).padding(7)
                ]
                .spacing(6)
            ]
            .spacing(4);
            for n in t.notes.iter().rev().take(3) {
                notes_col = notes_col.push(label(
                    format!("• [{}] {}", &n.at[..n.at.len().min(16)], n.body),
                    11.,
                    pal().muted,
                    false,
                ));
            }
            editor = editor.push(notes_col);
        }

        let mut actions = row![
            action(
                if self.edit.is_some() {
                    "Lưu"
                } else {
                    "Thêm việc"
                },
                Msg::Save
            ),
            choice("Đóng", false, Msg::Edit(None)),
            choice("Tải lại", false, Msg::Reload)
        ]
        .spacing(7);
        if let Some(t) = &self.edit {
            actions = actions.push(spacer()).push(choice(
                if t.archived {
                    "Khôi phục"
                } else {
                    "Lưu trữ"
                },
                false,
                Msg::M1(M1::ArchiveTicket {
                    id: t.id.clone(),
                    revision: t.revision,
                    archived: !t.archived,
                }),
            ));
            if self.confirm_delete_ticket.as_deref() == Some(t.id.as_str()) {
                actions = actions
                    .push(label("Xác nhận xóa?", 11.5, pal().danger, true))
                    .push(action("Xóa ngay", Msg::ConfirmDeleteTicket).style(button::danger))
                    .push(choice("Hủy", false, Msg::CancelDeleteTicket));
            } else {
                actions = actions
                    .push(action("Xóa", Msg::AskDeleteTicket(t.id.clone())).style(button::danger));
            }
        }
        editor = editor.push(actions);
        tile(editor).into()
    }
    fn account(&self) -> El<'_> {
        if self.demo {
            return tile(label(
                tr(
                    "Chế độ mẫu không dùng tài khoản.",
                    "Demo mode uses no account.",
                ),
                13.,
                pal().muted,
                false,
            ))
            .into();
        }
        if self.token.is_empty() {
            tile(
                column![
                    row![
                        image(amc_logo()).width(32).height(32).border_radius(8.),
                        column![
                            label("AMC Cloud", 15., pal().fg, true),
                            label(
                                tr(
                                    "Chưa đăng nhập · Mở trang đăng nhập để đồng bộ nhóm & gói Pro.",
                                    "Not signed in · Open Login screen to sync team & Pro billing."
                                ),
                                12.,
                                pal().muted,
                                false
                            )
                        ]
                        .spacing(2)
                        .width(Fill),
                        action(tr("Mở trang Đăng nhập", "Open Login Screen"), Msg::OpenLoginGate)
                    ]
                    .spacing(12)
                    .align_y(Alignment::Center)
                ]
                .spacing(10),
            )
            .into()
        } else {
            let team_info = if let Some(tid) = &self.auth.team_id {
                format!(
                    "Team: {} ({}) · {}",
                    if self.auth.team_name.is_empty() {
                        "AMC Team"
                    } else {
                        &self.auth.team_name
                    },
                    self.auth.team_role,
                    tid
                )
            } else {
                "Chưa tham gia Team".into()
            };
            let header_user = if self.auth.display_name.is_empty() {
                self.user.clone()
            } else {
                format!("{} · {}", self.auth.display_name, self.user)
            };
            let ent = &self.m3.billing.entitlement;
            let badge_col = if ent.is_pro() {
                pal().yellow
            } else {
                pal().blue
            };
            tile(
                row![
                    surface(
                        container(icon(ic::KEY, 20., badge_col)).center(40),
                        badge_col.scale_alpha(0.14),
                        badge_col.scale_alpha(0.45),
                        10.
                    ),
                    column![
                        row![
                            label(header_user, 14.5, pal().fg, true),
                            surface(
                                label(ent.display_label(), 10.5, badge_col, true),
                                badge_col.scale_alpha(0.15),
                                badge_col.scale_alpha(0.48),
                                10.
                            )
                            .padding([2, 8])
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        label(team_info, 12., pal().info, false),
                    ]
                    .spacing(3)
                    .width(Fill),
                    choice(tr("Đăng xuất", "Sign out"), false, Msg::Logout)
                ]
                .spacing(12)
                .align_y(Alignment::Center),
            )
            .into()
        }
    }
}

const NONE: Color = Color::TRANSPARENT;

#[inline]
fn pal() -> crate::theme::Palette {
    crate::theme::current()
}

#[inline]
fn tr<'a>(vi: &'a str, en: &'a str) -> &'a str {
    crate::l10n::tr(vi, en)
}

fn edge(color: Color, r: f32) -> Border {
    let scaled = if r > 0. {
        (r * pal().radius_scale).clamp(2., 22.)
    } else {
        0.
    };
    Border {
        color,
        width: if color == NONE { 0. } else { 1. },
        radius: scaled.into(),
    }
}
fn surface<'a>(
    e: impl Into<El<'a>>,
    bg: Color,
    border: Color,
    r: f32,
) -> iced::widget::Container<'a, Msg> {
    container(e).style(move |_| {
        let p = pal();
        let elevated = r >= 8. && bg != NONE && bg != p.well() && bg != p.base;
        let final_border = if p.is_glass && elevated && border == p.line {
            p.glass_rim_top.scale_alpha(0.72)
        } else if p.is_clay && elevated && border == p.line {
            p.card_border
        } else {
            border
        };
        let background = if cfg!(feature = "gpu") && p.is_clay && elevated && bg == p.panel {
            Some(
                iced::gradient::Linear::new(iced::Degrees(180.))
                    .add_stop(0., p.clay_surface_top)
                    .add_stop(1., p.clay_surface_bottom)
                    .into(),
            )
        } else {
            Some(bg.into())
        };
        let shadow = if !elevated {
            iced::Shadow::default()
        } else if p.is_clay {
            iced::Shadow {
                color: p.clay_shadow_dark,
                offset: iced::Vector::new(0., 6.),
                blur_radius: 16.,
            }
        } else if p.is_glass {
            iced::Shadow {
                color: p.clay_shadow_dark,
                offset: iced::Vector::new(0., 8.),
                blur_radius: 22.,
            }
        } else if p.has_glow && border != NONE {
            iced::Shadow {
                color: p.blue.scale_alpha(0.16),
                offset: iced::Vector::new(0., 0.),
                blur_radius: 16.,
            }
        } else {
            iced::Shadow::default()
        };
        container::Style {
            background,
            border: edge(final_border, r),
            shadow,
            ..Default::default()
        }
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
        let mid = mix(start, end, 0.5);
        return surface(content, mid, border, radius);
    }
    container(content).style(move |_| {
        let p = pal();
        let elevated = radius >= 8.;
        let is_panel_shade =
            (start == p.panel || start == p.strong) && (end == p.panel || end == p.strong);
        let (c0, c1, deg) = if p.is_clay && elevated && is_panel_shade {
            (p.clay_surface_top, p.clay_surface_bottom, 180.)
        } else if p.is_clay && elevated && start == p.clay_surface_top {
            (start, end, 180.)
        } else {
            (start, end, 135.)
        };
        let final_border = if p.is_glass && elevated && border == p.line {
            p.glass_rim_top.scale_alpha(0.75)
        } else if p.is_clay && elevated && border == p.line {
            p.card_border
        } else {
            border
        };
        let shadow = if !elevated {
            iced::Shadow::default()
        } else if p.is_clay {
            iced::Shadow {
                color: p.clay_shadow_dark,
                offset: iced::Vector::new(0., 7.),
                blur_radius: 18.,
            }
        } else if p.is_glass {
            iced::Shadow {
                color: p.clay_shadow_dark,
                offset: iced::Vector::new(0., 9.),
                blur_radius: 24.,
            }
        } else if p.has_glow && border != NONE {
            iced::Shadow {
                color: p.blue.scale_alpha(0.18),
                offset: iced::Vector::new(0., 0.),
                blur_radius: 18.,
            }
        } else {
            iced::Shadow::default()
        };
        container::Style {
            background: Some(
                iced::gradient::Linear::new(iced::Degrees(deg))
                    .add_stop(0., c0)
                    .add_stop(1., c1)
                    .into(),
            ),
            border: edge(final_border, radius),
            shadow,
            ..Default::default()
        }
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
        .style(move |_, state| {
            let p = pal();
            let base_bg = if p.is_clay && bg == p.panel {
                p.clay_surface_top
            } else {
                bg
            };
            let resolved_bg = match state {
                button::Status::Hovered => {
                    if bg == NONE {
                        p.fg.scale_alpha(if p.is_light { 0.06 } else { 0.08 })
                    } else if bg == p.blue {
                        mix(p.blue, Color::WHITE, if p.is_light { 0.14 } else { 0.16 })
                    } else {
                        mix(
                            base_bg,
                            if p.is_light { p.blue } else { Color::WHITE },
                            if p.is_light { 0.07 } else { 0.09 },
                        )
                    }
                }
                button::Status::Pressed => {
                    if bg == NONE {
                        p.fg.scale_alpha(if p.is_light { 0.11 } else { 0.14 })
                    } else if bg == p.blue {
                        mix(p.blue, Color::BLACK, 0.14)
                    } else {
                        mix(base_bg, p.blue, 0.15)
                    }
                }
                button::Status::Disabled => base_bg.scale_alpha(0.6),
                button::Status::Active => base_bg,
            };
            let resolved_border = match state {
                button::Status::Hovered if border == p.line => p.border,
                button::Status::Hovered if p.is_clay && bg != NONE && border == NONE => {
                    p.card_border
                }
                _ if p.is_clay && bg == p.panel && border == p.line => p.card_border,
                _ => border,
            };
            let shadow = if p.is_clay && bg != NONE && r >= 6. {
                let (oy, blur) = match state {
                    button::Status::Hovered => (5.0, 12.0),
                    button::Status::Pressed => (1.0, 3.0),
                    _ => (3.0, 8.0),
                };
                iced::Shadow {
                    color: p.clay_shadow_dark.scale_alpha(0.72),
                    offset: iced::Vector::new(0., oy),
                    blur_radius: blur,
                }
            } else if p.has_glow && bg == p.blue {
                iced::Shadow {
                    color: p.blue.scale_alpha(0.28),
                    offset: iced::Vector::new(0., 0.),
                    blur_radius: 12.,
                }
            } else {
                iced::Shadow::default()
            };
            button::Style {
                background: Some(Background::Color(resolved_bg)),
                border: edge(resolved_border, r),
                text_color: p.fg,
                shadow,
                ..Default::default()
            }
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
    let color = if active { pal().blue } else { pal().muted };
    btn(
        container(
            row![icon(glyph, 15., color), label(name, 11.8, color, active)]
                .spacing(6)
                .align_y(Alignment::Center),
        )
        .center_y(32)
        .center_x(Fill),
        msg,
        if active {
            pal().blue.scale_alpha(0.15)
        } else {
            NONE
        },
        if active {
            pal().blue.scale_alpha(0.65)
        } else {
            NONE
        },
        7.,
    )
    .width(Fill)
}
fn heading<'a>(symbol: char, name: impl Into<String>) -> Row<'a, Msg> {
    row![
        icon(symbol, 17., pal().blue),
        label(name, 13.5, pal().fg, true)
    ]
    .spacing(8)
    .align_y(Alignment::Center)
}
fn gap(h: f32) -> Space {
    space().height(h)
}
fn divider<'a>() -> El<'a> {
    surface(gap(1.), pal().line, NONE, 0.).width(Fill).into()
}
fn cut(s: &str, n: usize) -> String {
    if s.chars().count() <= n {
        s.into()
    } else {
        format!("{}…", s.chars().take(n).collect::<String>())
    }
}
fn scrolling<'a>(inner: impl Into<El<'a>>) -> iced::widget::Scrollable<'a, Msg> {
    scrollable(inner)
        .direction(iced::widget::scrollable::Direction::Vertical(
            iced::widget::scrollable::Scrollbar::new()
                .width(5)
                .scroller_width(5)
                .margin(1),
        ))
        .style(|theme, status| {
            let mut st = scrollable::default(theme, status);
            let p = pal();
            let thumb_col = match status {
                scrollable::Status::Hovered { .. } | scrollable::Status::Dragged { .. } => {
                    p.muted.scale_alpha(0.68)
                }
                _ => p.faint.scale_alpha(0.32),
            };
            st.vertical_rail.background = None;
            st.vertical_rail.border = Border::default();
            st.vertical_rail.scroller.background = thumb_col.into();
            st.vertical_rail.scroller.border = Border {
                radius: 4.0.into(),
                ..Default::default()
            };
            st.horizontal_rail.background = None;
            st.horizontal_rail.scroller.background = thumb_col.into();
            st
        })
}
fn entry_style(_: &Theme, status: text_input::Status) -> text_input::Style {
    let p = pal();
    let border_col = match status {
        text_input::Status::Focused { .. } => p.blue.scale_alpha(0.88),
        text_input::Status::Hovered => p.border,
        _ => p.line.scale_alpha(if p.is_clay { 0.85 } else { 1.0 }),
    };
    text_input::Style {
        background: p.well().into(),
        border: edge(border_col, 9.),
        icon: p.muted,
        placeholder: p.faint,
        value: p.fg,
        selection: p.blue.scale_alpha(0.38),
    }
}
