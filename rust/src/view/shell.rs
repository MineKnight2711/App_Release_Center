use super::*;
use iced::widget::{column, mouse_area};

/// Full-window themed backdrop matching Flutter `HomeView` / `LoginView`:
/// renders the palette's diagonal backdrop gradient plus atmospheric canvases
/// (4 Aurora Frost orbs for Glass, 2 studio orbs for Clay, neon blooms + HUD grid for Cyber).
pub(super) fn backdrop_shell<'a>(content: impl Into<El<'a>>) -> El<'a> {
    let p = pal();
    let needs_atmosphere = p.is_glass || p.is_clay || p.has_scanlines;
    if !needs_atmosphere {
        return shaded(content, p.backdrop_top, p.backdrop_bottom, NONE, 0.)
            .width(Fill)
            .height(Fill)
            .into();
    }
    let atmosphere = canvas(material::ShellBackdropCanvas { palette: p })
        .width(Fill)
        .height(Fill);
    iced::widget::stack![
        shaded(
            space().width(Fill).height(Fill),
            p.backdrop_top,
            p.backdrop_bottom,
            NONE,
            0.
        )
        .width(Fill)
        .height(Fill),
        atmosphere,
        container(content).width(Fill).height(Fill)
    ]
    .width(Fill)
    .height(Fill)
    .into()
}

struct BatteryBar {
    progress: f32,
    accent: Color,
    track: Color,
    running: bool,
}

impl canvas::Program<Msg> for BatteryBar {
    type State = ();

    fn draw(
        &self,
        _: &(),
        renderer: &Renderer,
        _: &Theme,
        bounds: Rectangle,
        _: mouse::Cursor,
    ) -> Vec<canvas::Geometry> {
        let mut f = canvas::Frame::new(renderer, bounds.size());
        let w = f.width();
        let h = f.height();
        const TERM_W: f32 = 4.0;
        const TERM_GAP: f32 = 2.0;
        let body_w = w - TERM_W - TERM_GAP;
        if body_w <= 8.0 || h <= 4.0 {
            return vec![];
        }

        let body = canvas::Path::rounded_rectangle(
            Point::new(0.5, 0.5),
            Size::new(body_w - 1.0, h - 1.0),
            3.0.into(),
        );
        f.fill(&body, self.track);
        f.stroke(
            &body,
            canvas::Stroke::default()
                .with_color(self.accent.scale_alpha(0.55))
                .with_width(1.0),
        );

        let term = canvas::Path::rounded_rectangle(
            Point::new(body_w + TERM_GAP, h * 0.28),
            Size::new(TERM_W, h * 0.44),
            1.2.into(),
        );
        f.fill(&term, self.accent.scale_alpha(0.65));

        let pad = 2.5;
        let inner_w = body_w - pad * 2.0;
        let inner_h = h - pad * 2.0;
        if inner_w <= 2.0 || inner_h <= 2.0 {
            return vec![];
        }
        const SEG_GAP: f32 = 2.0;
        let seg_count = (((inner_w + SEG_GAP) / 18.0).floor() as usize).clamp(4, 28);
        let seg_w = (inner_w - SEG_GAP * (seg_count - 1) as f32) / seg_count as f32;
        let norm = self.progress.clamp(0.0, 1.0);

        for i in 0..seg_count {
            let left = pad + i as f32 * (seg_w + SEG_GAP);
            let seg_start = i as f32 / seg_count as f32;
            let seg_end = (i + 1) as f32 / seg_count as f32;
            let frac = ((norm - seg_start) / (seg_end - seg_start)).clamp(0.0, 1.0);
            let cell = canvas::Path::rounded_rectangle(
                Point::new(left, pad),
                Size::new(seg_w, inner_h),
                1.5.into(),
            );
            // Subtle idle segment groove matching Flutter's battery cells
            f.fill(
                &cell,
                self.accent
                    .scale_alpha(if self.running { 0.14 } else { 0.08 }),
            );
            if frac > 0.0 {
                let filled = canvas::Path::rounded_rectangle(
                    Point::new(left, pad),
                    Size::new((seg_w * frac).max(1.5), inner_h),
                    1.5.into(),
                );
                f.fill(&filled, self.accent.scale_alpha(0.88));
            }
        }
        vec![f.into_geometry()]
    }
}

