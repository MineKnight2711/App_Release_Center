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
            let mut tickets = self
                .board
                .tickets
                .iter()
                .filter(|t| {
                    t.status == status
                        && (self.filters[0] == 0 || t.kind + 1 == self.filters[0])
                        && (self.filters[1] == 0 || t.priority + 1 == self.filters[1])
                        && (t.title.to_lowercase().contains(&needle)
                            || t.body.to_lowercase().contains(&needle)
                            || format!("#{}", t.number).contains(&needle))
                })
                .collect::<Vec<_>>();
            match self.filters[2] {
                1 => tickets.sort_by_key(|t| t.priority),
                2 => tickets.sort_by_key(|t| t.number),
                _ => {}
            }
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
                        format!(
                            "#{}  {} · {}   {}",
                            ticket.number,
                            store::PRIORITIES[ticket.priority],
                            store::TYPES[ticket.kind],
                            ticket.title
                        ),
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
        let mut filters = Row::new().spacing(8);
        for (index, name) in [
            ["Loại", "Task", "Kế hoạch", "Ghi chú"][self.filters[0]],
            ["Ưu tiên", "P0", "P1", "P2", "P3"][self.filters[1]],
            ["Sắp thứ tự", "Ưu tiên cao", "Cũ nhất"][self.filters[2]],
        ]
        .iter()
        .enumerate()
        {
            filters = filters.push(
                btn(
                    row![
                        label(
                            *name,
                            12.,
                            if self.filters[index] == 0 { FG } else { BLUE },
                            true
                        ),
                        icon(ic::KEYBOARD_ARROW_DOWN, 14., MUTED)
                    ]
                    .spacing(8),
                    Some(Msg::BoardFilter(index)),
                    PANEL,
                    BORDER,
                    7.,
                )
                .padding([6, 11]),
            );
        }
        content = content.push(
            filters.push(
                btn(
                    label("Xóa lọc", 12., FG, false),
                    Some(Msg::ClearFilters),
                    PANEL,
                    BORDER,
                    7.,
                )
                .padding([6, 11]),
            ),
        );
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
        let tabs = row![
            surface(
                row![
                    icon(ic::TERMINAL, 16., BLUE),
                    label("Máy tính", 12., BLUE, true)
                ]
                .spacing(6),
                BLUE.scale_alpha(0.14),
                BLUE.scale_alpha(0.45),
                6.
            )
            .padding([9, 15]),
            icon(ic::BATTERY_0_BAR, 16., FAINT),
            label("Thiết bị di động", 12., FAINT, false)
        ]
        .align_y(Alignment::Center)
        .spacing(10);
        let header = surface(column![title, tabs].spacing(12), PANEL, LINE, 0.).padding([11, 16]);
        let root = self
            .scan_path
            .as_ref()
            .or_else(|| self.project.as_ref().map(|p| &p.path));
        let selected = root
            .and_then(|p| {
                self.drives
                    .iter()
                    .filter(|d| p.starts_with(&d.root))
                    .max_by_key(|d| d.root.components().count())
            })
            .or_else(|| self.demo.then(|| self.drives.first()).flatten());
        let disk_size = |bytes: u64| {
            if bytes >= 1099511627776 {
                format!("{:.1} TB", bytes as f64 / 1099511627776.)
            } else {
                format!("{:.1} GB", bytes as f64 / 1073741824.)
            }
        };
        let meter = |d: &tools::Drive, thickness: f32| {
            let used = 1. - d.free as f32 / d.total.max(1) as f32;
            let color = if used >= 0.9 {
                iced::color!(0xe5556e)
            } else if used >= 0.8 {
                iced::color!(0xe0a73b)
            } else {
                BLUE
            };
            progress_bar(0.0..=1.0, used)
                .girth(thickness)
                .style(move |_| iced::widget::progress_bar::Style {
                    background: LINE.into(),
                    bar: color.into(),
                    border: edge(NONE, 5.),
                })
        };
        let mut choices = Row::new().spacing(10);
        for drive in &self.drives {
            let on = selected.is_some_and(|d| drive.root == d.root);
            let root = drive.root.display().to_string();
            let name = if cfg!(windows) {
                format!("Ổ {}", root.trim_end_matches('\\'))
            } else {
                root
            };
            let status = column![
                row![
                    icon(ic::VIEW_AGENDA, 14., if on { BLUE } else { MUTED }),
                    label(cut(&name, 20), 13., FG, true)
                ]
                .spacing(6),
                meter(drive, 5.),
                row![
                    label(
                        format!("{} trống", disk_size(drive.free)),
                        12.,
                        if drive.free < drive.total / 10 {
                            iced::color!(0xe5556e)
                        } else {
                            FG
                        },
                        true
                    ),
                    spacer(),
                    label(format!("/ {}", disk_size(drive.total)), 12., MUTED, false)
                ]
            ]
            .spacing(7);
            choices = choices.push(
                btn(
                    status,
                    Some(Msg::DiskPath(Some(drive.root.clone()))),
                    if on { HIGH } else { PANEL },
                    if on { BLUE } else { LINE },
                    10.,
                )
                .padding(12)
                .width(222),
            );
        }
        let os = if cfg!(windows) {
            "Windows"
        } else if cfg!(target_os = "macos") {
            "macOS"
        } else {
            "Linux"
        };
        let available = shaded(
            column![
                row![
                    icon(ic::VIEW_AGENDA, 15., MUTED),
                    label(
                        format!("Chọn ổ đĩa {os} ({} ổ)", self.drives.len()),
                        13.,
                        FG,
                        true
                    ),
                    spacer(),
                    btn(
                        row![
                            icon(ic::REFRESH, 15., BLUE),
                            label("Làm mới ổ", 12., BLUE, false)
                        ]
                        .spacing(6),
                        (!self.demo).then_some(Msg::RefreshDisks),
                        NONE,
                        NONE,
                        6.
                    )
                ]
                .spacing(8)
                .align_y(Alignment::Center),
                scrollable(choices).direction(Direction::Horizontal(Scrollbar::hidden()))
            ]
            .spacing(12),
            PANEL,
            STRONG,
            LINE,
            10.,
        )
        .padding(15)
        .width(Fill);
        let mut list = column![available].spacing(12);
        if let Some(d) = selected {
            list = list.push(
                shaded(
                    column![
                        meter(d, 10.),
                        row![
                            label(format!("{} trống", disk_size(d.free)), 16., FG, true),
                            label(
                                format!(
                                    "{} · đã dùng {} / {}",
                                    d.root.display(),
                                    disk_size(d.total.saturating_sub(d.free)),
                                    disk_size(d.total)
                                ),
                                12.,
                                MUTED,
                                false
                            )
                        ]
                        .spacing(12)
                        .align_y(Alignment::Center)
                    ]
                    .spacing(16),
                    PANEL,
                    STRONG,
                    LINE,
                    9.,
                )
                .padding(15)
                .width(Fill),
            );
        }
        let path = root
            .map(|p| p.display().to_string())
            .unwrap_or("Chọn thư mục dự án để phân tích.".into());
        let choose = row![
            column![
                surface(
                    column![
                        label("Thư mục quét", 10., MUTED, false),
                        label(path, 13., FG, true).font(Font::MONOSPACE)
                    ],
                    STRONG,
                    LINE,
                    8.
                )
                .padding([5, 13])
                .width(Fill),
                label(
                    "Quét tệp và thư mục con. Bỏ qua đường dẫn liên kết.",
                    12.,
                    MUTED,
                    false
                )
            ]
            .spacing(6)
            .width(Fill),
            column![
                row![
                    icon(ic::TASK_ALT, 17., BLUE),
                    label("Quét sâu", 13., FG, false)
                ]
                .spacing(8),
                row![
                    btn(
                        row![
                            icon(ic::FOLDER, 16., FG),
                            label("Thêm thư mục", 12., FG, true)
                        ]
                        .spacing(8),
                        (!self.demo && !self.busy(Disk)).then_some(Msg::ChooseDisk),
                        STRONG,
                        LINE,
                        7.
                    )
                    .padding([8, 14]),
                    btn(
                        row![
                            icon(ic::SEARCH, 16., BASE),
                            label(
                                if self.busy(Disk) {
                                    "Đang quét…"
                                } else {
                                    "Quét"
                                },
                                12.,
                                BASE,
                                true
                            )
                        ]
                        .spacing(8),
                        (!self.demo && !self.busy(Disk)).then_some(Msg::Disk),
                        BLUE,
                        NONE,
                        7.
                    )
                    .padding([8, 16])
                ]
                .spacing(10)
            ]
            .align_x(Alignment::End)
            .spacing(12)
        ]
        .spacing(16)
        .align_y(Alignment::Center);
        let result: El = if let Some(v) = self.output.get(&Disk) {
            label(v.as_ref(), 12.5, FG, false)
                .font(Font::MONOSPACE)
                .into()
        } else {
            container(label(
                if self.demo {
                    "Dữ liệu mẫu. Bản thử không đọc ổ đĩa thật."
                } else if self.busy(Disk) {
                    "Đang phân tích dung lượng…"
                } else {
                    "Chưa có kết quả. Bấm Quét để bắt đầu."
                },
                13.,
                MUTED,
                false,
            ))
            .center_x(Fill)
            .into()
        };
        list = list
            .push(
                shaded(choose, PANEL, STRONG, LINE, 10.)
                    .padding(15)
                    .width(Fill),
            )
            .push(gap(16.))
            .push(
                shaded(result, PANEL, STRONG, LINE, 9.)
                    .padding(34)
                    .width(Fill),
            );
        column![
            header,
            container(scrolling(list).height(Fill))
                .padding([16, 20])
                .height(Fill),
            surface(
                row![
                    label(
                        "Chỉ phân tích dung lượng. Không có tệp nào bị xóa.",
                        12.,
                        MUTED,
                        false
                    ),
                    spacer(),
                    btn(
                        row![
                            icon(ic::CLEANING_SERVICES, 16., FAINT),
                            label("Dọn đã chọn", 12., FAINT, true)
                        ]
                        .spacing(7),
                        None,
                        HIGH,
                        LINE,
                        6.
                    )
                    .padding([8, 16])
                ]
                .align_y(Alignment::Center),
                STRONG,
                LINE,
                0.
            )
            .padding([12, 20])
            .width(Fill)
        ]
        .into()
    }
}

