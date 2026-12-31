use super::*;
use crate::milestone1::M1;
use amc_core::project::{MAX_CHANGELOG_CHARS, PLAY_TRACKS};
use iced::widget::column;

fn wide<'a>(symbol: char, s: &str, msg: Option<Msg>, primary: bool) -> El<'a> {
    let c = if primary { pal().base } else { pal().fg };
    btn(
        container(
            row![icon(symbol, 16., c), label(s, 12., c, true)]
                .spacing(8)
                .align_y(Alignment::Center),
        )
        .center_x(Fill)
        .center_y(30),
        msg,
        if primary { pal().blue } else { pal().strong },
        if primary { pal().blue } else { pal().line },
        8.,
    )
    .width(Fill)
    .into()
}

fn tag<'a>(symbol: char, s: &str, strong: bool) -> El<'a> {
    surface(
        row![
            icon(symbol, 13., if strong { pal().blue } else { pal().muted }),
            label(s, 11.5, if strong { pal().fg } else { pal().muted }, strong)
        ]
        .spacing(6)
        .align_y(Alignment::Center),
        if strong {
            pal().blue.scale_alpha(0.13)
        } else {
            pal().strong
        },
        if strong {
            pal().blue.scale_alpha(0.5)
        } else {
            pal().line
        },
        6.,
    )
    .padding([5, 9])
    .into()
}

fn action_pill<'a>(symbol: char, s: &str, msg: Option<Msg>, accent: bool) -> El<'a> {
    let fg = if accent { pal().base } else { pal().fg };
    btn(
        row![icon(symbol, 14., fg), label(s, 11.5, fg, true)]
            .spacing(6)
            .align_y(Alignment::Center),
        msg,
        if accent { pal().blue } else { pal().strong },
        if accent { pal().blue } else { pal().line },
        6.,
    )
    .padding([6, 10])
    .into()
}