const GROUPS: [(&str, &str, char, &[Page]); 3] = [
    (
        "Phát triển & API",
        "Development & API",
        ic::NEWSPAPER,
        &[Git, Http, Monitor, Bundle, Ledger],
    ),
    (
        "Hệ thống & Bảo mật",
        "System & Security",
        ic::SECURITY,
        &[Disk, Mail, Safe, Guard],
    ),
    (
        "Công việc & Tiện ích",
        "Productivity & Utilities",
        ic::DASHBOARD,
        &[Plan, Finance, Prices],
    ),
];
impl Page {
    pub(super) fn info(self) -> (char, &'static str, &'static str, Color) {
        match self {
            Projects => (ic::WORKSPACES, tr("Dự án", "Projects"), "", pal().blue),
            Tools => (ic::GRID_VIEW, tr("Công cụ", "Tools"), "", pal().blue),
            Account => (ic::SETTINGS, tr("Cài đặt", "Settings"), "", pal().muted),
            Git => (
                ic::ACCOUNT_TREE,
                "Git",
                tr(
                    "Quản lý 21 repo, diff, PR & dọn khi tạm dừng",
                    "Manage 21 repos, diff, PRs & pause cleanup",
                ),
                pal().blue,
            ),
            Http => (
                ic::API,
                "API Tool",
                tr("HTTP client & collection", "HTTP client & collections"),
                pal().blue,
            ),
            Monitor => (
                ic::QUERY_STATS,
                "Monitor",
                tr("Giám sát dịch vụ & endpoint", "Service & endpoint monitor"),
                pal().blue,
            ),
            Bundle => (
                ic::FACT_CHECK,
                "AAB",
                tr(
                    "Soi chữ ký, env & cài thử AAB",
                    "Inspect signing, env & test AAB",
                ),
                pal().blue,
            ),
            Ledger => (
                ic::TROUBLESHOOT,
                tr("Sổ lỗi", "Ledger"),
                tr(
                    "Thống kê loại lỗi build/upload, lịch sử tự sửa và rollback",
                    "Release failures, auto-healer playbooks & rollback history",
                ),
                pal().blue,
            ),
            Disk => (
                ic::CLEANING_SERVICES,
                tr("Dọn dẹp", "Cleaner"),
                tr(
                    "Dọn macOS / Windows, Android & ảnh trùng",
                    "Clean Windows/macOS caches & Android ADB",
                ),
                pal().green,
            ),
            Mail => (
                ic::MARK_EMAIL_UNREAD,
                tr("Hộp thư", "Mail"),
                tr("Quét IMAP & xoá thư rác", "Scan IMAP & bulk clean spam"),
                pal().green,
            ),
            Safe => (
                ic::LOCK_OUTLINE,
                tr("Két sắt", "Vault"),
                tr(
                    "Mật khẩu, API key & file mã hoá",
                    "Encrypted passwords, E2E links & QA Vault",
                ),
                pal().green,
            ),
            Guard => (
                ic::APP_BLOCKING,
                tr("Khoá app", "App Guard"),
                tr("Khoá ứng dụng bằng mật khẩu", "Password-lock desktop apps"),
                pal().green,
            ),
            Plan => (
                ic::VIEW_KANBAN,
                "Plan",
                tr("Kanban, ghi chú & nhắc hẹn", "Kanban, notes & reminders"),
                pal().info,
            ),
            Finance => (
                ic::ACCOUNT_BALANCE_WALLET,
                "FlowFin",
                tr(
                    "Ví, ngân sách & giao dịch",
                    "Wallets, budgets & transactions",
                ),
                pal().info,
            ),
            Prices => (
                ic::MONETIZATION_ON,
                tr("Vàng/Xăng", "Gold/Fuel"),
                tr(
                    "Giá vàng SJC & xăng Petrolimex",
                    "SJC gold & Petrolimex fuel rates",
                ),
                pal().info,
            ),
            Hash => (
                ic::FACT_CHECK,
                "SHA-256",
                tr("Kiểm tra tệp", "File checksum"),
                pal().blue,
            ),
        }
    }
}
impl App {
    pub fn view(&self, id: window::Id) -> El<'_> {
        crate::theme::set_active(crate::theme::palette_for(self.m4.theme_id, self.glass));
        crate::l10n::set_lang(self.m4.lang);
        if id != self.main {
            return if self.shown {
                self.widget()
            } else {
                space().into()
            };
        }
        // Auth Gate matching Flutter `lib/app/views/auth_gate.dart`
        if !self.demo && !self.auth_offline {
            if !self.auth_ready {
                return self.auth_loading_view();
            }
            if self.token.is_empty() {
                return self.login_view();
            }
            if self.auth.team_id.is_none() {
                return self.team_setup_view();
            }
        }
        responsive(move |size| {
            let mut root = if pal().is_pro_basic {
                self.pro_basic_shell(size)
            } else {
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
                backdrop_shell(shell)
            };
            if self.page == Ledger {
                let scrim = mouse_area(
                    container(space().width(Fill).height(Fill))
                        .style(|_| container::Style {
                            background: Some(Color::BLACK.scale_alpha(0.55).into()),
                            ..Default::default()
                        })
                        .width(Fill)
                        .height(Fill),
                )
                .on_press(Msg::Go(Tools));
                let dialog = container(iced::widget::opaque(self.ledger()))
                    .padding([52, 28])
                    .center(Fill);
                root = iced::widget::stack![root, scrim, dialog].into();
            }
            if self.account_menu_open {
                root = iced::widget::stack![root, self.account_popover_overlay()].into();
            }
            if self.rw.dialog_open {
                root = iced::widget::stack![root, self.release_workflow_modal()].into();
            }
            if self.rw.cred_dialog != crate::release_workflow::StoreCredDialog::None {
                root = iced::widget::stack![root, self.store_creds_modal()].into();
            }
            if self.quit_guard_open {
                root = iced::widget::stack![root, self.quit_guard_modal()].into();
            }
            if self.palette_open {
                root = iced::widget::stack![root, self.command_palette_overlay()].into();
            }
            if let Some((msg, is_err, _)) = &self.toast {
                let c = if *is_err { pal().danger } else { pal().green };
                let toast_pill = container(iced::widget::opaque(
                    btn(
                        row![
                            icon(
                                if *is_err {
                                    ic::WARNING_AMBER
                                } else {
                                    ic::TASK_ALT
                                },
                                16.,
                                c
                            ),
                            label(msg.as_str(), 12.2, pal().fg, true),
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        Some(Msg::DismissToast),
                        pal().strong,
                        c.scale_alpha(0.65),
                        10.,
                    )
                    .padding([9, 14]),
                ))
                .align_right(Fill)
                .align_bottom(Fill)
                .padding(iced::Padding {
                    bottom: 70.,
                    right: 18.,
                    ..Default::default()
                });
                root = iced::widget::stack![root, toast_pill].into();
            }
            wrap_resize_edges(root, self.is_maximized)
        })
        .into()
    }
    fn account_popover_overlay(&self) -> El<'_> {
        let p = pal();
        let ent = &self.m3.billing.entitlement;
        let scrim = mouse_area(space().width(Fill).height(Fill)).on_press(Msg::ClosePopovers);

