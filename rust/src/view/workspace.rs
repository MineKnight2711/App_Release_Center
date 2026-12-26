use super::*;
use iced::widget::scrollable::{Direction, Scrollbar};
use iced::widget::{column, progress_bar};

impl App {
    pub(super) fn kanban(&self) -> El<'_> {
        let name = self
            .project
            .as_ref()
            .and_then(|p| p.path.file_name())
            .unwrap_or_default()
            .to_string_lossy();
        let heading = row![
            label("Plan Studio", 15., FG, true),
            btn(
                row![
                    icon(ic::FOLDER, 15., BLUE),
                    label(cut(&name, 21), 13., FG, true),
                    icon(ic::KEYBOARD_ARROW_DOWN, 15., MUTED)
                ]
                .spacing(8),
                Some(Msg::Go(Projects)),
                PANEL,
                BORDER,
                8.
            )
            .padding([10, 13]),
            spacer(),
            text_input("Tìm ticket…", self.value(Field::Filter))
                .on_input(|v| Msg::Type(Field::Filter, v))
                .style(entry_style)
                .padding(10)
                .size(13)
                .width(262),
            mini(ic::REFRESH, MUTED, 30., Some(Msg::Reload)),
            btn(
                label("＋  Tạo task", 13., BASE, true),
                (!self.demo).then_some(Msg::NewTicket(0)),
                BLUE,
                LINE,
                7.
            )
            .padding([9, 18]),
            mini(ic::CLOSE, MUTED, 30., Some(Msg::CloseTool))
        ]
        .align_y(Alignment::Center)
        .spacing(11);
        let mut layout = column![
            surface(heading, PANEL, LINE, 0.)
                .padding([8, 17])
                .width(Fill)
        ];
        let mut board = Row::new().spacing(10).height(Fill);
        let needle = self.value(Field::Filter).to_lowercase();
        for (i, &(status, title)) in store::STATES.iter().enumerate() {
            let tickets = self
                .board
                .tickets
                .iter()
                .filter(|t| {
                    t.status == status
                        && (t.title.to_lowercase().contains(&needle)
                            || t.body.to_lowercase().contains(&needle))
                })
                .collect::<Vec<_>>();
            let c = [
                MUTED,
                INFO,
                iced::color!(0x9d7af2),
                iced::color!(0xfa8665),
                YELLOW,
                GREEN,
            ][i];
            if self.collapsed[i] {
                board = board.push(
                    btn(
                        column![
                            icon(ic::CHEVRON_RIGHT, 17., c),
                            label(tickets.len().to_string(), 12., FG, true)
                        ],
                        Some(Msg::Collapse(i)),
                        PANEL,
                        LINE,
                        8.,
                    )
                    .padding(9),
                );
                continue;
            }
            let heading = row![
                label("●", 10., c, true),
                label(title, 12., FG, true),
                label(tickets.len().to_string(), 12., MUTED, false),
                spacer(),
                btn(
                    label("＋", 16., MUTED, true),
                    (!self.demo).then_some(Msg::NewTicket(i)),
                    NONE,
                    NONE,
                    5.
                )
                .padding(4),
                mini(
                    ic::KEYBOARD_DOUBLE_ARROW_LEFT,
                    MUTED,
                    23.,
                    Some(Msg::Collapse(i))
                )
            ]
            .spacing(5)
            .align_y(Alignment::Center);
            let mut stack = Column::new().spacing(8);
            if tickets.is_empty() {
                stack = stack.push(
                    container(
                        column![
                            icon(ic::ARCHIVE, 21., MUTED),
                            label("Thả ticket vào đây", 12., MUTED, false)
                        ]
                        .spacing(9)
                        .align_x(Alignment::Center),
                    )
                    .center_x(Fill)
                    .center_y(130),
                )
            }
            for ticket in tickets {
                let text = column![
                    label(
                        format!("#{}  {}", ticket.number, ticket.title),
                        13.,
                        FG,
                        true
                    ),
                    label(cut(&ticket.body, 100), 12., MUTED, false)
                ]
                .spacing(6);
                stack = stack.push(
                    btn(
                        text,
                        Some(Msg::Edit(Some(ticket.clone()))),
                        STRONG,
                        BORDER,
                        6.,
                    )
                    .padding(11)
                    .width(Fill),
                )
            }
            let lane = surface(
                column![heading, scrolling(stack).height(Fill)].spacing(10),
                PANEL,
                LINE,
                11.,
            )
            .padding(12)
            .width(290)
            .height(Fill);
            board = board.push(lane)
        }
        let mut content = column![label(
            if self.demo {
                "Dữ liệu mẫu · Mở dự án thật để thêm công việc."
            } else {
                "Nhắc hẹn chưa khởi động."
            },
            12.,
            MUTED,
            false
        )]
        .spacing(9);
        if let Some(s) = self.output.get(&Plan) {
            content = content.push(line(s.as_ref()))
        }
        if self.editing {
            content = content.push(self.board_editor())
        }
        let lanes = scrollable(board)
            .direction(Direction::Horizontal(
                Scrollbar::new().width(7).scroller_width(7),
            ))
            .height(Fill);
        content = content.push(lanes);
        layout = layout.push(container(content).padding([13, 18]).height(Fill));
        layout.into()
    }
    pub(super) fn disks(&self) -> El<'_> {
        let title = row![
            label("Dọn ổ cứng & thiết bị", 15., FG, true),
            spacer(),
            mini(ic::COPY, MUTED, 30., Some(Msg::Copy)),
            mini(ic::CLOSE, MUTED, 30., Some(Msg::CloseTool))
        ]
        .align_y(Alignment::Center);
        let header = surface(
            column![
                title,
                row![
                    icon(ic::TERMINAL, 16., BLUE),
                    label("Máy tính", 12., BLUE, true),
                    label("Thiết bị di động", 12., FAINT, false)
                ]
                .spacing(12)
            ]
            .spacing(13),
            PANEL,
            LINE,
            0.,
        )
        .padding([13, 20]);
        let root = self
            .scan_path
            .as_ref()
            .or_else(|| self.project.as_ref().map(|p| &p.path));
        let selected = root.and_then(|p| {
            self.drives
                .iter()
                .filter(|d| p.starts_with(&d.root))
                .max_by_key(|d| d.root.components().count())
        });
        let mut choices = Row::new().spacing(10);
        for drive in &self.drives {
            let on = selected.is_some_and(|d| drive.root == d.root);
            let used = 1. - drive.free as f32 / drive.total as f32;
            let status = column![
                label(drive.root.display().to_string(), 13., FG, true),
                progress_bar(0.0..=1.0, used).girth(5),
                label(
                    format!(
                        "{:.1} GB trống   /   {:.1} GB",
                        drive.free as f64 / 1e9,
                        drive.total as f64 / 1e9
                    ),
                    12.,
                    MUTED,
                    false
                )
            ]
            .spacing(9);
            choices = choices.push(
                btn(
                    status,
                    Some(Msg::DiskPath(Some(drive.root.clone()))),
                    if on { HIGH } else { PANEL },
                    if on { BLUE } else { LINE },
                    10.,
                )
                .padding(12)
                .width(220),
            )
        }
        let available = surface(
            column![
                row![
                    label(
                        format!("Chọn ổ đĩa ({} ổ)", self.drives.len()),
                        13.,
                        FG,
                        true
                    ),
                    spacer(),
                    mini(ic::REFRESH, MUTED, 25., Some(Msg::RefreshDisks))
                ],
                scrollable(choices).direction(Direction::Horizontal(Scrollbar::new()))
            ]
            .spacing(7),
            STRONG,
            LINE,
            10.,
        )
        .padding(16)
        .width(Fill);
        let choose = row![
            label(
                root.map(|p| p.display().to_string())
                    .unwrap_or("Chọn thư mục dự án để phân tích.".into()),
                13.,
                FG,
                false
            ),
            spacer(),
            choice("Thêm thư mục", false, Msg::ChooseDisk),
            action(
                if self.busy(Disk) {
                    "Đang quét…"
                } else {
                    "Quét"
                },
                Msg::Disk
            )
        ]
        .spacing(12)
        .align_y(Alignment::Center);
        let mut list = column![available].spacing(12);
        if let Some(d) = selected {
            list = list.push(
                surface(
                    column![
                        progress_bar(0.0..=1.0, 1. - d.free as f32 / d.total as f32).girth(8),
                        label(
                            format!("{:.1} GB trống", d.free as f64 / 1e9),
                            16.,
                            FG,
                            true
                        )
                    ]
                    .spacing(12),
                    STRONG,
                    LINE,
                    8.,
                )
                .padding(16),
            )
        }
        let summary = self
            .output
            .get(&Disk)
            .map(AsRef::as_ref)
            .unwrap_or(if self.demo {
                "Bản mẫu không đọc ổ đĩa."
            } else {
                "Chưa có kết quả. Bấm Quét để bắt đầu."
            });
        list = list
            .push(surface(choose, PANEL, LINE, 10.).padding(15))
            .push(
                surface(
                    label(summary, 12.5, MUTED, false).font(Font::MONOSPACE),
                    STRONG,
                    LINE,
                    9.,
                )
                .padding(24)
                .width(Fill),
            );
        column![
            header,
            container(scrolling(list).height(Fill))
                .padding(18)
                .height(Fill),
            surface(
                label(
                    "Chỉ phân tích dung lượng. Không có tệp nào bị xóa.",
                    12.,
                    MUTED,
                    false
                ),
                STRONG,
                LINE,
                0.
            )
            .padding(14)
            .width(Fill)
        ]
        .into()
    }
}