impl App {
    pub(super) fn settings_title(&self) -> &'static str {
        [
            "Giao diện & Hiển thị",
            "Gói Pro & Tài khoản",
            "Thanh bên & Không gian",
            "Bảo mật & Khởi động",
            "Thống kê & Chẩn đoán",
        ][self.settings]
    }
    pub(super) fn settings_view(&self) -> El<'_> {
        let heading = row![
            surface(
                container(icon(ic::SETTINGS, 18., BLUE)).center(34),
                BLUE.scale_alpha(0.14),
                BLUE.scale_alpha(0.42),
                8.
            ),
            column![
                label("Cài đặt ứng dụng", 15., FG, true),
                label(self.settings_title(), 12., MUTED, false)
            ]
            .spacing(2),
            spacer(),
            btn(
                container(icon(ic::CLOSE, 17., FG)).center(38),
                Some(Msg::CloseTool),
                STRONG,
                LINE,
                8.
            )
        ]
        .spacing(12)
        .align_y(Alignment::Center);
        let sections = [
            (
                ic::TUNE,
                "Giao diện & Hiển thị",
                "Ngôn ngữ, theme, mặt kính &…",
            ),
            (
                ic::KEY,
                "Gói Pro & Thanh toán",
                "Trạng thái Pro và tài khoản",
            ),
            (
                ic::VERTICAL_SPLIT,
                "Thanh bên & Không gian",
                "Thanh trái, công cụ ghim & cột",
            ),
            (
                ic::LOCK_OUTLINE,
                "Bảo mật & Khởi động",
                "Khoá ứng dụng & tự khởi động",
            ),
            (
                ic::QUERY_STATS,
                "Thống kê & Chẩn đoán",
                "Chia sẻ dữ liệu & dashboard",
            ),
        ];
        let mut menu = Column::new().spacing(8).width(211);
        for (i, (glyph, title, hint)) in sections.iter().enumerate() {
            let active = self.settings == i;
            menu = menu.push(
                btn(
                    row![
                        icon(*glyph, 17., if active { BLUE } else { MUTED }),
                        column![
                            label(*title, 12., if active { FG } else { MUTED }, active),
                            label(*hint, 10.4, MUTED, false)
                        ]
                        .spacing(3)
                    ]
                    .align_y(Alignment::Center)
                    .spacing(9),
                    Some(Msg::Settings(i)),
                    if active { BLUE.scale_alpha(0.13) } else { NONE },
                    if active { BLUE.scale_alpha(0.45) } else { NONE },
                    9.,
                )
                .width(Fill)
                .padding([11, 12]),
            )
        }
        let mut panel = Column::new().spacing(16).width(Fill).max_width(920);
        match self.settings {
            0 => {
                panel = panel.push(
                    shaded(
                        column![
                            row![
                                label("Ngôn ngữ hiển thị", 13.5, FG, true),
                                icon(ic::HELP_OUTLINE, 14., MUTED)
                            ]
                            .spacing(7),
                            row![
                                surface(
                                    row![
                                        icon(ic::PUBLIC, 15., FG),
                                        label("Tiếng Việt", 12.5, FG, false)
                                    ]
                                    .spacing(8),
                                    iced::color!(0x1d332a),
                                    LINE,
                                    7.
                                )
                                .padding([7, 11]),
                                surface(
                                    row![
                                        icon(ic::PUBLIC, 15., BLUE),
                                        label("English", 12.5, MUTED, false)
                                    ]
                                    .spacing(8),
                                    PANEL,
                                    BORDER,
                                    7.
                                )
                                .padding([7, 11])
                            ]
                            .spacing(9)
                        ]
                        .spacing(11),
                        STRONG,
                        PANEL,
                        LINE,
                        9.,
                    )
                    .padding(17)
                    .width(Fill),
                );
                let mut palettes = column![
                    row![
                        label("Giao diện màu sắc (Theme)", 13.5, FG, true),
                        icon(ic::HELP_OUTLINE, 14., MUTED)
                    ]
                    .spacing(7)
                ]
                .spacing(10);
                let mut themes = Row::new().spacing(10);
                for (id, name) in [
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
                .iter()
                .enumerate()
                {
                    let active = id == 0;
                    let light = name.contains("Sáng") || id == 2;
                    let accent = match id {
                        0 => BLUE,
                        1 => iced::color!(0x00f5ff),
                        2 | 7 | 8 => {
                            if light {
                                BASE
                            } else {
                                FG
                            }
                        }
                        3 | 4 => iced::color!(0x5779fa),
                        _ => INFO,
                    };
                    let other = match id {
                        1 => iced::color!(0x74ff00),
                        3..=6 => iced::color!(0x9e84ff),
                        _ => GREEN,
                    };
                    let panel_bg = if light {
                        Color::WHITE
                    } else if id == 8 {
                        iced::color!(0x050505)
                    } else {
                        BASE
                    };
                    let preview = surface(
                        row![
                            surface(
                                space(),
                                if light {
                                    iced::color!(0xe1e4ec)
                                } else {
                                    STRONG
                                },
                                NONE,
                                4.
                            )
                            .height(Fill)
                            .width(17),
                            surface(
                                column![
                                    surface(gap(6.), if light { LINE } else { MUTED }, NONE, 3.)
                                        .width(52),
                                    row![
                                        surface(gap(9.), accent, NONE, 3.).width(29),
                                        surface(gap(9.), other, NONE, 3.).width(23)
                                    ]
                                    .spacing(5)
                                ]
                                .spacing(6),
                                if light { Color::WHITE } else { PANEL },
                                if id == 1 { accent } else { LINE },
                                5.
                            )
                            .padding([5, 7])
                            .height(Fill)
                            .width(Fill)
                        ]
                        .spacing(5),
                        panel_bg,
                        LINE,
                        7.,
                    )
                    .padding(6)
                    .height(52)
                    .width(Fill);
                    let glyph = match id {
                        0 => ic::VERTICAL_SPLIT,
                        1 => ic::AUTO_AWESOME,
                        2 => ic::SETTINGS,
                        3..=6 => ic::WIDGETS,
                        _ => ic::DASHBOARD,
                    };
                    let mut bottom = row![
                        icon(glyph, 13., if active { BLUE } else { MUTED }),
                        label(*name, 11., FG, true),
                        spacer()
                    ]
                    .spacing(4)
                    .align_y(Alignment::Center);
                    if active {
                        bottom = bottom.push(icon(ic::TASK_ALT, 15., BLUE))
                    } else if id >= 3 {
                        bottom = bottom.push(
                            surface(label("PRO", 8., FG, true), iced::color!(0xb44382), NONE, 6.)
                                .padding([1, 4]),
                        )
                    }
                    themes = themes.push(
                        surface(
                            column![preview, bottom].spacing(7),
                            if active {
                                BLUE.scale_alpha(0.14)
                            } else {
                                STRONG
                            },
                            if active { BLUE } else { LINE },
                            9.,
                        )
                        .width(160)
                        .padding(9),
                    );
                }
                palettes = palettes.push(themes.wrap());
                panel = panel.push(
                    shaded(palettes, STRONG, PANEL, LINE, 9.)
                        .padding(16)
                        .width(Fill),
                );
                let mut effects = column![
                    row![
                        label("Hiệu ứng mặt kính (Glassmorphism)", 13.5, FG, true),
                        icon(ic::HELP_OUTLINE, 14., MUTED)
                    ]
                    .spacing(7),
                    surface(
                        row![
                            icon(ic::AUTO_AWESOME, 16., BLUE),
                            label("Xem trước giao diện kính", 12., FG, true),
                            btn(
                                label("Glass Sáng", 12., FG, false),
                                Some(Msg::GlassPreview(true)),
                                PANEL,
                                LINE,
                                7.
                            )
                            .padding([6, 14]),
                            btn(
                                label("Glass Tối", 12., FG, false),
                                Some(Msg::GlassPreview(false)),
                                PANEL,
                                LINE,
                                7.
                            )
                            .padding([6, 14])
                        ]
                        .align_y(Alignment::Center)
                        .spacing(9),
                        BLUE.scale_alpha(0.13),
                        BLUE.scale_alpha(0.4),
                        8.
                    )
                    .padding(11)
                    .width(Fill),
                ]
                .spacing(13);
                for (index, title) in ["Độ trong suốt mặt kính", "Độ bóng mặt kính"]
                    .iter()
                    .enumerate()
                {
                    let n = self.glass[index];
                    effects = effects
                        .push(label(format!("{title} · {n}%"), 13., FG, true))
                        .push(
                            row![
                                btn(
                                    container(label("−", 16., FG, false)).center(38),
                                    Some(Msg::GlassLevel(index, n.saturating_sub(1))),
                                    STRONG,
                                    LINE,
                                    7.
                                ),
                                iced::widget::slider(0..=100, n, move |v| Msg::GlassLevel(
                                    index, v
                                ))
                                .width(Fill),
                                btn(
                                    container(label("+", 16., FG, false)).center(38),
                                    Some(Msg::GlassLevel(index, (n + 1).min(100))),
                                    STRONG,
                                    LINE,
                                    7.
                                )
                            ]
                            .spacing(24)
                            .align_y(Alignment::Center),
                        );
                }
                let tint = if self.glass_light { Color::WHITE } else { BASE };
                let glass = shaded(
                    label(
                        "Bản xem trước · Ứng dụng đang dùng Console",
                        12.,
                        if self.glass_light && self.glass[0] > 50 {
                            BASE
                        } else {
                            FG
                        },
                        true,
                    ),
                    tint.scale_alpha(self.glass[0] as f32 / 100.),
                    BLUE.scale_alpha(self.glass[1] as f32 / 100.),
                    BORDER,
                    12.,
                )
                .padding(20)
                .width(Fill);
                panel = panel.push(
                    shaded(effects.push(glass), STRONG, PANEL, LINE, 9.)
                        .padding(16)
                        .width(Fill),
                );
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
        let content = row![
            surface(menu, iced::color!(0x1e2430), LINE, 0.)
                .padding(14)
                .height(Fill),
            scrolling(container(panel).padding(20))
                .width(Fill)
                .height(Fill)
        ];
        container(
            surface(
                column![container(heading).padding([12, 18]), divider(), content],
                PANEL,
                LINE,
                11.,
            )
            .height(Fill),
        )
        .padding(14)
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
