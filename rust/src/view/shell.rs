use super::*;
use iced::widget::column;

const GROUPS: [(&str, char, &[Page]); 3] = [
    (
        "Phát triển & API",
        ic::NEWSPAPER,
        &[Git, Http, Monitor, Bundle, Ledger],
    ),
    (
        "Hệ thống & Bảo mật",
        ic::SECURITY,
        &[Disk, Mail, Safe, Guard],
    ),
    (
        "Công việc & Tiện ích",
        ic::DASHBOARD,
        &[Plan, Finance, Prices],
    ),
];
impl Page {
    fn info(self) -> (char, &'static str, &'static str, Color) {
        match self {
            Projects => (ic::WORKSPACES, "Dự án", "", BLUE),
            Tools => (ic::GRID_VIEW, "Công cụ", "", BLUE),
            Account => (ic::SETTINGS, "Cài đặt", "", MUTED),
            Git => (
                ic::ACCOUNT_TREE,
                "Git",
                "Quản lý 21 repo, diff, PR & dọn khi tạm dừng",
                BLUE,
            ),
            Http => (ic::API, "API Tool", "HTTP client & collection", BLUE),
            Monitor => (
                ic::QUERY_STATS,
                "Monitor",
                "Giám sát dịch vụ & endpoint",
                BLUE,
            ),
            Bundle => (ic::FACT_CHECK, "AAB", "Soi chữ ký, env & cài thử AAB", BLUE),
            Ledger => (
                ic::TROUBLESHOOT,
                "Sổ lỗi",
                "Thống kê loại lỗi build/upload, lịch sử tự sửa và rollback",
                BLUE,
            ),
            Disk => (
                ic::CLEANING_SERVICES,
                "Dọn dẹp",
                "Dọn macOS / Windows, Android & ảnh trùng",
                GREEN,
            ),
            Mail => (
                ic::MARK_EMAIL_UNREAD,
                "Hộp thư",
                "Quét IMAP & xoá thư rác",
                GREEN,
            ),
            Safe => (
                ic::LOCK_OUTLINE,
                "Két sắt",
                "Mật khẩu, API key & file mã hoá",
                GREEN,
            ),
            Guard => (
                ic::APP_BLOCKING,
                "Khoá ứng dụng",
                "Khoá ứng dụng bằng mật khẩu",
                GREEN,
            ),
            Plan => (ic::VIEW_KANBAN, "Plan", "Kanban, ghi chú & nhắc hẹn", INFO),
            Finance => (
                ic::ACCOUNT_BALANCE_WALLET,
                "FlowFin",
                "Ví, ngân sách & giao dịch",
                INFO,
            ),
            Prices => (
                ic::MONETIZATION_ON,
                "Vàng/Xăng",
                "Giá vàng SJC & xăng Petrolimex",
                INFO,
            ),
            Hash => (ic::FACT_CHECK, "SHA-256", "Kiểm tra tệp", BLUE),
        }
    }
}
impl App {
    pub fn view(&self, id: window::Id) -> El<'_> {
        if id != self.main {
            return if self.shown {
                self.widget()
            } else {
                space().into()
            };
        }
        responsive(move |size| {
            let body = match self.page {
                Projects => self.projects(size),
                Tools | Ledger => self.catalog(size),
                Prices => self.market(),
                Http | Monitor | Bundle | Git => self.developer(),
                Plan if self.project.is_some() => self.kanban(),
                Disk => self.disks(),
                Account => self.settings_view(),
                Finance => self.finance(),
                Safe | Mail | Guard => self.personal(),
                _ => self.other(),
            };
            let shell = column![
                self.header(size),
                row![self.rail(), container(body).width(Fill).height(Fill)].height(Fill),
                self.footer()
            ];
            let main = shaded(shell, iced::color!(0x181d27), BASE, NONE, 0.)
                .width(Fill)
                .height(Fill);
            if self.page == Ledger {
                let overlay = surface(self.ledger(), Color::BLACK.scale_alpha(0.55), NONE, 0.)
                    .padding([52, 28])
                    .center(Fill);
                iced::widget::stack![main, iced::widget::opaque(overlay)].into()
            } else {
                main.into()
            }
        })
        .into()
    }
    fn header(&self, size: Size) -> El<'_> {
        static LOGO: std::sync::LazyLock<image::Handle> = std::sync::LazyLock::new(|| {
            image::Handle::from_bytes(
                include_bytes!("../../../assets/images/amc_logo.png").as_slice(),
            )
        });
        let page = if self.page == Ledger {
            Tools
        } else {
            self.page
        };
        let project = page == Projects;
        let mut head = row![
            image(LOGO.clone()).width(29).height(29).border_radius(7.),
            label("AMC", 14., FG, true),
            btn(
                container(icon(
                    ic::VERTICAL_SPLIT,
                    17.,
                    if self.left && project { BLUE } else { MUTED }
                ))
                .center(34),
                Some(Msg::ToggleLeft),
                if project {
                    BLUE.scale_alpha(0.13)
                } else {
                    NONE
                },
                if project {
                    BLUE.scale_alpha(0.65)
                } else {
                    LINE
                },
                8.
            )
        ]
        .align_y(Alignment::Center)
        .spacing(8);
        if size.width >= 1110. {
            let crumb = if project {
                let (name, version) = if let Some(p) = &self.project {
                    (
                        p.path
                            .file_name()
                            .unwrap_or_default()
                            .to_string_lossy()
                            .into_owned(),
                        p.version.clone(),
                    )
                } else {
                    ("Dự án".into(), String::new())
                };
                row![
                    icon(ic::FOLDER, 14., BLUE),
                    label(cut(&name, 17), 12., FG, true),
                    label(cut(&version, 14), 11., MUTED, false)
                ]
            } else {
                row![
                    icon(ic::ARROW_BACK, 12., MUTED),
                    label(
                        if page == Account {
                            "Cài đặt"
                        } else {
                            "Dự án"
                        },
                        11.,
                        MUTED,
                        false
                    ),
                    icon(ic::CHEVRON_RIGHT, 11., MUTED),
                    icon(
                        if page == Account {
                            ic::SETTINGS
                        } else {
                            page.info().0
                        },
                        13.,
                        BLUE
                    ),
                    label(
                        if page == Account {
                            self.settings_title()
                        } else {
                            page.label()
                        },
                        12.,
                        FG,
                        true
                    )
                ]
            };
            head = head.push(
                btn(
                    crumb.align_y(Alignment::Center).spacing(6),
                    Some(Msg::Go(Projects)),
                    STRONG,
                    LINE,
                    7.,
                )
                .padding([6, 10]),
            )
        }
        head = head
            .push(spacer())
            .push(
                btn(
                    row![
                        icon(ic::SEARCH, 17., BLUE),
                        label("Tìm lệnh, dự án, lane...", 12., MUTED, false),
                        spacer(),
                        surface(label("Ctrl+K", 10.5, FG, true), STRONG, BORDER, 4.)
                            .padding([3, 7])
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                    Some(Msg::Palette),
                    STRONG,
                    BORDER,
                    8.,
                )
                .padding([7, 10])
                .width((size.width - 840.).clamp(225., 460.)),
            )
            .push(spacer());
        if size.width > 1040. {
            head = head
                .push(
                    btn(
                        row![
                            icon(ic::ROCKET_LAUNCH, 17., BASE),
                            label("Chạy release", 12., BASE, true)
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        Some(Msg::Flow(3)),
                        BLUE,
                        NONE,
                        8.,
                    )
                    .padding([7, 15]),
                )
                .push(
                    surface(
                        label(
                            if self.busy(Projects) {
                                "●  Đang chạy"
                            } else {
                                "●  Chờ"
                            },
                            12.,
                            FG,
                            true,
                        ),
                        STRONG,
                        LINE,
                        16.,
                    )
                    .padding([6, 11]),
                )
        }
        head = head
            .push(
                btn(
                    row![
                        icon(ic::KEY, 18., YELLOW),
                        label("AMC", 12., FG, true),
                        surface(
                            label(
                                if self.demo {
                                    "MẪU"
                                } else if self.token.is_empty() {
                                    "LOCAL"
                                } else {
                                    "ID"
                                },
                                9.,
                                FG,
                                true
                            ),
                            iced::color!(0xa54793),
                            NONE,
                            8.
                        )
                        .padding([2, 6]),
                        icon(ic::KEYBOARD_ARROW_DOWN, 14., YELLOW)
                    ]
                    .align_y(Alignment::Center)
                    .spacing(6),
                    Some(Msg::Settings(1)),
                    iced::color!(0x36272a),
                    YELLOW,
                    18.,
                )
                .padding([6, 10]),
            )
            .push(btn(
                container(icon(
                    ic::SETTINGS,
                    17.,
                    if page == Account { BLUE } else { MUTED },
                ))
                .center(34),
                Some(Msg::Go(Account)),
                if page == Account {
                    BLUE.scale_alpha(0.14)
                } else {
                    NONE
                },
                if page == Account {
                    BLUE.scale_alpha(0.5)
                } else {
                    NONE
                },
                8.,
            ))
            .push(btn(
                container(icon(ic::TUNE, 18., if project { BLUE } else { MUTED })).center(34),
                Some(Msg::ToggleRight),
                if project {
                    BLUE.scale_alpha(0.13)
                } else {
                    NONE
                },
                if project {
                    BLUE.scale_alpha(0.65)
                } else {
                    LINE
                },
                8.,
            ));
        surface(head, STRONG, LINE, 0.)
            .padding([0, 14])
            .center_y(52)
            .width(Fill)
            .into()
    }
    fn rail(&self) -> El<'_> {
        let item = |p: Page| {
            let active = self.page == p || (self.page == Ledger && p == Tools);
            let (symbol, name, _, color) = p.info();
            let sym = match (p, active) {
                (Projects, true) => ic::WORKSPACES_FILL,
                (Tools, true) => ic::GRID_VIEW_FILL,
                _ => symbol,
            };
            let glyph = icon(
                sym,
                19.,
                if active {
                    BLUE
                } else if p == Projects || p == Tools {
                    MUTED
                } else {
                    color
                },
            );
            let title = label(
                if self.wide { p.label() } else { name },
                if self.wide { 12.5 } else { 10.5 },
                if active { BLUE } else { MUTED },
                active,
            );
            let inner: El = if self.wide {
                row![glyph, title]
                    .spacing(10)
                    .align_y(Alignment::Center)
                    .into()
            } else {
                column![glyph, title]
                    .align_x(Alignment::Center)
                    .spacing(2)
                    .into()
            };
            btn(
                container(inner).center_x(Fill).center_y(45),
                Some(Msg::Go(p)),
                if active { BLUE.scale_alpha(0.2) } else { NONE },
                if active { BLUE.scale_alpha(0.68) } else { NONE },
                10.,
            )
            .width(Fill)
        };
        let section = |s| {
            container(
                column![gap(5.), divider(), gap(4.), label(s, 9., FAINT, true)]
                    .align_x(Alignment::Center),
            )
            .padding([0, 9])
            .width(Fill)
        };
        let mut list = column![item(Projects), item(Tools), section("GHIM")].spacing(2);
        for &p in &self.pins {
            list = list.push(item(p))
        }
        let mut open = false;
        for &p in &self.opened {
            if !self.pins.contains(&p) {
                if !open {
                    list = list.push(section("ĐANG MỞ"));
                    open = true;
                }
                list = list.push(item(p));
            }
        }
        let toggle = btn(
            container(
                column![
                    icon(
                        if self.wide {
                            ic::KEYBOARD_DOUBLE_ARROW_LEFT
                        } else {
                            ic::KEYBOARD_DOUBLE_ARROW_RIGHT
                        },
                        18.,
                        MUTED
                    ),
                    label(
                        if self.wide {
                            "Thu gọn"
                        } else {
                            "Mở rộng"
                        },
                        10.5,
                        MUTED,
                        false
                    )
                ]
                .spacing(3)
                .align_x(Alignment::Center),
            )
            .center_x(Fill)
            .center_y(45),
            Some(Msg::ExpandRail),
            NONE,
            NONE,
            8.,
        );
        surface(
            column![
                scrolling(list).height(Fill),
                divider(),
                item(Account),
                toggle
            ]
            .spacing(3),
            STRONG,
            LINE,
            0.,
        )
        .padding([6, 5])
        .width(if self.wide { 216 } else { 86 })
        .height(Fill)
        .into()
    }
    fn footer(&self) -> El<'_> {
        let status = if self.busy(Projects) {
            "Đang xử lý"
        } else {
            "Sẵn sàng"
        };
        surface(
            row![
                surface(
                    container(icon(ic::BATTERY_0_BAR, 17., MUTED)).center(34),
                    HIGH,
                    BORDER,
                    6.
                ),
                column![
                    row![
                        label(status, 11., MUTED, true),
                        spacer(),
                        label(
                            if self.busy(Projects) {
                                "ĐANG CHẠY"
                            } else {
                                "SẴN SÀNG    |    0%"
                            },
                            10.5,
                            MUTED,
                            true
                        )
                    ],
                    surface(gap(12.), STRONG, FAINT, 4.).width(Fill).height(14)
                ]
                .spacing(5)
            ]
            .spacing(12)
            .align_y(Alignment::Center),
            STRONG,
            BORDER,
            0.,
        )
        .padding([0, 16])
        .center_y(58)
        .width(Fill)
        .into()
    }
    fn card(&self, p: Page) -> El<'_> {
        let (glyph, _, desc, c) = p.info();
        let pin = self.pins.contains(&p);
        let title = if p == Plan {
            "Plan Studio · Công việc"
        } else {
            p.label()
        };
        let inner = column![
            row![
                surface(
                    container(icon(glyph, 17., c)).center(34),
                    c.scale_alpha(0.14),
                    c.scale_alpha(0.48),
                    8.
                ),
                label(title, 13., FG, true),
                spacer(),
                mini(
                    if pin { ic::PUSH_PIN_FILL } else { ic::PUSH_PIN },
                    if pin { BLUE } else { MUTED },
                    22.,
                    Some(Msg::Pin(p))
                )
            ]
            .spacing(10)
            .align_y(Alignment::Center),
            label(desc, 12., MUTED, false)
        ]
        .spacing(9);
        btn(
            inner,
            Some(Msg::Go(p)),
            if pin { HIGH } else { PANEL },
            if pin { BLUE } else { LINE },
            9.,
        )
        .padding(13)
        .height(110)
        .width(Fill)
        .into()
    }
    fn catalog(&self, size: Size) -> El<'_> {
        let needle = self.value(Field::Search).trim().to_lowercase();
        let inner_width = size.width - if self.wide { 272. } else { 142. };
        let cols = if inner_width >= 1060. {
            4
        } else if inner_width >= 760. {
            3
        } else if inner_width >= 460. {
            2
        } else {
            1
        };
        let search = surface(
            row![
                icon(ic::SEARCH, 16., MUTED),
                text_input("Tìm công cụ...", self.value(Field::Search))
                    .id("tool-search")
                    .on_input(|s| Msg::Type(Field::Search, s))
                    .size(14)
                    .width(Fill)
                    .padding(9)
                    .style(entry_style)
            ]
            .align_y(Alignment::Center)
            .spacing(8),
            STRONG,
            LINE,
            8.,
        )
        .width(240)
        .padding([0, 10]);
        let back = btn(
            row![
                icon(ic::ARROW_BACK, 16., FG),
                label("Về Dự án", 12., FG, true)
            ]
            .spacing(8),
            Some(Msg::Go(Projects)),
            STRONG,
            LINE,
            8.,
        )
        .padding([8, 14]);
        let mut list = column![
            row![
                heading(ic::GRID_VIEW_FILL, "TRUNG TÂM CÔNG CỤ"),
                surface(label("12", 11., MUTED, true), STRONG, LINE, 12.).padding([3, 9]),
                spacer(),
                search,
                back
            ]
            .spacing(10)
            .align_y(Alignment::Center),
            gap(14.),
            divider()
        ];
        for (i, (name, glyph, items)) in GROUPS.iter().enumerate() {
            let visible = items
                .iter()
                .copied()
                .filter(|p| {
                    format!("{} {} {}", p.label(), p.info().1, p.info().2)
                        .to_lowercase()
                        .contains(&needle)
                })
                .collect::<Vec<_>>();
            if visible.is_empty() {
                continue;
            }
            list = list.push(gap(if i == 0 { 16. } else { 20. })).push(
                row![
                    icon(*glyph, 16., BLUE),
                    label(*name, 13.5, FG, true),
                    surface(
                        label(visible.len().to_string(), 10., MUTED, true),
                        STRONG,
                        LINE,
                        12.
                    )
                    .padding([2, 8])
                ]
                .align_y(Alignment::Center)
                .spacing(7),
            );
            for chunk in visible.chunks(cols) {
                let mut r = Row::new().spacing(12);
                for &p in chunk {
                    r = r.push(self.card(p))
                }
                for _ in chunk.len()..cols {
                    r = r.push(spacer())
                }
                list = list.push(gap(11.)).push(r);
            }
        }
        container(
            shaded(scrolling(list).height(Fill), PANEL, STRONG, LINE, 10.)
                .padding(14)
                .width(Fill)
                .height(Fill),
        )
        .padding(14)
        .into()
    }
}
