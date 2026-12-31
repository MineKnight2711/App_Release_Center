//! Dedicated Pro Basic ultra-minimal workspace matching Flutter's:
//! - `lib/app/views/home_widgets/pro_basic/pro_basic_workspace.dart`
//! - `lib/app/views/home_widgets/pro_basic/pro_basic_tools_hub.dart`
//!
//! Activates automatically whenever `pal().is_pro_basic` is true (Themes 7 & 8):
//! - 44px ultra-minimal top bar with inline Project Switcher & `···` overflow menu
//! - 48px icon-only rail (max 5 pins, 2px left hairline indicator)
//! - Single-column 1080px centered Projects canvas with flat 40px rows + slide-over 376px Options drawer
//! - 30px collapsible slim console replacing the 58px battery footer
//! - Flat 920px directory list Tools Hub

use super::*;
use crate::{milestone1::M1, milestone4::M4, release_workflow::Rw};
use iced::widget::{column, mouse_area};

impl App {
    pub(super) fn pro_basic_shell(&self, size: Size) -> El<'_> {
        let body: El<'_> = match self.page {
            Projects => self.pro_basic_projects(),
            Tools | Ledger => self.pro_basic_catalog(),
            Prices => self.market(),
            Http | Monitor | Bundle | Git => self.developer(),
            Plan if self.project.is_some() => self.kanban(),
            Disk => self.disks(),
            Account => self.settings_view(),
            Finance => self.finance(),
            Safe | Mail | Guard => self.personal(),
            _ => self.other(),
        };

        let mut layout = column![
            self.pro_basic_header(size),
            row![
                self.pro_basic_rail(),
                container(body).width(Fill).height(Fill)
            ]
            .height(Fill),
        ];
        if self.page == Projects {
            layout = layout.push(self.pro_basic_slim_console());
        }

        let mut root: El<'_> = container(layout)
            .style(|_| container::Style {
                background: Some(pal().base.into()),
                ..Default::default()
            })
            .width(Fill)
            .height(Fill)
            .into();

        if self.pb_options_drawer && self.page == Projects {
            let scrim = mouse_area(
                container(space().width(Fill).height(Fill))
                    .style(|_| container::Style {
                        background: Some(Color::BLACK.scale_alpha(0.32).into()),
                        ..Default::default()
                    })
                    .width(Fill)
                    .height(Fill),
            )
            .on_press(Msg::TogglePbOptionsDrawer);
            let drawer = container(iced::widget::opaque(
                container(self.options(376.))
                    .style(|_| container::Style {
                        background: Some(pal().panel.into()),
                        border: Border {
                            color: pal().line,
                            width: 1.,
                            ..Default::default()
                        },
                        ..Default::default()
                    })
                    .width(376)
                    .height(Fill),
            ))
            .align_right(Fill)
            .padding(iced::Padding {
                top: 44.,
                ..Default::default()
            })
            .height(Fill);
            root = iced::widget::stack![root, scrim, drawer].into();
        }

        if self.pb_project_menu {
            root = iced::widget::stack![root, self.pb_project_switcher_overlay()].into();
        }
        if self.pb_overflow_menu {
            root = iced::widget::stack![root, self.pb_overflow_menu_overlay()].into();
        }
        root
    }

    fn pro_basic_header(&self, size: Size) -> El<'_> {
        let p = pal();
        let proj_name = self
            .project
            .as_ref()
            .and_then(|pr| pr.path.file_name())
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_else(|| tr("Chọn dự án", "Select project").into());
        let proj_ver = self
            .project
            .as_ref()
            .map(|pr| pr.version.as_str())
            .unwrap_or("");

        let brand = tip(
            btn(
                row![
                    image(amc_logo()).width(22).height(22).border_radius(5.),
                    label("AMC", 12.5, p.fg, true),
                ]
                .spacing(7)
                .align_y(Alignment::Center),
                Some(Msg::Go(Projects)),
                NONE,
                NONE,
                5.,
            )
            .padding([3, 6]),
            tr("Dự án", "Projects"),
        );

        let proj_switcher = tip(
            btn(
                row![
                    icon(ic::FOLDER, 13.5, p.muted),
                    label(cut(&proj_name, 20), 12., p.fg, true),
                    if !proj_ver.is_empty() {
                        label(cut(proj_ver, 12), 10.5, p.muted, false).font(Font::MONOSPACE)
                    } else {
                        label("", 10.5, p.muted, false)
                    },
                    icon(ic::KEYBOARD_ARROW_DOWN, 14., p.muted)
                ]
                .spacing(6)
                .align_y(Alignment::Center),
                Some(Msg::TogglePbProjectMenu),
                p.strong,
                p.line,
                6.,
            )
            .padding([5, 9]),
            tr("Chuyển đổi dự án", "Switch project"),
        );

        let search_pill = tip(
            btn(
                row![
                    icon(ic::SEARCH, 14., p.muted),
                    label(tr("Tìm nhanh…", "Quick jump…"), 11.5, p.muted, false),
                    spacer(),
                    label("Ctrl+K", 10., p.faint, true).font(Font::MONOSPACE)
                ]
                .spacing(6)
                .align_y(Alignment::Center),
                Some(Msg::Palette),
                p.well(),
                p.line,
                6.,
            )
            .padding([5, 9])
            .width((size.width - 780.).clamp(170., 300.)),
            tr("Bảng lệnh (Ctrl+K)", "Command Palette (Ctrl+K)"),
        );

        let release_btn = btn(
            row![
                icon(ic::ROCKET_LAUNCH, 13.5, p.on_accent),
                label("Release", 11.5, p.on_accent, true)
            ]
            .spacing(5)
            .align_y(Alignment::Center),
            Some(Msg::Rw(Rw::OpenDialog)),
            p.blue,
            NONE,
            6.,
        )
        .padding([5, 11]);

        let refresh_btn = tip(
            btn(
                container(icon(ic::REFRESH, 15., p.muted)).center(28),
                Some(Msg::Rw(Rw::RefreshChPlay)),
                NONE,
                NONE,
                6.,
            ),
            tr("Làm mới bản trên Store", "Refresh Store versions"),
        );

        let opts_btn = tip(
            btn(
                container(icon(
                    ic::TUNE,
                    15.,
                    if self.pb_options_drawer {
                        p.fg
                    } else {
                        p.muted
                    },
                ))
                .center(28),
                Some(Msg::TogglePbOptionsDrawer),
                if self.pb_options_drawer { p.high } else { NONE },
                if self.pb_options_drawer {
                    p.border
                } else {
                    NONE
                },
                6.,
            ),
            tr("Ngăn Tùy chọn", "Options Drawer"),
        );

        let overflow_btn = tip(
            btn(
                container(label("···", 14., p.fg, true)).center(28),
                Some(Msg::TogglePbOverflowMenu),
                if self.pb_overflow_menu { p.high } else { NONE },
                NONE,
                6.,
            ),
            tr("Menu nhanh Pro Basic", "Pro Basic Menu"),
        );

        let bar = row![
            brand,
            proj_switcher,
            mouse_area(spacer().height(40))
                .on_press(Msg::DragMain)
                .on_double_click(Msg::MaximizeMain),
            search_pill,
            mouse_area(spacer().height(40))
                .on_press(Msg::DragMain)
                .on_double_click(Msg::MaximizeMain),
            release_btn,
            refresh_btn,
            opts_btn,
            overflow_btn,
            windows_caption_buttons(false, self.is_maximized, self.is_focused)
        ]
        .spacing(6)
        .align_y(Alignment::Center);

        surface(bar, p.panel, p.line, 0.)
            .padding([0, 10])
            .center_y(44)
            .width(Fill)
            .into()
    }

    fn pro_basic_rail(&self) -> El<'_> {
        let p = pal();
        let rail_btn = |page: Page| {
            let active = self.page == page || (self.page == Ledger && page == Tools);
            let (sym, _, _, _) = page.info();
            let bar: El = if active {
                surface(space().width(2).height(20), p.fg, NONE, 1.).into()
            } else {
                space().width(2).into()
            };
            tip(
                btn(
                    row![
                        bar,
                        container(icon(sym, 18., if active { p.fg } else { p.muted }))
                            .center_x(Fill)
                            .center_y(36)
                    ]
                    .align_y(Alignment::Center),
                    Some(Msg::Go(page)),
                    if active { p.high } else { NONE },
                    NONE,
                    6.,
                )
                .width(Fill),
                page.label(),
            )
        };

        let mut list = column![rail_btn(Projects), rail_btn(Tools), divider()].spacing(4);
        for &pinned in self.pins.iter().take(5) {
            list = list.push(rail_btn(pinned));
        }

        surface(
            column![scrolling(list).height(Fill), divider(), rail_btn(Account)].spacing(4),
            p.panel,
            p.line,
            0.,
        )
        .padding([6, 4])
        .width(48)
        .height(Fill)
        .into()
    }

    fn pro_basic_projects(&self) -> El<'_> {
        let p = pal();
        let Some(proj) = &self.project else {
            return container(
                column![
                    icon(ic::FOLDER, 30., p.muted),
                    label(
                        tr("Chọn dự án để bắt đầu", "Select a project to begin"),
                        14.,
                        p.fg,
                        true
                    ),
                    action(tr("Chọn thư mục", "Open folder"), Msg::Pick)
                ]
                .spacing(12)
                .align_x(Alignment::Center),
            )
            .center(Fill)
            .into();
        };

        // 1. Pinned flat inline Store Versions strip
        let snap = &self.rw.play_snapshot;
        let store_txt = snap
            .store_code
            .map(|c| format!("CH Play +{c}"))
            .unwrap_or_else(|| "CH Play —".into());
        let store_strip = surface(
            row![
                icon(ic::ANDROID, 15., p.green),
                label(
                    if proj.application_id.is_empty() {
                        "Android"
                    } else {
                        &proj.application_id
                    },
                    12.,
                    p.fg,
                    true
                )
                .font(Font::MONOSPACE),
                label(format!("Local v{}", proj.version), 11.5, p.muted, false)
                    .font(Font::MONOSPACE),
                label("·", 11.5, p.faint, false),
                label(store_txt, 11.5, p.fg, true).font(Font::MONOSPACE),
                if proj.has_ios && !proj.bundle_id.is_empty() {
                    label(
                        format!("   |   iOS: {}", proj.bundle_id),
                        11.5,
                        p.muted,
                        false,
                    )
                    .font(Font::MONOSPACE)
                } else {
                    label("", 1., p.muted, false)
                },
                spacer(),
                choice(
                    if self.rw.refreshing_play {
                        "…"
                    } else {
                        "Check"
                    },
                    false,
                    Msg::Rw(Rw::RefreshChPlay)
                )
                .padding([4, 9]),
                action("Release", Msg::Rw(Rw::OpenDialog)).padding([4, 11]),
            ]
            .spacing(8)
            .align_y(Alignment::Center),
            p.panel,
            p.line,
            6.,
        )
        .padding([8, 12])
        .width(Fill);

        // 2. Underline tabs: Luồng | Fastlane | Tác vụ
        let tab = if self.flow == 0 { 1 } else { self.flow };
        let u_tab = |idx: usize, title: &'static str| {
            let on = tab == idx;
            btn(
                column![
                    label(title, 12.5, if on { p.fg } else { p.muted }, on),
                    surface(
                        space().width(Fill).height(if on { 2 } else { 0 }),
                        if on { p.fg } else { NONE },
                        NONE,
                        1.
                    )
                ]
                .spacing(5),
                Some(Msg::Flow(idx)),
                NONE,
                NONE,
                4.,
            )
            .padding([6, 12])
        };
        let tab_bar = row![
            u_tab(1, tr("Luồng tự động", "Flows")),
            u_tab(2, "Fastlane"),
            u_tab(3, tr("Tác vụ & Git", "Tasks & Git")),
            spacer(),
            choice(
                tr("Tùy chọn", "Options"),
                self.pb_options_drawer,
                Msg::TogglePbOptionsDrawer
            )
            .padding([4, 10])
        ]
        .spacing(4)
        .align_y(Alignment::Center);

        let mut rows = Column::new().spacing(0).width(Fill);
        let flat_row =
            |glyph: char, title: String, sub: String, cmd_chip: String, msg: Msg| -> El<'_> {
                column![
                    btn(
                        row![
                            icon(glyph, 15., p.muted),
                            label(title, 12.5, p.fg, true).width(Length::Fixed(210.)),
                            label(cut(&sub, 50), 11.5, p.muted, false).width(Fill),
                            label(cut(&cmd_chip, 28), 10.8, p.faint, false).font(Font::MONOSPACE),
                            icon(ic::PLAY_CIRCLE_OUTLINE, 16., p.fg)
                        ]
                        .spacing(10)
                        .align_y(Alignment::Center),
                        Some(msg),
                        NONE,
                        NONE,
                        4.,
                    )
                    .padding([9, 10])
                    .width(Fill),
                    divider()
                ]
                .into()
            };

        if tab == 1 {
            for s in proj.commands.iter().filter(|c| c.program != "fastlane") {
                let name = s
                    .args
                    .first()
                    .and_then(|a| a.rsplit('/').next())
                    .unwrap_or("script")
                    .to_string();
                rows = rows.push(flat_row(
                    ic::TERMINAL,
                    name,
                    s.description.clone(),
                    s.title(),
                    Msg::Run(s.clone()),
                ));
            }
        } else if tab == 2 {
            for s in proj.commands.iter().filter(|c| c.program == "fastlane") {
                let name = s.args.last().cloned().unwrap_or_else(|| s.title());
                rows = rows.push(flat_row(
                    ic::CODE,
                    name,
                    s.description.clone(),
                    s.title(),
                    Msg::Run(s.clone()),
                ));
            }
        } else {
            for (glyph, title, sub, chip, msg) in [
                (
                    ic::ACCOUNT_TREE,
                    "Git Manager",
                    "Quản lý 21 repo, diff, commit & PR",
                    "workspace",
                    Msg::Go(Git),
                ),
                (
                    ic::CLEANING_SERVICES,
                    "Flutter Clean",
                    "Xoá build/ và cache Flutter",
                    "flutter clean",
                    Msg::M1(M1::RunProjectTask("flutter_clean")),
                ),
                (
                    ic::ARCHIVE,
                    "Flutter Pub Get",
                    "Cập nhật packages pubspec.yaml",
                    "flutter pub get",
                    Msg::M1(M1::RunProjectTask("flutter_pub_get")),
                ),
                (
                    ic::REFRESH,
                    "Update Fastlane",
                    "Cập nhật Fastlane qua RubyGems",
                    "gem update fastlane",
                    Msg::M1(M1::RunProjectTask("update_fastlane")),
                ),
                (
                    ic::ANDROID,
                    "Clone Android CI/CD",
                    "Tạo Fastfile chuẩn tách build & upload",
                    "scaffold",
                    Msg::M1(M1::ScaffoldCicd(false)),
                ),
                (
                    ic::SECURITY,
                    "CI/CD Doctor",
                    "Quét 10 công cụ Flutter/Git/JDK/Fastlane",
                    "doctor",
                    Msg::Rw(Rw::RunDoctor),
                ),
            ] {
                rows = rows.push(flat_row(glyph, title.into(), sub.into(), chip.into(), msg));
            }
        }

        let center = column![
            store_strip,
            tab_bar,
            divider(),
            scrolling(rows).height(Fill)
        ]
        .spacing(10)
        .max_width(1080)
        .width(Fill)
        .height(Fill);

        container(center)
            .padding([14, 24])
            .center_x(Fill)
            .width(Fill)
            .height(Fill)
            .into()
    }

    fn pro_basic_catalog(&self) -> El<'_> {
        let p = pal();
        let needle = self.value(Field::Search).trim().to_lowercase();
        let search = text_input(
            tr("Tìm công cụ…", "Filter tools…"),
            self.value(Field::Search),
        )
        .on_input(|s| Msg::Type(Field::Search, s))
        .size(12.5)
        .padding([7, 10])
        .style(entry_style)
        .width(240);

        let mut list = column![
            row![
                label(tr("Công cụ", "Tools"), 15., p.fg, true),
                spacer(),
                search,
                choice(tr("Về Dự án", "Back"), false, Msg::Go(Projects)).padding([5, 10])
            ]
            .spacing(10)
            .align_y(Alignment::Center),
            divider()
        ]
        .spacing(6);

        for page in [
            Git, Http, Monitor, Bundle, Ledger, Disk, Mail, Safe, Guard, Plan, Finance, Prices,
        ] {
            let (glyph, _, desc, _) = page.info();
            if !needle.is_empty()
                && !format!("{} {}", page.label(), desc)
                    .to_lowercase()
                    .contains(&needle)
            {
                continue;
            }
            let pinned = self.pins.contains(&page);
            list = list.push(column![
                row![
                    btn(
                        row![
                            icon(glyph, 16., p.muted),
                            label(page.label(), 12.5, p.fg, true).width(Length::Fixed(185.)),
                            label(desc, 11.5, p.muted, false).width(Fill),
                        ]
                        .spacing(10)
                        .align_y(Alignment::Center),
                        Some(Msg::Go(page)),
                        NONE,
                        NONE,
                        4.,
                    )
                    .padding([9, 8])
                    .width(Fill),
                    mini(
                        if pinned {
                            ic::PUSH_PIN_FILL
                        } else {
                            ic::PUSH_PIN
                        },
                        if pinned { p.fg } else { p.faint },
                        26.,
                        Some(Msg::Pin(page))
                    )
                ]
                .align_y(Alignment::Center),
                divider()
            ]);
        }

        container(
            scrolling(container(list).max_width(920).width(Fill))
                .height(Fill)
                .width(Fill),
        )
        .padding([16, 24])
        .center_x(Fill)
        .width(Fill)
        .height(Fill)
        .into()
    }

    fn pro_basic_slim_console(&self) -> El<'_> {
        let p = pal();
        let running = self.busy(Projects) || self.rw.running;
        let last_line = self
            .release
            .log_lines
            .last()
            .map(String::as_str)
            .unwrap_or(if running {
                "Đang chạy lệnh…"
            } else {
                "Sẵn sàng · Bấm để mở rộng console"
            });

        let bar = row![
            surface(
                space().width(7).height(7),
                if running {
                    p.blue
                } else if self.release.exit_code.is_some_and(|c| c != 0) {
                    p.danger
                } else if self.release.exit_code == Some(0) {
                    p.green
                } else {
                    p.faint
                },
                NONE,
                4.
            ),
            btn(
                label(cut(last_line, 95), 11., p.muted, false).font(Font::MONOSPACE),
                Some(Msg::TogglePbConsole),
                NONE,
                NONE,
                4.
            )
            .padding([3, 6])
            .width(Fill),
            label(
                format!("{} dòng", self.release.log_lines.len()),
                10.5,
                p.faint,
                false
            ),
            mini(ic::COPY, p.muted, 22., Some(Msg::M1(M1::CopyAllLog))),
            mini(
                if self.pb_console_open || running {
                    ic::KEYBOARD_ARROW_DOWN
                } else {
                    ic::OPEN_IN_NEW
                },
                p.muted,
                22.,
                Some(Msg::TogglePbConsole)
            )
        ]
        .spacing(8)
        .align_y(Alignment::Center);

        let mut col = column![
            iced::widget::progress_bar(0.0..=1.0, self.release.step_progress.clamp(0.0, 1.0))
                .girth(2)
                .style(move |_| iced::widget::progress_bar::Style {
                    background: pal().line.into(),
                    bar: (if running { pal().fg } else { pal().green }).into(),
                    border: Border::default(),
                }),
            container(bar).padding([0, 12]).center_y(30).width(Fill)
        ];

        if self.pb_console_open || running {
            col = col.push(
                container(self.log_panel())
                    .height(Length::Fixed(210.))
                    .width(Fill),
            );
        }

        surface(col, p.panel, p.line, 0.).width(Fill).into()
    }

    fn pb_project_switcher_overlay(&self) -> El<'_> {
        let p = pal();
        let scrim = mouse_area(space().width(Fill).height(Fill)).on_press(Msg::ClosePopovers);
        let mut col = column![
            label(tr("CHUYỂN DỰ ÁN", "SWITCH PROJECT"), 10., p.faint, true),
            divider()
        ]
        .spacing(5);
        for path in self.board.recents.iter().take(8) {
            let name = path
                .file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .into_owned();
            let active = self.project.as_ref().map(|pr| &pr.path) == Some(path);
            col = col.push(
                btn(
                    row![
                        icon(
                            if active { ic::TASK_ALT } else { ic::FOLDER },
                            14.,
                            if active { p.green } else { p.muted }
                        ),
                        label(cut(&name, 26), 12., p.fg, active).width(Fill)
                    ]
                    .spacing(7)
                    .align_y(Alignment::Center),
                    Some(Msg::Open(path.clone())),
                    if active { p.high } else { NONE },
                    NONE,
                    5.,
                )
                .padding([6, 8])
                .width(Fill),
            );
        }
        col = col.push(divider()).push(
            btn(
                row![
                    icon(ic::DRIVE_FOLDER_UPLOAD, 14., p.fg),
                    label(tr("Chọn thư mục mới…", "Open folder…"), 12., p.fg, true)
                ]
                .spacing(7)
                .align_y(Alignment::Center),
                Some(Msg::Pick),
                NONE,
                NONE,
                5.,
            )
            .padding([6, 8])
            .width(Fill),
        );

        let card = surface(col, p.panel, p.border, 8.).padding(10).width(260);
        let anchored = container(iced::widget::opaque(card)).padding(iced::Padding {
            top: 46.,
            left: 84.,
            ..Default::default()
        });
        iced::widget::stack![scrim, anchored]
            .width(Fill)
            .height(Fill)
            .into()
    }

    fn pb_overflow_menu_overlay(&self) -> El<'_> {
        let p = pal();
        let scrim = mouse_area(space().width(Fill).height(Fill)).on_press(Msg::ClosePopovers);
        let next_pb = if self.m4.theme_id == 7 { 8 } else { 7 };
        let item = |glyph: char, text_str: &'static str, msg: Msg| {
            btn(
                row![
                    icon(glyph, 15., p.muted),
                    label(text_str, 12., p.fg, false),
                    spacer()
                ]
                .spacing(8)
                .align_y(Alignment::Center),
                Some(msg),
                NONE,
                NONE,
                5.,
            )
            .padding([7, 9])
            .width(Fill)
        };
        let col = column![
            item(
                ic::AUTO_AWESOME,
                if next_pb == 8 {
                    tr("Chuyển Pro Basic Tối", "Switch to Pro Basic Dark")
                } else {
                    tr("Chuyển Pro Basic Sáng", "Switch to Pro Basic Light")
                },
                Msg::M4(M4::SetTheme(next_pb))
            ),
            item(
                ic::DASHBOARD,
                tr(
                    "Thoát Pro Basic (về Clay Tối)",
                    "Exit Pro Basic (Clay Dark)"
                ),
                Msg::M4(M4::SetTheme(4))
            ),
            divider(),
            item(
                ic::MONETIZATION_ON,
                tr("Gói Pro & Thanh toán", "Pro Billing"),
                Msg::Settings(1)
            ),
            item(ic::SETTINGS, tr("Cài đặt", "Settings"), Msg::Settings(0)),
            if !self.demo && !self.token.is_empty() {
                item(ic::CLOSE, tr("Đăng xuất", "Sign out"), Msg::Logout)
            } else {
                item(ic::KEY, tr("Đăng nhập", "Sign in"), Msg::OpenLoginGate)
            }
        ]
        .spacing(4);

        let card = surface(col, p.panel, p.border, 8.).padding(8).width(245);
        let anchored = container(iced::widget::opaque(card))
            .align_right(Fill)
            .padding(iced::Padding {
                top: 46.,
                right: 128.,
                ..Default::default()
            });
        iced::widget::stack![scrim, anchored]
            .width(Fill)
            .height(Fill)
            .into()
    }
}