impl App {
    pub(super) fn projects(&self, size: Size) -> El<'_> {
        let mut body = Row::new().spacing(12).height(Fill);
        let width = size.width - if self.wide { 216. } else { 86. };
        if self.left {
            body = body.push(self.sidebar((width * 0.24).clamp(212., 272.)))
        }
        let zone = column![
            self.flows(),
            container(surface(space().width(44).height(2), pal().border, NONE, 1.))
                .center_x(Fill)
                .center_y(14),
            self.log_panel()
        ]
        .height(Fill);
        body = body.push(zone.width(Fill));
        if self.right && width > 960. {
            body = body.push(self.options((width * 0.29).clamp(250., 372.)))
        }
        container(body).padding(12).width(Fill).height(Fill).into()
    }

    fn sidebar(&self, width: f32) -> El<'_> {
        let mut list = column![
            row![
                heading(ic::FOLDER, "DỰ ÁN"),
                spacer(),
                mini(ic::CHEVRON_LEFT, pal().fg, 30., Some(Msg::ToggleLeft))
            ]
            .align_y(Alignment::Center),
            wide(
                ic::DRIVE_FOLDER_UPLOAD,
                "Chọn thư mục",
                (!self.demo).then_some(Msg::Pick),
                true
            )
        ]
        .spacing(11);
        if let Some(p) = &self.project {
            let name = p.path.file_name().unwrap_or_default().to_string_lossy();
            let mut card = column![
                row![
                    surface(
                        container(icon(ic::DASHBOARD, 15., pal().blue)).center(28),
                        pal().blue.scale_alpha(0.12),
                        pal().blue.scale_alpha(0.4),
                        6.
                    ),
                    label(cut(&name, 18), 15., pal().fg, true),
                    spacer(),
                    mini(ic::COPY, pal().fg, 28., Some(Msg::CopyPath))
                ]
                .align_y(Alignment::Center)
                .spacing(8),
                label(self.path(), 11.5, pal().muted, false).font(Font::MONOSPACE),
                row![
                    tag(ic::SELL, &cut(&p.version, 11), true),
                    tag(
                        ic::TERMINAL,
                        &format!(
                            "{} auto tools",
                            p.commands
                                .iter()
                                .filter(|s| s.program != "fastlane")
                                .count()
                        ),
                        false
                    )
                ]
                .spacing(6)
            ]
            .spacing(8);
            if !p.application_id.is_empty() {
                card = card.push(
                    label(
                        format!("Android: {}", cut(&p.application_id, 28)),
                        10.5,
                        pal().muted,
                        false,
                    )
                    .font(Font::MONOSPACE),
                );
            }
            if !p.bundle_id.is_empty() {
                card = card.push(
                    label(
                        format!("iOS: {}", cut(&p.bundle_id, 30)),
                        10.5,
                        pal().muted,
                        false,
                    )
                    .font(Font::MONOSPACE),
                );
            }
            let mut badges = Row::new().spacing(6);
            if p.play {
                badges = badges.push(tag(
                    ic::ANDROID,
                    &format!("CH Play · {}", self.release.config.track),
                    false,
                ));
            }
            if p.has_ios {
                badges = badges.push(tag(ic::PUBLIC, "iOS", false));
            }
            if p.play || p.has_ios {
                card = card.push(badges.wrap());
            }
            card = card.push(wide(
                ic::TASK_ALT,
                "Thiết lập store",
                Some(Msg::Options(1)),
                false,
            ));
            list = list.push(card_3d(container(card).padding(12).width(Fill), true, 12.));
        }
        list = list.push(heading(ic::HISTORY, "GẦN ĐÂY"));
        if self.board.recents.len() > 3 {
            list = list.push(
                text_input("Lọc dự án gần đây…", self.value(Field::RecentFilter))
                    .on_input(|v| Msg::Type(Field::RecentFilter, v))
                    .size(11.5)
                    .padding([7, 9])
                    .style(entry_style),
            );
        }
        if self.board.recents.is_empty() {
            list = list.push(
                container(
                    column![
                        icon(ic::FOLDER_OFF, 22., pal().faint),
                        label("Chưa lưu dự án nào", 12., pal().muted, false)
                    ]
                    .align_x(Alignment::Center)
                    .spacing(8),
                )
                .center_x(Fill)
                .center_y(350),
            )
        } else {
            let needle = self.value(Field::RecentFilter).trim().to_lowercase();
            let active_path = self.project.as_ref().map(|p| &p.path);
            for path in &self.board.recents {
                let full = path.display().to_string();
                if !needle.is_empty() && !full.to_lowercase().contains(&needle) {
                    continue;
                }
                let base = path
                    .file_name()
                    .unwrap_or_default()
                    .to_string_lossy()
                    .into_owned();
                let is_active = active_path == Some(path);
                list = list.push(
                    surface(
                        row![
                            btn(
                                column![
                                    row![
                                        icon(
                                            if is_active { ic::TASK_ALT } else { ic::FOLDER },
                                            14.,
                                            if is_active { pal().green } else { pal().blue }
                                        ),
                                        label(
                                            cut(&base, 20),
                                            12.,
                                            if is_active { pal().fg } else { pal().muted },
                                            is_active
                                        )
                                    ]
                                    .spacing(6)
                                    .align_y(Alignment::Center),
                                    label(cut(&full, 30), 10., pal().faint, false)
                                        .font(Font::MONOSPACE)
                                ]
                                .spacing(2),
                                Some(Msg::Open(path.clone())),
                                NONE,
                                NONE,
                                6.
                            )
                            .padding([5, 6])
                            .width(Fill),
                            tip(
                                mini(
                                    ic::OPEN_IN_NEW,
                                    pal().muted,
                                    22.,
                                    Some(Msg::M1(M1::OpenFolder(path.clone())))
                                ),
                                "Mở thư mục"
                            ),
                            tip(
                                mini(
                                    ic::CLOSE,
                                    pal().muted,
                                    20.,
                                    Some(Msg::M1(M1::RemoveRecent(path.clone())))
                                ),
                                "Gỡ khỏi danh sách"
                            ),
                        ]
                        .align_y(Alignment::Center)
                        .spacing(2),
                        if is_active {
                            pal().blue.scale_alpha(0.12)
                        } else {
                            pal().strong
                        },
                        if is_active {
                            pal().blue.scale_alpha(0.55)
                        } else {
                            pal().line
                        },
                        8.,
                    )
                    .padding([3, 4])
                    .width(Fill),
                );
            }
        }
        container(panel_box(
            container(scrolling(list))
                .padding(13)
                .width(Fill)
                .height(Fill),
            12.,
        ))
        .width(width)
        .height(Fill)
        .into()
    }

    fn flows(&self) -> El<'_> {
        let (store_cnt, script_cnt, lane_cnt) = if let Some(p) = &self.project {
            let stores = usize::from(p.play) + usize::from(p.has_ios);
            let lanes = p
                .commands
                .iter()
                .filter(|c| c.program == "fastlane")
                .count();
            let scripts = p.commands.len().saturating_sub(lanes);
            (stores, scripts, lanes)
        } else {
            (0, 0, 0)
        };
        let tab_label = |base: &str, count: usize| -> String {
            if count > 0 {
                format!("{base} ({count})")
            } else {
                base.into()
            }
        };
        let mut tabs = Row::new().spacing(3);
        for (i, (glyph, name)) in [
            (
                ic::PLAY_CIRCLE_OUTLINE,
                tab_label("Bản trên store", store_cnt),
            ),
            (ic::ACCOUNT_TREE, tab_label("Luồng tự động", script_cnt)),
            (ic::CODE, tab_label("Lệnh Fastlane", lane_cnt)),
            (ic::CONSTRUCTION, "Tác vụ & Git (7)".into()),
        ]
        .into_iter()
        .enumerate()
        {
            tabs = tabs.push(token(glyph, name, self.flow == i, Some(Msg::Flow(i))))
        }
        let mut body = Column::new().spacing(10);
        if let Some(s) = &self.confirm {
            body = body
                .push(heading(ic::WARNING_AMBER, "Xác nhận chạy lệnh"))
                .push(line(s.directory.display().to_string()))
                .push(text(s.title()))
                .push(line(
                    "Lệnh có thể sửa hoặc phát hành dự án. Biến môi trường Release (PLAY_TRACK, UPLOAD_PLAY_IMAGES) sẽ được truyền tự động.",
                ))
                .push(
                    row![
                        action("Chạy", Msg::Confirm).style(button::danger),
                        choice("Hủy", false, Msg::Cancel)
                    ]
                    .spacing(10),
                );
        } else if let Some(p) = &self.project {
            if self.flow == 0 {
                use crate::release_workflow::{AppStoreCompare, ChPlayCompare, Rw};
                let name = p.path.file_name().unwrap_or_default().to_string_lossy();
                let creds = self.active_store_creds();
                let store_configured_count =
                    usize::from(creds.has_google_play_json() || creds.has_any_signing())
                        + usize::from(creds.has_p8_required());
                let configured = store_configured_count > 0;
                let status_label = if configured {
                    format!("{store_configured_count} store đã thiết lập key")
                } else {
                    "chưa thiết lập key store".into()
                };
                body = body.push(
                    row![
                        icon(
                            ic::ARCHIVE,
                            16.,
                            if configured { pal().blue } else { pal().muted }
                        ),
                        label(
                            format!("{} · {status_label}", cut(&name, 22)),
                            12.,
                            if configured { pal().fg } else { pal().muted },
                            true
                        ),
                        spacer(),
                        btn(
                            row![
                                icon(ic::REFRESH, 16., pal().fg),
                                label("Làm mới", 12., pal().fg, true)
                            ]
                            .spacing(7),
                            (!self.demo
                                && !self.rw.refreshing_play
                                && !self.rw.refreshing_app_store)
                                .then_some(Msg::Rw(Rw::RefreshAllStores)),
                            NONE,
                            pal().line,
                            7.
                        )
                        .padding([7, 13])
                    ]
                    .spacing(7)
                    .align_y(Alignment::Center),
                );

                // Android CH Play card (1:1 with Flutter `_ChPlayProjectCard`)
                let snap = &self.rw.play_snapshot;
                let (cmp_lbl, cmp_col) = match snap.status {
                    ChPlayCompare::LocalHigher => ("Mới hơn store", pal().yellow),
                    ChPlayCompare::Equal => ("Khớp store", pal().green),
                    ChPlayCompare::LocalBehind => ("Cũ hơn store", pal().danger),
                    ChPlayCompare::MissingCreds => ("Thiếu JSON", pal().danger),
                    ChPlayCompare::Failed => ("Lỗi", pal().danger),
                    ChPlayCompare::Unknown => ("Chưa kiểm tra", pal().muted),
                };
                let play_store_val = snap
                    .store_code
                    .map(|c| format!("+{c}"))
                    .unwrap_or_else(|| "-".into());
                let play_strip = surface(
                    row![
                        column![
                            label("Ở máy", 10., pal().muted, false),
                            label(format!("v{}", p.version), 12., pal().fg, true)
                                .font(Font::MONOSPACE)
                        ]
                        .spacing(1),
                        surface(space().width(1).height(24), pal().line, NONE, 0.),
                        column![
                            label("Trên store", 10., pal().muted, false),
                            label(play_store_val, 12., pal().fg, true).font(Font::MONOSPACE)
                        ]
                        .spacing(1),
                    ]
                    .spacing(10)
                    .align_y(Alignment::Center),
                    pal().well(),
                    pal().line,
                    8.,
                )
                .padding([5, 10]);

                let mut play_footer_parts: Vec<String> = vec![if creds.has_google_play_json() {
                    "Đã lưu JSON".into()
                } else {
                    "Chưa lưu JSON".into()
                }];
                if creds.has_any_signing() {
                    play_footer_parts.push("Khoá ký JKS".into());
                }
                if !snap.checked_at.is_empty() {
                    play_footer_parts.push(cut(&snap.checked_at, 16));
                } else {
                    play_footer_parts.push("Chưa kiểm tra lần nào".into());
                }

                let mut play_card = column![
                    row![
                        surface(
                            container(icon(ic::ANDROID, 18., pal().green)).center(34),
                            pal().green.scale_alpha(0.14),
                            pal().green.scale_alpha(0.4),
                            9.
                        ),
                        column![
                            label("CH Play", 13., pal().fg, true),
                            label(
                                if p.application_id.is_empty() {
                                    format!("Chưa có app ID · {}", self.release.config.track)
                                } else {
                                    format!("{} · {}", p.application_id, self.release.config.track)
                                },
                                10.8,
                                pal().muted,
                                false
                            )
                            .font(Font::MONOSPACE)
                        ]
                        .spacing(2)
                        .width(Fill),
                        play_strip,
                        surface(
                            label(cmp_lbl, 10.5, cmp_col, true),
                            cmp_col.scale_alpha(0.14),
                            cmp_col.scale_alpha(0.45),
                            12.
                        )
                        .padding([4, 9]),
                    ]
                    .spacing(9)
                    .align_y(Alignment::Center)
                ]
                .spacing(9);
                if !snap.message.is_empty() {
                    play_card =
                        play_card.push(label(snap.message.as_str(), 11., pal().muted, false));
                }
                play_card = play_card.push(divider()).push(
                    row![
                        icon(
                            ic::LOCK_OUTLINE,
                            13.5,
                            if creds.has_google_play_json() {
                                pal().green
                            } else {
                                pal().muted
                            }
                        ),
                        label(play_footer_parts.join(" · "), 11., pal().muted, false).width(Fill),
                        action_pill(
                            ic::ROCKET_LAUNCH,
                            "Release",
                            Some(Msg::Rw(Rw::OpenDialog)),
                            true,
                        ),
                        action_pill(
                            ic::REFRESH,
                            if self.rw.refreshing_play {
                                "Đang check…"
                            } else {
                                "Làm mới"
                            },
                            (!self.rw.refreshing_play).then_some(Msg::Rw(Rw::RefreshChPlay)),
                            false,
                        ),
                        action_pill(ic::KEY, "Key", Some(Msg::Rw(Rw::OpenAndroidCreds)), false),
                        action_pill(ic::FACT_CHECK, "AAB", Some(Msg::Go(Bundle)), false),
                    ]
                    .spacing(7)
                    .align_y(Alignment::Center),
                );
                body = body.push(card_3d(
                    container(play_card).padding(12).width(Fill),
                    false,
                    12.,
                ));

                // iOS App Store card (1:1 with Flutter `_AppStoreProjectCard`)
                let ios_snap = &self.rw.app_store_snapshot;
                let (ios_lbl, ios_col) = match ios_snap.status {
                    AppStoreCompare::LocalHigher => ("Mới hơn TestFlight", pal().yellow),
                    AppStoreCompare::Equal => ("Khớp store", pal().green),
                    AppStoreCompare::LocalBehind => ("Cũ hơn TestFlight", pal().danger),
                    AppStoreCompare::MissingCreds => ("Thiếu key", pal().danger),
                    AppStoreCompare::MissingBundleId => ("Thiếu bundle ID", pal().danger),
                    AppStoreCompare::Failed => ("Lỗi", pal().danger),
                    AppStoreCompare::Unknown => ("Chưa kiểm tra", pal().muted),
                };
                let tf_val = ios_snap
                    .testflight_build
                    .map(|c| format!("+{c}"))
                    .unwrap_or_else(|| "-".into());
                let live_val = match (
                    ios_snap.live_version.as_deref(),
                    ios_snap.edit_version.as_deref(),
                ) {
                    (Some(l), Some(e)) if e != l => format!("{l} → {e}"),
                    (Some(l), _) => l.to_string(),
                    (None, Some(e)) => format!("{e} (edit)"),
                    (None, None) => "-".into(),
                };
                let ios_strip = surface(
                    row![
                        column![
                            label("Ở máy", 10., pal().muted, false),
                            label(format!("v{}", p.version), 12., pal().fg, true)
                                .font(Font::MONOSPACE)
                        ]
                        .spacing(1),
                        surface(space().width(1).height(24), pal().line, NONE, 0.),
                        column![
                            label("TestFlight", 10., pal().muted, false),
                            label(tf_val, 12., pal().fg, true).font(Font::MONOSPACE)
                        ]
                        .spacing(1),
                        surface(space().width(1).height(24), pal().line, NONE, 0.),
                        column![
                            label("App Store", 10., pal().muted, false),
                            label(live_val, 12., pal().fg, true).font(Font::MONOSPACE)
                        ]
                        .spacing(1),
                    ]
                    .spacing(10)
                    .align_y(Alignment::Center),
                    pal().well(),
                    pal().line,
                    8.,
                )
                .padding([5, 10]);

                let mut ios_sub = if p.bundle_id.is_empty() {
                    "Chưa có bundle ID · ios".to_string()
                } else {
                    format!("{} · ios", p.bundle_id)
                };
                if !creds.team_id.trim().is_empty() {
                    ios_sub.push_str(" · Team ID");
                }
                if creds.in_house {
                    ios_sub.push_str(" · In-house");
                }
                let mut ios_footer_parts: Vec<String> = vec![if creds.has_p8_required() {
                    "API key (.p8) đã lưu".into()
                } else {
                    "Chưa lưu key .p8".into()
                }];
                if let Some(st) = &ios_snap.app_store_state {
                    ios_footer_parts.push(st.clone());
                }
                if !ios_snap.checked_at.is_empty() {
                    ios_footer_parts.push(cut(&ios_snap.checked_at, 16));
                } else {
                    ios_footer_parts.push("Chưa kiểm tra lần nào".into());
                }

                let mut ios_card = column![
                    row![
                        surface(
                            container(icon(ic::PUBLIC, 18., pal().info)).center(34),
                            pal().info.scale_alpha(0.14),
                            pal().info.scale_alpha(0.4),
                            9.
                        ),
                        column![
                            label("App Store", 13., pal().fg, true),
                            label(ios_sub, 10.8, pal().muted, false).font(Font::MONOSPACE)
                        ]
                        .spacing(2)
                        .width(Fill),
                        ios_strip,
                        surface(
                            label(ios_lbl, 10.5, ios_col, true),
                            ios_col.scale_alpha(0.14),
                            ios_col.scale_alpha(0.45),
                            12.
                        )
                        .padding([4, 9]),
                    ]
                    .spacing(9)
                    .align_y(Alignment::Center)
                ]
                .spacing(9);
                if !ios_snap.message.is_empty() {
                    ios_card =
                        ios_card.push(label(ios_snap.message.as_str(), 11., pal().muted, false));
                }
                ios_card = ios_card.push(divider()).push(
                    row![
                        icon(
                            ic::LOCK_OUTLINE,
                            13.5,
                            if creds.has_p8_required() {
                                pal().info
                            } else {
                                pal().muted
                            }
                        ),
                        label(ios_footer_parts.join(" · "), 11., pal().muted, false).width(Fill),
                        action_pill(
                            ic::ROCKET_LAUNCH,
                            "Release",
                            Some(Msg::Rw(Rw::OpenDialog)),
                            true,
                        ),
                        action_pill(
                            ic::REFRESH,
                            if self.rw.refreshing_app_store {
                                "Đang check…"
                            } else {
                                "Làm mới"
                            },
                            (!self.rw.refreshing_app_store).then_some(Msg::Rw(Rw::RefreshAppStore)),
                            false,
                        ),
                        action_pill(ic::KEY, "Key", Some(Msg::Rw(Rw::OpenIosCreds)), false),
                    ]
                    .spacing(7)
                    .align_y(Alignment::Center),
                );
                body = body.push(card_3d(
                    container(ios_card).padding(12).width(Fill),
                    false,
                    12.,
                ));

                // Latest healable failure shortcut if any for current project
                if let Some(open_err) = self.ledger.items.iter().find(|e| {
                    e.project == p.path && e.status == ledger::Status::Open && e.playbook.is_some()
                }) && let Some(pb) = open_err.playbook
                {
                    body = body.push(
                        surface(
                            row![
                                icon(ic::TROUBLESHOOT, 16., pal().yellow),
                                column![
                                    label(
                                        format!("Auto-Healer đề xuất: {}", open_err.reason),
                                        12.,
                                        pal().yellow,
                                        true
                                    ),
                                    label(pb.label(), 11., pal().muted, false)
                                ]
                                .spacing(2)
                                .width(Fill),
                                action_pill(
                                    ic::AUTO_AWESOME,
                                    "Tự sửa",
                                    (!self.demo && !self.busy(Projects))
                                        .then(|| Msg::M1(M1::HealEntry(open_err.id.clone()))),
                                    true,
                                )
                            ]
                            .spacing(10)
                            .align_y(Alignment::Center),
                            iced::color!(0x2b2416),
                            pal().yellow.scale_alpha(0.5),
                            9.,
                        )
                        .padding(11)
                        .width(Fill),
                    );
                }
            } else if self.flow == 1 {
                // Tab 1: Automation scripts in `auto/` (matching Flutter `_CicdFlowGrid`)
                let scripts: Vec<_> = p
                    .commands
                    .iter()
                    .filter(|s| s.program != "fastlane")
                    .collect();
                if scripts.is_empty() {
                    body = body.push(card_3d(
                        container(
                            column![
                                icon(ic::TERMINAL, 26., pal().muted),
                                label(
                                    "Chưa tìm thấy script tự động trong thư mục auto/.",
                                    12.5,
                                    pal().muted,
                                    false
                                ),
                                action_pill(
                                    ic::CONSTRUCTION,
                                    "Khởi tạo Android CI/CD mẫu",
                                    Some(Msg::M1(M1::ScaffoldCicd(false))),
                                    true
                                )
                            ]
                            .spacing(8)
                            .align_x(Alignment::Center),
                        )
                        .padding(20)
                        .center_x(Fill),
                        false,
                        12.,
                    ));
                } else {
                    for chunk in scripts.chunks(2) {
                        let mut grid_row = Row::new().spacing(10);
                        for s in chunk {
                            let file_name = s
                                .args
                                .first()
                                .and_then(|a| a.rsplit('/').next())
                                .unwrap_or("script");
                            let desc = match file_name {
                                "release.sh" => "Chạy toàn bộ luồng release tự động",
                                "control_ver_code.sh" => "Tăng versionCode trong pubspec.yaml",
                                "control_ver_name.sh" => "Cập nhật versionName cho bản phát hành",
                                "commit.sh" => "Commit & push thay đổi lên Git",
                                "merge.sh" => "Merge nhánh release sang nhánh đích",
                                "deploy.sh" => "Build & upload bản phát hành lên Store",
                                "check_play_images.dart" => {
                                    "Kiểm tra ảnh & icon CH Play trước upload"
                                }
                                _ if !s.description.is_empty() => s.description.as_str(),
                                _ => "Script tự động hoá trong thư mục auto/",
                            };
                            let inner = column![
                                row![
                                    surface(
                                        container(icon(ic::TERMINAL, 16., pal().green)).center(30),
                                        pal().green.scale_alpha(0.14),
                                        pal().green.scale_alpha(0.36),
                                        8.
                                    ),
                                    column![
                                        label(file_name, 13., pal().fg, true),
                                        label(cut(desc, 48), 11., pal().muted, false),
                                    ]
                                    .spacing(2)
                                    .width(Fill),
                                ]
                                .spacing(9)
                                .align_y(Alignment::Center),
                                row![
                                    surface(
                                        label(cut(&s.title(), 30), 10.5, pal().muted, false)
                                            .font(Font::MONOSPACE),
                                        pal().well(),
                                        NONE,
                                        5.
                                    )
                                    .padding([4, 7])
                                    .width(Fill),
                                    tip(
                                        btn(
                                            container(icon(
                                                ic::PLAY_CIRCLE_OUTLINE,
                                                18.,
                                                pal().on_accent
                                            ))
                                            .center(30),
                                            (!self.busy(Projects)).then(|| Msg::Run((*s).clone())),
                                            pal().blue,
                                            NONE,
                                            8.
                                        ),
                                        format!("Chạy {}", s.title())
                                    )
                                ]
                                .spacing(8)
                                .align_y(Alignment::Center)
                            ]
                            .spacing(10);
                            grid_row = grid_row.push(card_3d(
                                container(inner).padding(12).width(Fill),
                                false,
                                12.,
                            ));
                        }
                        if chunk.len() == 1 {
                            grid_row = grid_row.push(spacer());
                        }
                        body = body.push(grid_row);
                    }
                }
            } else if self.flow == 2 {
                // Tab 2: Fastlane lanes in 2-column grid (matching Flutter `_FastlanePanel`)
                let lanes: Vec<_> = p
                    .commands
                    .iter()
                    .filter(|s| s.program == "fastlane")
                    .collect();
                if lanes.is_empty() {
                    body = body.push(card_3d(
                        container(label(
                            "Không tìm thấy lane trong android/fastlane/Fastfile hoặc ios/fastlane/Fastfile.",
                            12.5,
                            pal().muted,
                            false,
                        ))
                        .padding(20)
                        .center_x(Fill),
                        false,
                        12.,
                    ));
                } else {
                    for chunk in lanes.chunks(2) {
                        let mut grid_row = Row::new().spacing(10);
                        for s in chunk {
                            let is_ios = s.args.first().is_some_and(|a| a == "ios");
                            let accent = if is_ios { pal().info } else { pal().green };
                            let lane_name = s.args.last().map(String::as_str).unwrap_or("lane");
                            let inner = column![
                                row![
                                    surface(
                                        container(icon(
                                            if is_ios { ic::PUBLIC } else { ic::ANDROID },
                                            16.,
                                            accent
                                        ))
                                        .center(30),
                                        accent.scale_alpha(0.14),
                                        accent.scale_alpha(0.38),
                                        8.
                                    ),
                                    column![
                                        label(lane_name, 13., pal().fg, true),
                                        label(
                                            if s.description.is_empty() {
                                                if is_ios {
                                                    "iOS Fastlane"
                                                } else {
                                                    "Android Fastlane"
                                                }
                                            } else {
                                                &s.description
                                            },
                                            11.,
                                            pal().muted,
                                            false
                                        ),
                                    ]
                                    .spacing(2)
                                    .width(Fill),
                                ]
                                .spacing(9)
                                .align_y(Alignment::Center),
                                row![
                                    surface(
                                        label(cut(&s.title(), 30), 10.5, pal().muted, false)
                                            .font(Font::MONOSPACE),
                                        pal().well(),
                                        NONE,
                                        5.
                                    )
                                    .padding([4, 7])
                                    .width(Fill),
                                    tip(
                                        btn(
                                            container(icon(
                                                ic::PLAY_CIRCLE_OUTLINE,
                                                18.,
                                                pal().on_accent
                                            ))
                                            .center(30),
                                            (!self.busy(Projects)).then(|| Msg::Run((*s).clone())),
                                            pal().blue,
                                            NONE,
                                            8.
                                        ),
                                        format!("Chạy {}", s.title())
                                    )
                                ]
                                .spacing(8)
                                .align_y(Alignment::Center)
                            ]
                            .spacing(10);
                            grid_row = grid_row.push(card_3d(
                                container(inner).padding(12).width(Fill),
                                false,
                                12.,
                            ));
                        }
                        if chunk.len() == 1 {
                            grid_row = grid_row.push(spacer());
                        }
                        body = body.push(grid_row);
                    }
                }
            } else {
                // Tab 3: Tasks & Git — 7 Flutter project tasks + Git Manager banner
                body =
                    body.push(card_3d(
                        container(
                            row![
                            icon(ic::ACCOUNT_TREE, 19., pal().blue),
                            column![
                                label("Git Manager", 13.5, pal().fg, true),
                                label(
                                    "Quản lý 21 repo, diff, commit, PR & nhánh của dự án hiện tại",
                                    11.5,
                                    pal().muted,
                                    false
                                )
                            ]
                            .spacing(2)
                            .width(Fill),
                            action_pill(ic::OPEN_IN_NEW, "Mở Git Manager", Some(Msg::Go(Git)), true)
                        ]
                            .spacing(10)
                            .align_y(Alignment::Center),
                        )
                        .padding([10, 12])
                        .width(Fill),
                        false,
                        12.,
                    ));

                let busy = self.busy(Projects);
                let task_card = |glyph: char,
                                 title: &'static str,
                                 sub: &'static str,
                                 accent: Color,
                                 msg: Msg|
                 -> El<'_> {
                    btn(
                        row![
                            surface(
                                container(icon(glyph, 17., accent)).center(32),
                                accent.scale_alpha(0.14),
                                accent.scale_alpha(0.36),
                                8.
                            ),
                            column![
                                label(title, 12.5, pal().fg, true),
                                label(sub, 11., pal().muted, false),
                            ]
                            .spacing(2)
                            .width(Fill),
                            icon(ic::CHEVRON_RIGHT, 15., pal().muted)
                        ]
                        .spacing(9)
                        .align_y(Alignment::Center),
                        (!busy).then_some(msg),
                        pal().panel,
                        pal().line,
                        10.,
                    )
                    .padding(11)
                    .width(Fill)
                    .into()
                };

                body = body
                    .push(heading(ic::TERMINAL, "FLUTTER & GIT"))
                    .push(
                        row![
                            task_card(
                                ic::ACCOUNT_TREE,
                                "Pull nhánh từ Remote",
                                "git pull <remote> <branch>",
                                pal().blue,
                                Msg::M1(M1::TogglePullPanel)
                            ),
                            task_card(
                                ic::CLEANING_SERVICES,
                                "Flutter Clean",
                                "Xoá build/ và cache Flutter",
                                pal().green,
                                Msg::M1(M1::RunProjectTask("flutter_clean"))
                            ),
                        ]
                        .spacing(10),
                    )
                    .push(
                        row![
                            task_card(
                                ic::ARCHIVE,
                                "Flutter Pub Get",
                                "Cập nhật dependencies pubspec.yaml",
                                pal().blue,
                                Msg::M1(M1::RunProjectTask("flutter_pub_get"))
                            ),
                            task_card(
                                ic::REFRESH,
                                "Cập nhật Fastlane (gem)",
                                "gem update fastlane",
                                pal().info,
                                Msg::M1(M1::RunProjectTask("update_fastlane"))
                            ),
                        ]
                        .spacing(10),
                    );

                if self.release.show_pull_panel {
                    body = body.push(card_3d(
                        container(
                            column![
                                label("Pull nhánh từ Remote", 13., pal().fg, true),
                                row![
                                    text_input(
                                        "Remote (vd: origin)",
                                        self.value(Field::PullRemote)
                                    )
                                    .on_input(|v| Msg::Type(Field::PullRemote, v))
                                    .size(12)
                                    .padding(8)
                                    .style(entry_style)
                                    .width(140),
                                    text_input("Branch (vd: main)", self.value(Field::PullBranch))
                                        .on_input(|v| Msg::Type(Field::PullBranch, v))
                                        .on_submit(Msg::M1(M1::RunPullBranch))
                                        .size(12)
                                        .padding(8)
                                        .style(entry_style)
                                        .width(Fill),
                                    action("Pull ngay", Msg::M1(M1::RunPullBranch))
                                        .padding([7, 13]),
                                    choice("Đóng", false, Msg::M1(M1::TogglePullPanel))
                                        .padding([7, 10])
                                ]
                                .spacing(8)
                                .align_y(Alignment::Center)
                            ]
                            .spacing(8),
                        )
                        .padding(12)
                        .width(Fill),
                        true,
                        11.,
                    ));
                }

                body = body
                    .push(heading(ic::ANDROID, "ANDROID CI/CD & KEYSTORE"))
                    .push(
                        row![
                            task_card(
                                ic::ANDROID,
                                "Clone Android CI/CD (Thích ứng)",
                                "Tạo Fastfile tách build_aab + upload_to_chplay",
                                pal().green,
                                Msg::M1(M1::ScaffoldCicd(false))
                            ),
                            task_card(
                                ic::CONSTRUCTION,
                                "Clone Android CI/CD (Dự phòng)",
                                "Tạo Fastfile gộp build & upload kiểu cũ",
                                pal().yellow,
                                Msg::M1(M1::ScaffoldCicd(true))
                            ),
                        ]
                        .spacing(10),
                    )
                    .push(
                        row![
                            task_card(
                                ic::KEY,
                                "Tạo Android Keystore (.jks)",
                                "Sinh khóa ký RSA 2048 qua keytool",
                                pal().info,
                                Msg::M1(M1::ToggleJksPanel)
                            ),
                            spacer()
                        ]
                        .spacing(10),
                    );

                if self.release.show_jks_panel {
                    body = body.push(card_3d(
                        container(
                            column![
                                label(
                                    "Tạo Android Keystore (android/app/upload-keystore.jks)",
                                    13.,
                                    pal().fg,
                                    true
                                ),
                                row![
                                    text_input(
                                        "Key Alias (vd: upload)",
                                        self.value(Field::JksAlias)
                                    )
                                    .on_input(|v| Msg::Type(Field::JksAlias, v))
                                    .size(12)
                                    .padding(8)
                                    .style(entry_style)
                                    .width(170),
                                    text_input(
                                        "Mật khẩu keystore (>=6 ký tự)",
                                        self.value(Field::JksPassword)
                                    )
                                    .secure(true)
                                    .on_input(|v| Msg::Type(Field::JksPassword, v))
                                    .on_submit(Msg::M1(M1::GenerateKeystore))
                                    .size(12)
                                    .padding(8)
                                    .style(entry_style)
                                    .width(Fill),
                                ]
                                .spacing(8),
                                row![
                                    choice(
                                        if self.release.jks_force {
                                            "☑ Ghi đè nếu đã tồn tại"
                                        } else {
                                            "☐ Không ghi đè file cũ"
                                        },
                                        self.release.jks_force,
                                        Msg::M1(M1::ToggleJksForce)
                                    )
                                    .padding([6, 10]),
                                    spacer(),
                                    choice("Đóng", false, Msg::M1(M1::ToggleJksPanel))
                                        .padding([7, 10]),
                                    action("Tạo .jks", Msg::M1(M1::GenerateKeystore))
                                        .padding([7, 14])
                                ]
                                .spacing(8)
                                .align_y(Alignment::Center)
                            ]
                            .spacing(8),
                        )
                        .padding(12)
                        .width(Fill),
                        true,
                        11.,
                    ));
                }
            }
        } else {
            body = body.push(
                container(
                    column![
                        icon(ic::FOLDER, 34., pal().blue),
                        text("Chọn thư mục dự án"),
                        action("Chọn thư mục", Msg::Pick)
                    ]
                    .spacing(14)
                    .align_x(Alignment::Center),
                )
                .center_x(Fill)
                .center_y(230),
            );
        }
        container(panel_box(
            container(
                column![
                    surface(tabs, pal().well(), pal().line, 10.).padding([5, 5]),
                    scrolling(body).height(Fill)
                ]
                .spacing(10),
            )
            .padding(13)
            .width(Fill)
            .height(Fill),
            12.,
        ))
        .height(Length::FillPortion(if self.release.log_expanded {
            28
        } else {
            64
        }))
        .width(Fill)
        .into()
    }

    pub(super) fn log_panel(&self) -> El<'_> {
        let running = self.release.cancel_tx.is_some();
        let line_count = self.release.log_lines.len();
        let mut title = row![heading(
            ic::NOTES,
            if running {
                "LOG · ĐANG CHẠY…"
            } else {
                "LOG"
            }
        ),]
        .spacing(6)
        .align_y(Alignment::Center);

        if line_count > 0 {
            title = title.push(
                surface(
                    label(format!("{line_count} dòng"), 10., pal().muted, true),
                    pal().high,
                    pal().line,
                    10.,
                )
                .padding([2, 7]),
            );
        }
        if self.release.yes_no_prompt.is_some() {
            title = title.push(
                surface(
                    label("Chờ xác nhận", 10., pal().yellow, true),
                    pal().yellow.scale_alpha(0.15),
                    pal().yellow.scale_alpha(0.5),
                    10.,
                )
                .padding([2, 7]),
            );
        } else if running {
            title = title.push(
                surface(
                    label("Stdin mở", 10., pal().blue, true),
                    pal().blue.scale_alpha(0.15),
                    pal().blue.scale_alpha(0.5),
                    10.,
                )
                .padding([2, 7]),
            );
        }
        if let Some(code) = self.release.exit_code {
            let col = if code == 0 { pal().green } else { pal().danger };
            title = title.push(
                surface(
                    label(format!("Thoát {code}"), 10., col, true),
                    col.scale_alpha(0.14),
                    col.scale_alpha(0.5),
                    10.,
                )
                .padding([2, 7]),
            );
        }
        title = title
            .push(spacer())
            .push(tip(
                mini(ic::TROUBLESHOOT, pal().muted, 24., Some(Msg::Go(Ledger))),
                "Sổ lỗi Release",
            ))
            .push(tip(
                mini(
                    ic::SEARCH,
                    if self.release.show_log_filter {
                        pal().blue
                    } else {
                        pal().muted
                    },
                    24.,
                    Some(Msg::M1(M1::ToggleLogFilter)),
                ),
                "Lọc dòng log",
            ))
            .push(tip(
                mini(ic::COPY, pal().muted, 24., Some(Msg::M1(M1::CopyAllLog))),
                "Sao chép toàn bộ log",
            ))
            .push(tip(
                mini(ic::CLOSE, pal().muted, 24., Some(Msg::M1(M1::ClearLog))),
                "Xoá log",
            ))
            .push(tip(
                mini(
                    ic::OPEN_IN_NEW,
                    if self.release.log_expanded {
                        pal().blue
                    } else {
                        pal().muted
                    },
                    24.,
                    Some(Msg::M1(M1::ToggleLogExpand)),
                ),
                if self.release.log_expanded {
                    "Thu gọn khung log"
                } else {
                    "Mở rộng khung log"
                },
            ));

        let filter_q = self.value(Field::LogFilter).trim().to_lowercase();
        let log_content: El<'_> = if !self.release.log_lines.is_empty() {
            let mut col = Column::new().spacing(2).width(Fill);
            let matching: Vec<&String> = self
                .release
                .log_lines
                .iter()
                .filter(|l| filter_q.is_empty() || l.to_lowercase().contains(&filter_q))
                .collect();
            let start = matching.len().saturating_sub(350);
            if start > 0 {
                col = col.push(label(
                    format!("… ({start} dòng trước đã ẩn bớt; bấm Sao chép để lấy đủ)"),
                    10.5,
                    pal().faint,
                    false,
                ));
            }
            for line_str in &matching[start..] {
                let lower = line_str.to_ascii_lowercase();
                let color = if lower.contains("error")
                    || lower.contains("exception")
                    || lower.contains("failed")
                    || lower.starts_with("■")
                {
                    pal().danger
                } else if lower.contains("warn") || lower.contains("⚠") {
                    pal().yellow
                } else if lower.starts_with("✓")
                    || lower.contains("success")
                    || lower.contains("built ")
                    || lower.contains("hoàn tất")
                {
                    pal().green
                } else if line_str.starts_with("$ ")
                    || line_str.starts_with("> ")
                    || lower.starts_with("step ")
                {
                    pal().blue
                } else {
                    pal().fg
                };
                col = col.push(label(line_str.as_str(), 11.6, color, false).font(Font::MONOSPACE));
            }
            scrolling(col).height(Fill).into()
        } else {
            let fallback = self
                .output
                .get(&Projects)
                .map(AsRef::as_ref)
                .unwrap_or("Chưa có output · Chạy một lệnh hoặc script để xem log trực tiếp.");
            let fallback = if fallback.len() > 24000 {
                &fallback[..fallback.floor_char_boundary(24000)]
            } else {
                fallback
            };
            scrolling(label(fallback, 11.8, pal().muted, false).font(Font::MONOSPACE))
                .height(Fill)
                .into()
        };

        let output = surface(log_content, pal().well(), pal().line, 9.)
            .padding(10)
            .width(Fill)
            .height(Fill);

        let mut panel_col = column![title].spacing(6);
        if self.release.show_log_filter {
            panel_col = panel_col.push(
                text_input(
                    "Tìm trong log (vd: error, warning, step)…",
                    self.value(Field::LogFilter),
                )
                .on_input(|v| Msg::Type(Field::LogFilter, v))
                .size(11.5)
                .padding([6, 9])
                .style(entry_style),
            );
        }
        panel_col = panel_col.push(output);

        if let Some(prompt_text) = &self.release.yes_no_prompt {
            panel_col = panel_col.push(
                surface(
                    row![
                        icon(ic::HELP_OUTLINE, 15., pal().yellow),
                        label(cut(prompt_text, 64), 11.5, pal().fg, true).width(Fill),
                        action("Có (y)", Msg::M1(M1::SendLiveStdin("y".into()))).padding([4, 12]),
                        choice("Không (n)", false, Msg::M1(M1::SendLiveStdin("n".into())))
                            .padding([4, 10]),
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                    pal().yellow.scale_alpha(0.12),
                    pal().yellow.scale_alpha(0.55),
                    8.,
                )
                .padding([6, 10])
                .width(Fill),
            );
        }

        let input = row![
            text_input(
                if running {
                    "Gửi trực tiếp tới stdin tiến trình đang chạy (vd: y / Enter)…"
                } else {
                    "Nhập stdin để chạy lại lệnh gần nhất…"
                },
                self.value(Field::StdinInput)
            )
            .on_input(|v| Msg::Type(Field::StdinInput, v))
            .on_submit(Msg::M1(M1::RunCommandWithStdin))
            .size(12)
            .padding(9)
            .style(entry_style),
            action_pill(
                ic::SEND,
                "Gửi",
                (!self.demo && !self.value(Field::StdinInput).trim().is_empty())
                    .then_some(Msg::M1(M1::RunCommandWithStdin)),
                running,
            ),
            action_pill(
                ic::STOP_CIRCLE,
                "Dừng",
                running.then_some(Msg::M1(M1::StopRelease)),
                false,
            )
        ]
        .spacing(8)
        .align_y(Alignment::Center);
        panel_col = panel_col.push(divider()).push(input);

        container(panel_box(
            container(panel_col).padding(10).width(Fill).height(Fill),
            12.,
        ))
        .height(Length::FillPortion(if self.release.log_expanded {
            72
        } else {
            36
        }))
        .width(Fill)
        .into()
    }

    pub(super) fn options(&self, width: f32) -> El<'_> {
        let mut tabs = Column::new().spacing(5);
        let entries = [
            (ic::ROCKET_LAUNCH, "Release"),
            (ic::CONSTRUCTION, "Thiết lập"),
            (ic::ARCHIVE, "Tài nguyên"),
            (ic::SEND, "Telegram"),
            (ic::NOTIFICATIONS, "Thông báo"),
            (ic::TUNE, "Điều khiển"),
        ];
        for (i, pair) in entries.chunks(2).enumerate() {
            let mut r = Row::new().spacing(4);
            for (j, &(glyph, name)) in pair.iter().enumerate() {
                let id = 2 * i + j;
                r = r.push(token(
                    glyph,
                    name,
                    self.options == id,
                    Some(Msg::Options(id)),
                ))
            }
            tabs = tabs.push(r)
        }
        let mut options = column![
            row![
                heading(ic::TUNE, "TÙY CHỌN"),
                spacer(),
                mini(ic::CHEVRON_RIGHT, pal().fg, 30., Some(Msg::ToggleRight))
            ]
            .align_y(Alignment::Center),
            surface(tabs, pal().panel_alt, pal().line, 9.).padding(5)
        ]
        .spacing(10);

        if self.options == 0 {
            let upload = row![
                token(
                    ic::HELP_OUTLINE,
                    "Hỏi",
                    self.upload == 0,
                    Some(Msg::Upload(0))
                ),
                token(ic::UPLOAD, "Upload", self.upload == 1, Some(Msg::Upload(1))),
                token(ic::BLOCK, "Bỏ qua", self.upload == 2, Some(Msg::Upload(2)))
            ];
            let note_len = self.value(Field::ReleaseNote).trim().chars().count();
            let note_color = if note_len > MAX_CHANGELOG_CHARS {
                pal().danger
            } else {
                pal().muted
            };
            options = options.push(
                surface(
                    column![
                        label("Upload CH Play", 13., pal().fg, true),
                        surface(upload, pal().panel, pal().line, 18.),
                        gap(3.),
                        row![
                            label(
                                format!("Release note ({note_len}/{MAX_CHANGELOG_CHARS})"),
                                12.,
                                note_color,
                                true
                            ),
                            spacer(),
                            action_pill(
                                ic::AUTO_AWESOME,
                                if self.busy(Projects) {
                                    "Đang tạo…"
                                } else {
                                    "Tạo bằng AI"
                                },
                                (!self.busy(Projects)).then_some(Msg::M1(M1::GenerateAiNotes)),
                                true,
                            )
                        ]
                        .align_y(Alignment::Center)
                        .spacing(5),
                        text_input(
                            "Nội dung thay đổi gửi lên CH Play…",
                            self.value(Field::ReleaseNote)
                        )
                        .on_input(|v| Msg::Type(Field::ReleaseNote, v))
                        .size(12)
                        .padding([16, 10])
                        .style(entry_style),
                        row![
                            action_pill(
                                ic::SAVE,
                                "Ghi changelog",
                                (!self.demo && !self.value(Field::ReleaseNote).trim().is_empty())
                                    .then_some(Msg::M1(M1::SavePlayChangelog)),
                                false,
                            ),
                            spacer(),
                            label(
                                cut(&self.release.ai_status, 28),
                                10.5,
                                if self.release.ai_status.contains("Lỗi") {
                                    pal().yellow
                                } else {
                                    pal().info
                                },
                                false
                            )
                        ]
                        .align_y(Alignment::Center)
                    ]
                    .spacing(9),
                    pal().panel,
                    pal().line,
                    9.,
                )
                .padding(10),
            );

            let has_key = !self.value(Field::GeminiKey).trim().is_empty()
                || !self.release.config.gemini_api_key.is_empty();
            options = options.push(
                surface(
                    column![
                        row![
                            icon(ic::KEYBOARD_ARROW_DOWN, 16., pal().muted),
                            heading(ic::AUTO_AWESOME, "GEMINI / WORKERS AI"),
                            spacer(),
                            tag(
                                ic::KEY,
                                if has_key {
                                    "Có Gemini key"
                                } else if !self.token.is_empty() {
                                    "Workers AI"
                                } else {
                                    "Chưa có key"
                                },
                                has_key || !self.token.is_empty()
                            )
                        ]
                        .spacing(5)
                        .align_y(Alignment::Center),
                        text_input(
                            "Gemini API Key (bỏ trống để dùng Workers AI)",
                            self.value(Field::GeminiKey)
                        )
                        .secure(true)
                        .on_input(|v| Msg::Type(Field::GeminiKey, v))
                        .size(12)
                        .padding(10)
                        .style(entry_style),
                        label("Prompt tuỳ chỉnh", 10.5, pal().muted, false),
                        text_input(
                            "Hướng dẫn viết release note…",
                            self.value(Field::CustomPrompt)
                        )
                        .on_input(|v| Msg::Type(Field::CustomPrompt, v))
                        .size(11.5)
                        .padding(9)
                        .style(entry_style),
                        row![
                            action_pill(
                                ic::SAVE,
                                "Lưu cấu hình",
                                Some(Msg::M1(M1::SaveReleaseConfig)),
                                false,
                            ),
                            action_pill(
                                ic::AUTO_AWESOME,
                                "Tạo",
                                (!self.busy(Projects)).then_some(Msg::M1(M1::GenerateAiNotes)),
                                true,
                            )
                        ]
                        .spacing(8)
                    ]
                    .spacing(9),
                    pal().panel,
                    pal().line,
                    8.,
                )
                .padding(11)
                .width(Fill),
            );

            options = options.push(
                surface(
                    column![
                        btn(
                            label(
                                format!(
                                    "{}  Upload ảnh Play và icon app",
                                    if self.release.config.upload_listing_images {
                                        "☑"
                                    } else {
                                        "☐"
                                    }
                                ),
                                12.5,
                                pal().fg,
                                false
                            ),
                            Some(Msg::M1(M1::ToggleUploadImages)),
                            NONE,
                            NONE,
                            6.,
                        )
                        .padding(6)
                        .width(Fill),
                        btn(
                            label(
                                format!(
                                    "{}  Kiểm tra ảnh Play trước upload",
                                    if self.release.config.validate_listing_images {
                                        "☑"
                                    } else {
                                        "☐"
                                    }
                                ),
                                12.5,
                                pal().fg,
                                false
                            ),
                            Some(Msg::M1(M1::ToggleValidateImages)),
                            NONE,
                            NONE,
                            6.,
                        )
                        .padding(6)
                        .width(Fill),
                        btn(
                            label(
                                format!(
                                    "{}  Bật Auto-Healer chẩn đoán lỗi",
                                    if self.release.config.auto_heal_enabled {
                                        "☑"
                                    } else {
                                        "☐"
                                    }
                                ),
                                12.5,
                                pal().fg,
                                false
                            ),
                            Some(Msg::M1(M1::ToggleAutoHeal)),
                            NONE,
                            NONE,
                            6.,
                        )
                        .padding(6)
                        .width(Fill),
                    ]
                    .spacing(4),
                    pal().panel,
                    pal().line,
                    9.,
                )
                .padding(10)
                .width(Fill),
            );
        } else if self.options == 1 {
            use crate::release_workflow::Rw;
            let creds = self.active_store_creds();

            // 1. Store & Signing Keys summary (Android JSON + JKS, iOS .p8) — matches real Flutter flow
            let mut track_row = Row::new().spacing(5);
            for (i, t) in PLAY_TRACKS.iter().enumerate() {
                let on = self.release.config.track == *t;
                track_row = track_row.push(
                    btn(
                        label(*t, 11., if on { pal().on_accent } else { pal().fg }, on),
                        Some(Msg::M1(M1::SetTrack(i))),
                        if on { pal().blue } else { pal().strong },
                        if on { pal().blue } else { pal().line },
                        6.,
                    )
                    .padding([5, 9]),
                );
            }
            options = options.push(
                surface(
                    column![
                        row![
                            icon(ic::KEY, 16., pal().blue),
                            label("Thông tin ký & Store dự án", 12.8, pal().fg, true),
                        ]
                        .spacing(7)
                        .align_y(Alignment::Center),
                        label("Google Play Track", 10.8, pal().muted, false),
                        track_row.wrap(),
                        divider(),
                        // Android: Google Play JSON + JKS Keystore
                        row![
                            icon(
                                ic::ANDROID,
                                15.,
                                if creds.has_google_play_json() {
                                    pal().green
                                } else {
                                    pal().muted
                                }
                            ),
                            column![
                                label("Android · CH Play & Keystore", 12., pal().fg, true),
                                label(
                                    format!(
                                        "{} · {}",
                                        if creds.has_google_play_json() {
                                            "Đã nạp JSON"
                                        } else {
                                            "Chưa nạp JSON"
                                        },
                                        if creds.has_any_signing() {
                                            "Đã nạp JKS"
                                        } else {
                                            "Chưa nạp JKS"
                                        }
                                    ),
                                    10.6,
                                    pal().muted,
                                    false
                                )
                            ]
                            .spacing(1)
                            .width(Fill),
                            action_pill(
                                ic::KEY,
                                "Cấu hình",
                                Some(Msg::Rw(Rw::OpenAndroidCreds)),
                                !creds.has_google_play_json()
                            )
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        // iOS: App Store Connect .p8 + Key ID + Issuer ID
                        row![
                            icon(
                                ic::PUBLIC,
                                15.,
                                if creds.has_p8_required() {
                                    pal().info
                                } else {
                                    pal().muted
                                }
                            ),
                            column![
                                label("iOS · App Store Connect (.p8)", 12., pal().fg, true),
                                label(
                                    if creds.has_p8_required() {
                                        format!("Đã lưu .p8 · Key ID {}", cut(&creds.key_id, 14))
                                    } else {
                                        "Chưa nạp file .p8, Key ID & Issuer ID".into()
                                    },
                                    10.6,
                                    pal().muted,
                                    false
                                )
                            ]
                            .spacing(1)
                            .width(Fill),
                            action_pill(
                                ic::KEY,
                                "Cấu hình",
                                Some(Msg::Rw(Rw::OpenIosCreds)),
                                !creds.has_p8_required()
                            )
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                    ]
                    .spacing(8),
                    pal().panel,
                    pal().line,
                    9.,
                )
                .padding(11)
                .width(Fill),
            );

            // 2. CI/CD Environment Doctor (matching Flutter `options_setup_tab.dart`)
            let mut doc_col = column![
                row![
                    heading(ic::SECURITY, "CI/CD DOCTOR"),
                    spacer(),
                    action_pill(
                        ic::SEARCH,
                        if self.rw.doctor_running {
                            "Đang quét…"
                        } else {
                            "Chạy Doctor"
                        },
                        (!self.rw.doctor_running).then_some(Msg::Rw(Rw::RunDoctor)),
                        true
                    )
                ]
                .align_y(Alignment::Center)
            ]
            .spacing(8);

            if let Some(doc) = &self.rw.doctor {
                let installed = doc.installed_count();
                let total = doc.checks.len();
                let missing = total.saturating_sub(installed);
                let bar_col = if missing == 0 {
                    pal().green
                } else {
                    pal().yellow
                };
                doc_col = doc_col.push(
                    surface(
                        row![
                            icon(
                                if missing == 0 {
                                    ic::TASK_ALT
                                } else {
                                    ic::WARNING_AMBER
                                },
                                15.,
                                bar_col
                            ),
                            label(
                                if missing == 0 {
                                    format!(
                                        "Sẵn sàng · {installed}/{total} đạt chuẩn ({})",
                                        cut(&doc.checked_at, 16)
                                    )
                                } else {
                                    format!(
                                        "Đạt {installed}/{total} · Thiếu {missing} mục ({})",
                                        cut(&doc.checked_at, 16)
                                    )
                                },
                                11.5,
                                pal().fg,
                                true
                            )
                            .width(Fill),
                            if missing > 0 {
                                choice(
                                    if self.rw.doctor_only_missing {
                                        "Xem tất cả"
                                    } else {
                                        "Chỉ mục thiếu"
                                    },
                                    self.rw.doctor_only_missing,
                                    Msg::Rw(Rw::ToggleDoctorOnlyMissing),
                                )
                                .padding([3, 7])
                                .into()
                            } else {
                                Element::from(space().width(0))
                            }
                        ]
                        .spacing(6)
                        .align_y(Alignment::Center),
                        bar_col.scale_alpha(0.12),
                        bar_col.scale_alpha(0.4),
                        7.,
                    )
                    .padding([6, 8])
                    .width(Fill),
                );

                for c in &doc.checks {
                    if self.rw.doctor_only_missing && c.installed {
                        continue;
                    }
                    let cc = if c.installed {
                        pal().green
                    } else {
                        pal().danger
                    };
                    doc_col = doc_col.push(
                        surface(
                            column![
                                row![
                                    icon(
                                        if c.installed { ic::TASK_ALT } else { ic::CLOSE },
                                        13.,
                                        cc
                                    ),
                                    label(c.name, 11.8, pal().fg, true),
                                    spacer(),
                                    label(c.program, 10.5, pal().muted, false)
                                        .font(Font::MONOSPACE)
                                ]
                                .spacing(6)
                                .align_y(Alignment::Center),
                                label(
                                    if c.installed {
                                        c.version.as_str()
                                    } else {
                                        c.hint
                                    },
                                    10.5,
                                    if c.installed {
                                        pal().muted
                                    } else {
                                        pal().yellow
                                    },
                                    false
                                )
                            ]
                            .spacing(2),
                            pal().well(),
                            pal().line,
                            6.,
                        )
                        .padding([6, 8])
                        .width(Fill),
                    );
                }
            } else {
                doc_col = doc_col.push(label(
                    "Bấm \"Chạy Doctor\" để kiểm tra Flutter, Dart, Git, JDK, Keytool, Ruby, Fastlane, ADB, Bash trên máy.",
                    11.,
                    pal().muted,
                    false
                ));
            }
            options = options.push(
                surface(doc_col, pal().panel, pal().line, 9.)
                    .padding(11)
                    .width(Fill),
            );
        } else if self.options == 2 {
            use crate::release_workflow::{RESOURCE_KINDS, Rw};
            options = options
                .push(
                    surface(
                        row![
                            icon(ic::LOCK_OUTLINE, 16., pal().blue),
                            label(
                                "Gom .env, keystore, JSON key? Dùng Két sắt để mã hoá an toàn.",
                                11.,
                                pal().muted,
                                false
                            )
                            .width(Fill),
                            action_pill(ic::LOCK_OUTLINE, "Mở két", Some(Msg::Go(Safe)), false)
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        pal().panel,
                        pal().line,
                        9.,
                    )
                    .padding(10)
                    .width(Fill),
                )
                .push(
                    row![
                        action_pill(ic::FACT_CHECK, "Kiểm tra AAB", Some(Msg::Go(Bundle)), false),
                        action_pill(ic::KEY, "SHA-256", Some(Msg::Go(Hash)), false),
                        action_pill(ic::TROUBLESHOOT, "Sổ lỗi", Some(Msg::Go(Ledger)), false),
                    ]
                    .spacing(6)
                    .wrap(),
                );

            // Add Project Resource form
            let mut kind_row = Row::new().spacing(4);
            for (i, &k) in RESOURCE_KINDS.iter().enumerate() {
                kind_row = kind_row.push(
                    choice(
                        k,
                        self.rw.resource_kind_idx == i,
                        Msg::Rw(Rw::ResourceKind(i)),
                    )
                    .padding([4, 8]),
                );
            }
            options = options.push(
                surface(
                    column![
                        label("Thêm tài nguyên cho dự án", 12.5, pal().fg, true),
                        kind_row.wrap(),
                        text_input(
                            "Tiêu đề (vd: Figma UI / Swagger)",
                            self.value(Field::ResTitle)
                        )
                        .on_input(|v| Msg::Type(Field::ResTitle, v))
                        .size(11.5)
                        .padding(8)
                        .style(entry_style),
                        text_input("URL hoặc giá trị…", self.value(Field::ResValue))
                            .on_input(|v| Msg::Type(Field::ResValue, v))
                            .on_submit(Msg::Rw(Rw::AddResource))
                            .size(11.5)
                            .padding(8)
                            .style(entry_style),
                        text_input("Ghi chú ngắn (tuỳ chọn)", self.value(Field::ResNotes))
                            .on_input(|v| Msg::Type(Field::ResNotes, v))
                            .size(11.5)
                            .padding(8)
                            .style(entry_style),
                        wide(
                            ic::SAVE,
                            "Lưu tài nguyên",
                            Some(Msg::Rw(Rw::AddResource)),
                            true
                        ),
                        if !self.rw.resource_notice.is_empty() {
                            label(self.rw.resource_notice.as_str(), 10.5, pal().yellow, false)
                                .into()
                        } else {
                            Element::from(space().height(0))
                        }
                    ]
                    .spacing(7),
                    pal().panel,
                    pal().line,
                    9.,
                )
                .padding(11)
                .width(Fill),
            );

            // Filter & list saved project resources
            let search = self.value(Field::ResSearch).trim().to_lowercase();
            let mut filter_row = Row::new().spacing(4).push(
                choice(
                    "Tất cả",
                    self.rw.resource_filter_kind == 0,
                    Msg::Rw(Rw::ResourceFilterKind(0)),
                )
                .padding([3, 7]),
            );
            for (i, &k) in RESOURCE_KINDS.iter().enumerate() {
                filter_row = filter_row.push(
                    choice(
                        k,
                        self.rw.resource_filter_kind == i + 1,
                        Msg::Rw(Rw::ResourceFilterKind(i + 1)),
                    )
                    .padding([3, 7]),
                );
            }
            options = options
                .push(
                    text_input(
                        "Tìm trong danh mục tài nguyên…",
                        self.value(Field::ResSearch),
                    )
                    .on_input(|v| Msg::Type(Field::ResSearch, v))
                    .size(11.5)
                    .padding(8)
                    .style(entry_style),
                )
                .push(filter_row.wrap());

            let filtered: Vec<_> = self
                .rw
                .resources
                .iter()
                .filter(|r| {
                    let kind_ok = self.rw.resource_filter_kind == 0
                        || RESOURCE_KINDS
                            .get(self.rw.resource_filter_kind - 1)
                            .is_some_and(|&k| k == r.kind);
                    let q_ok = search.is_empty()
                        || format!("{} {} {}", r.title, r.value, r.notes)
                            .to_lowercase()
                            .contains(&search);
                    kind_ok && q_ok
                })
                .collect();

            if filtered.is_empty() {
                options = options.push(label(
                    "Chưa có tài nguyên nào cho dự án này.",
                    11.5,
                    pal().muted,
                    false,
                ));
            } else {
                for r in filtered {
                    let is_url = r.value.starts_with("https://") || r.value.starts_with("http://");
                    options = options.push(
                        surface(
                            column![
                                row![
                                    surface(
                                        label(&r.kind, 9.5, pal().blue, true),
                                        pal().blue.scale_alpha(0.14),
                                        pal().blue.scale_alpha(0.4),
                                        5.
                                    )
                                    .padding([2, 6]),
                                    label(cut(&r.title, 22), 12., pal().fg, true).width(Fill),
                                    if is_url {
                                        tip(
                                            mini(
                                                ic::OPEN_IN_NEW,
                                                pal().blue,
                                                22.,
                                                Some(Msg::M1(M1::OpenUrl(r.value.clone()))),
                                            ),
                                            "Mở link",
                                        )
                                    } else {
                                        space().width(0).into()
                                    },
                                    tip(
                                        mini(
                                            ic::COPY,
                                            pal().muted,
                                            22.,
                                            Some(Msg::M2(crate::milestone2::M2::CopySecretText(
                                                r.value.clone(),
                                            ))),
                                        ),
                                        "Sao chép",
                                    ),
                                    tip(
                                        mini(
                                            ic::CLOSE,
                                            pal().danger,
                                            20.,
                                            Some(Msg::Rw(Rw::DeleteResource(r.id.clone()))),
                                        ),
                                        "Xoá",
                                    ),
                                ]
                                .spacing(4)
                                .align_y(Alignment::Center),
                                label(cut(&r.value, 42), 10.5, pal().muted, false)
                                    .font(Font::MONOSPACE),
                            ]
                            .spacing(3),
                            pal().panel,
                            pal().line,
                            8.,
                        )
                        .padding(9)
                        .width(Fill),
                    );
                }
            }
        } else if self.options == 3 {
            use crate::milestone4::M4;
            options = options.push(
                surface(
                    column![
                        heading(ic::SEND, "TELEGRAM BOT"),
                        label(
                            "Bot Token (lưu mã hóa qua OS Credential Store)",
                            10.5,
                            pal().muted,
                            false
                        ),
                        text_input("123456:ABC-DEF…", self.value(Field::TelegramBotToken))
                            .secure(true)
                            .on_input(|v| Msg::Type(Field::TelegramBotToken, v))
                            .size(12)
                            .padding(9)
                            .style(entry_style),
                        label("Chat ID / Channel ID", 10.5, pal().muted, false),
                        text_input("-1001234567890", self.value(Field::TelegramChatId))
                            .on_input(|v| Msg::Type(Field::TelegramChatId, v))
                            .size(12)
                            .padding(9)
                            .style(entry_style),
                        btn(
                            label(
                                format!(
                                    "{}  Tự động gửi cập nhật sau release",
                                    if self.m4.telegram_auto_send {
                                        "☑"
                                    } else {
                                        "☐"
                                    }
                                ),
                                12.,
                                pal().fg,
                                false
                            ),
                            Some(Msg::M4(M4::TelegramToggleAuto)),
                            NONE,
                            NONE,
                            6.,
                        )
                        .padding(5)
                        .width(Fill),
                        row![
                            action_pill(
                                ic::SAVE,
                                "Lưu",
                                Some(Msg::M4(M4::TelegramSaveConfig)),
                                false
                            ),
                            action_pill(
                                ic::SEND,
                                "Gửi thử",
                                Some(Msg::M4(M4::TelegramSendTest)),
                                false
                            ),
                            action_pill(
                                ic::ROCKET_LAUNCH,
                                "Gửi Note",
                                Some(Msg::M4(M4::TelegramSendReleaseNote)),
                                true
                            )
                        ]
                        .spacing(6)
                        .wrap(),
                        label(self.m4.telegram_notice.as_str(), 11., pal().info, false)
                    ]
                    .spacing(8),
                    pal().panel,
                    pal().line,
                    9.,
                )
                .padding(11)
                .width(Fill),
            );
        } else if self.options == 4 {
            use crate::milestone4::M4;
            let mut devs_col = column![
                heading(ic::NOTIFICATIONS, "THÔNG BÁO ĐẨY (AMC RELAY)"),
                label("URL máy chủ amc-relay", 10.5, pal().muted, false),
                text_input(net::DEFAULT_RELAY_URL, self.value(Field::RelayUrl))
                    .on_input(|v| Msg::Type(Field::RelayUrl, v))
                    .size(11.5)
                    .padding(8)
                    .style(entry_style),
                label("DESKTOP_API_TOKEN", 10.5, pal().muted, false),
                text_input("Bearer token của Relay…", self.value(Field::RelayToken))
                    .secure(true)
                    .on_input(|v| Msg::Type(Field::RelayToken, v))
                    .size(11.5)
                    .padding(8)
                    .style(entry_style),
                row![
                    action_pill(
                        ic::SAVE,
                        "Lưu Relay",
                        Some(Msg::M4(M4::RelaySaveConfig)),
                        false
                    ),
                    action_pill(
                        ic::REFRESH,
                        "Thiết bị",
                        Some(Msg::M4(M4::RelayRefreshDevices)),
                        false
                    ),
                    action_pill(
                        ic::NOTIFICATIONS,
                        "Gửi thử",
                        Some(Msg::M4(M4::RelaySendTestPush)),
                        true
                    )
                ]
                .spacing(6)
                .wrap(),
                label(self.m4.relay_notice.as_str(), 11., pal().info, false)
            ]
            .spacing(7);
            for d in &self.m4.relay_devices {
                devs_col = devs_col.push(
                    surface(
                        row![
                            column![
                                label(&d.display_name, 11.5, pal().fg, true),
                                label(
                                    format!(
                                        "{} · {:?} · {}",
                                        d.platform,
                                        d.scopes,
                                        cut(&d.linked_at, 16)
                                    ),
                                    10.,
                                    pal().muted,
                                    false
                                )
                            ]
                            .width(Fill),
                            action("Gỡ", Msg::M4(M4::RelayDeleteDevice(d.id.clone())))
                                .style(button::danger)
                                .padding([3, 7])
                        ]
                        .align_y(Alignment::Center),
                        pal().strong,
                        pal().line,
                        6.,
                    )
                    .padding(7)
                    .width(Fill),
                );
            }
            options = options.push(
                surface(devs_col, pal().panel, pal().line, 9.)
                    .padding(11)
                    .width(Fill),
            );
        } else {
            use crate::milestone4::M4;
            let mut rem = column![
                heading(ic::TUNE, "ĐIỀU KHIỂN TỪ XA (AMC REMOTE)"),
                label(
                    format!("Desktop ID: {}", self.m4.relay_desktop_id),
                    10.5,
                    pal().muted,
                    false
                )
                .font(Font::MONOSPACE),
                btn(
                    label(
                        if self.m4.relay_polling {
                            "●  Đang nhận lệnh nền (30s/lần)"
                        } else {
                            "○  Bật nhận lệnh nền từ điện thoại"
                        },
                        11.5,
                        if self.m4.relay_polling {
                            pal().green
                        } else {
                            pal().fg
                        },
                        true
                    ),
                    Some(Msg::M4(M4::RelayTogglePolling)),
                    if self.m4.relay_polling {
                        pal().green.scale_alpha(0.14)
                    } else {
                        pal().strong
                    },
                    if self.m4.relay_polling {
                        pal().green
                    } else {
                        pal().line
                    },
                    7.,
                )
                .padding([7, 10])
                .width(Fill),
                row![
                    action_pill(
                        ic::KEY,
                        if self.m4.relay_scope_power {
                            "☑ Nguồn"
                        } else {
                            "☐ Nguồn"
                        },
                        Some(Msg::M4(M4::RelayTogglePowerScope)),
                        false
                    ),
                    action_pill(
                        ic::LOCK_OUTLINE,
                        if self.m4.relay_scope_unlock {
                            "☑ Mở khoá"
                        } else {
                            "☐ Mở khoá"
                        },
                        Some(Msg::M4(M4::RelayToggleUnlockScope)),
                        false
                    )
                ]
                .spacing(6),
                row![
                    action_pill(
                        ic::PUBLIC,
                        "Heartbeat",
                        Some(Msg::M4(M4::RelayHeartbeat)),
                        false
                    ),
                    action_pill(
                        ic::KEY,
                        "Tạo mã ghép",
                        Some(Msg::M4(M4::RelayCreatePairing)),
                        true
                    ),
                    action_pill(
                        ic::REFRESH,
                        "Đọc lệnh",
                        Some(Msg::M4(M4::RelayPollCommands)),
                        false
                    ),
                ]
                .spacing(6)
                .wrap(),
                wide(
                    ic::LOCK_OUTLINE,
                    "Khoá màn hình máy ngay",
                    (!self.demo).then_some(Msg::M4(M4::RelayLockWorkstationNow)),
                    false
                ),
                label(
                    self.m4.os_probe.remote_unlock_detail.as_str(),
                    10.5,
                    pal().muted,
                    false
                ),
                label(self.m4.relay_notice.as_str(), 11., pal().info, false)
            ]
            .spacing(7);

            if let Some(p) = &self.m4.relay_pairing {
                rem = rem.push(
                    surface(
                        column![
                            label(
                                format!("Mã ghép: {} ({})", p.pairing_code, cut(&p.pairing_id, 10)),
                                13.5,
                                pal().yellow,
                                true
                            )
                            .font(Font::MONOSPACE),
                            label(cut(&p.pairing_url, 46), 10., pal().muted, false)
                                .font(Font::MONOSPACE),
                            action_pill(
                                ic::COPY,
                                "Copy link ghép đôi",
                                Some(Msg::M2(crate::milestone2::M2::CopySecretText(
                                    p.pairing_url.clone()
                                ))),
                                false
                            )
                        ]
                        .spacing(4),
                        pal().strong,
                        pal().yellow.scale_alpha(0.5),
                        7.,
                    )
                    .padding(9)
                    .width(Fill),
                );
            }
            for cmd in &self.m4.relay_commands {
                rem = rem.push(
                    surface(
                        label(
                            format!(
                                "[{} #{}] {} · {} ({})",
                                cmd.lane,
                                cut(&cmd.id, 8),
                                cmd.command_type,
                                cmd.action,
                                cmd.status
                            ),
                            11.,
                            pal().fg,
                            false,
                        )
                        .font(Font::MONOSPACE),
                        pal().strong,
                        pal().line,
                        6.,
                    )
                    .padding(7)
                    .width(Fill),
                );
            }
            options = options.push(
                surface(rem, pal().panel, pal().line, 9.)
                    .padding(11)
                    .width(Fill),
            );
        }
        container(panel_box(
            container(scrolling(options))
                .padding(13)
                .width(Fill)
                .height(Fill),
            12.,
        ))
        .width(width)
        .height(Fill)
        .into()
    }

    /// Guided Release Pipeline modal overlay matching Flutter's `release_workflow_dialog.dart`:
    /// - Shows Target Picker (Android CH Play vs iOS TestFlight/App Store) when project ships both
    /// - Shows 8-Step Android Release Pipeline with Preflight checks, editable nextName/nextCode,
    ///   per-step live statuses, Retry from failed step, and Remote iOS dispatch via AMC Relay.
    pub(super) fn release_workflow_modal(&self) -> El<'_> {
        use crate::release_workflow::{Rw, StepStatus};
        let p = pal();
        let proj_name = self
            .project
            .as_ref()
            .and_then(|pr| pr.path.file_name())
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_else(|| "Dự án".into());

        let scrim = mouse_area(
            container(space().width(Fill).height(Fill))
                .style(|_| container::Style {
                    background: Some(Color::BLACK.scale_alpha(0.56).into()),
                    ..Default::default()
                })
                .width(Fill)
                .height(Fill),
        )
        .on_press(Msg::Rw(Rw::CloseDialog));

        let inner: El<'_> = if self.rw.target_picker {
            let app_id = self
                .project
                .as_ref()
                .map(|pr| pr.application_id.as_str())
                .unwrap_or("");
            let bundle_id = self
                .project
                .as_ref()
                .map(|pr| pr.bundle_id.as_str())
                .unwrap_or("");
            let target_btn = |glyph: char,
                              title: &'static str,
                              flow: &'static str,
                              detail: &str,
                              key: &'static str,
                              accent: Color| {
                btn(
                    row![
                        surface(
                            container(icon(glyph, 22., accent)).center(42),
                            accent.scale_alpha(0.14),
                            accent.scale_alpha(0.4),
                            9.
                        ),
                        column![
                            label(title, 14., p.fg, true),
                            label(flow, 11.5, p.fg, true),
                            label(detail, 10.5, p.muted, false).font(Font::MONOSPACE),
                        ]
                        .spacing(2)
                        .width(Fill),
                        icon(ic::CHEVRON_RIGHT, 18., p.muted)
                    ]
                    .spacing(12)
                    .align_y(Alignment::Center),
                    Some(Msg::Rw(Rw::ChooseTarget(key))),
                    p.panel,
                    p.line,
                    11.,
                )
                .padding(12)
                .width(Fill)
            };
            container(card_3d(
                container(
                    column![
                        row![
                            heading(ic::ROCKET_LAUNCH, "CHỌN LUỒNG RELEASE"),
                            spacer(),
                            mini(ic::CLOSE, p.muted, 28., Some(Msg::Rw(Rw::CloseDialog)))
                        ]
                        .align_y(Alignment::Center),
                        label(
                            format!(
                                "{proj_name} có cả Android và iOS. Chọn nền tảng cần phát hành:"
                            ),
                            12.,
                            p.muted,
                            false
                        ),
                        target_btn(
                            ic::ANDROID,
                            "Android",
                            "CH Play · 8 bước tự động (Preflight → AAB → Upload)",
                            if app_id.is_empty() {
                                "Luồng Android Fastlane"
                            } else {
                                app_id
                            },
                            "android",
                            p.green
                        ),
                        target_btn(
                            ic::PUBLIC,
                            "iOS",
                            if cfg!(target_os = "macos") {
                                "TestFlight → App Store (Xcode cục bộ)"
                            } else {
                                "Remote iOS Release qua máy Mac (AMC Relay)"
                            },
                            if bundle_id.is_empty() {
                                "iOS Bundle"
                            } else {
                                bundle_id
                            },
                            "ios",
                            p.info
                        ),
                    ]
                    .spacing(12),
                )
                .padding(20)
                .width(Fill),
                true,
                16.,
            ))
            .max_width(470)
            .width(Fill)
            .into()
        } else if self.rw.selected_target == "ios" {
            let bundle_id = self
                .project
                .as_ref()
                .map(|pr| pr.bundle_id.as_str())
                .unwrap_or("Chưa nhận diện Bundle ID");
            let mut col = column![
                row![
                    heading(ic::PUBLIC, format!("RELEASE iOS · {proj_name}")),
                    spacer(),
                    mini(ic::CLOSE, p.muted, 28., Some(Msg::Rw(Rw::CloseDialog)))
                ]
                .align_y(Alignment::Center),
                label(format!("Bundle ID: {bundle_id}"), 12., p.info, false).font(Font::MONOSPACE),
                label(
                    if cfg!(target_os = "macos") {
                        "Chạy trực tiếp Fastlane iOS trên máy Mac hiện tại."
                    } else {
                        "Trên Windows không có Xcode: AMC sẽ gửi yêu cầu build TestFlight / App Store sang máy Mac đã ghép đôi qua AMC Relay."
                    },
                    12.,
                    p.muted,
                    false
                ),
            ]
            .spacing(11);
            if !self.rw.dialog_error.is_empty() {
                col = col.push(
                    surface(
                        label(self.rw.dialog_error.as_str(), 12., p.danger, false),
                        p.danger.scale_alpha(0.12),
                        p.danger.scale_alpha(0.45),
                        8.,
                    )
                    .padding(10)
                    .width(Fill),
                );
            }
            col = col.push(
                row![
                    choice(
                        "Chọn lại nền tảng",
                        false,
                        Msg::Rw(Rw::ChooseTarget("android"))
                    )
                    .padding([8, 12]),
                    spacer(),
                    action(
                        if self.rw.running {
                            "Đang gửi…"
                        } else {
                            "Gửi lệnh Remote iOS qua Relay"
                        },
                        Msg::Rw(Rw::DispatchRemoteIos)
                    )
                    .padding([8, 15]),
                ]
                .spacing(10),
            );
            container(card_3d(container(col).padding(20).width(Fill), true, 16.))
                .max_width(540)
                .width(Fill)
                .into()
        } else {
            // Android Guided 8-Step Release Pipeline
            let mut col = column![
                row![
                    heading(
                        ic::ROCKET_LAUNCH,
                        format!("GUIDED RELEASE ANDROID · {proj_name}")
                    ),
                    spacer(),
                    choice(
                        if self.rw.preparing {
                            "Đang Preflight…"
                        } else {
                            "Quét lại Preflight"
                        },
                        false,
                        Msg::Rw(Rw::RunPreflight)
                    )
                    .padding([5, 10]),
                    mini(
                        ic::CLOSE,
                        p.muted,
                        28.,
                        (!self.rw.running).then_some(Msg::Rw(Rw::CloseDialog))
                    )
                ]
                .spacing(8)
                .align_y(Alignment::Center),
            ]
            .spacing(10);

            if let Some(pf) = &self.rw.preflight {
                let mut notes_col = Column::new().spacing(3);
                for n in &pf.notes {
                    notes_col = notes_col.push(label(n.as_str(), 11.2, p.muted, false));
                }
                col = col.push(
                    surface(
                        column![
                            row![
                                label("Version Name mới:", 11.5, p.muted, true),
                                text_input("1.0.0", self.value(Field::WorkflowNextName))
                                    .on_input(|v| Msg::Type(Field::WorkflowNextName, v))
                                    .size(12)
                                    .padding([6, 8])
                                    .style(entry_style)
                                    .width(120),
                                label("Version Code mới:", 11.5, p.muted, true),
                                text_input("43", self.value(Field::WorkflowNextCode))
                                    .on_input(|v| Msg::Type(Field::WorkflowNextCode, v))
                                    .size(12)
                                    .padding([6, 8])
                                    .style(entry_style)
                                    .width(90),
                                spacer(),
                                tag(
                                    ic::ANDROID,
                                    &format!(
                                        "{} · {} · {}",
                                        pf.track,
                                        pf.local_raw,
                                        pf.store_code
                                            .map(|c| format!("Store +{c}"))
                                            .unwrap_or_else(|| if pf.has_play_json {
                                                "Play JSON".into()
                                            } else {
                                                "Local".into()
                                            })
                                    ),
                                    true
                                ),
                            ]
                            .spacing(8)
                            .align_y(Alignment::Center),
                            notes_col
                        ]
                        .spacing(8),
                        p.well(),
                        p.line,
                        9.,
                    )
                    .padding(11)
                    .width(Fill),
                );
            }

            let mut steps_col = Column::new().spacing(5).width(Fill);
            for step in &self.rw.steps {
                let (sym, st_col, badge) = match step.status {
                    StepStatus::Pending => (ic::SCHEDULE, p.muted, "Chờ"),
                    StepStatus::Running => (ic::ROCKET_LAUNCH, p.blue, "Đang chạy"),
                    StepStatus::Succeeded => (ic::TASK_ALT, p.green, "Xong"),
                    StepStatus::Failed => (ic::WARNING_AMBER, p.danger, "Lỗi"),
                    StepStatus::Skipped => (ic::BLOCK, p.faint, "Bỏ qua"),
                };
                steps_col = steps_col.push(
                    surface(
                        row![
                            icon(sym, 16., st_col),
                            column![
                                label(step.kind.label(), 12., p.fg, true),
                                if !step.detail.is_empty() {
                                    label(cut(&step.detail, 76), 10.8, p.muted, false)
                                } else {
                                    label("", 1., p.muted, false)
                                }
                            ]
                            .spacing(1)
                            .width(Fill),
                            surface(
                                label(badge, 10., st_col, true),
                                st_col.scale_alpha(0.14),
                                st_col.scale_alpha(0.45),
                                7.
                            )
                            .padding([2, 8])
                        ]
                        .spacing(9)
                        .align_y(Alignment::Center),
                        if step.status == StepStatus::Running {
                            p.blue.scale_alpha(0.10)
                        } else {
                            p.panel
                        },
                        if step.status == StepStatus::Running {
                            p.blue.scale_alpha(0.55)
                        } else {
                            p.line
                        },
                        8.,
                    )
                    .padding([7, 10])
                    .width(Fill),
                );
            }
            col = col.push(scrolling(steps_col).height(Length::Fixed(280.)));

            if !self.rw.dialog_error.is_empty() {
                col = col.push(
                    surface(
                        label(cut(&self.rw.dialog_error, 260), 11.5, p.danger, false),
                        p.danger.scale_alpha(0.12),
                        p.danger.scale_alpha(0.45),
                        8.,
                    )
                    .padding(9)
                    .width(Fill),
                );
            }

            let has_failed = self.rw.steps.iter().any(|s| s.status == StepStatus::Failed);
            let mut footer = row![choice("Đóng", false, Msg::Rw(Rw::CloseDialog)).padding([8, 13])]
                .spacing(8)
                .align_y(Alignment::Center);
            if self.rw.running {
                footer = footer.push(spacer()).push(
                    action("Dừng Release", Msg::Rw(Rw::StopPipeline))
                        .style(button::danger)
                        .padding([8, 14]),
                );
            } else {
                footer = footer.push(spacer());
                if has_failed {
                    footer = footer.push(
                        action("Thử lại bước lỗi", Msg::Rw(Rw::RetryFromFailed)).padding([8, 14]),
                    );
                }
                if self.rw.preflight.is_some() {
                    footer = footer.push(
                        action("Bắt đầu Release 8 bước", Msg::Rw(Rw::StartPipeline))
                            .padding([8, 16]),
                    );
                }
            }
            col = col.push(divider()).push(footer);

            container(card_3d(container(col).padding(18).width(Fill), true, 16.))
                .max_width(720)
                .width(Fill)
                .into()
        };

        let centered = container(iced::widget::opaque(inner))
            .center(Fill)
            .padding(24)
            .width(Fill)
            .height(Fill);

        iced::widget::stack![scrim, centered]
            .width(Fill)
            .height(Fill)
            .into()
    }

    /// Real Store Credentials Modal matching Flutter:
    /// - `_showChPlayCredentialsDialog`: Google Play JSON Service Account + JKS Keystore + keytool generator + Key alias + Store/Key password + Track
    /// - `_showAppStoreCredentialsDialog`: `.p8` Private Key (PEM validated) + Key ID + Issuer ID + Team ID + In-house
    pub(super) fn store_creds_modal(&self) -> El<'_> {
        use crate::release_workflow::{Rw, StoreCredDialog};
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
        .on_press(Msg::Rw(Rw::CloseCredsDialog));

        let proj_name = self
            .project
            .as_ref()
            .and_then(|pr| pr.path.file_name())
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_else(|| "Dự án".into());

        let inner: El<'_> = match self.rw.cred_dialog {
            StoreCredDialog::Android => {
                let has_json = !self.rw.cred_pending_json.trim().is_empty();
                let json_email =
                    serde_json::from_str::<serde_json::Value>(&self.rw.cred_pending_json)
                        .ok()
                        .and_then(|v| v["client_email"].as_str().map(str::to_string))
                        .unwrap_or_default();
                let mut track_row = Row::new().spacing(5);
                for (i, t) in PLAY_TRACKS.iter().enumerate() {
                    let on = self.release.config.track == *t;
                    track_row = track_row.push(
                        btn(
                            label(*t, 11., if on { p.on_accent } else { p.fg }, on),
                            Some(Msg::M1(M1::SetTrack(i))),
                            if on { p.blue } else { p.strong },
                            if on { p.blue } else { p.line },
                            6.,
                        )
                        .padding([5, 10]),
                    );
                }

                let mut form = column![
                    // 1. Google Play Service Account JSON
                    label("Google Play JSON (Service Account)", 11.5, p.fg, true),
                    row![
                        surface(
                            row![
                                icon(
                                    if has_json { ic::TASK_ALT } else { ic::KEY },
                                    15.,
                                    if has_json { p.green } else { p.muted }
                                ),
                                label(
                                    if has_json {
                                        if json_email.is_empty() {
                                            "Đã nạp JSON service-account".into()
                                        } else {
                                            format!("Đã nạp · {}", cut(&json_email, 36))
                                        }
                                    } else {
                                        "Chưa chọn file JSON service-account…".into()
                                    },
                                    11.5,
                                    if has_json { p.fg } else { p.muted },
                                    has_json
                                )
                                .width(Fill)
                            ]
                            .spacing(8)
                            .align_y(Alignment::Center),
                            p.well(),
                            p.line,
                            7.
                        )
                        .padding([8, 10])
                        .width(Fill),
                        action_pill(
                            ic::UPLOAD,
                            if has_json {
                                "Đổi JSON"
                            } else {
                                "Nhập JSON"
                            },
                            Some(Msg::Rw(Rw::PickPlayJson)),
                            !has_json
                        ),
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                    label("Google Play Track", 11.2, p.muted, false),
                    track_row.wrap(),
                    divider(),
                    // 2. Android JKS Keystore
                    label("JKS Keystore (ký APK / AAB)", 11.5, p.fg, true),
                    row![
                        text_input(
                            "Đường dẫn file .jks / .keystore…",
                            self.value(Field::CredJksPath)
                        )
                        .on_input(|v| Msg::Type(Field::CredJksPath, v))
                        .size(12)
                        .padding(9)
                        .style(entry_style)
                        .width(Fill),
                        action_pill(
                            ic::UPLOAD,
                            "Nhập JKS",
                            Some(Msg::Rw(Rw::PickJksFile)),
                            false
                        ),
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                    // Generate JKS helper row matching Flutter
                    row![
                        text_input(
                            "Mật khẩu JKS khi tạo mới (để trống = tự sinh mạnh)",
                            self.value(Field::CredJksGenPass)
                        )
                        .secure(true)
                        .on_input(|v| Msg::Type(Field::CredJksGenPass, v))
                        .size(11.5)
                        .padding(8)
                        .style(entry_style)
                        .width(Fill),
                        action_pill(
                            ic::KEY,
                            if self.rw.cred_generating_jks {
                                "Đang tạo…"
                            } else {
                                "Tạo JKS"
                            },
                            (!self.rw.cred_generating_jks).then_some(Msg::Rw(Rw::GenerateCredJks)),
                            false
                        )
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                    choice(
                        if self.rw.cred_force_jks {
                            "☑ Tạo lại JKS dù đã có"
                        } else {
                            "☐ Tạo lại JKS dù đã có"
                        },
                        self.rw.cred_force_jks,
                        Msg::Rw(Rw::ToggleCredForceJks)
                    )
                    .padding([5, 9]),
                    // 3. Signing fields: Key alias, Store password, Key password
                    row![
                        column![
                            label("Key alias", 11., p.muted, false),
                            text_input("vd: release / upload", self.value(Field::CredKeyAlias))
                                .on_input(|v| Msg::Type(Field::CredKeyAlias, v))
                                .size(12)
                                .padding(8)
                                .style(entry_style)
                        ]
                        .spacing(4)
                        .width(Fill),
                        column![
                            label("Mật khẩu store", 11., p.muted, false),
                            text_input("storePassword", self.value(Field::CredStorePass))
                                .secure(true)
                                .on_input(|v| Msg::Type(Field::CredStorePass, v))
                                .size(12)
                                .padding(8)
                                .style(entry_style)
                        ]
                        .spacing(4)
                        .width(Fill),
                    ]
                    .spacing(10),
                    choice(
                        if self.rw.cred_key_same_as_store {
                            "☑ Mật khẩu key trùng mật khẩu store"
                        } else {
                            "☐ Mật khẩu key trùng mật khẩu store"
                        },
                        self.rw.cred_key_same_as_store,
                        Msg::Rw(Rw::ToggleCredSamePass)
                    )
                    .padding([5, 9]),
                ]
                .spacing(9);

                if !self.rw.cred_key_same_as_store {
                    form = form.push(
                        column![
                            label("Mật khẩu key", 11., p.muted, false),
                            text_input("keyPassword", self.value(Field::CredKeyPass))
                                .secure(true)
                                .on_input(|v| Msg::Type(Field::CredKeyPass, v))
                                .size(12)
                                .padding(8)
                                .style(entry_style)
                        ]
                        .spacing(4),
                    );
                }

                let mut col = column![
                    row![
                        heading(ic::KEY, "THÔNG TIN ĐĂNG NHẬP CH PLAY & JKS"),
                        spacer(),
                        label(cut(&proj_name, 22), 11., p.muted, true).font(Font::MONOSPACE),
                        mini(ic::CLOSE, p.muted, 26., Some(Msg::Rw(Rw::CloseCredsDialog)))
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                    label(
                        "Tất cả file JSON & mật khẩu keystore được mã hoá an toàn trong OS Credential Store theo từng dự án.",
                        11.,
                        p.muted,
                        false
                    ),
                    divider(),
                    scrolling(form).height(Length::Fixed(370.)),
                ]
                .spacing(9);

                if !self.rw.cred_error.is_empty() {
                    col = col.push(
                        surface(
                            label(self.rw.cred_error.as_str(), 11.2, p.danger, false),
                            p.danger.scale_alpha(0.12),
                            p.danger.scale_alpha(0.45),
                            7.,
                        )
                        .padding(8)
                        .width(Fill),
                    );
                }

                col = col.push(divider()).push(
                    row![
                        choice("Xoá key", false, Msg::Rw(Rw::ClearAndroidCreds)).padding([7, 11]),
                        spacer(),
                        choice("Huỷ", false, Msg::Rw(Rw::CloseCredsDialog)).padding([7, 12]),
                        action("Lưu an toàn", Msg::Rw(Rw::SaveAndroidCreds)).padding([7, 16]),
                    ]
                    .spacing(8),
                );

                container(card_3d(container(col).padding(18).width(Fill), true, 16.))
                    .max_width(560)
                    .width(Fill)
                    .into()
            }
            StoreCredDialog::Ios => {
                let has_p8 = !self.rw.cred_pending_p8.trim().is_empty();
                let mut col = column![
                    row![
                        heading(ic::KEY, "THÔNG TIN ĐĂNG NHẬP APP STORE (.P8)"),
                        spacer(),
                        label(cut(&proj_name, 22), 11., p.muted, true).font(Font::MONOSPACE),
                        mini(ic::CLOSE, p.muted, 26., Some(Msg::Rw(Rw::CloseCredsDialog)))
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                    label(
                        "Dùng App Store Connect API Key (.p8) để đọc build TestFlight / App Store và release iOS.",
                        11.,
                        p.muted,
                        false
                    ),
                    divider(),
                    label(".p8 Private Key", 11.5, p.fg, true),
                    row![
                        surface(
                            row![
                                icon(
                                    if has_p8 { ic::TASK_ALT } else { ic::KEY },
                                    15.,
                                    if has_p8 { p.info } else { p.muted }
                                ),
                                label(
                                    if has_p8 {
                                        "Private key .p8 đã sẵn sàng (PEM hợp lệ)"
                                    } else {
                                        "Chưa chọn file AuthKey_XXXXXX.p8…"
                                    },
                                    11.5,
                                    if has_p8 { p.fg } else { p.muted },
                                    has_p8
                                )
                                .width(Fill)
                            ]
                            .spacing(8)
                            .align_y(Alignment::Center),
                            p.well(),
                            p.line,
                            7.
                        )
                        .padding([8, 10])
                        .width(Fill),
                        action_pill(
                            ic::UPLOAD,
                            if has_p8 { "Đổi .p8" } else { "Nhập .p8" },
                            Some(Msg::Rw(Rw::PickP8File)),
                            !has_p8
                        ),
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                    label("Key ID", 11.2, p.muted, false),
                    text_input("vd: ABC123DEFG", self.value(Field::CredIosKeyId))
                        .on_input(|v| Msg::Type(Field::CredIosKeyId, v))
                        .size(12)
                        .padding(9)
                        .style(entry_style),
                    label("Issuer ID", 11.2, p.muted, false),
                    text_input(
                        "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx",
                        self.value(Field::CredIosIssuerId)
                    )
                    .on_input(|v| Msg::Type(Field::CredIosIssuerId, v))
                    .size(12)
                    .padding(9)
                    .style(entry_style),
                    label("Team ID (không bắt buộc)", 11.2, p.muted, false),
                    text_input("Không bắt buộc", self.value(Field::CredIosTeamId))
                        .on_input(|v| Msg::Type(Field::CredIosTeamId, v))
                        .size(12)
                        .padding(9)
                        .style(entry_style),
                    choice(
                        if self.rw.cred_in_house {
                            "☑ API key in-house (Enterprise)"
                        } else {
                            "☐ API key in-house (Enterprise)"
                        },
                        self.rw.cred_in_house,
                        Msg::Rw(Rw::ToggleCredInHouse)
                    )
                    .padding([5, 9]),
                ]
                .spacing(9);

                if !self.rw.cred_error.is_empty() {
                    col = col.push(
                        surface(
                            label(self.rw.cred_error.as_str(), 11.2, p.danger, false),
                            p.danger.scale_alpha(0.12),
                            p.danger.scale_alpha(0.45),
                            7.,
                        )
                        .padding(8)
                        .width(Fill),
                    );
                }

                col = col.push(divider()).push(
                    row![
                        choice("Xoá key", false, Msg::Rw(Rw::ClearIosCreds)).padding([7, 11]),
                        spacer(),
                        choice("Huỷ", false, Msg::Rw(Rw::CloseCredsDialog)).padding([7, 12]),
                        action("Lưu an toàn", Msg::Rw(Rw::SaveIosCreds)).padding([7, 16]),
                    ]
                    .spacing(8),
                );

                container(card_3d(container(col).padding(18).width(Fill), true, 16.))
                    .max_width(520)
                    .width(Fill)
                    .into()
            }
            StoreCredDialog::None => space().into(),
        };

        let centered = container(iced::widget::opaque(inner))
            .center(Fill)
            .padding(24)
            .width(Fill)
            .height(Fill);

        iced::widget::stack![scrim, centered]
            .width(Fill)
            .height(Fill)
            .into()
    }
}
