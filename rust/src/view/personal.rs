use super::*;
use crate::private::Private;
use iced::widget::column;
impl App {
    pub(super) fn personal(&self) -> El<'_> {
        let title = row![
            heading(
                match self.page {
                    Mail => ic::MARK_EMAIL_UNREAD,
                    Safe => ic::LOCK_OUTLINE,
                    Guard => ic::APP_BLOCKING,
                    _ => ic::TROUBLESHOOT,
                },
                self.page.label()
            ),
            spacer(),
            mini(ic::CLOSE, pal().muted, 29., Some(Msg::CloseTool))
        ]
        .align_y(Alignment::Center);
        let page: El = match self.page {
            Mail => self.mail(),
            Safe => self.safe_view(),
            _ => self.guard_view(),
        };
        column![
            surface(title, pal().panel, pal().line, 0.).padding([12, 16]),
            page
        ]
        .into()
    }
    fn private_input(&self, key: Field, hint: &str) -> El<'_> {
        let keypad = matches!(key, Field::Code | Field::Repeat);
        let input = text_input(hint, self.value(key))
            .size(13)
            .secure(matches!(
                key,
                Field::Code
                    | Field::Repeat
                    | Field::MailPassword
                    | Field::Secret
                    | Field::FlutterVaultCode
                    | Field::NewVaultCode
                    | Field::SharePassword
                    | Field::OpenSharePass
                    | Field::QaPassphrase
                    | Field::QaPass
                    | Field::GuardPassword
                    | Field::GuardNewPassword
            ))
            .style(move |theme, state| {
                if !keypad {
                    return entry_style(theme, state);
                }
                text_input::Style {
                    background: iced::color!(0x081912).into(),
                    border: edge(iced::color!(0x56806a), 7.),
                    value: pal().green,
                    placeholder: iced::color!(0x54ab79),
                    ..entry_style(theme, state)
                }
            })
            .font(if keypad { Font::MONOSPACE } else { face(false) })
            .padding(if keypad { 9 } else { 11 });
        if self.demo {
            input.into()
        } else {
            input.on_input(move |s| Msg::Type(key, s)).into()
        }
    }
    fn guard_view(&self) -> El<'_> {
        use crate::milestone4::M4;
        let cfg = &self.m4.guard_cfg;
        let probe = &self.m4.os_probe;

        let mut content = column![
            surface(
                row![
                    icon(
                        ic::SECURITY,
                        18.,
                        if probe.service_running {
                            pal().green
                        } else {
                            pal().yellow
                        }
                    ),
                    column![
                        label(
                            if probe.service_detail.is_empty() {
                                "Trạng thái dịch vụ AmcAppGuard hệ điều hành"
                            } else {
                                probe.service_detail.as_str()
                            },
                            12.5,
                            pal().fg,
                            true
                        ),
                        label(
                            "Cấu hình App Guard của bản Rust được lưu cô lập tại amc-rust/app_guard.json (Argon2id, khóa lũy tiến sau 5 lần sai), không sửa đè dịch vụ Flutter.",
                            11.,
                            pal().muted,
                            false
                        )
                    ]
                    .spacing(3)
                    .width(Fill),
                    choice("Quét dịch vụ OS", false, Msg::M4(M4::RefreshOsProbe)).padding([6, 11])
                ]
                .spacing(10)
                .align_y(Alignment::Center),
                pal().panel,
                pal().line,
                9.,
            )
            .padding(14)
            .width(Fill)
        ]
        .spacing(12)
        .width(Fill)
        .max_width(880);

        if !self.m4.guard_notice.is_empty() {
            content = content.push(
                surface(
                    label(self.m4.guard_notice.as_str(), 12., pal().info, false),
                    pal().high,
                    pal().blue.scale_alpha(0.45),
                    8.,
                )
                .padding([8, 12])
                .width(Fill),
            );
        }

        if cfg.credential.is_some() && !self.m4.guard_unlocked {
            content = content.push(
                surface(
                    column![
                        heading(ic::LOCK_OUTLINE, "KHOÁ ỨNG DỤNG ĐANG ĐƯỢC BẢO VỆ"),
                        label(
                            "Nhập mật khẩu App Guard (Argon2id) để mở khóa và chỉnh sửa danh sách ứng dụng bảo vệ.",
                            12.,
                            pal().muted,
                            false
                        ),
                        row![
                            self.private_input(Field::GuardPassword, "Mật khẩu Khoá ứng dụng…"),
                            action("Mở khóa", Msg::M4(M4::GuardUnlock)).padding([9, 16])
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center)
                    ]
                    .spacing(10),
                    pal().panel,
                    pal().yellow.scale_alpha(0.55),
                    9.,
                )
                .padding(16)
                .width(Fill),
            );
            return scrolling(container(content).padding(18).center_x(Fill))
                .height(Fill)
                .into();
        }

        // Unlocked management panel
        content = content.push(
            surface(
                column![
                    row![
                        heading(ic::APP_BLOCKING, "TRẠNG THÁI & MẬT KHẨU ARGON2ID"),
                        spacer(),
                        choice(
                            if cfg.enabled {
                                "● ĐANG BẬT"
                            } else {
                                "○ ĐANG TẮT"
                            },
                            cfg.enabled,
                            Msg::M4(M4::GuardToggleEnabled)
                        )
                        .padding([6, 12]),
                        choice(
                            if cfg.relock_on_screen_lock {
                                "☑ Tự khoá khi khoá màn hình"
                            } else {
                                "☐ Tự khoá khi khoá màn hình"
                            },
                            cfg.relock_on_screen_lock,
                            Msg::M4(M4::GuardToggleRelockScreen)
                        )
                        .padding([6, 11]),
                        choice("Khoá trang ngay", false, Msg::M4(M4::GuardLockNow))
                            .padding([6, 11])
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center)
                    .wrap(),
                    row![
                        self.private_input(
                            Field::GuardNewPassword,
                            if cfg.credential.is_some() {
                                "Đổi mật khẩu App Guard mới (>= 4 ký tự)…"
                            } else {
                                "Đặt mật khẩu App Guard (>= 4 ký tự)…"
                            }
                        ),
                        action("Lưu mật khẩu", Msg::M4(M4::GuardSetPassword)).padding([9, 14])
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center)
                ]
                .spacing(10),
                pal().panel,
                pal().line,
                9.,
            )
            .padding(14)
            .width(Fill),
        );

        let mut apps_col = column![
            row![
                heading(
                    ic::DASHBOARD,
                    format!("ỨNG DỤNG ĐƯỢC BẢO VỆ ({})", cfg.apps.len())
                ),
                spacer(),
                choice("Chọn file .exe/.app…", false, Msg::M4(M4::GuardPickApp)).padding([6, 11])
            ]
            .align_y(Alignment::Center),
            row![
                self.private_input(
                    Field::GuardAppName,
                    "Hoặc nhập tên tiến trình (vd: telegram.exe)…"
                ),
                action("Thêm ứng dụng", Msg::M4(M4::GuardAddManualApp)).padding([8, 13])
            ]
            .spacing(8)
            .align_y(Alignment::Center)
        ]
        .spacing(8);

        if cfg.apps.is_empty() {
            apps_col = apps_col.push(label(
                "Chưa có ứng dụng nào trong danh sách bảo vệ.",
                12.,
                pal().muted,
                false,
            ));
        } else {
            for a in &cfg.apps {
                apps_col = apps_col.push(
                    surface(
                        row![
                            column![
                                label(&a.name, 12.5, pal().fg, true),
                                label(
                                    format!("{} {}", a.exe_name, a.path).trim(),
                                    11.,
                                    pal().muted,
                                    false
                                )
                                .font(Font::MONOSPACE)
                            ]
                            .spacing(2)
                            .width(Fill),
                            choice(
                                if a.enabled {
                                    "Đang khoá"
                                } else {
                                    "Tạm bỏ"
                                },
                                a.enabled,
                                Msg::M4(M4::GuardToggleApp(a.id.clone()))
                            )
                            .padding([5, 10]),
                            action("Gỡ", Msg::M4(M4::GuardRemoveApp(a.id.clone())))
                                .style(button::danger)
                                .padding([5, 9])
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        pal().strong,
                        pal().line,
                        7.,
                    )
                    .padding([8, 11])
                    .width(Fill),
                );
            }
        }
        content = content.push(
            surface(apps_col, pal().panel, pal().line, 9.)
                .padding(14)
                .width(Fill),
        );

        scrolling(container(content).padding(18).center_x(Fill))
            .height(Fill)
            .into()
    }
    fn mail(&self) -> El<'_> {
        use crate::milestone3::M3;
        use amc_core::tools_core::{format_bytes, group_mail_by_sender, is_reply_mail_subject};

        let mut options = Row::new().spacing(8);
        for (lbl, host) in [
            ("Email Pro GTEL", "pro216.emailserver.vn"),
            ("Google Gmail", "imap.gmail.com"),
            ("Tùy chỉnh", ""),
        ] {
            let on = self.value(Field::Host) == host;
            options = options.push(
                btn(
                    super::label(lbl, 12., if on { pal().blue } else { pal().fg }, true),
                    (!self.demo).then_some(Msg::Private(Private::MailHost(host))),
                    if on {
                        pal().blue.scale_alpha(0.11)
                    } else {
                        pal().panel
                    },
                    if on { pal().blue } else { pal().border },
                    8.,
                )
                .padding([7, 13]),
            )
        }

        let conn_form = surface(
            column![
                row![
                    label("Kết nối IMAP TLS (cổng 993)", 14., pal().fg, true),
                    spacer(),
                    options
                ]
                .spacing(10)
                .align_y(Alignment::Center),
                row![
                    self.private_input(Field::Host, "Máy chủ IMAP"),
                    self.private_input(Field::MailUser, "Địa chỉ email"),
                    self.private_input(Field::MailPassword, "Mật khẩu ứng dụng"),
                    self.private_input(Field::MailFolder, "Thư mục (INBOX)")
                ]
                .spacing(8),
                row![
                    choice(
                        if self.m3.mail_save_creds {
                            "☑ Lưu thông số vào OS Credential Store"
                        } else {
                            "☐ Không lưu mật khẩu xuống đĩa"
                        },
                        self.m3.mail_save_creds,
                        Msg::M3(M3::MailToggleSaveCreds)
                    )
                    .padding([6, 10]),
                    choice(
                        if self.m3.mail_keep_replies {
                            "☑ Bảo vệ thư trả lời (RE:/FW:)"
                        } else {
                            "☐ Không lọc thư trả lời"
                        },
                        self.m3.mail_keep_replies,
                        Msg::M3(M3::MailToggleKeepReplies)
                    )
                    .padding([6, 10]),
                    spacer(),
                    btn(
                        label(
                            if self.busy(Mail) {
                                "Đang quét IMAP…"
                            } else {
                                "Kết nối & Quét hộp thư"
                            },
                            12.5,
                            pal().base,
                            true
                        ),
                        (!self.busy(Mail) && !self.demo).then_some(Msg::M3(M3::MailScan)),
                        pal().blue,
                        NONE,
                        7.,
                    )
                    .padding([8, 16])
                ]
                .spacing(8)
                .align_y(Alignment::Center),
            ]
            .spacing(10),
            pal().panel,
            pal().line,
            9.,
        )
        .padding(14)
        .width(Fill);

        let mut content = column![conn_form].spacing(12).width(Fill);

        if !self.m3.mail_notice.is_empty() {
            content = content.push(
                surface(
                    label(self.m3.mail_notice.as_str(), 12., pal().info, false),
                    pal().high,
                    pal().blue.scale_alpha(0.45),
                    8.,
                )
                .padding([8, 12])
                .width(Fill),
            );
        }

        if let Some(info) = &self.m3.mail_info {
            let mut folder_bar = row![label("Thư mục:", 11.5, pal().muted, true)]
                .spacing(6)
                .align_y(Alignment::Center);
            for f in info.folders.iter().take(8) {
                let on = *f == info.folder;
                folder_bar = folder_bar.push(
                    choice(f.clone(), on, Msg::M3(M3::MailSelectFolder(f.clone()))).padding([4, 9]),
                );
            }

            let needle = self.value(Field::MailSearch).trim().to_lowercase();
            let min_bytes = self.m3.mail_min_kb.saturating_mul(1024);
            let filtered: Vec<_> = info
                .items
                .iter()
                .filter(|m| {
                    m.size_bytes >= min_bytes
                        && (needle.is_empty()
                            || m.subject.to_lowercase().contains(&needle)
                            || m.sender.to_lowercase().contains(&needle))
                })
                .collect();
            let selected_count = info.items.iter().filter(|m| m.selected).count();
            let selected_bytes: u64 = info
                .items
                .iter()
                .filter(|m| m.selected)
                .map(|m| m.size_bytes)
                .sum();

            let mut filter_bar = row![
                self.private_input(Field::MailSearch, "Lọc theo tiêu đề hoặc người gửi…"),
                choice(
                    "Mọi dung lượng",
                    self.m3.mail_min_kb == 0,
                    Msg::M3(M3::MailMinSizeKb(0))
                )
                .padding([6, 9]),
                choice(
                    ">= 500 KB",
                    self.m3.mail_min_kb == 500,
                    Msg::M3(M3::MailMinSizeKb(500))
                )
                .padding([6, 9]),
                choice(
                    ">= 2 MB",
                    self.m3.mail_min_kb == 2048,
                    Msg::M3(M3::MailMinSizeKb(2048))
                )
                .padding([6, 9]),
                choice(
                    "Danh sách thư",
                    self.m3.mail_group_mode == 0,
                    Msg::M3(M3::MailGroupMode(0))
                )
                .padding([6, 9]),
                choice(
                    "Nhóm theo người gửi",
                    self.m3.mail_group_mode == 1,
                    Msg::M3(M3::MailGroupMode(1))
                )
                .padding([6, 9]),
            ]
            .spacing(6)
            .align_y(Alignment::Center);
            filter_bar = filter_bar
                .push(
                    choice("Chọn lọc", false, Msg::M3(M3::MailSelectAllFiltered(true)))
                        .padding([6, 9]),
                )
                .push(
                    choice("Bỏ chọn", false, Msg::M3(M3::MailSelectAllFiltered(false)))
                        .padding([6, 9]),
                );

            let mut action_bar = row![
                label(
                    format!(
                        "Đã chọn: {selected_count} thư ({}) · Đang gắn cờ \\Deleted: {}",
                        format_bytes(selected_bytes),
                        info.flagged_deleted_count
                    ),
                    12.,
                    pal().fg,
                    true
                ),
                spacer()
            ]
            .spacing(8)
            .align_y(Alignment::Center);

            if info.delete_is_recoverable() {
                action_bar = action_bar.push(
                    action(
                        format!("Chuyển Thùng rác ({selected_count})"),
                        Msg::M3(M3::MailMoveToTrash),
                    )
                    .padding([7, 12]),
                );
            }
            action_bar = action_bar
                .push(
                    choice(
                        format!("Bước 1: Đánh dấu \\Deleted ({selected_count})"),
                        false,
                        Msg::M3(M3::MailFlagDeleted),
                    )
                    .padding([7, 11]),
                )
                .push(
                    choice("Hoàn tác \\Deleted", false, Msg::M3(M3::MailUndoDeleted))
                        .padding([7, 11]),
                )
                .push(
                    action(
                        "Bước 2: Xóa vĩnh viễn (EXPUNGE)",
                        Msg::M3(M3::MailAskConfirmExpunge(true)),
                    )
                    .style(button::danger)
                    .padding([7, 11]),
                );

            content = content
                .push(
                    surface(folder_bar.wrap(), pal().strong, pal().line, 8.)
                        .padding(10)
                        .width(Fill),
                )
                .push(filter_bar.wrap())
                .push(
                    surface(action_bar.wrap(), pal().panel, pal().line, 8.)
                        .padding(10)
                        .width(Fill),
                );

            if self.m3.mail_confirm_expunge {
                content = content.push(
                    surface(
                        row![
                            icon(ic::WARNING_AMBER, 17., pal().danger),
                            label(
                                "CẢNH BÁO: EXPUNGE sẽ xóa VĨNH VIỄN toàn bộ thư đang gắn cờ \\Deleted trong thư mục này và không thể khôi phục!",
                                12.,
                                pal().yellow,
                                true
                            )
                            .width(Fill),
                            action("Xác nhận EXPUNGE", Msg::M3(M3::MailRunExpunge))
                                .style(button::danger)
                                .padding([6, 12]),
                            choice("Hủy", false, Msg::M3(M3::MailAskConfirmExpunge(false)))
                                .padding([6, 10])
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        iced::color!(0x381e22),
                        pal().danger,
                        8.,
                    )
                    .padding(11)
                    .width(Fill),
                );
            }

            let mut list_col = Column::new().spacing(6);
            if self.m3.mail_group_mode == 1 {
                let groups = group_mail_by_sender(
                    &filtered.iter().map(|m| (*m).clone()).collect::<Vec<_>>(),
                );
                for g in groups.into_iter().take(60) {
                    list_col = list_col.push(
                        surface(
                            row![
                                column![
                                    label(&g.sender, 12.5, pal().fg, true),
                                    label(
                                        format!(
                                            "{} thư · Tổng {}",
                                            g.count,
                                            format_bytes(g.total_bytes)
                                        ),
                                        11.,
                                        pal().muted,
                                        false
                                    )
                                ]
                                .spacing(2)
                                .width(Fill),
                                choice(
                                    format!("Chọn {} thư", g.count),
                                    false,
                                    Msg::M3(M3::MailSelectSenderGroup(g.uids))
                                )
                                .padding([5, 10])
                            ]
                            .spacing(8)
                            .align_y(Alignment::Center),
                            pal().panel,
                            pal().line,
                            7.,
                        )
                        .padding([8, 12])
                        .width(Fill),
                    );
                }
            } else {
                for m in filtered.into_iter().take(100) {
                    let reply_tag = if is_reply_mail_subject(&m.subject) {
                        " · [RE/FW]"
                    } else {
                        ""
                    };
                    list_col = list_col.push(
                        btn(
                            row![
                                label(
                                    if m.selected { "☑" } else { "☐" },
                                    13.,
                                    if m.selected { pal().blue } else { pal().muted },
                                    true
                                ),
                                column![
                                    label(
                                        if m.subject.is_empty() {
                                            "(Không tiêu đề)".into()
                                        } else {
                                            cut(&m.subject, 95)
                                        },
                                        12.5,
                                        pal().fg,
                                        true
                                    ),
                                    label(
                                        format!("{} · {}{reply_tag}", m.sender, cut(&m.date, 26)),
                                        11.,
                                        pal().muted,
                                        false
                                    )
                                ]
                                .spacing(2)
                                .width(Fill),
                                label(format_bytes(m.size_bytes), 11.5, pal().info, true)
                                    .font(Font::MONOSPACE)
                            ]
                            .spacing(10)
                            .align_y(Alignment::Center),
                            Some(Msg::M3(M3::MailToggleUid(m.uid))),
                            if m.selected { pal().high } else { pal().panel },
                            if m.selected { pal().blue } else { pal().line },
                            7.,
                        )
                        .padding([8, 12])
                        .width(Fill),
                    );
                }
            }
            content = content.push(list_col);
        } else {
            content = content.push(
                surface(
                    label(
                        "Chọn cấu hình máy chủ rồi bấm \"Kết nối & Quét hộp thư\" để phân loại thư dung lượng lớn theo người gửi, chuyển vào Thùng rác (Gmail) hoặc xóa 2 bước an toàn (Email Pro).",
                        12.,
                        pal().yellow,
                        false
                    ),
                    iced::color!(0x332e24),
                    iced::color!(0x684f25),
                    8.,
                )
                .padding(14)
                .width(Fill),
            );
        }

        scrolling(container(content).padding(16).width(Fill))
            .height(Fill)
            .into()
    }
    pub(super) fn ledger(&self) -> El<'_> {
        use crate::milestone1::M1;
        use ledger::Status::*;
        let data = &self.ledger;
        let title = row![
            icon(ic::TROUBLESHOOT, 18., pal().blue),
            column![
                label("Sổ lỗi Release & Tự sửa (Error Ledger)", 14., pal().fg, true),
                label(
                    "Phân loại tự động theo Workspace Guard. Hỗ trợ playbook Tier 1 kèm snapshot rollback; tuyệt đối không tự sửa quyền Store hoặc chữ ký.",
                    12.,
                    pal().muted,
                    false
                )
            ],
            spacer(),
            btn(
                container(icon(ic::CLOSE, 17., pal().fg)).center(38),
                Some(Msg::CloseTool),
                pal().strong,
                pal().line,
                8.
            )
        ]
        .align_y(Alignment::Center)
        .spacing(12);
        let mut counters = Row::new().spacing(10);
        let red = pal().danger;
        for (status, subtitle, glyph, color) in [
            (None, "Tổng lỗi đã ghi", ic::TROUBLESHOOT, pal().blue),
            (Some(Resolved), "Đã xử lý", ic::TASK_ALT, pal().green),
            (
                Some(Excluded),
                "Loại trừ (Quyền/Signing)",
                ic::SECURITY,
                pal().yellow,
            ),
            (Some(Open), "Chưa xử lý", ic::WARNING_AMBER, red),
        ] {
            let n = data
                .items
                .iter()
                .filter(|e| status.is_none_or(|s| s == e.status))
                .count();
            counters = counters.push(
                btn(
                    row![
                        icon(glyph, 16., color),
                        column![
                            label(n.to_string(), 15., pal().fg, true).font(Font::MONOSPACE),
                            label(subtitle, 10.2, pal().muted, false).font(Font::MONOSPACE)
                        ]
                    ]
                    .spacing(10)
                    .align_y(Alignment::Center),
                    Some(Msg::FilterLedger(status)),
                    color.scale_alpha(0.025),
                    color.scale_alpha(0.34),
                    10.,
                )
                .padding([10, 12])
                .width(if status == Some(Excluded) { 200 } else { 159 }),
            );
        }
        let mut controls = row![
            surface(
                row![
                    icon(ic::SEARCH, 15., pal().muted),
                    text_input("Tìm lỗi, dự án, rule...", self.value(Field::LedgerSearch))
                        .size(13)
                        .on_input(|s| Msg::Type(Field::LedgerSearch, s))
                        .padding(8)
                        .style(entry_style)
                ]
                .spacing(8)
                .align_y(Alignment::Center),
                pal().strong,
                pal().line,
                8.
            )
            .padding([0, 11])
            .width(225)
        ]
        .spacing(8)
        .align_y(Alignment::Center);
        for (name, on, msg) in [
            ("Chỉ dự án đang mở", data.current, Msg::OnlyCurrent),
            (
                "Android",
                data.platform == Some("Android"),
                Msg::FilterPlatform("Android"),
            ),
            (
                "iOS",
                data.platform == Some("iOS"),
                Msg::FilterPlatform("iOS"),
            ),
            ("Tất cả", data.status.is_none(), Msg::FilterLedger(None)),
            (
                "Đã sửa",
                data.status == Some(Resolved),
                Msg::FilterLedger(Some(Resolved)),
            ),
            (
                "Loại trừ",
                data.status == Some(Excluded),
                Msg::FilterLedger(Some(Excluded)),
            ),
            (
                "Chưa sửa",
                data.status == Some(Open),
                Msg::FilterLedger(Some(Open)),
            ),
        ] {
            controls = controls.push(
                btn(
                    label(name, 12., if on { pal().fg } else { pal().muted }, on),
                    Some(msg),
                    if on {
                        pal().green.scale_alpha(0.13)
                    } else {
                        pal().panel
                    },
                    if on {
                        pal().green.scale_alpha(0.35)
                    } else {
                        pal().border
                    },
                    7.,
                )
                .padding([7, 12]),
            );
        }
        let query = self.value(Field::LedgerSearch).trim().to_lowercase();
        let mut list = Column::new().spacing(8);
        if let Some(msg) = self.output.get(&Ledger) {
            list = list.push(
                surface(
                    label(msg.as_ref(), 12., pal().info, false),
                    pal().high,
                    pal().blue.scale_alpha(0.45),
                    8.,
                )
                .padding(10)
                .width(Fill),
            );
        }
        let mut empty = true;
        let project = self.project.as_ref().map(|v| v.path.as_path());
        for e in data
            .items
            .iter()
            .filter(|e| data.matches(e, project, &query))
        {
            empty = false;
            let (label_text, color) = match e.status {
                Resolved => ("Đã xử lý", pal().green),
                Excluded => ("Loại trừ (Guard)", pal().yellow),
                Open => ("Chưa xử lý", red),
            };
            let mut info_col = column![
                row![
                    label(
                        format!("{} · {}", e.platform, e.reason),
                        13.5,
                        pal().fg,
                        true
                    ),
                    surface(
                        label(e.category_code.as_str(), 10., pal().info, true)
                            .font(Font::MONOSPACE),
                        pal().strong,
                        pal().line,
                        5.
                    )
                    .padding([2, 6]),
                    label(e.rule_id.as_str(), 10.5, pal().muted, false).font(Font::MONOSPACE)
                ]
                .spacing(8)
                .align_y(Alignment::Center),
                label(
                    format!("{} · {}", e.project.display(), e.command),
                    11.5,
                    pal().muted,
                    false
                ),
                label(e.summary.as_str(), 11.5, pal().fg, false)
            ]
            .spacing(5)
            .width(Fill);
            if let Some(note) = &e.last_heal_note {
                info_col =
                    info_col.push(label(format!("Auto-Heal: {note}"), 11., pal().green, false));
            }
            let mut actions = Row::new().spacing(8).align_y(Alignment::Center);
            if e.status == Open
                && let Some(pb) = e.playbook
            {
                actions = actions.push(
                    btn(
                        row![
                            icon(ic::AUTO_AWESOME, 14., pal().base),
                            label(cut(pb.label(), 26), 11.5, pal().base, true)
                        ]
                        .spacing(6)
                        .align_y(Alignment::Center),
                        (!self.demo && !self.busy(Projects))
                            .then(|| Msg::M1(M1::HealEntry(e.id.clone()))),
                        pal().blue,
                        pal().blue,
                        7.,
                    )
                    .padding([6, 10]),
                );
            }
            if e.snapshot_dir.is_some() {
                actions = actions.push(
                    btn(
                        label("Rollback", 11.5, pal().yellow, true),
                        (!self.demo).then(|| Msg::M1(M1::RollbackEntry(e.id.clone()))),
                        pal().strong,
                        pal().yellow.scale_alpha(0.5),
                        7.,
                    )
                    .padding([6, 10]),
                );
            }
            actions = actions.push(label(label_text, 12., color, true));
            list = list.push(
                surface(
                    row![info_col, actions]
                        .spacing(10)
                        .align_y(Alignment::Center),
                    pal().panel,
                    pal().line,
                    9.,
                )
                .padding(14)
                .width(Fill),
            );
        }
        let content: El = if empty {
            container(
                column![
                    icon(ic::TASK_ALT, 38., pal().muted),
                    label(
                        if data.items.is_empty() {
                            "Chưa có sự cố release nào được ghi nhận."
                        } else {
                            "Không có lỗi nào khớp bộ lọc."
                        },
                        13.,
                        pal().fg,
                        false
                    )
                ]
                .spacing(12)
                .align_x(Alignment::Center),
            )
            .center(Fill)
            .into()
        } else {
            scrolling(list).height(Fill).into()
        };
        surface(
            column![
                surface(title, pal().panel, pal().line, 10.).padding([11, 17]),
                divider(),
                container(counters).padding([14, 16]),
                container(
                    scrollable(controls)
                        .direction(iced::widget::scrollable::Direction::Horizontal(
                            iced::widget::scrollable::Scrollbar::new()
                        ))
                        .width(Fill)
                )
                .padding([7, 16]),
                divider(),
                container(content).padding(16).width(Fill).height(Fill)
            ],
            pal().strong,
            pal().border,
            12.,
        )
        .width(Fill)
        .max_width(1220)
        .height(Fill)
        .max_height(850)
        .into()
    }
    fn safe_view(&self) -> El<'_> {
        use crate::milestone2::{M2, SHARE_EXPIRY_HOURS, SHARE_MAX_VIEWS};
        use amc_core::security::{SAFE_KINDS, safe_kind_label};

        let status = self.output.get(&Safe).map(AsRef::as_ref).unwrap_or("");
        let tab_bar = row![
            choice(
                "Két cá nhân",
                self.sec.safe_tab == 0,
                Msg::M2(M2::SafeTab(0))
            )
            .padding([7, 13]),
            choice(
                format!("Chia sẻ link E2E ({})", self.sec.shares.len()),
                self.sec.safe_tab == 1,
                Msg::M2(M2::SafeTab(1))
            )
            .padding([7, 13]),
            choice(
                format!("Team QA Vault ({})", self.sec.qa_snapshot.accounts.len()),
                self.sec.safe_tab == 2,
                Msg::M2(M2::SafeTab(2))
            )
            .padding([7, 13]),
            spacer(),
            label(self.sec.os_secrets_status.as_str(), 11., pal().info, false)
        ]
        .spacing(8)
        .align_y(Alignment::Center);

        if self.sec.safe_tab == 1 {
            return column![
                surface(tab_bar, pal().strong, pal().line, 0.)
                    .padding([9, 16])
                    .width(Fill),
                self.safe_share_tab(SHARE_EXPIRY_HOURS, SHARE_MAX_VIEWS)
            ]
            .height(Fill)
            .into();
        }
        if self.sec.safe_tab == 2 {
            return column![
                surface(tab_bar, pal().strong, pal().line, 0.)
                    .padding([9, 16])
                    .width(Fill),
                self.qa_vault_tab()
            ]
            .height(Fill)
            .into();
        }

        if let Some(v) = self.vault.session.as_ref() {
            // Collect unique projects in vault for quick ZIP export / Bundle share
            let mut projects: Vec<String> = v
                .items
                .iter()
                .map(|i| i.project.trim().to_string())
                .filter(|p| !p.is_empty())
                .collect();
            projects.sort();
            projects.dedup();

            let mut kind_bar = Row::new().spacing(5);
            for (i, k) in SAFE_KINDS.iter().enumerate() {
                kind_bar = kind_bar.push(
                    choice(
                        safe_kind_label(k),
                        self.sec.kind_idx == i,
                        Msg::M2(M2::SafeKind(i)),
                    )
                    .padding([5, 9]),
                );
            }

            let mut form_col = column![
                row![
                    heading(
                        ic::LOCK_OUTLINE,
                        if self.sec.editing_item_id.is_some() {
                            "CHỈNH SỬA MỤC KÉT"
                        } else {
                            "THÊM MỤC KÉT MỚI"
                        }
                    ),
                    spacer(),
                    choice(
                        "Đính kèm tệp (<=1MB)",
                        false,
                        Msg::M2(M2::SafePickAttachment)
                    )
                    .padding([6, 10]),
                    choice(
                        "Đổi mã két",
                        self.sec.show_change_code,
                        Msg::M2(M2::SafeToggleChangeCode)
                    )
                    .padding([6, 10]),
                    action("Khoá két", Msg::Private(Private::Lock))
                ]
                .spacing(8)
                .align_y(Alignment::Center),
                kind_bar.wrap(),
                row![
                    self.private_input(Field::ItemName, "Tiêu đề (vd: Stripe prod / upload.jks)"),
                    self.private_input(Field::SafeProject, "Dự án (vd: ShopApp)")
                ]
                .spacing(8),
                row![
                    self.private_input(Field::Username, "Tài khoản / Email (tùy chọn)"),
                    self.private_input(Field::SafeUrl, "URL (tùy chọn)")
                ]
                .spacing(8),
                self.private_input(
                    Field::Secret,
                    if SAFE_KINDS[self.sec.kind_idx] == "file" {
                        "Nội dung base64 của tệp đính kèm"
                    } else {
                        "Mật khẩu / API Key / nội dung .env"
                    }
                ),
                self.private_input(
                    Field::SafeNotes,
                    "Ghi chú riêng (không gửi kèm link chia sẻ trừ khi chọn)"
                ),
                row![
                    action(
                        if self.sec.editing_item_id.is_some() {
                            "Cập nhật mục"
                        } else {
                            "Lưu vào két"
                        },
                        Msg::M2(M2::SafeSaveFullItem)
                    ),
                    choice("Làm mới form", false, Msg::M2(M2::SafeEditItem(None))),
                    spacer(),
                    label(
                        if self.sec.attached_file_name.is_empty() {
                            String::new()
                        } else {
                            format!("Tệp: {}", self.sec.attached_file_name)
                        },
                        11.5,
                        pal().green,
                        false
                    )
                ]
                .spacing(8)
                .align_y(Alignment::Center),
            ]
            .spacing(8);

            if self.sec.show_change_code {
                form_col = form_col.push(
                    surface(
                        row![
                            self.private_input(Field::NewVaultCode, "Mã két mới (>= 8 ký tự)…"),
                            action("Áp dụng đổi mã", Msg::M2(M2::SafeApplyChangeCode))
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        pal().strong,
                        pal().yellow.scale_alpha(0.5),
                        8.,
                    )
                    .padding(10),
                );
            }

            // Flutter legacy read-only import & Project kit actions
            let flutter_hint = self
                .sec
                .selected_flutter_vault
                .as_ref()
                .map(|p| p.display().to_string())
                .unwrap_or_else(|| "Chưa chọn tệp amc-safe.vault của Flutter".into());
            let mut kit_row = row![
                label("Đóng gói / Chia sẻ bộ keys:", 11.5, pal().muted, true),
                choice(
                    "Xuất ZIP toàn bộ",
                    false,
                    Msg::M2(M2::SafeExportProjectZip(String::new()))
                )
                .padding([5, 9]),
                choice(
                    "Chia sẻ link cả bộ",
                    false,
                    Msg::M2(M2::SharePrepareBundle(String::new()))
                )
                .padding([5, 9])
            ]
            .spacing(6)
            .align_y(Alignment::Center);
            for proj in projects.iter().take(4) {
                kit_row = kit_row.push(
                    choice(
                        format!("ZIP {proj}"),
                        false,
                        Msg::M2(M2::SafeExportProjectZip(proj.clone())),
                    )
                    .padding([5, 8]),
                );
                kit_row = kit_row.push(
                    choice(
                        format!("Link {proj}"),
                        false,
                        Msg::M2(M2::SharePrepareBundle(proj.clone())),
                    )
                    .padding([5, 8]),
                );
            }

            let import_box = surface(
                column![
                    row![
                        heading(
                            ic::DRIVE_FOLDER_UPLOAD,
                            "NHẬP CHỈ ĐỌC TỪ KÉT FLUTTER (amc-safe.vault)"
                        ),
                        spacer(),
                        choice("Quét tự động", false, Msg::M2(M2::SafeScanFlutterVaults))
                            .padding([5, 9]),
                        choice("Chọn file .vault", false, Msg::M2(M2::SafePickFlutterVault))
                            .padding([5, 9])
                    ]
                    .spacing(6)
                    .align_y(Alignment::Center),
                    label(flutter_hint, 11., pal().muted, false).font(Font::MONOSPACE),
                    row![
                        self.private_input(
                            Field::FlutterVaultCode,
                            "Mã két Flutter (chỉ đọc, không sửa tệp gốc)…"
                        ),
                        action("Nhập vào két Rust", Msg::M2(M2::SafeImportFlutterVault))
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                    kit_row.wrap()
                ]
                .spacing(7),
                pal().panel,
                pal().line,
                9.,
            )
            .padding(12)
            .width(Fill);

            // Filter bar
            let mut filter_row = row![
                self.private_input(Field::SafeSearch, "Tìm theo tiêu đề, dự án, tài khoản…"),
                choice(
                    if self.sec.filter_kind == 0 {
                        "Mọi loại"
                    } else {
                        safe_kind_label(SAFE_KINDS[self.sec.filter_kind - 1])
                    },
                    self.sec.filter_kind != 0,
                    Msg::M2(M2::SafeFilterKind(self.sec.filter_kind + 1))
                )
                .padding([7, 10]),
                choice(
                    "★ Yêu thích",
                    self.sec.only_favorites,
                    Msg::M2(M2::SafeToggleOnlyFav)
                )
                .padding([7, 10])
            ]
            .spacing(8)
            .align_y(Alignment::Center);

            if !self.sec.safe_notice.is_empty() {
                filter_row = filter_row.push(label(
                    cut(&self.sec.safe_notice, 36),
                    11.,
                    pal().info,
                    false,
                ));
            }

            let mut items = column![
                surface(form_col, pal().panel, pal().line, 9.)
                    .padding(14)
                    .width(Fill),
                import_box,
                filter_row,
            ]
            .spacing(10);
            if !status.is_empty() {
                items = items.push(label(status, 12., pal().yellow, false));
            }

            let needle = self.value(Field::SafeSearch).trim().to_lowercase();
            for (i, item) in v.items.iter().enumerate() {
                if self.sec.only_favorites && !item.favorite {
                    continue;
                }
                if self.sec.filter_kind > 0 && item.kind != SAFE_KINDS[self.sec.filter_kind - 1] {
                    continue;
                }
                if !needle.is_empty()
                    && !format!(
                        "{} {} {} {}",
                        item.name, item.project, item.username, item.url
                    )
                    .to_lowercase()
                    .contains(&needle)
                {
                    continue;
                }
                let show = self.vault.visible == Some(i);
                let mut left_col = column![
                    row![
                        label(
                            format!("{} {}", if item.favorite { "★" } else { "☆" }, item.name),
                            14.,
                            pal().fg,
                            true
                        ),
                        surface(
                            label(safe_kind_label(&item.kind), 10., pal().info, true),
                            pal().strong,
                            pal().line,
                            5.
                        )
                        .padding([2, 6]),
                        if !item.project.is_empty() {
                            label(format!("· {}", item.project), 11., pal().green, false)
                        } else {
                            label("", 11., pal().muted, false)
                        }
                    ]
                    .spacing(7)
                    .align_y(Alignment::Center),
                ]
                .spacing(4)
                .width(Fill);
                if !item.username.is_empty() || !item.url.is_empty() {
                    left_col = left_col.push(label(
                        format!("{}  {}", item.username, item.url).trim(),
                        11.5,
                        pal().muted,
                        false,
                    ));
                }
                left_col = left_col.push(
                    label(
                        if show {
                            cut(item.value.as_str(), 120)
                        } else if item.kind == "file" {
                            format!("[Tệp mã hóa: {}]", item.file_name)
                        } else {
                            "••••••••••••".into()
                        },
                        12.,
                        if show { pal().green } else { pal().muted },
                        false,
                    )
                    .font(Font::MONOSPACE),
                );
                items = items.push(
                    surface(
                        row![
                            left_col,
                            choice(
                                if item.favorite { "★" } else { "☆" },
                                item.favorite,
                                Msg::M2(M2::SafeToggleFav(item.id.clone()))
                            )
                            .padding([6, 9]),
                            choice(
                                if show { "Ẩn" } else { "Hiện" },
                                show,
                                Msg::Private(Private::Reveal(i))
                            )
                            .padding([6, 9]),
                            choice(
                                "Copy",
                                false,
                                Msg::M2(M2::CopySecretText(item.value.as_str().to_string()))
                            )
                            .padding([6, 9]),
                            choice(
                                "Chia sẻ E2E",
                                false,
                                Msg::M2(M2::SharePrepareItem(item.id.clone()))
                            )
                            .padding([6, 9]),
                            choice(
                                "Sửa",
                                false,
                                Msg::M2(M2::SafeEditItem(Some(item.id.clone())))
                            )
                            .padding([6, 9]),
                            action("Xóa", Msg::M2(M2::SafeDeleteItem(item.id.clone())))
                                .style(button::danger)
                                .padding([6, 9]),
                        ]
                        .spacing(6)
                        .align_y(Alignment::Center),
                        pal().panel,
                        pal().line,
                        9.,
                    )
                    .padding(12)
                    .width(Fill),
                );
            }
            return column![
                surface(tab_bar, pal().strong, pal().line, 0.)
                    .padding([9, 16])
                    .width(Fill),
                scrolling(container(items.max_width(980)).padding(18).center_x(Fill)).height(Fill)
            ]
            .height(Fill)
            .into();
        }

        // Locked Safe Vault screen (preserves exact iconic Dial & Door geometry)
        let create = self.vault.exists != Some(true);
        let mut entry = column![
            gap(12.),
            canvas(Dial).height(164).width(285),
            shaded(
                column![
                    label("A M C", 13., pal().base, true),
                    label(" K É T   C Á   N H Â N ", 9., pal().base, true)
                ]
                .align_x(Alignment::Center),
                iced::color!(0xf4d688),
                iced::color!(0xa98039),
                iced::color!(0x977c41),
                5.
            )
            .padding([6, 29]),
            label(
                if create {
                    "THIẾT LẬP MÃ KÉT"
                } else {
                    "MỞ KÉT"
                },
                11.,
                pal().fg,
                true
            ),
            self.private_input(Field::Code, "➜ MÃ KÉT")
        ]
        .align_x(Alignment::Center)
        .spacing(10)
        .width(266);
        if create {
            entry = entry.push(self.private_input(Field::Repeat, "➜ NHẬP LẠI MÃ"))
        }
        let name = if self.busy(Safe) {
            "Đang xử lý…"
        } else if create {
            "TẠO KÉT"
        } else {
            "MỞ KÉT"
        };
        entry = entry
            .push(btn(
                container(label(name, 12., pal().fg, true))
                    .center_x(150)
                    .center_y(36),
                (!self.demo && !self.busy(Safe) && self.vault.exists.is_some())
                    .then_some(Msg::Private(Private::Unlock)),
                iced::color!(0x333943),
                pal().base,
                8.,
            ))
            .push(label(status, 12., pal().yellow, true))
            .push(label(
                "Hỗ trợ nhập chỉ đọc amc-safe.vault sau khi mở két.",
                11.5,
                pal().fg,
                false,
            ));
        let frame = iced::widget::stack![
            canvas(Door).width(448).height(665),
            container(entry).padding([62, 0]).center_x(Fill)
        ];
        column![
            surface(tab_bar, pal().strong, pal().line, 0.)
                .padding([9, 16])
                .width(Fill),
            surface(
                scrolling(container(frame).padding(15).center_x(Fill)).height(Fill),
                iced::color!(0x181c23),
                NONE,
                0.,
            )
            .width(Fill)
            .height(Fill)
        ]
        .height(Fill)
        .into()
    }

    fn safe_share_tab(
        &self,
        expiry_opts: [(&str, u32); 4],
        view_opts: [(&str, Option<u32>); 4],
    ) -> El<'_> {
        use crate::milestone2::M2;
        let target_desc = if let Some(id) = &self.sec.share_target_item_id {
            self.vault
                .session
                .as_ref()
                .and_then(|v| v.items.iter().find(|i| &i.id == id))
                .map(|i| format!("Mục đơn: {} ({})", i.name, i.kind))
                .unwrap_or_else(|| format!("Mục: {id}"))
        } else if !self.sec.share_bundle_project.is_empty() {
            format!("Bộ keys dự án: {}", self.sec.share_bundle_project)
        } else {
            "Chưa chọn mục (mở Két cá nhân và bấm Chia sẻ E2E, hoặc gửi toàn bộ keys).".into()
        };

        let mut exp_row = Row::new().spacing(6);
        for (i, (lbl, _)) in expiry_opts.iter().enumerate() {
            exp_row = exp_row.push(
                choice(
                    *lbl,
                    self.sec.share_expiry_idx == i,
                    Msg::M2(M2::ShareExpiry(i)),
                )
                .padding([5, 9]),
            );
        }
        let mut view_row = Row::new().spacing(6);
        for (i, (lbl, _)) in view_opts.iter().enumerate() {
            view_row = view_row.push(
                choice(
                    *lbl,
                    self.sec.share_views_idx == i,
                    Msg::M2(M2::ShareMaxViews(i)),
                )
                .padding([5, 9]),
            );
        }

        let mut create_card = column![
            heading(
                ic::OPEN_IN_NEW,
                "TẠO LINK CHIA SẺ ĐẦU-CUỐI (AES-256-GCM + #KHOÁ)"
            ),
            label(target_desc, 12.5, pal().info, true),
            row![label("Hạn dùng:", 12., pal().muted, false), exp_row.wrap()]
                .spacing(8)
                .align_y(Alignment::Center),
            row![
                label("Số lượt xem:", 12., pal().muted, false),
                view_row.wrap()
            ]
            .spacing(8)
            .align_y(Alignment::Center),
            row![
                choice(
                    if self.sec.share_use_password {
                        "☑ Khoá bằng mật khẩu (PBKDF2 600k)"
                    } else {
                        "☐ Không dùng mật khẩu"
                    },
                    self.sec.share_use_password,
                    Msg::M2(M2::ShareTogglePassword)
                )
                .padding([6, 10]),
                choice(
                    if self.sec.share_include_notes {
                        "☑ Gửi kèm ghi chú"
                    } else {
                        "☐ Ẩn ghi chú riêng"
                    },
                    self.sec.share_include_notes,
                    Msg::M2(M2::ShareToggleNotes)
                )
                .padding([6, 10])
            ]
            .spacing(8),
            row![
                self.private_input(Field::SharePassword, "Mật khẩu ASCII >= 8 ký tự…"),
                choice("Sinh mật khẩu", false, Msg::M2(M2::ShareGenPassword)).padding([8, 11])
            ]
            .spacing(8),
            self.private_input(Field::ShareMessage, "Lời nhắn cho người nhận (tùy chọn)…"),
            row![
                action("Tạo link chia sẻ E2E", Msg::M2(M2::ShareCreate)),
                choice("Tải danh sách link", false, Msg::M2(M2::ShareRefreshList)),
                spacer(),
                label(self.sec.share_notice.as_str(), 11.5, pal().info, false)
            ]
            .spacing(8)
            .align_y(Alignment::Center)
        ]
        .spacing(9);

        if let Some(created) = &self.sec.last_created_share {
            create_card = create_card.push(
                surface(
                    column![
                        label(
                            "Link vừa tạo (chỉ hiển thị 1 lần — đóng két sẽ xoá khỏi RAM):",
                            12.,
                            pal().green,
                            true
                        ),
                        label(created.full_link.as_str(), 11.5, pal().fg, false)
                            .font(Font::MONOSPACE),
                        row![
                            action(
                                "Sao chép link (#khoá)",
                                Msg::M2(M2::CopySecretText(created.full_link.clone()))
                            ),
                            if !created.password.is_empty() {
                                choice(
                                    format!("Sao chép mật khẩu ({})", created.password),
                                    false,
                                    Msg::M2(M2::CopySecretText(created.password.clone())),
                                )
                            } else {
                                choice("Không có mật khẩu", false, Msg::Idle)
                            }
                        ]
                        .spacing(8)
                    ]
                    .spacing(6),
                    iced::color!(0x14261f),
                    pal().green.scale_alpha(0.55),
                    8.,
                )
                .padding(11)
                .width(Fill),
            );
        }

        // Built-in E2E link verifier / opener
        let mut verify_card = column![
            heading(ic::FACT_CHECK, "MỞ / KIỂM THỬ LINK CHIA SẺ E2E"),
            row![
                self.private_input(Field::OpenShareUrl, "https://amc-api.../s/<id>#<secret>"),
                self.private_input(Field::OpenSharePass, "Mật khẩu (nếu có)"),
                action("Giải mã", Msg::M2(M2::ShareVerifyOpen))
            ]
            .spacing(8)
        ]
        .spacing(8);
        if !self.sec.opened_share_preview.is_empty() {
            verify_card = verify_card.push(
                surface(
                    label(
                        cut(&self.sec.opened_share_preview, 4000),
                        11.5,
                        pal().green,
                        false,
                    )
                    .font(Font::MONOSPACE),
                    pal().strong,
                    pal().line,
                    7.,
                )
                .padding(10)
                .width(Fill),
            );
        }

        // Owned shares list
        let mut list = column![heading(ic::HISTORY, "LINK ĐÃ TẠO TRONG TÀI KHOẢN")].spacing(7);
        if self.sec.shares.is_empty() {
            list = list.push(label(
                "Chưa có link nào hoặc chưa bấm Tải danh sách link.",
                12.,
                pal().muted,
                false,
            ));
        } else {
            for s in &self.sec.shares {
                let st_color = match s.status.as_str() {
                    "active" => pal().green,
                    "locked" => pal().danger,
                    _ => pal().muted,
                };
                list = list.push(
                    surface(
                        row![
                            column![
                                label(
                                    format!(
                                        "{} · {} · Lượt: {}/{}",
                                        s.id,
                                        if s.item_id.is_empty() {
                                            "Mục két"
                                        } else {
                                            &s.item_id
                                        },
                                        s.views,
                                        s.max_views
                                            .map(|v| v.to_string())
                                            .unwrap_or_else(|| "∞".into())
                                    ),
                                    12.5,
                                    pal().fg,
                                    true
                                ),
                                label(
                                    format!(
                                        "Trạng thái: {} · Sai MK: {} · Hết hạn: {}",
                                        s.status, s.failed_attempts, s.expires_at
                                    ),
                                    11.,
                                    st_color,
                                    false
                                )
                            ]
                            .spacing(3)
                            .width(Fill),
                            action("Thu hồi", Msg::M2(M2::ShareRevoke(s.id.clone())))
                                .style(button::danger)
                                .padding([6, 10])
                        ]
                        .align_y(Alignment::Center),
                        pal().panel,
                        pal().line,
                        8.,
                    )
                    .padding(10)
                    .width(Fill),
                );
            }
        }

        let content = column![
            surface(create_card, pal().panel, pal().line, 9.)
                .padding(14)
                .width(Fill),
            surface(verify_card, pal().panel, pal().line, 9.)
                .padding(14)
                .width(Fill),
            list
        ]
        .spacing(12)
        .max_width(980);
        scrolling(container(content).padding(18).center_x(Fill))
            .height(Fill)
            .into()
    }

    fn qa_vault_tab(&self) -> El<'_> {
        use crate::milestone2::M2;
        let team_header = if let Some(tid) = &self.auth.team_id {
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
            "Chưa đăng nhập AMC Cloud hoặc chưa tham gia Team.".into()
        };

        let mut col = column![
            row![
                heading(
                    ic::SECURITY,
                    "TEAM QA VAULT (E2E qav1: Argon2id + AES-256-GCM)"
                ),
                spacer(),
                choice("Tải lại", false, Msg::M2(M2::QaLoad)).padding([6, 10]),
                if self.sec.qa_key.is_some() {
                    choice("Khoá QA Vault", false, Msg::M2(M2::QaLock)).padding([6, 10])
                } else {
                    choice("Đang khoá", false, Msg::Idle).padding([6, 10])
                }
            ]
            .spacing(8)
            .align_y(Alignment::Center),
            label(team_header, 12., pal().info, false),
            label(self.sec.qa_notice.as_str(), 12., pal().yellow, false),
        ]
        .spacing(10);

        if self.sec.qa_key.is_none() {
            let has_meta = self.sec.qa_snapshot.meta.is_some();
            col = col.push(
                surface(
                    column![
                        label(
                            if has_meta {
                                "Nhập mật khẩu Team QA Vault để giải mã (khoá sẽ được cache vào OS Credential Store)."
                            } else {
                                "Team chưa có QA Vault. Admin nhập mật khẩu >= 12 ký tự để khởi tạo mới."
                            },
                            12.5,
                            pal().fg,
                            true
                        ),
                        row![
                            self.private_input(Field::QaPassphrase, "Mật khẩu Team QA Vault (>= 12 ký tự)…"),
                            if has_meta {
                                action("Mở khoá QA Vault", Msg::M2(M2::QaUnlock))
                            } else {
                                action("Khởi tạo QA Vault", Msg::M2(M2::QaCreateVault))
                            }
                        ]
                        .spacing(8)
                    ]
                    .spacing(10),
                    pal().panel,
                    pal().line,
                    9.,
                )
                .padding(14)
                .width(Fill),
            );
        } else {
            // Admin add/edit account form
            let is_admin = self.auth.team_role.eq_ignore_ascii_case("admin") || self.demo;
            if is_admin {
                col = col.push(
                    surface(
                        column![
                            label(
                                if self.sec.qa_editing_id.is_some() {
                                    "Cập nhật tài khoản QA (Admin)"
                                } else {
                                    "Thêm tài khoản demo QA mới (Admin)"
                                },
                                13.,
                                pal().fg,
                                true
                            ),
                            row![
                                self.private_input(Field::QaApp, "App (vd: VNeCheck)"),
                                self.private_input(Field::QaEnv, "Môi trường (Staging/Prod)"),
                                self.private_input(Field::QaRole, "Vai trò (User/Admin)")
                            ]
                            .spacing(8),
                            row![
                                self.private_input(Field::QaUser, "Username / SĐT"),
                                self.private_input(Field::QaPass, "Mật khẩu"),
                                self.private_input(Field::QaNotes, "Ghi chú / OTP")
                            ]
                            .spacing(8),
                            row![
                                choice(
                                    if self.sec.qa_access_readonly {
                                        "Quyền: readOnly"
                                    } else {
                                        "Quyền: readWrite"
                                    },
                                    self.sec.qa_access_readonly,
                                    Msg::M2(M2::QaToggleAccessMode)
                                )
                                .padding([6, 10]),
                                action("Lưu tài khoản mã hóa", Msg::M2(M2::QaSaveAccount)),
                                choice("Hủy sửa", false, Msg::M2(M2::QaEditAccount(None)))
                            ]
                            .spacing(8)
                        ]
                        .spacing(8),
                        pal().panel,
                        pal().line,
                        9.,
                    )
                    .padding(14)
                    .width(Fill),
                );
            }

            // Accounts list with status + lease + reveal
            for (id, doc) in &self.sec.qa_snapshot.accounts {
                let revealed = self.sec.qa_revealed.get(id);
                let st = self.sec.qa_snapshot.statuses.get(id);
                let lease = self.sec.qa_snapshot.leases.get(id);
                let my_lease = lease.is_some_and(|l| l.run_id == self.sec.qa_my_run_id);

                let mut card = column![
                    row![
                        label(
                            format!("{} · {} · {}", doc.app, doc.environment, doc.role),
                            13.5,
                            pal().fg,
                            true
                        ),
                        surface(
                            label(&doc.access, 10., pal().info, true),
                            pal().strong,
                            pal().line,
                            5.
                        )
                        .padding([2, 6]),
                        if let Some(s) = st {
                            let c = match s.status.as_str() {
                                "ok" => pal().green,
                                "loginFailed" => pal().danger,
                                _ => pal().yellow,
                            };
                            label(format!("Trạng thái: {}", s.status), 11., c, true)
                        } else {
                            label("Chưa kiểm thử", 11., pal().muted, false)
                        },
                        spacer(),
                        if let Some(l) = lease {
                            label(
                                format!("🔒 Lease: {} ({})", l.holder_name, l.machine),
                                11.,
                                pal().yellow,
                                true,
                            )
                        } else {
                            label("Trống (có thể mượn)", 11., pal().green, false)
                        }
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center)
                ]
                .spacing(6);

                if let Some(sec) = revealed {
                    card = card.push(
                        surface(
                            row![
                                label(
                                    format!(
                                        "User: {}  |  Pass: {}  |  Ghi chú: {}",
                                        sec.username, sec.password, sec.notes
                                    ),
                                    12.,
                                    pal().green,
                                    false
                                )
                                .font(Font::MONOSPACE)
                                .width(Fill),
                                choice(
                                    "Copy Pass",
                                    false,
                                    Msg::M2(M2::CopySecretText(sec.password.clone()))
                                )
                                .padding([4, 8])
                            ]
                            .align_y(Alignment::Center),
                            pal().strong,
                            pal().green.scale_alpha(0.4),
                            6.,
                        )
                        .padding(8),
                    );
                }

                let mut btns = row![
                    choice(
                        if revealed.is_some() {
                            "Ẩn"
                        } else {
                            "Giải mã"
                        },
                        revealed.is_some(),
                        Msg::M2(M2::QaRevealAccount(id.clone()))
                    )
                    .padding([5, 9]),
                    if my_lease {
                        choice("Trả Lease", true, Msg::M2(M2::QaReleaseLease(id.clone())))
                            .padding([5, 9])
                    } else {
                        choice(
                            "Mượn Lease 30p",
                            false,
                            Msg::M2(M2::QaTakeLease(id.clone())),
                        )
                        .padding([5, 9])
                    },
                    choice("OK", false, Msg::M2(M2::QaSetStatus(id.clone(), "ok"))).padding([5, 8]),
                    choice(
                        "Lỗi login",
                        false,
                        Msg::M2(M2::QaSetStatus(id.clone(), "loginFailed"))
                    )
                    .padding([5, 8]),
                    choice(
                        "Vô hiệu",
                        false,
                        Msg::M2(M2::QaSetStatus(id.clone(), "disabled"))
                    )
                    .padding([5, 8])
                ]
                .spacing(6);
                if is_admin {
                    btns = btns
                        .push(
                            choice("Sửa", false, Msg::M2(M2::QaEditAccount(Some(id.clone()))))
                                .padding([5, 8]),
                        )
                        .push(
                            action("Xóa", Msg::M2(M2::QaDeleteAccount(id.clone())))
                                .style(button::danger)
                                .padding([5, 8]),
                        );
                }
                card = card.push(btns.wrap());
                col = col.push(
                    surface(card, pal().panel, pal().line, 9.)
                        .padding(12)
                        .width(Fill),
                );
            }
        }

        scrolling(container(col.max_width(980)).padding(18).center_x(Fill))
            .height(Fill)
            .into()
    }
}
struct Dial;
impl canvas::Program<Msg> for Dial {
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
        let center = Point::new(86., 86.);
        let steel = iced::color!(0x9aa2ad);
        for (r, c) in [
            (73., pal().base),
            (69., steel),
            (66., pal().panel),
            (50., pal().base),
            (38., pal().strong),
            (28., steel),
            (22., pal().faint),
        ] {
            let fill = canvas::gradient::Linear::new(
                Point::new(center.x - r, center.y - r),
                Point::new(center.x + r, center.y + r),
            )
            .add_stop(0., steel)
            .add_stop(0.31, c)
            .add_stop(
                0.69,
                if r == 22. {
                    steel
                } else {
                    iced::color!(0x08090c)
                },
            )
            .add_stop(1., c);
            f.fill(&canvas::Path::circle(center, r), fill)
        }
        for i in 0..60 {
            let a = i as f32 * std::f32::consts::TAU / 60.;
            let pt = |r| Point::new(center.x + a.sin() * r, center.y - a.cos() * r);
            f.stroke(
                &canvas::Path::line(pt(64.), pt(if i % 5 == 0 { 54. } else { 59. })),
                canvas::Stroke::default()
                    .with_width(1.3)
                    .with_color(if i == 0 { pal().danger } else { pal().fg }),
            )
        }
        for i in 0..10 {
            let a = i as f32 * std::f32::consts::TAU / 10.;
            f.fill_text(canvas::Text {
                content: (10 * i).to_string(),
                position: Point::new(center.x + 46. * a.sin() - 4., center.y - 46. * a.cos() - 5.),
                color: pal().fg,
                font: face(true),
                size: 8.5.into(),
                ..Default::default()
            });
        }
        f.fill(
            &canvas::Path::new(|p| {
                p.move_to(Point::new(81., 12.));
                p.line_to(Point::new(91., 12.));
                p.line_to(Point::new(86., 24.));
                p.close()
            }),
            pal().danger,
        );
        let hub = Point::new(224., 86.);
        for end in [
            Point::new(224., 49.),
            Point::new(193., 104.),
            Point::new(255., 104.),
        ] {
            f.stroke(
                &canvas::Path::line(hub, end),
                canvas::Stroke::default().with_width(6.).with_color(steel),
            );
            f.fill(&canvas::Path::circle(end, 8.), pal().base);
            f.fill(
                &canvas::Path::circle(Point::new(end.x - 2., end.y - 2.), 3.),
                pal().faint,
            )
        }
        f.fill(&canvas::Path::circle(hub, 14.), pal().base);
        f.fill(&canvas::Path::circle(hub, 9.), pal().faint);
        vec![f.into_geometry()]
    }
}
// The door is drawn from primitives. Fields remain real, keyboard-accessible widgets.
struct Door;
impl canvas::Program<Msg> for Door {
    type State = ();
    fn draw(
        &self,
        _: &(),
        renderer: &Renderer,
        _: &Theme,
        bounds: Rectangle,
        _: mouse::Cursor,
    ) -> Vec<canvas::Geometry> {
        let mut frame = canvas::Frame::new(renderer, bounds.size());
        let w = bounds.width;
        let h = bounds.height;
        let metal = |x, y, width, height, radius, dark, light| {
            let rect = canvas::Path::rounded_rectangle(
                Point::new(x, y),
                Size::new(width, height),
                iced::border::Radius::from(radius),
            );
            let shader = canvas::gradient::Linear::new(
                Point::new(x, y),
                Point::new(x + width * 0.35, y + height),
            )
            .add_stop(0., light)
            .add_stop(0.47, dark)
            .add_stop(1., light);
            (rect, shader)
        };
        let dark = iced::color!(0x14171c);
        let steel = iced::color!(0x79818b);
        for (x, y, width, height, radius, base, shine) in [
            (15., h - 23., 38., 22., 5., pal().base, pal().line),
            (w - 53., h - 23., 38., 22., 5., pal().base, pal().line),
            (2., 3., w - 4., h - 18., 24., dark, iced::color!(0x363d44)),
            (
                18.,
                18.,
                w - 36.,
                h - 49.,
                15.,
                iced::color!(0x484f59),
                steel,
            ),
            (
                39.,
                41.,
                w - 78.,
                h - 98.,
                8.,
                iced::color!(0x494f59),
                iced::color!(0x737b84),
            ),
            (6., 103., 10., 73., 2., pal().border, steel),
            (6., h - 190., 10., 73., 2., pal().border, steel),
        ] {
            let (rect, shader) = metal(x, y, width, height, radius, base, shine);
            frame.fill(&rect, shader);
            frame.stroke(
                &rect,
                canvas::Stroke::default().with_width(1.5).with_color(dark),
            );
        }
        for y in (44..(h as i32 - 59)).step_by(4) {
            frame.fill_rectangle(
                Point::new(42., y as f32),
                Size::new(w - 84., 1.),
                Color::BLACK.scale_alpha(0.055),
            )
        }
        for j in 0..=16 {
            let y = 30. + (h - 74.) * j as f32 / 16.;
            for k in 0..=11 {
                if j != 0 && j != 16 && k != 0 && k != 11 {
                    continue;
                }
                let x = 29. + (w - 58.) * k as f32 / 11.;
                frame.fill(
                    &canvas::Path::circle(Point::new(x, y), 4.2),
                    canvas::gradient::Linear::new(
                        Point::new(x - 2., y - 3.),
                        Point::new(x + 2., y + 3.),
                    )
                    .add_stop(0., pal().fg)
                    .add_stop(0.48, pal().faint)
                    .add_stop(1., pal().base),
                );
            }
        }
        vec![frame.into_geometry()]
    }
}