impl App {
    pub(super) fn settings_view(&self) -> El<'_> {
        let heading = row![
            heading(ic::SETTINGS, "Cài đặt ứng dụng"),
            spacer(),
            mini(ic::CLOSE, MUTED, 36., Some(Msg::CloseTool))
        ]
        .align_y(Alignment::Center);
        let sections = [
            (ic::TUNE, "Giao diện & Hiển thị"),
            (ic::KEY, "Gói Pro & Tài khoản"),
            (ic::VERTICAL_SPLIT, "Thanh bên & Không gian"),
            (ic::LOCK_OUTLINE, "Bảo mật & Khởi động"),
            (ic::QUERY_STATS, "Thống kê & Chẩn đoán"),
        ];
        let mut menu = Column::new().spacing(12).width(211);
        for (i, (glyph, title)) in sections.iter().enumerate() {
            menu = menu.push(token(
                *glyph,
                *title,
                self.settings == i,
                Some(Msg::Settings(i)),
            ))
        }
        let mut panel = Column::new().spacing(14);
        match self.settings {
            0 => {
                panel = panel.push(
                    surface(
                        column![
                            label("Ngôn ngữ hiển thị", 13., FG, true),
                            label("Tiếng Việt", 13., GREEN, true)
                        ]
                        .spacing(13),
                        STRONG,
                        LINE,
                        9.,
                    )
                    .padding(17)
                    .width(Fill),
                );
                let mut palettes =
                    column![label("Giao diện màu sắc (Theme)", 13., FG, true)].spacing(11);
                for group in [
                    "Console",
                    "Cyber",
                    "Default",
                    "Clay Sáng",
                    "Clay Tối",
                    "Glass Sáng",
                    "Glass Tối",
                    "Pro Basic Sáng",
                    "Pro Basic Tối",
                ]
                .chunks(5)
                {
                    let mut row = Row::new().spacing(10);
                    for &name in group {
                        let active = name == "Console";
                        let light = name.contains("Sáng") || name == "Default";
                        let accent = if active {
                            BLUE
                        } else if name == "Cyber" {
                            iced::color!(0x00f5ff)
                        } else {
                            iced::color!(0x8174fd)
                        };
                        let preview = surface(
                            column![
                                surface(gap(8.), if light { LINE } else { MUTED }, NONE, 2.)
                                    .width(Fill),
                                row![
                                    surface(gap(10.), accent, NONE, 3.).width(Fill),
                                    surface(gap(10.), GREEN, NONE, 3.).width(Fill)
                                ]
                                .spacing(7)
                            ]
                            .spacing(7),
                            if light { Color::WHITE } else { BASE },
                            LINE,
                            7.,
                        )
                        .padding(11)
                        .width(Fill);
                        row = row.push(
                            surface(
                                column![
                                    preview,
                                    label(name, 11., if active { FG } else { MUTED }, true)
                                ]
                                .spacing(8),
                                HIGH,
                                if active { BLUE } else { LINE },
                                8.,
                            )
                            .padding(10)
                            .width(Fill),
                        )
                    }
                    if group.len() < 5 {
                        row = row.push(spacer())
                    }
                    palettes = palettes.push(row)
                }
                panel = panel
                    .push(surface(palettes, STRONG, LINE, 9.).padding(16))
                    .push(line(
                        "Bản Rust hiện hỗ trợ Console. Các mẫu màu khác chỉ để đối chiếu.",
                    ));
            }
            1 => panel = panel.push(self.account()),
            2 => {
                panel = panel.push(choice("Mở rộng thanh bên", self.wide, Msg::ExpandRail));
                for p in [
                    Git, Http, Monitor, Bundle, Ledger, Disk, Mail, Safe, Guard, Plan, Finance,
                    Prices,
                ] {
                    panel = panel
                        .push(choice(p.label(), self.pins.contains(&p), Msg::Pin(p)).width(Fill))
                }
            }
            3 => {
                panel = panel
                    .push(action("Két sắt", Msg::Go(Safe)))
                    .push(action("Khoá ứng dụng", Msg::Go(Guard)))
            }
            _ => panel = panel.push(line("AMC Rust · 0.1.0")).push(self.account()),
        }
        if self.busy(Account) {
            panel = panel.push(line("Đang xử lý…"))
        }
        if matches!(self.settings, 1 | 4)
            && let Some(s) = self.output.get(&Account)
        {
            panel = panel.push(line(cut(s, 24000)))
        }
        let content = row![menu, scrolling(panel).width(Fill).height(Fill)].spacing(29);
        container(
            surface(
                column![heading, divider(), content].spacing(15),
                PANEL,
                LINE,
                11.,
            )
            .padding(16)
            .height(Fill),
        )
        .padding(12)
        .into()
    }
}