        let user_title = if self.demo {
            tr("Chế độ mẫu (Demo)", "Demo Mode").to_string()
        } else if self.token.is_empty() {
            tr("Chế độ Offline cục bộ", "Local Offline Mode").to_string()
        } else if !self.auth.display_name.is_empty() {
            self.auth.display_name.clone()
        } else {
            self.user.clone()
        };
        let sub_line = if self.token.is_empty() {
            tr(
                "Đăng nhập để đồng bộ nhóm & gói Pro",
                "Sign in to sync team & Pro",
            )
            .to_string()
        } else {
            let team = if self.auth.team_name.is_empty() {
                "AMC Team"
            } else {
                &self.auth.team_name
            };
            format!("{} · {team} ({})", self.user, self.auth.team_role)
        };
        let tier_col = if ent.is_pro() { p.yellow } else { p.blue };
        let menu_item = |glyph: char, text_lbl: &'static str, accent: Color, msg: Msg| {
            btn(
                row![
                    icon(glyph, 16., accent),
                    label(text_lbl, 12.5, p.fg, false),
                    spacer()
                ]
                .spacing(9)
                .align_y(Alignment::Center),
                Some(msg),
                NONE,
                NONE,
                7.,
            )
            .padding([8, 10])
            .width(Fill)
        };

        let mut col = column![
            row![
                surface(
                    container(icon(ic::KEY, 18., tier_col)).center(34),
                    tier_col.scale_alpha(0.15),
                    tier_col.scale_alpha(0.45),
                    9.
                ),
                column![
                    label(cut(&user_title, 26), 13.5, p.fg, true),
                    label(cut(&sub_line, 34), 11., p.muted, false),
                ]
                .spacing(2)
                .width(Fill),
            ]
            .spacing(10)
            .align_y(Alignment::Center),
            surface(
                row![
                    label(tr("Gói:", "Plan:"), 11., p.muted, false),
                    label(ent.display_label(), 11.5, tier_col, true),
                    spacer(),
                    if let Some(exp) = &ent.expires_at
                        && !exp.is_empty()
                    {
                        label(cut(exp, 10), 10.5, p.muted, false)
                    } else {
                        label("", 10.5, p.muted, false)
                    }
                ]
                .spacing(6)
                .align_y(Alignment::Center),
                p.well(),
                p.line,
                7.
            )
            .padding([6, 10])
            .width(Fill),
            divider(),
            menu_item(
                ic::MONETIZATION_ON,
                tr("Gói Pro & Thanh toán", "Pro Billing & VietQR"),
                p.yellow,
                Msg::Settings(1)
            ),
            menu_item(
                ic::QUERY_STATS,
                tr("Thống kê tính năng", "Feature Analytics"),
                p.info,
                Msg::Settings(4)
            ),
            menu_item(
                ic::SETTINGS,
                tr("Cài đặt ứng dụng", "App Settings"),
                p.muted,
                Msg::Settings(0)
            ),
            divider(),
        ]
        .spacing(6);

        if self.token.is_empty() && !self.demo {
            col = col.push(menu_item(
                ic::KEY,
                tr("Mở trang Đăng nhập", "Open Login Screen"),
                p.blue,
                Msg::OpenLoginGate,
            ));
        } else if !self.demo {
            col = col.push(menu_item(
                ic::CLOSE,
                tr("Đăng xuất", "Sign out"),
                p.danger,
                Msg::Logout,
            ));
        }

        let card = container(card_3d(container(col).padding(13).width(Fill), true, 13.)).width(292);
        let anchored = container(iced::widget::opaque(card))
            .align_right(Fill)
            .padding(iced::Padding {
                top: 56.,
                right: 148.,
                ..Default::default()
            });
        iced::widget::stack![scrim, anchored]
            .width(Fill)
            .height(Fill)
            .into()
    }
    fn quit_guard_modal(&self) -> El<'_> {
        let p = pal();
        let scrim = mouse_area(
            container(space().width(Fill).height(Fill))
                .style(|_| container::Style {
                    background: Some(Color::BLACK.scale_alpha(0.58).into()),
                    ..Default::default()
                })
                .width(Fill)
                .height(Fill),
        )
        .on_press(Msg::CancelQuitGuard);

        let mut col = column![
            row![
                heading(ic::APP_BLOCKING, tr("XÁC NHẬN THOÁT APP GUARD", "APP GUARD QUIT CHECK")),
                spacer(),
                mini(ic::CLOSE, p.muted, 26., Some(Msg::CancelQuitGuard))
            ]
            .align_y(Alignment::Center),
            label(
                tr(
                    "App Guard đang bật bảo vệ. Nhập mật khẩu App Guard để thoát hoàn toàn, hoặc thu gọn xuống khay hệ thống.",
                    "App Guard is active. Enter your App Guard password to quit completely, or minimize to tray."
                ),
                12.,
                p.muted,
                false
            ),
            text_input(tr("Mật khẩu App Guard…", "App Guard password…"), self.value(Field::QuitGuardPass))
                .secure(true)
                .on_input(|v| Msg::Type(Field::QuitGuardPass, v))
                .on_submit(Msg::ConfirmQuitGuard)
                .size(13)
                .padding(10)
                .style(entry_style),
        ]
        .spacing(11);

        if !self.quit_guard_error.is_empty() {
            col = col.push(
                surface(
                    label(self.quit_guard_error.as_str(), 11.5, p.danger, false),
                    p.danger.scale_alpha(0.12),
                    p.danger.scale_alpha(0.45),
                    7.,
                )
                .padding(8)
                .width(Fill),
            );
        }

        col = col.push(
            row![
                choice(tr("Hủy", "Cancel"), false, Msg::CancelQuitGuard).padding([8, 12]),
                choice(
                    tr("Thu gọn xuống khay", "Hide to Tray"),
                    false,
                    Msg::HideToTray
                )
                .padding([8, 12]),
                spacer(),
                action(tr("Thoát hẳn", "Quit App"), Msg::ConfirmQuitGuard)
                    .style(button::danger)
                    .padding([8, 14])
            ]
            .spacing(8),
        );

        let modal = container(card_3d(container(col).padding(20).width(Fill), true, 15.))
            .max_width(440)
            .width(Fill);

        iced::widget::stack![
            scrim,
            container(iced::widget::opaque(modal))
                .center(Fill)
                .padding(24)
        ]
        .width(Fill)
        .height(Fill)
        .into()
    }
    fn header(&self, size: Size) -> El<'_> {
        let page = if self.page == Ledger {
            Tools
        } else {
            self.page
        };
        let project = page == Projects;
        let brand_btn = tip(
            btn(
                row![
                    image(amc_logo()).width(29).height(29).border_radius(7.),
                    label("AMC", 14., pal().fg, true),
                ]
                .align_y(Alignment::Center)
                .spacing(8),
                Some(Msg::Go(Projects)),
                NONE,
                NONE,
                8.,
            )
            .padding([2, 6]),
            tr("Về không gian Dự án", "Return to Projects"),
        );
        let left_toggle = tip(
            btn(
                container(icon(
                    ic::VERTICAL_SPLIT,
                    17.,
                    if self.left && project {
                        pal().blue
                    } else {
                        pal().muted
                    },
                ))
                .center(34),
                Some(Msg::ToggleLeft),
                if project {
                    pal().blue.scale_alpha(0.13)
                } else {
                    NONE
                },
                if project {
                    pal().blue.scale_alpha(0.65)
                } else {
                    pal().line
                },
                8.,
            ),
            tr("Ẩn / Hiện cột Dự án", "Toggle Projects panel"),
        );
        let mut head = row![brand_btn, left_toggle]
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
                    icon(ic::FOLDER, 14., pal().blue),
                    label(cut(&name, 17), 12., pal().fg, true),
                    label(cut(&version, 14), 11., pal().muted, false)
                ]
            } else {
                row![
                    icon(ic::ARROW_BACK, 12., pal().muted),
                    label(
                        if page == Account {
                            "Cài đặt"
                        } else {
                            "Dự án"
                        },
                        11.,
                        pal().muted,
                        false
                    ),
                    icon(ic::CHEVRON_RIGHT, 11., pal().muted),
                    icon(
                        if page == Account {
                            ic::SETTINGS
                        } else {
                            page.info().0
                        },
                        13.,
                        pal().blue
                    ),
                    label(
                        if page == Account {
                            self.settings_title()
                        } else {
                            page.label()
                        },
                        12.,
                        pal().fg,
                        true
                    )
                ]
            };
            head = head.push(
                btn(
                    crumb.align_y(Alignment::Center).spacing(6),
                    Some(Msg::Go(Projects)),
                    pal().strong,
                    pal().line,
                    7.,
                )
                .padding([6, 10]),
            )
        }
        head = head
            .push(
                mouse_area(spacer().height(48))
                    .on_press(Msg::DragMain)
                    .on_double_click(Msg::MaximizeMain),
            )
            .push(tip(
                btn(
                    row![
                        icon(ic::SEARCH, 17., pal().blue),
                        label(
                            tr(
                                "Tìm lệnh, dự án, lane...",
                                "Search commands, projects, lanes..."
                            ),
                            12.,
                            pal().muted,
                            false
                        ),
                        spacer(),
                        surface(
                            label("Ctrl+K", 10.5, pal().fg, true),
                            pal().strong,
                            pal().border,
                            4.
                        )
                        .padding([3, 7])
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                    Some(Msg::Palette),
                    pal().well(),
                    pal().border,
                    9.,
                )
                .padding([7, 10])
                .width((size.width - 980.).clamp(195., 410.)),
                tr(
                    "Mở bảng lệnh nhanh (Ctrl+K / Ctrl+P)",
                    "Open Command Palette (Ctrl+K / Ctrl+P)",
                ),
            ))
            .push(
                mouse_area(spacer().height(48))
                    .on_press(Msg::DragMain)
                    .on_double_click(Msg::MaximizeMain),
            );
        if size.width > 1120. {
            head = head
                .push(
                    btn(
                        row![
                            icon(ic::ROCKET_LAUNCH, 17., pal().on_accent),
                            label(
                                tr("Chạy release", "Run release"),
                                12.,
                                pal().on_accent,
                                true
                            )
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        Some(Msg::Rw(crate::release_workflow::Rw::OpenDialog)),
                        pal().blue,
                        NONE,
                        8.,
                    )
                    .padding([7, 14]),
                )
                .push(
                    surface(
                        label(
                            if self.busy(Projects) {
                                tr("●  Đang chạy", "●  Running")
                            } else {
                                tr("●  Chờ", "●  Idle")
                            },
                            11.5,
                            pal().fg,
                            true,
                        ),
                        pal().strong,
                        pal().line,
                        16.,
                    )
                    .padding([5, 10]),
                )
        }
        let ent = &self.m3.billing.entitlement;
        if !self.demo && !self.token.is_empty() && !ent.is_pro() && size.width > 1180. {
            head = head.push(
                btn(
                    row![
                        icon(ic::AUTO_AWESOME, 14., pal().on_accent),
                        label(
                            tr("Nâng cấp Pro", "Upgrade Pro"),
                            11.5,
                            pal().on_accent,
                            true
                        )
                    ]
                    .spacing(5)
                    .align_y(Alignment::Center),
                    Some(Msg::Settings(1)),
                    pal().blue,
                    NONE,
                    16.,
                )
                .padding([5, 10]),
            );
        }
        let account_label = if self.demo || self.token.is_empty() {
            "AMC".to_string()
        } else if !self.auth.display_name.is_empty() {
            cut(&self.auth.display_name, 12)
        } else {
            cut(self.user.split('@').next().unwrap_or("AMC"), 12)
        };
        let (pill_tag, pill_badge_bg, pill_border, pill_bg) = if self.demo {
            (
                "MẪU",
                iced::color!(0xa54793),
                pal().yellow.scale_alpha(0.75),
                pal().yellow.scale_alpha(0.12),
            )
        } else if self.token.is_empty() {
            ("LOCAL", pal().muted, pal().line, pal().panel)
        } else if ent.tier == "founder_lifetime" {
            (
                "FOUNDER",
                iced::color!(0xd97706),
                pal().yellow.scale_alpha(0.85),
                pal().yellow.scale_alpha(0.14),
            )
        } else if ent.is_pro() {
            (
                "PRO",
                iced::color!(0x7c3aed),
                pal().info.scale_alpha(0.82),
                pal().info.scale_alpha(0.14),
            )
        } else {
            (
                "FREE",
                pal().blue,
                pal().blue.scale_alpha(0.65),
                pal().blue.scale_alpha(0.12),
            )
        };
        head = head
            .push(tip(
                btn(
                    row![
                        icon(ic::KEY, 16., pal().yellow),
                        label(account_label, 12., pal().fg, true),
                        surface(
                            label(pill_tag, 9., Color::WHITE, true),
                            pill_badge_bg,
                            NONE,
                            8.
                        )
                        .padding([2, 6]),
                        icon(ic::KEYBOARD_ARROW_DOWN, 14., pal().muted)
                    ]
                    .align_y(Alignment::Center)
                    .spacing(5),
                    Some(Msg::ToggleAccountMenu),
                    pill_bg,
                    pill_border,
                    18.,
                )
                .padding([5, 10]),
                tr("Tài khoản & gói dịch vụ AMC", "AMC Account & Subscription"),
            ))
            .push(tip(
                btn(
                    container(icon(
                        ic::SETTINGS,
                        17.,
                        if page == Account {
                            pal().blue
                        } else {
                            pal().muted
                        },
                    ))
                    .center(32),
                    Some(Msg::Go(Account)),
                    if page == Account {
                        pal().blue.scale_alpha(0.14)
                    } else {
                        NONE
                    },
                    if page == Account {
                        pal().blue.scale_alpha(0.5)
                    } else {
                        NONE
                    },
                    8.,
                ),
                tr("Cài đặt", "Settings"),
            ))
            .push(tip(
                btn(
                    container(icon(
                        ic::TUNE,
                        17.,
                        if project { pal().blue } else { pal().muted },
                    ))
                    .center(32),
                    Some(Msg::ToggleRight),
                    if project {
                        pal().blue.scale_alpha(0.13)
                    } else {
                        NONE
                    },
                    if project {
                        pal().blue.scale_alpha(0.65)
                    } else {
                        pal().line
                    },
                    8.,
                ),
                tr("Ẩn / Hiện cột Tùy chọn", "Toggle Options panel"),
            ))
            .push(windows_caption_buttons(
                false,
                self.is_maximized,
                self.is_focused,
            ));
        surface(head, pal().chrome(), pal().line, 0.)
            .padding([0, 10])
            .center_y(52)
            .width(Fill)
            .into()
    }
    fn rail(&self) -> El<'_> {
        let item = |p: Page| {
            let active = self.page == p || (self.page == Ledger && p == Tools);
            let is_open = self.opened.contains(&p) && !active;
            let running_bg = p == Projects && self.busy(Projects) && !active;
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
                    pal().blue
                } else if p == Projects || p == Tools {
                    pal().muted
                } else {
                    color
                },
            );
            let title = label(
                if self.wide { p.label() } else { name },
                if self.wide { 12.5 } else { 10.5 },
                if active { pal().blue } else { pal().muted },
                active,
            );
            let indicator_bar: El = if active {
                surface(space().width(3).height(24), pal().blue, NONE, 2.).into()
            } else {
                space().width(3).into()
            };
            let status_dot: Option<Color> = if running_bg {
                Some(pal().yellow)
            } else if is_open {
                Some(pal().blue.scale_alpha(0.8))
            } else {
                None
            };
            let inner: El = if self.wide {
                let mut r = row![indicator_bar, glyph, title, spacer()]
                    .spacing(8)
                    .align_y(Alignment::Center);
                if let Some(dot) = status_dot {
                    r = r.push(surface(space().width(6).height(6), dot, NONE, 3.));
                }
                if !matches!(p, Projects | Tools | Account) && self.opened.contains(&p) {
                    r = r.push(mini(
                        ic::CLOSE,
                        pal().muted,
                        20.,
                        Some(Msg::CloseToolPage(p)),
                    ));
                }
                container(r).padding([0, 6]).center_y(42).into()
            } else {
                let mut top_row = row![glyph].spacing(2).align_y(Alignment::Center);
                if let Some(dot) = status_dot {
                    top_row = top_row.push(surface(space().width(5).height(5), dot, NONE, 3.));
                }
                row![
                    indicator_bar,
                    container(
                        column![top_row, title]
                            .align_x(Alignment::Center)
                            .spacing(2),
                    )
                    .center_x(Fill)
                    .center_y(42)
                ]
                .align_y(Alignment::Center)
                .into()
            };
            let b = btn(
                inner,
                Some(Msg::Go(p)),
                if active {
                    pal().blue.scale_alpha(0.18)
                } else {
                    NONE
                },
                if active {
                    pal().blue.scale_alpha(0.65)
                } else {
                    NONE
                },
                10.,
            )
            .width(Fill);
            if self.wide {
                b.into()
            } else {
                tip(b, p.label())
            }
        };
        let section = |s| {
            container(
                column![gap(5.), divider(), gap(4.), label(s, 9., pal().faint, true)]
                    .align_x(Alignment::Center),
            )
            .padding([0, 9])
            .width(Fill)
        };
        let mut list =
            column![item(Projects), item(Tools), section(tr("GHIM", "PINNED"))].spacing(2);
        for &p in &self.pins {
            list = list.push(item(p))
        }
        let mut open = false;
        for &p in &self.opened {
            if !self.pins.contains(&p) {
                if !open {
                    list = list.push(section(tr("ĐANG MỞ", "OPEN")));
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
                        pal().muted
                    ),
                    label(
                        if self.wide {
                            tr("Thu gọn", "Collapse")
                        } else {
                            tr("Mở rộng", "Expand")
                        },
                        10.5,
                        pal().muted,
                        false
                    )
                ]
                .spacing(3)
                .align_x(Alignment::Center),
            )
            .center_x(Fill)
            .center_y(40),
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
            pal().chrome(),
            pal().line,
            0.,
        )
        .padding([6, 5])
        .width(if self.wide { 216 } else { 86 })
        .height(Fill)
        .into()
    }
    fn footer(&self) -> El<'_> {
        let p = pal();
        let running = self.busy(Projects);
        let failed = !running && self.release.exit_code.is_some_and(|c| c != 0);
        let completed =
            !running && self.release.exit_code == Some(0) && self.release.step_progress >= 0.99;
        let accent = if failed {
            p.danger
        } else if completed {
            p.green
        } else if running {
            p.blue
        } else {
            p.muted
        };
        let progress = if running {
            self.release.step_progress.clamp(0.08, 0.95)
        } else if completed || failed {
            1.0
        } else {
            0.0
        };
        let status = if !self.release.step_label.is_empty() && (running || completed || failed) {
            self.release.step_label.as_str()
        } else if running {
            tr("Đang thực thi lệnh release…", "Running release command…")
        } else {
            tr("Sẵn sàng", "Ready")
        };
        let pct = (progress * 100.0).round() as u32;
        let right_text = if failed {
            format!("{}  |  {pct}%", tr("THẤT BẠI", "FAILED"))
        } else if completed {
            format!("{}  |  100%", tr("HOÀN TẤT", "DONE"))
        } else if running {
            format!("{}  |  {pct}%", tr("ĐANG CHẠY", "RUNNING"))
        } else {
            tr("SẴN SÀNG  |  0%", "READY  |  0%").to_string()
        };
        let track = if p.has_glow {
            p.blue.scale_alpha(0.09)
        } else {
            p.line.scale_alpha(0.36)
        };
        surface(
            row![
                surface(
                    container(icon(
                        if failed {
                            ic::WARNING_AMBER
                        } else if completed {
                            ic::TASK_ALT
                        } else if running {
                            ic::ROCKET_LAUNCH
                        } else {
                            ic::BATTERY_0_BAR
                        },
                        18.,
                        accent
                    ))
                    .center(34),
                    accent.scale_alpha(if p.has_glow { 0.12 } else { 0.08 }),
                    accent.scale_alpha(0.45),
                    6.
                ),
                column![
                    row![
                        label(
                            status,
                            10.8,
                            if running || completed || failed {
                                p.fg
                            } else {
                                p.muted
                            },
                            true
                        ),
                        spacer(),
                        label(right_text, 10.4, accent, true)
                    ],
                    canvas(BatteryBar {
                        progress,
                        accent,
                        track,
                        running,
                    })
                    .width(Fill)
                    .height(13)
                ]
                .spacing(5)
            ]
            .spacing(12)
            .align_y(Alignment::Center),
            p.chrome(),
            if p.is_glass && !running {
                p.glass_rim_top.scale_alpha(0.35)
            } else {
                accent.scale_alpha(if p.has_glow { 0.5 } else { 0.28 })
            },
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
                label(title, 13., pal().fg, true),
                spacer(),
                mini(
                    if pin { ic::PUSH_PIN_FILL } else { ic::PUSH_PIN },
                    if pin { pal().blue } else { pal().muted },
                    22.,
                    Some(Msg::Pin(p))
                )
            ]
            .spacing(10)
            .align_y(Alignment::Center),
            label(desc, 12., pal().muted, false)
        ]
        .spacing(9);
        let card_btn = btn(
            inner,
            Some(Msg::Go(p)),
            if pin { pal().high } else { pal().panel },
            if pin { pal().blue } else { pal().line },
            11.,
        )
        .padding(13)
        .height(110)
        .width(Fill);
        container(material::decorate_material(card_btn, 11., pin, 0.8))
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
                icon(ic::SEARCH, 16., pal().muted),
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
            pal().strong,
            pal().line,
            8.,
        )
        .width(240)
        .padding([0, 10]);
        let back = btn(
            row![
                icon(ic::ARROW_BACK, 16., pal().fg),
                label(tr("Về Dự án", "Back to Projects"), 12., pal().fg, true)
            ]
            .spacing(8),
            Some(Msg::Go(Projects)),
            pal().strong,
            pal().line,
            8.,
        )
        .padding([8, 14]);
        let mut list = column![
            row![
                heading(ic::GRID_VIEW_FILL, tr("TRUNG TÂM CÔNG CỤ", "TOOLS HUB")),
                surface(
                    label("12", 11., pal().muted, true),
                    pal().strong,
                    pal().line,
                    12.
                )
                .padding([3, 9]),
                spacer(),
                search,
                back
            ]
            .spacing(10)
            .align_y(Alignment::Center),
            gap(14.),
            divider()
        ];
        for (i, (name_vi, name_en, glyph, items)) in GROUPS.iter().enumerate() {
            let name = tr(name_vi, name_en);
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
                    icon(*glyph, 16., pal().blue),
                    label(name, 13.5, pal().fg, true),
                    surface(
                        label(visible.len().to_string(), 10., pal().muted, true),
                        pal().strong,
                        pal().line,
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
        container(panel_box(
            container(scrolling(list).height(Fill))
                .padding(14)
                .width(Fill)
                .height(Fill),
            12.,
        ))
        .padding(14)
        .into()
    }
}