impl App {
    pub(super) fn finance(&self) -> El<'_> {
        let signed = self.flow_session.is_some();
        let (name, host) = net::FLOW_ENV[self.flow_env];
        let title = row![
            heading(ic::ACCOUNT_BALANCE_WALLET, "FLOWFIN"),
            spacer(),
            btn(
                row![
                    label(name, 13., FG, true),
                    icon(ic::KEYBOARD_ARROW_DOWN, 15., MUTED)
                ]
                .spacing(9),
                (!signed).then_some(Msg::FlowEnv((self.flow_env + 1) % 3)),
                STRONG,
                YELLOW,
                7.
            )
            .padding([7, 12]),
            choice("Kiểm tra", false, Msg::FlowFetch("/health")).padding([6, 11]),
            mini(ic::CLOSE, FG, 33., Some(Msg::CloseTool))
        ]
        .spacing(10)
        .align_y(Alignment::Center);
        let output = self.output.get(&Finance).map(AsRef::as_ref).unwrap_or("");
        let status = if self.busy(Finance) {
            "Đang tải…"
        } else {
            output
        };
        let body: El = if signed {
            column![
                row![
                    action("Tổng quan", Msg::FlowFetch("/v1/bootstrap")),
                    action("Giao dịch", Msg::FlowFetch("/v1/transactions?limit=50")),
                    choice("Đăng xuất", false, Msg::FlowFetch("/v1/auth/logout"))
                ]
                .spacing(12),
                scrolling(label(cut(status, 24000), 12., FG, false).font(Font::MONOSPACE))
                    .height(Fill)
            ]
            .spacing(15)
            .into()
        } else {
            let mut form = column![
                label("Đăng nhập FlowFin", 15., FG, true),
                label(format!("{host}/v1"), 11., MUTED, false).font(Font::MONOSPACE)
            ]
            .spacing(12)
            .width(380);
            for (key, hint) in [
                (Field::FlowEmail, "Email"),
                (Field::FlowPassword, "Mật khẩu"),
            ] {
                let field = text_input(hint, self.value(key))
                    .style(entry_style)
                    .size(13)
                    .padding(13)
                    .secure(key == Field::FlowPassword);
                form = form.push(if self.demo {
                    field
                } else {
                    field.on_input(move |v| Msg::Type(key, v))
                })
            }
            form = form
                .push(
                    btn(
                        container(label("Đăng nhập", 13., BASE, true))
                            .center_x(Fill)
                            .center_y(31),
                        (!self.demo && !self.busy(Finance)).then_some(Msg::FlowSignIn),
                        BLUE,
                        NONE,
                        7.,
                    )
                    .width(Fill),
                )
                .push(label(cut(status, 220), 12., MUTED, false));
            container(form).center(Fill).into()
        };
        container(
            surface(
                column![title, body].spacing(10),
                iced::color!(0x1e2430),
                LINE,
                9.,
            )
            .padding(15)
            .height(Fill)
            .width(Fill),
        )
        .padding(10)
        .into()
    }
}
