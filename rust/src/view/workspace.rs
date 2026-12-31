use super::*;
use crate::milestone1::{M1, format_short_due, ticket_due_state};
use amc_core::plan::DueState;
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
            label("Plan Studio", 15., pal().fg, true),
            btn(
                row![
                    icon(ic::FOLDER, 15., pal().blue),
                    label(cut(&name, 21), 13., pal().fg, true),
                    icon(ic::KEYBOARD_ARROW_DOWN, 15., pal().muted)
                ]
                .spacing(8),
                Some(Msg::Go(Projects)),
                pal().panel,
                pal().border,
                8.
            )
            .padding([8, 12]),
            spacer(),
            text_input("Tìm ticket, #nhãn, MPS-…", self.value(Field::Filter))
                .on_input(|v| Msg::Type(Field::Filter, v))
                .style(entry_style)
                .padding(9)
                .size(12.5)
                .width(220),
            btn(
                label("Nhập Flutter DB", 11.5, pal().info, true),
                (!self.demo).then_some(Msg::M1(M1::ImportFlutterPlanDb)),
                pal().strong,
                pal().line,
                7.,
            )
            .padding([7, 10]),
            btn(
                label("Backup JSON", 11.5, pal().fg, false),
                (!self.demo).then_some(Msg::M1(M1::ExportPlanBackup)),
                pal().strong,
                pal().line,
                7.,
            )
            .padding([7, 10]),
            mini(ic::REFRESH, pal().muted, 30., Some(Msg::Reload)),
            btn(
                label("＋  Tạo task", 12.5, pal().base, true),
                (!self.demo).then_some(Msg::NewTicket(0)),
                pal().blue,
                pal().line,
                7.
            )
            .padding([8, 14]),
            mini(ic::CLOSE, pal().muted, 30., Some(Msg::CloseTool))
        ]
        .align_y(Alignment::Center)
        .spacing(8);

        let mut layout = column![
            surface(heading, pal().panel, pal().line, 0.)
                .padding([8, 16])
                .width(Fill)
        ];

        let now = time::OffsetDateTime::now_utc();
        let mut board = Row::new().spacing(10).height(Fill);
        let needle = self.value(Field::Filter).to_lowercase();
        let source_tickets = if self.plan_ui.show_archived {
            &self.board.archived_tickets
        } else {
            &self.board.tickets
        };

        for (i, &(status, title)) in store::STATES.iter().enumerate() {
            let mut tickets = source_tickets
                .iter()
                .filter(|t| {
                    let due_state = ticket_due_state(t, now);
                    let due_ok = match self.plan_ui.due_filter {
                        1 => due_state == DueState::Overdue,
                        2 => due_state == DueState::Today,
                        3 => matches!(
                            due_state,
                            DueState::Overdue
                                | DueState::Today
                                | DueState::Soon
                                | DueState::ThisWeek
                        ),
                        4 => due_state == DueState::None,
                        _ => true,
                    };
                    t.status == status
                        && due_ok
                        && (self.filters[0] == 0 || t.kind_index() + 1 == self.filters[0])
                        && (self.filters[1] == 0 || t.priority_index() + 1 == self.filters[1])
                        && (t.title.to_lowercase().contains(&needle)
                            || t.body.to_lowercase().contains(&needle)
                            || t.labels.iter().any(|l| l.contains(&needle))
                            || t.code().to_lowercase().contains(&needle)
                            || format!("#{}", t.number).contains(&needle))
                })
                .collect::<Vec<_>>();
            match self.filters[2] {
                1 => tickets.sort_by_key(|t| t.priority_index()),
                2 => tickets.sort_by_key(|t| t.due_at_utc.as_deref().unwrap_or("9999")),
                _ => tickets.sort_by_key(|t| (t.order, t.number)),
            }

            let c = [
                pal().muted,
                pal().info,
                iced::color!(0x9d7af2),
                iced::color!(0xfa8665),
                pal().yellow,
                pal().green,
            ][i];
            if self.collapsed[i] {
                board = board.push(
                    btn(
                        column![
                            icon(ic::CHEVRON_RIGHT, 17., c),
                            label(tickets.len().to_string(), 12., pal().fg, true)
                        ],
                        Some(Msg::Collapse(i)),
                        pal().panel,
                        pal().line,
                        8.,
                    )
                    .padding(9),
                );
                continue;
            }
            let col_heading = row![
                label("●", 10., c, true),
                label(title, 12., pal().fg, true),
                label(tickets.len().to_string(), 12., pal().muted, false),
                spacer(),
                btn(
                    label("＋", 16., pal().muted, true),
                    (!self.demo).then_some(Msg::NewTicket(i)),
                    NONE,
                    NONE,
                    5.
                )
                .padding(4),
                mini(
                    ic::KEYBOARD_DOUBLE_ARROW_LEFT,
                    pal().muted,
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
                            icon(ic::ARCHIVE, 21., pal().muted),
                            label("Chưa có ticket ở cột này", 12., pal().muted, false)
                        ]
                        .spacing(9)
                        .align_x(Alignment::Center),
                    )
                    .center_x(Fill)
                    .center_y(130),
                )
            }
            let total_in_lane = tickets.len();
            for (pos, ticket) in tickets.iter().enumerate() {
                let due_state = ticket_due_state(ticket, now);
                let mut meta_row = row![label(
                    format!("{} · {} · {}", ticket.code(), ticket.priority, ticket.kind),
                    10.5,
                    pal().info,
                    true
                )]
                .spacing(6)
                .align_y(Alignment::Center);
                if let Some(due) = &ticket.due_at_utc {
                    let due_color = match due_state {
                        DueState::Overdue => pal().danger,
                        DueState::Today | DueState::Soon => pal().yellow,
                        DueState::DoneOnTime => pal().green,
                        _ => pal().muted,
                    };
                    meta_row = meta_row.push(label(
                        format!("⏰ {}", format_short_due(due, ticket.due_all_day)),
                        10.5,
                        due_color,
                        true,
                    ));
                }
                if !ticket.checklist.is_empty() {
                    meta_row = meta_row.push(label(
                        format!(
                            "☑ {}/{}",
                            ticket.checklist_done_count(),
                            ticket.checklist.len()
                        ),
                        10.5,
                        pal().green,
                        false,
                    ));
                }

                let mut card_col =
                    column![meta_row, label(&ticket.title, 13., pal().fg, true),].spacing(5);
                if !ticket.body.trim().is_empty() {
                    card_col =
                        card_col.push(label(cut(&ticket.body, 85), 11.5, pal().muted, false));
                }
                if !ticket.checklist.is_empty() {
                    for (cidx, citem) in ticket.checklist.iter().enumerate().take(3) {
                        card_col = card_col.push(
                            btn(
                                label(
                                    format!(
                                        "{} {}",
                                        if citem.done { "☑" } else { "☐" },
                                        cut(&citem.text, 34)
                                    ),
                                    11.,
                                    if citem.done { pal().green } else { pal().muted },
                                    false,
                                ),
                                (!self.demo && !ticket.archived).then(|| {
                                    Msg::M1(M1::ToggleCheckItem {
                                        id: ticket.id.clone(),
                                        revision: ticket.revision,
                                        index: cidx,
                                    })
                                }),
                                NONE,
                                NONE,
                                4.,
                            )
                            .padding([1, 2]),
                        );
                    }
                }
                if !ticket.labels.is_empty() {
                    let tags_str = ticket
                        .labels
                        .iter()
                        .take(4)
                        .map(|l| format!("#{l}"))
                        .collect::<Vec<_>>()
                        .join(" ");
                    card_col = card_col.push(label(tags_str, 10.5, pal().blue, false));
                }
                if ticket.status == "blocked" && !ticket.blocked_reason.is_empty() {
                    card_col = card_col.push(label(
                        format!("Chặn: {}", cut(&ticket.blocked_reason, 55)),
                        10.5,
                        pal().yellow,
                        false,
                    ));
                }

                // Quick move / reorder controls (no drag needed for fast keyboard/mouse workflow)
                let mut move_bar = Row::new().spacing(4).align_y(Alignment::Center);
                if !self.demo && !ticket.archived {
                    if i > 0 {
                        move_bar = move_bar.push(
                            btn(
                                label("←", 11., pal().muted, true),
                                Some(Msg::M1(M1::MoveTicket {
                                    id: ticket.id.clone(),
                                    revision: ticket.revision,
                                    target_status: store::STATES[i - 1].0.into(),
                                    before_id: None,
                                })),
                                pal().panel,
                                pal().line,
                                5.,
                            )
                            .padding([2, 6]),
                        );
                    }
                    if i + 1 < store::STATES.len() {
                        move_bar = move_bar.push(
                            btn(
                                label("→", 11., pal().blue, true),
                                Some(Msg::M1(M1::MoveTicket {
                                    id: ticket.id.clone(),
                                    revision: ticket.revision,
                                    target_status: store::STATES[i + 1].0.into(),
                                    before_id: None,
                                })),
                                pal().panel,
                                pal().line,
                                5.,
                            )
                            .padding([2, 6]),
                        );
                    }
                    if pos > 0 {
                        let prev_id = tickets[pos - 1].id.clone();
                        move_bar = move_bar.push(
                            btn(
                                label("↑", 11., pal().muted, true),
                                Some(Msg::M1(M1::MoveTicket {
                                    id: ticket.id.clone(),
                                    revision: ticket.revision,
                                    target_status: ticket.status.clone(),
                                    before_id: Some(prev_id),
                                })),
                                pal().panel,
                                pal().line,
                                5.,
                            )
                            .padding([2, 6]),
                        );
                    }
                    if pos + 1 < total_in_lane {
                        let after_next = tickets.get(pos + 2).map(|t| t.id.clone());
                        move_bar = move_bar.push(
                            btn(
                                label("↓", 11., pal().muted, true),
                                Some(Msg::M1(M1::MoveTicket {
                                    id: ticket.id.clone(),
                                    revision: ticket.revision,
                                    target_status: ticket.status.clone(),
                                    before_id: after_next,
                                })),
                                pal().panel,
                                pal().line,
                                5.,
                            )
                            .padding([2, 6]),
                        );
                    }
                }
                move_bar = move_bar.push(spacer()).push(
                    btn(
                        label("Chi tiết", 10.5, pal().fg, false),
                        Some(Msg::Edit(Some((*ticket).clone()))),
                        pal().panel,
                        pal().line,
                        5.,
                    )
                    .padding([2, 7]),
                );
                card_col = card_col.push(move_bar);

                stack = stack.push(
                    surface(card_col, pal().strong, pal().border, 7.)
                        .padding(10)
                        .width(Fill),
                );
            }
            let lane = surface(
                column![col_heading, scrolling(stack).height(Fill)].spacing(10),
                pal().panel,
                pal().line,
                11.,
            )
            .padding(12)
            .width(292)
            .height(Fill);
            board = board.push(lane)
        }

        let rem_status = if self.demo {
            "Dữ liệu mẫu · Mở dự án thật để thêm công việc.".into()
        } else if self.plan_ui.reminders_paused {
            "Nhắc hẹn đang tạm dừng.".into()
        } else {
            format!(
                "Nhắc hẹn đang hoạt động · {} nhắc hẹn · {} đến hạn.",
                self.board
                    .reminders
                    .iter()
                    .filter(|r| r.is_active())
                    .count(),
                self.plan_ui.due_banner.len()
            )
        };

        let mut content = column![
            row![
                text_input(
                    "Thêm nhanh: Tiêu đề !p0 #nhan ^mai 15:00 …",
                    self.value(Field::QuickAdd)
                )
                .on_input(|v| Msg::Type(Field::QuickAdd, v))
                .on_submit(Msg::M1(M1::QuickAddTicket))
                .style(entry_style)
                .padding(9)
                .size(12.5),
                btn(
                    label("Thêm nhanh", 12., pal().base, true),
                    (!self.demo && !self.value(Field::QuickAdd).trim().is_empty())
                        .then_some(Msg::M1(M1::QuickAddTicket)),
                    pal().blue,
                    pal().blue,
                    7.,
                )
                .padding([8, 13]),
                btn(
                    label(
                        if self.plan_ui.reminders_paused {
                            "Bật nhắc hẹn"
                        } else {
                            "Tạm dừng nhắc"
                        },
                        11.5,
                        if self.plan_ui.reminders_paused {
                            pal().yellow
                        } else {
                            pal().green
                        },
                        true
                    ),
                    Some(Msg::M1(M1::ToggleRemindersPaused)),
                    pal().panel,
                    pal().border,
                    7.,
                )
                .padding([8, 11])
            ]
            .spacing(8)
            .align_y(Alignment::Center),
            label(rem_status, 11.5, pal().muted, false)
        ]
        .spacing(8);

        if !self.plan_ui.notice.is_empty() {
            content = content.push(
                surface(
                    label(self.plan_ui.notice.as_str(), 12., pal().info, false),
                    pal().high,
                    pal().blue.scale_alpha(0.45),
                    7.,
                )
                .padding([7, 11])
                .width(Fill),
            );
        }

        // Due reminders actionable banner
        for (rem, ticket) in &self.plan_ui.due_banner {
            content = content.push(
                surface(
                    row![
                        icon(ic::NOTIFICATIONS, 16., pal().yellow),
                        label(
                            format!("Đến hạn: {} · {}", ticket.code(), ticket.title),
                            12.,
                            pal().yellow,
                            true
                        )
                        .width(Fill),
                        btn(
                            label("Đã xem", 11., pal().fg, true),
                            Some(Msg::M1(M1::ActReminder(
                                rem.id.clone(),
                                store::ReminderAction::Ack
                            ))),
                            pal().strong,
                            pal().line,
                            6.,
                        )
                        .padding([5, 8]),
                        btn(
                            label("+10p", 11., pal().muted, false),
                            Some(Msg::M1(M1::ActReminder(
                                rem.id.clone(),
                                store::ReminderAction::Snooze(10)
                            ))),
                            pal().strong,
                            pal().line,
                            6.,
                        )
                        .padding([5, 7]),
                        btn(
                            label("+30p", 11., pal().muted, false),
                            Some(Msg::M1(M1::ActReminder(
                                rem.id.clone(),
                                store::ReminderAction::Snooze(30)
                            ))),
                            pal().strong,
                            pal().line,
                            6.,
                        )
                        .padding([5, 7]),
                        btn(
                            label("Làm ngay", 11., pal().blue, true),
                            Some(Msg::M1(M1::ActReminder(
                                rem.id.clone(),
                                store::ReminderAction::Start
                            ))),
                            pal().strong,
                            pal().line,
                            6.,
                        )
                        .padding([5, 8]),
                        btn(
                            label("Hoàn tất", 11., pal().green, true),
                            Some(Msg::M1(M1::ActReminder(
                                rem.id.clone(),
                                store::ReminderAction::Done
                            ))),
                            pal().strong,
                            pal().line,
                            6.,
                        )
                        .padding([5, 8]),
                    ]
                    .spacing(6)
                    .align_y(Alignment::Center),
                    iced::color!(0x2e2618),
                    pal().yellow.scale_alpha(0.6),
                    8.,
                )
                .padding([8, 12])
                .width(Fill),
            );
        }

        let mut filters = Row::new().spacing(8);
        for (index, name) in [
            ["Loại", "Task", "Kế hoạch", "Ghi chú"][self.filters[0]],
            ["Ưu tiên", "P0", "P1", "P2", "P3"][self.filters[1]],
            ["Thứ tự thủ công", "Ưu tiên cao", "Theo hạn chót"][self.filters[2]],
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
                            if self.filters[index] == 0 {
                                pal().fg
                            } else {
                                pal().blue
                            },
                            true
                        ),
                        icon(ic::KEYBOARD_ARROW_DOWN, 14., pal().muted)
                    ]
                    .spacing(8),
                    Some(Msg::BoardFilter(index)),
                    pal().panel,
                    pal().border,
                    7.,
                )
                .padding([6, 11]),
            );
        }
        let due_label =
            ["Mọi hạn", "Quá hạn", "Hôm nay", "Tuần này", "Chưa có hạn"][self.plan_ui.due_filter];
        filters = filters
            .push(
                btn(
                    label(
                        due_label,
                        12.,
                        if self.plan_ui.due_filter == 0 {
                            pal().fg
                        } else {
                            pal().yellow
                        },
                        self.plan_ui.due_filter != 0,
                    ),
                    Some(Msg::M1(M1::SetDueFilter(self.plan_ui.due_filter + 1))),
                    pal().panel,
                    pal().border,
                    7.,
                )
                .padding([6, 11]),
            )
            .push(
                btn(
                    label(
                        if self.plan_ui.show_archived {
                            "Đang xem Lưu trữ"
                        } else {
                            "Xem Lưu trữ"
                        },
                        12.,
                        if self.plan_ui.show_archived {
                            pal().blue
                        } else {
                            pal().muted
                        },
                        self.plan_ui.show_archived,
                    ),
                    Some(Msg::M1(M1::ToggleShowArchived)),
                    pal().panel,
                    pal().border,
                    7.,
                )
                .padding([6, 11]),
            )
            .push(
                btn(
                    label("Xóa lọc", 12., pal().fg, false),
                    Some(Msg::ClearFilters),
                    pal().panel,
                    pal().border,
                    7.,
                )
                .padding([6, 11]),
            );

        content = content.push(filters.wrap());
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
        layout = layout.push(container(content).padding([12, 16]).height(Fill));
        layout.into()
    }
    pub(super) fn disks(&self) -> El<'_> {
        use crate::milestone3::M3;
        use amc_core::tools_core::format_bytes;

        let title = row![
            label("Dọn ổ cứng & thiết bị", 15., pal().fg, true),
            spacer(),
            mini(ic::COPY, pal().muted, 30., Some(Msg::Copy)),
            mini(ic::CLOSE, pal().muted, 30., Some(Msg::CloseTool))
        ]
        .align_y(Alignment::Center);
        let tabs = row![
            btn(
                row![
                    icon(
                        ic::TERMINAL,
                        16.,
                        if self.m3.cleaner_tab == 0 {
                            pal().blue
                        } else {
                            pal().muted
                        }
                    ),
                    label(
                        "Máy tính",
                        12.,
                        if self.m3.cleaner_tab == 0 {
                            pal().blue
                        } else {
                            pal().muted
                        },
                        self.m3.cleaner_tab == 0
                    )
                ]
                .spacing(6),
                Some(Msg::M3(M3::CleanerTab(0))),
                if self.m3.cleaner_tab == 0 {
                    pal().blue.scale_alpha(0.14)
                } else {
                    NONE
                },
                if self.m3.cleaner_tab == 0 {
                    pal().blue.scale_alpha(0.45)
                } else {
                    pal().line
                },
                6.
            )
            .padding([8, 14]),
            btn(
                row![
                    icon(
                        ic::ANDROID,
                        16.,
                        if self.m3.cleaner_tab == 1 {
                            pal().green
                        } else {
                            pal().muted
                        }
                    ),
                    label(
                        format!("Thiết bị di động (ADB · {})", self.m3.adb_devices.len()),
                        12.,
                        if self.m3.cleaner_tab == 1 {
                            pal().green
                        } else {
                            pal().muted
                        },
                        self.m3.cleaner_tab == 1
                    )
                ]
                .spacing(6),
                Some(Msg::M3(M3::CleanerTab(1))),
                if self.m3.cleaner_tab == 1 {
                    pal().green.scale_alpha(0.14)
                } else {
                    NONE
                },
                if self.m3.cleaner_tab == 1 {
                    pal().green.scale_alpha(0.45)
                } else {
                    pal().line
                },
                6.
            )
            .padding([8, 14]),
        ]
        .align_y(Alignment::Center)
        .spacing(10);
        let header = surface(
            column![title, tabs].spacing(10),
            pal().panel,
            pal().line,
            0.,
        )
        .padding([11, 16]);

        if self.m3.cleaner_tab == 1 {
            return column![header, self.mobile_cleaner_tab()]
                .height(Fill)
                .into();
        }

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
                pal().danger
            } else if used >= 0.8 {
                iced::color!(0xe0a73b)
            } else {
                pal().blue
            };
            progress_bar(0.0..=1.0, used)
                .girth(thickness)
                .style(move |_| iced::widget::progress_bar::Style {
                    background: pal().line.into(),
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
                    icon(
                        ic::VIEW_AGENDA,
                        14.,
                        if on { pal().blue } else { pal().muted }
                    ),
                    label(cut(&name, 20), 13., pal().fg, true)
                ]
                .spacing(6),
                meter(drive, 5.),
                row![
                    label(
                        format!("{} trống", disk_size(drive.free)),
                        12.,
                        if drive.free < drive.total / 10 {
                            pal().danger
                        } else {
                            pal().fg
                        },
                        true
                    ),
                    spacer(),
                    label(
                        format!("/ {}", disk_size(drive.total)),
                        12.,
                        pal().muted,
                        false
                    )
                ]
            ]
            .spacing(7);
            choices = choices.push(
                btn(
                    status,
                    Some(Msg::DiskPath(Some(drive.root.clone()))),
                    if on { pal().high } else { pal().panel },
                    if on { pal().blue } else { pal().line },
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
                    icon(ic::VIEW_AGENDA, 15., pal().muted),
                    label(
                        format!("Chọn ổ đĩa {os} ({} ổ)", self.drives.len()),
                        13.,
                        pal().fg,
                        true
                    ),
                    spacer(),
                    btn(
                        row![
                            icon(ic::REFRESH, 15., pal().blue),
                            label("Làm mới ổ", 12., pal().blue, false)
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
            pal().panel,
            pal().strong,
            pal().line,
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
                            label(format!("{} trống", disk_size(d.free)), 16., pal().fg, true),
                            label(
                                format!(
                                    "{} · đã dùng {} / {}",
                                    d.root.display(),
                                    disk_size(d.total.saturating_sub(d.free)),
                                    disk_size(d.total)
                                ),
                                12.,
                                pal().muted,
                                false
                            )
                        ]
                        .spacing(12)
                        .align_y(Alignment::Center)
                    ]
                    .spacing(16),
                    pal().panel,
                    pal().strong,
                    pal().line,
                    9.,
                )
                .padding(15)
                .width(Fill),
            );
        }
        let path = root
            .map(|p| p.display().to_string())
            .unwrap_or("Chọn thư mục dự án để quét thêm build / target.".into());
        let choose = row![
            column![
                surface(
                    column![
                        label("Thư mục mã nguồn bổ sung", 10., pal().muted, false),
                        label(path, 12.5, pal().fg, true).font(Font::MONOSPACE)
                    ],
                    pal().strong,
                    pal().line,
                    8.
                )
                .padding([5, 13])
                .width(Fill),
                label(
                    "Quét cache hệ thống/Dev an toàn + build dự án. Bảo vệ tuyệt đối thư mục hệ điều hành & .git.",
                    11.5,
                    pal().muted,
                    false
                )
            ]
            .spacing(6)
            .width(Fill),
            row![
                btn(
                    row![
                        icon(ic::FOLDER, 15., pal().fg),
                        label("Chọn thư mục", 12., pal().fg, true)
                    ]
                    .spacing(7),
                    (!self.demo && !self.busy(Disk)).then_some(Msg::ChooseDisk),
                    pal().strong,
                    pal().line,
                    7.
                )
                .padding([8, 12]),
                btn(
                    row![
                        icon(ic::CLEANING_SERVICES, 15., pal().base),
                        label(
                            if self.busy(Disk) {
                                "Đang quét…"
                            } else {
                                "Quét mục dọn được"
                            },
                            12.,
                            pal().base,
                            true
                        )
                    ]
                    .spacing(7),
                    (!self.demo && !self.busy(Disk)).then_some(Msg::M3(M3::DiskScanSmart)),
                    pal().blue,
                    NONE,
                    7.
                )
                .padding([8, 14]),
                btn(
                    label("Phân tích dung lượng", 12., pal().fg, false),
                    (!self.demo && !self.busy(Disk)).then_some(Msg::Disk),
                    pal().strong,
                    pal().line,
                    7.
                )
                .padding([8, 12]),
                btn(
                    label("Dọn Thùng rác", 12., pal().yellow, true),
                    (!self.demo && !self.busy(Disk))
                        .then_some(Msg::M3(M3::DiskAskConfirmRecycle(true))),
                    pal().strong,
                    pal().yellow.scale_alpha(0.45),
                    7.
                )
                .padding([8, 12]),
            ]
            .spacing(8)
            .wrap()
        ]
        .spacing(12)
        .align_y(Alignment::Center);

        list = list.push(
            shaded(choose, pal().panel, pal().strong, pal().line, 10.)
                .padding(14)
                .width(Fill),
        );

        if !self.m3.disk_notice.is_empty() {
            list = list.push(
                surface(
                    label(self.m3.disk_notice.as_str(), 12., pal().info, false),
                    pal().high,
                    pal().blue.scale_alpha(0.45),
                    8.,
                )
                .padding([8, 12])
                .width(Fill),
            );
        }

        if self.m3.disk_confirm_recycle {
            list = list.push(
                surface(
                    row![
                        icon(ic::WARNING_AMBER, 16., pal().yellow),
                        label(
                            "Xác nhận dọn sạch vĩnh viễn Thùng rác của hệ điều hành?",
                            12.,
                            pal().yellow,
                            true
                        )
                        .width(Fill),
                        action("Dọn Thùng rác ngay", Msg::M3(M3::DiskEmptyRecycle))
                            .style(button::danger)
                            .padding([6, 12]),
                        choice("Hủy", false, Msg::M3(M3::DiskAskConfirmRecycle(false)))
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

        let selected_items_count = self.m3.disk_items.iter().filter(|i| i.selected).count();
        let selected_bytes: u64 = self
            .m3
            .disk_items
            .iter()
            .filter(|i| i.selected)
            .map(|i| i.bytes)
            .sum();

        if self.m3.disk_confirm_clean && selected_items_count > 0 {
            list = list.push(
                surface(
                    row![
                        icon(ic::WARNING_AMBER, 17., pal().danger),
                        label(
                            format!(
                                "Xác nhận XÓA VĨNH VIỄN (không qua Thùng rác) {selected_items_count} mục đã chọn (~{})?",
                                format_bytes(selected_bytes)
                            ),
                            12.,
                            pal().yellow,
                            true
                        )
                        .width(Fill),
                        action("Xóa ngay", Msg::M3(M3::DiskRunClean))
                            .style(button::danger)
                            .padding([6, 12]),
                        choice("Hủy", false, Msg::M3(M3::DiskAskConfirmClean(false)))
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

        if !self.m3.disk_items.is_empty() {
            let mut items_col = column![
                row![
                    label(
                        format!("Mục có thể dọn ({})", self.m3.disk_items.len()),
                        13.,
                        pal().fg,
                        true
                    ),
                    spacer(),
                    choice(
                        "Chỉ chọn mục An toàn",
                        false,
                        Msg::M3(M3::DiskSelectSafeOnly)
                    )
                    .padding([5, 10])
                ]
                .align_y(Alignment::Center)
            ]
            .spacing(7);
            for item in &self.m3.disk_items {
                items_col = items_col.push(
                    btn(
                        row![
                            label(
                                if item.selected { "☑" } else { "☐" },
                                13.,
                                if item.selected {
                                    pal().blue
                                } else {
                                    pal().muted
                                },
                                true
                            ),
                            column![
                                row![
                                    label(&item.name, 12.5, pal().fg, true),
                                    surface(
                                        label(
                                            if item.safe_default {
                                                "AN TOÀN"
                                            } else {
                                                "CẨN TRỌNG"
                                            },
                                            9.5,
                                            if item.safe_default {
                                                pal().green
                                            } else {
                                                pal().yellow
                                            },
                                            true
                                        ),
                                        pal().strong,
                                        pal().line,
                                        4.
                                    )
                                    .padding([2, 6]),
                                    label(&item.category, 10.5, pal().muted, false)
                                ]
                                .spacing(6)
                                .align_y(Alignment::Center),
                                label(&item.path, 11., pal().muted, false).font(Font::MONOSPACE)
                            ]
                            .spacing(2)
                            .width(Fill),
                            label(format_bytes(item.bytes), 12., pal().info, true)
                                .font(Font::MONOSPACE)
                        ]
                        .spacing(10)
                        .align_y(Alignment::Center),
                        Some(Msg::M3(M3::DiskToggleItem(item.id.clone()))),
                        if item.selected {
                            pal().high
                        } else {
                            pal().panel
                        },
                        if item.selected {
                            pal().blue
                        } else {
                            pal().line
                        },
                        7.,
                    )
                    .padding([8, 12])
                    .width(Fill),
                );
            }
            list = list.push(
                shaded(items_col, pal().panel, pal().strong, pal().line, 9.)
                    .padding(14)
                    .width(Fill),
            );
        }

        if let Some(v) = self.output.get(&Disk) {
            list = list.push(
                shaded(
                    label(v.as_ref(), 12., pal().fg, false).font(Font::MONOSPACE),
                    pal().panel,
                    pal().strong,
                    pal().line,
                    9.,
                )
                .padding(16)
                .width(Fill),
            );
        }

        column![
            header,
            container(scrolling(list).height(Fill))
                .padding([14, 18])
                .height(Fill),
            surface(
                row![
                    label(
                        if selected_items_count > 0 {
                            format!(
                                "Đã chọn {selected_items_count} mục · Ước tính giải phóng {} (bảo vệ bởi Path Guard).",
                                format_bytes(selected_bytes)
                            )
                        } else {
                            "Bấm \"Quét mục dọn được\" để tìm cache hệ thống/Dev & build dự án an toàn.".into()
                        },
                        12.,
                        pal().muted,
                        false
                    ),
                    spacer(),
                    btn(
                        row![
                            icon(
                                ic::CLEANING_SERVICES,
                                16.,
                                if selected_items_count > 0 { pal().base } else { pal().faint }
                            ),
                            label(
                                format!("Dọn đã chọn ({selected_items_count})"),
                                12.,
                                if selected_items_count > 0 { pal().base } else { pal().faint },
                                true
                            )
                        ]
                        .spacing(7),
                        (!self.demo && selected_items_count > 0 && !self.busy(Disk))
                            .then_some(Msg::M3(M3::DiskAskConfirmClean(true))),
                        if selected_items_count > 0 { pal().blue } else { pal().high },
                        pal().line,
                        6.
                    )
                    .padding([8, 16])
                ]
                .align_y(Alignment::Center),
                pal().strong,
                pal().line,
                0.
            )
            .padding([12, 20])
            .width(Fill)
        ]
        .into()
    }

    fn mobile_cleaner_tab(&self) -> El<'_> {
        use crate::milestone3::M3;
        use amc_core::tools_core::format_bytes;

        let mut body = column![
            surface(
                row![
                    heading(ic::ANDROID, "DỌN THIẾT BỊ ANDROID QUA ADB"),
                    spacer(),
                    text_input(
                        "Wi-Fi ADB (vd: 192.168.1.50:5555)",
                        self.value(Field::AdbHostPort)
                    )
                    .on_input(|v| Msg::Type(Field::AdbHostPort, v))
                    .style(entry_style)
                    .size(12)
                    .padding(8)
                    .width(230),
                    choice("Kết nối Wi-Fi", false, Msg::M3(M3::AdbConnectWifi)).padding([7, 11]),
                    action("Làm mới ADB", Msg::M3(M3::AdbRefreshDevices)).padding([7, 12]),
                ]
                .spacing(8)
                .align_y(Alignment::Center),
                pal().panel,
                pal().line,
                9.,
            )
            .padding(12)
            .width(Fill)
        ]
        .spacing(12);

        if !self.m3.adb_notice.is_empty() {
            body = body.push(
                surface(
                    label(self.m3.adb_notice.as_str(), 12., pal().info, false),
                    pal().high,
                    pal().blue.scale_alpha(0.45),
                    8.,
                )
                .padding([8, 12])
                .width(Fill),
            );
        }

        // Device selector chips
        if !self.m3.adb_devices.is_empty() {
            let mut drow = Row::new().spacing(8);
            for d in &self.m3.adb_devices {
                let on = d.serial == self.m3.adb_selected_serial;
                let title = if d.model.is_empty() {
                    format!("{} ({} · {})", d.serial, d.connection, d.state)
                } else {
                    format!("{} · {} ({})", d.model, d.serial, d.state)
                };
                drow = drow.push(
                    choice(title, on, Msg::M3(M3::AdbSelectDevice(d.serial.clone())))
                        .padding([7, 12]),
                );
            }
            body = body.push(drow.wrap());
        }

        let st = &self.m3.adb_snapshot.storage;
        if st.total_bytes > 0 {
            let ratio = (st.used_bytes as f32 / st.total_bytes.max(1) as f32).clamp(0.0, 1.0);
            body = body.push(
                surface(
                    column![
                        row![
                            label(
                                format!(
                                    "Bộ nhớ thiết bị: {} trống / {} tổng",
                                    format_bytes(st.free_bytes),
                                    format_bytes(st.total_bytes)
                                ),
                                13.,
                                pal().fg,
                                true
                            ),
                            spacer(),
                            action("Dọn cache tất cả app (An toàn)", Msg::M3(M3::AdbTrimCaches))
                                .padding([6, 12]),
                            choice("Quét lại", false, Msg::M3(M3::AdbInspectDevice))
                                .padding([6, 10])
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        progress_bar(0.0..=1.0, ratio).girth(8.)
                    ]
                    .spacing(10),
                    pal().panel,
                    pal().line,
                    9.,
                )
                .padding(14)
                .width(Fill),
            );
        }

        let sub_tabs = row![
            choice(
                format!("Ứng dụng bên thứ 3 ({})", self.m3.adb_snapshot.apps.len()),
                self.m3.adb_tab == 0,
                Msg::M3(M3::AdbSubTab(0))
            )
            .padding([6, 12]),
            choice(
                format!(
                    "Tệp lớn >= 10 MB ({})",
                    self.m3.adb_snapshot.large_files.len()
                ),
                self.m3.adb_tab == 1,
                Msg::M3(M3::AdbSubTab(1))
            )
            .padding([6, 12]),
        ]
        .spacing(8);
        body = body.push(sub_tabs);

        if let Some(pkg) = &self.m3.adb_confirm_uninstall {
            body = body.push(
                surface(
                    row![
                        icon(ic::WARNING_AMBER, 16., pal().yellow),
                        label(
                            format!("Xác nhận gỡ cài đặt ứng dụng `{pkg}` khỏi thiết bị Android?"),
                            12.,
                            pal().yellow,
                            true
                        )
                        .width(Fill),
                        action("Gỡ cài đặt", Msg::M3(M3::AdbRunUninstall(pkg.clone())))
                            .style(button::danger)
                            .padding([6, 12]),
                        choice("Hủy", false, Msg::M3(M3::AdbAskUninstall(None))).padding([6, 10])
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                    iced::color!(0x381e22),
                    pal().danger,
                    8.,
                )
                .padding(10)
                .width(Fill),
            );
        }

        if self.m3.adb_tab == 0 {
            for app in self.m3.adb_snapshot.apps.iter().take(60) {
                body = body.push(
                    surface(
                        row![
                            column![
                                label(&app.package_name, 12.5, pal().fg, true)
                                    .font(Font::MONOSPACE),
                                label(
                                    format!(
                                        "Tổng: {} · Cache: {}",
                                        format_bytes(app.total_bytes),
                                        format_bytes(app.cache_bytes)
                                    ),
                                    11.,
                                    pal().muted,
                                    false
                                )
                            ]
                            .spacing(2)
                            .width(Fill),
                            action(
                                "Gỡ cài đặt",
                                Msg::M3(M3::AdbAskUninstall(Some(app.package_name.clone())))
                            )
                            .style(button::danger)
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
            let sel_n = self
                .m3
                .adb_snapshot
                .large_files
                .iter()
                .filter(|f| f.selected)
                .count();
            if self.m3.adb_confirm_delete_files && sel_n > 0 {
                body = body.push(
                    surface(
                        row![
                            icon(ic::WARNING_AMBER, 16., pal().yellow),
                            label(
                                format!("Xác nhận xóa vĩnh viễn {sel_n} tệp đã chọn trên thiết bị Android?"),
                                12.,
                                pal().yellow,
                                true
                            )
                            .width(Fill),
                            action("Xóa ngay", Msg::M3(M3::AdbRunDeleteFiles))
                                .style(button::danger)
                                .padding([6, 12]),
                            choice("Hủy", false, Msg::M3(M3::AdbAskDeleteFiles(false)))
                                .padding([6, 10])
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        iced::color!(0x381e22),
                        pal().danger,
                        8.,
                    )
                    .padding(10)
                    .width(Fill),
                );
            }
            if sel_n > 0 {
                body = body.push(
                    action(
                        format!("Xóa {sel_n} tệp đã chọn trên thiết bị"),
                        Msg::M3(M3::AdbAskDeleteFiles(true)),
                    )
                    .style(button::danger)
                    .padding([7, 13]),
                );
            }
            for f in self.m3.adb_snapshot.large_files.iter().take(80) {
                body = body.push(
                    btn(
                        row![
                            label(
                                if f.selected { "☑" } else { "☐" },
                                13.,
                                if f.selected { pal().blue } else { pal().muted },
                                true
                            ),
                            label(&f.path, 11.5, pal().fg, false)
                                .font(Font::MONOSPACE)
                                .width(Fill),
                            label(format_bytes(f.bytes), 11.5, pal().info, true)
                                .font(Font::MONOSPACE)
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        Some(Msg::M3(M3::AdbToggleFile(f.path.clone()))),
                        if f.selected { pal().high } else { pal().panel },
                        if f.selected { pal().blue } else { pal().line },
                        7.,
                    )
                    .padding([7, 11])
                    .width(Fill),
                );
            }
        }

        container(scrolling(body).height(Fill))
            .padding([14, 18])
            .height(Fill)
            .into()
    }
}

impl App {
    pub(super) fn settings_title(&self) -> &'static str {
        [
            tr("Giao diện & Hiển thị", "Appearance & Display"),
            tr("Gói Pro & Thanh toán", "Pro Plan & Billing"),
            tr("Thanh bên & Không gian", "Sidebar & Workspace"),
            tr("Bảo mật & Khởi động", "Security & Startup"),
            tr("Thống kê & Chẩn đoán", "Analytics & Diagnostics"),
        ][self.settings]
    }
    pub(super) fn settings_view(&self) -> El<'_> {
        use crate::{l10n::Lang, milestone4::M4};
        let heading = row![
            surface(
                container(icon(ic::SETTINGS, 18., pal().blue)).center(34),
                pal().blue.scale_alpha(0.14),
                pal().blue.scale_alpha(0.42),
                8.
            ),
            column![
                label(tr("Cài đặt ứng dụng", "App Settings"), 15., pal().fg, true),
                label(self.settings_title(), 12., pal().muted, false)
            ]
            .spacing(2),
            spacer(),
            btn(
                container(icon(ic::CLOSE, 17., pal().fg)).center(38),
                Some(Msg::CloseTool),
                pal().strong,
                pal().line,
                8.
            )
        ]
        .spacing(12)
        .align_y(Alignment::Center);
        let sections = [
            (
                ic::TUNE,
                tr("Giao diện & Hiển thị", "Appearance & Display"),
                tr("Ngôn ngữ, theme, mặt kính &…", "Language, themes & glass"),
            ),
            (
                ic::KEY,
                tr("Gói Pro & Thanh toán", "Pro Plan & Billing"),
                tr("Trạng thái Pro, VietQR & mã", "Pro tier, VietQR & keys"),
            ),
            (
                ic::VERTICAL_SPLIT,
                tr("Thanh bên & Không gian", "Sidebar & Workspace"),
                tr(
                    "Thanh trái, công cụ ghim & cột",
                    "Rail, pinned tools & panels",
                ),
            ),
            (
                ic::LOCK_OUTLINE,
                tr("Bảo mật & Khởi động", "Security & Startup"),
                tr("Khoá ứng dụng & tự khởi động", "App Guard & autostart"),
            ),
            (
                ic::QUERY_STATS,
                tr("Thống kê & Chẩn đoán", "Analytics & Diagnostics"),
                tr("Chia sẻ dữ liệu & dashboard", "Usage telemetry & dashboard"),
            ),
        ];
        let mut menu = Column::new().spacing(8).width(211);
        for (i, (glyph, title, hint)) in sections.iter().enumerate() {
            let active = self.settings == i;
            menu = menu.push(
                btn(
                    row![
                        icon(*glyph, 17., if active { pal().blue } else { pal().muted }),
                        column![
                            label(
                                *title,
                                12.,
                                if active { pal().fg } else { pal().muted },
                                active
                            ),
                            label(*hint, 10.4, pal().muted, false)
                        ]
                        .spacing(3)
                    ]
                    .align_y(Alignment::Center)
                    .spacing(9),
                    Some(Msg::Settings(i)),
                    if active {
                        pal().blue.scale_alpha(0.13)
                    } else {
                        NONE
                    },
                    if active {
                        pal().blue.scale_alpha(0.45)
                    } else {
                        NONE
                    },
                    9.,
                )
                .width(Fill)
                .padding([11, 12]),
            )
        }
        let mut panel = Column::new().spacing(16).width(Fill).max_width(920);
        match self.settings {
            0 => {
                let vi_on = self.m4.lang == Lang::Vi;
                panel = panel.push(
                    shaded(
                        column![
                            row![
                                label(tr("Ngôn ngữ hiển thị", "Display Language"), 13.5, pal().fg, true),
                                icon(ic::HELP_OUTLINE, 14., pal().muted)
                            ]
                            .spacing(7),
                            label(
                                tr(
                                    "Đổi giao diện Tiếng Việt / English tức thì không cần khởi động lại.",
                                    "Switch between Vietnamese and English instantly without restarting."
                                ),
                                11.5,
                                pal().muted,
                                false
                            ),
                            row![
                                btn(
                                    row![
                                        icon(ic::PUBLIC, 15., if vi_on { pal().green } else { pal().muted }),
                                        label("Tiếng Việt", 12.5, if vi_on { pal().fg } else { pal().muted }, vi_on)
                                    ]
                                    .spacing(8)
                                    .align_y(Alignment::Center),
                                    Some(Msg::M4(M4::SetLang(Lang::Vi))),
                                    if vi_on { pal().green.scale_alpha(0.18) } else { pal().panel },
                                    if vi_on { pal().green } else { pal().border },
                                    7.
                                )
                                .padding([8, 14]),
                                btn(
                                    row![
                                        icon(ic::PUBLIC, 15., if !vi_on { pal().blue } else { pal().muted }),
                                        label("English", 12.5, if !vi_on { pal().fg } else { pal().muted }, !vi_on)
                                    ]
                                    .spacing(8)
                                    .align_y(Alignment::Center),
                                    Some(Msg::M4(M4::SetLang(Lang::En))),
                                    if !vi_on { pal().blue.scale_alpha(0.18) } else { pal().panel },
                                    if !vi_on { pal().blue } else { pal().border },
                                    7.
                                )
                                .padding([8, 14])
                            ]
                            .spacing(9)
                        ]
                        .spacing(10),
                        pal().strong,
                        pal().panel,
                        pal().line,
                        9.,
                    )
                    .padding(17)
                    .width(Fill),
                );
                let mut palettes = column![
                    row![
                        label(tr("Giao diện màu sắc (Theme)", "Color Theme"), 13.5, pal().fg, true),
                        icon(ic::HELP_OUTLINE, 14., pal().muted)
                    ]
                    .spacing(7),
                    label(
                        tr(
                            "Chọn bất kỳ 1 trong 9 giao diện để áp dụng tức thì và tự lưu cài đặt.",
                            "Click any of the 9 themes to apply immediately and persist across restarts."
                        ),
                        11.5,
                        pal().muted,
                        false
                    )
                ]
                .spacing(9);
                let names = if vi_on {
                    &crate::theme::THEME_NAMES_VI
                } else {
                    &crate::theme::THEME_NAMES_EN
                };
                let mut themes = Row::new().spacing(10);
                for (id, name) in names.iter().enumerate() {
                    let active = self.m4.theme_id == id;
                    let sample = crate::theme::palette_for(id, self.glass);
                    let preview = surface(
                        row![
                            surface(space(), sample.strong, NONE, 4.)
                                .height(Fill)
                                .width(17),
                            surface(
                                column![
                                    surface(gap(6.), sample.muted, NONE, 3.).width(52),
                                    row![
                                        surface(gap(9.), sample.blue, NONE, 3.).width(29),
                                        surface(gap(9.), sample.green, NONE, 3.).width(23)
                                    ]
                                    .spacing(5)
                                ]
                                .spacing(6),
                                sample.panel,
                                sample.border,
                                5.
                            )
                            .padding([5, 7])
                            .height(Fill)
                            .width(Fill)
                        ]
                        .spacing(5),
                        sample.base,
                        sample.line,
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
                        icon(glyph, 13., if active { pal().blue } else { pal().muted }),
                        label(*name, 11., pal().fg, true),
                        spacer()
                    ]
                    .spacing(4)
                    .align_y(Alignment::Center);
                    if active {
                        bottom = bottom.push(icon(ic::TASK_ALT, 15., pal().blue))
                    } else if id >= 3 {
                        bottom = bottom.push(
                            surface(
                                label("PRO", 8., Color::WHITE, true),
                                iced::color!(0xb44382),
                                NONE,
                                6.,
                            )
                            .padding([1, 4]),
                        )
                    }
                    themes = themes.push(
                        btn(
                            column![preview, bottom].spacing(7),
                            Some(Msg::M4(M4::SetTheme(id))),
                            if active {
                                pal().blue.scale_alpha(0.16)
                            } else {
                                pal().strong
                            },
                            if active { pal().blue } else { pal().line },
                            9.,
                        )
                        .width(160)
                        .padding(9),
                    );
                }
                palettes = palettes.push(themes.wrap());
                panel = panel.push(
                    shaded(palettes, pal().strong, pal().panel, pal().line, 9.)
                        .padding(16)
                        .width(Fill),
                );
                let mut effects = column![
                    row![
                        label(
                            tr(
                                "Hiệu ứng mặt kính (Glassmorphism)",
                                "Glass Effects (Glassmorphism)"
                            ),
                            13.5,
                            pal().fg,
                            true
                        ),
                        icon(ic::HELP_OUTLINE, 14., pal().muted)
                    ]
                    .spacing(7),
                    surface(
                        row![
                            icon(ic::AUTO_AWESOME, 16., pal().blue),
                            label(
                                tr("Bật nhanh giao diện kính:", "Quick switch to Glass:"),
                                12.,
                                pal().fg,
                                true
                            ),
                            btn(
                                label(
                                    tr("Glass Sáng", "Glass Light"),
                                    12.,
                                    pal().fg,
                                    self.m4.theme_id == 5
                                ),
                                Some(Msg::M4(M4::SetTheme(5))),
                                if self.m4.theme_id == 5 {
                                    pal().blue.scale_alpha(0.2)
                                } else {
                                    pal().panel
                                },
                                if self.m4.theme_id == 5 {
                                    pal().blue
                                } else {
                                    pal().line
                                },
                                7.
                            )
                            .padding([6, 14]),
                            btn(
                                label(
                                    tr("Glass Tối", "Glass Dark"),
                                    12.,
                                    pal().fg,
                                    self.m4.theme_id == 6
                                ),
                                Some(Msg::M4(M4::SetTheme(6))),
                                if self.m4.theme_id == 6 {
                                    pal().blue.scale_alpha(0.2)
                                } else {
                                    pal().panel
                                },
                                if self.m4.theme_id == 6 {
                                    pal().blue
                                } else {
                                    pal().line
                                },
                                7.
                            )
                            .padding([6, 14])
                        ]
                        .align_y(Alignment::Center)
                        .spacing(9),
                        pal().blue.scale_alpha(0.13),
                        pal().blue.scale_alpha(0.4),
                        8.
                    )
                    .padding(11)
                    .width(Fill),
                    row![
                        label(tr("Preset nhanh:", "Presets:"), 12., pal().muted, true),
                        choice(
                            tr("Siêu trong", "Crystal"),
                            self.glass == [68, 82],
                            Msg::GlassPreset(68, 82)
                        )
                        .padding([5, 11]),
                        choice(
                            tr("Cân bằng", "Balanced"),
                            self.glass == [26, 65],
                            Msg::GlassPreset(26, 65)
                        )
                        .padding([5, 11]),
                        choice(
                            tr("Mờ mịn", "Frosted"),
                            self.glass == [14, 35],
                            Msg::GlassPreset(14, 35)
                        )
                        .padding([5, 11]),
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                ]
                .spacing(13);
                for (index, title) in [
                    tr("Độ trong suốt mặt kính", "Glass transparency"),
                    tr("Độ bóng mặt kính", "Glass glossiness"),
                ]
                .iter()
                .enumerate()
                {
                    let n = self.glass[index];
                    effects = effects
                        .push(label(format!("{title} · {n}%"), 13., pal().fg, true))
                        .push(
                            row![
                                btn(
                                    container(label("−", 16., pal().fg, false)).center(38),
                                    Some(Msg::GlassLevel(index, n.saturating_sub(1))),
                                    pal().strong,
                                    pal().line,
                                    7.
                                ),
                                iced::widget::slider(0..=100, n, move |v| Msg::GlassLevel(
                                    index, v
                                ))
                                .width(Fill),
                                btn(
                                    container(label("+", 16., pal().fg, false)).center(38),
                                    Some(Msg::GlassLevel(index, (n + 1).min(100))),
                                    pal().strong,
                                    pal().line,
                                    7.
                                )
                            ]
                            .spacing(24)
                            .align_y(Alignment::Center),
                        );
                }
                let active_theme_name = names[self.m4.theme_id % crate::theme::THEME_COUNT];
                let preview_opacity = (1.0 - self.glass[0] as f32 / 100.0).clamp(0.14, 0.94);
                let preview_gloss = (self.glass[1] as f32 / 100.0).clamp(0.05, 0.85);
                let tint = if self.glass_light {
                    Color::WHITE
                } else {
                    pal().base
                };
                let glass = shaded(
                    label(
                        format!(
                            "{} · {active_theme_name}",
                            tr("Bản xem trước trực tiếp", "Live preview")
                        ),
                        12.,
                        if self.glass_light && preview_opacity > 0.45 {
                            iced::color!(0x0f172a)
                        } else {
                            pal().fg
                        },
                        true,
                    ),
                    tint.scale_alpha(preview_opacity),
                    pal().blue.scale_alpha(preview_gloss * 0.45),
                    pal().border,
                    12.,
                )
                .padding(20)
                .width(Fill);
                panel = panel.push(
                    shaded(
                        effects.push(glass),
                        pal().strong,
                        pal().panel,
                        pal().line,
                        9.,
                    )
                    .padding(16)
                    .width(Fill),
                );
            }
            1 => panel = panel.push(self.account()).push(self.pro_billing_panel()),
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
                use crate::{milestone2::M2, secret_store};
                panel = panel
                    .push(
                        shaded(
                            column![
                                row![
                                    icon(ic::ROCKET_LAUNCH, 16., pal().blue),
                                    label(tr("Khởi động cùng hệ điều hành", "Launch at OS Startup"), 13.5, pal().fg, true),
                                    spacer(),
                                    choice(
                                        if self.m4.autostart_enabled {
                                            tr("☑ Đang bật tự khởi động", "☑ Autostart enabled")
                                        } else {
                                            tr("☐ Đang tắt tự khởi động", "☐ Autostart disabled")
                                        },
                                        self.m4.autostart_enabled,
                                        Msg::M4(M4::ToggleAutostart)
                                    )
                                    .padding([7, 12])
                                ]
                                .spacing(8)
                                .align_y(Alignment::Center),
                                label(
                                    if self.m4.autostart_notice.is_empty() {
                                        tr(
                                            "Windows: HKCU\\...\\Run · macOS: LaunchAgents plist · Linux: XDG autostart.",
                                            "Windows: HKCU\\...\\Run · macOS: LaunchAgents plist · Linux: XDG autostart."
                                        )
                                    } else {
                                        self.m4.autostart_notice.as_str()
                                    },
                                    11.5,
                                    pal().info,
                                    false
                                ),
                                divider(),
                                row![
                                    icon(ic::SECURITY, 15., if self.m4.os_probe.service_running { pal().green } else { pal().yellow }),
                                    column![
                                        label(
                                            if self.m4.os_probe.service_detail.is_empty() {
                                                tr("Chưa kiểm tra dịch vụ bảo vệ OS.", "OS security service not probed yet.")
                                            } else {
                                                self.m4.os_probe.service_detail.as_str()
                                            },
                                            11.5,
                                            pal().fg,
                                            false
                                        ),
                                        label(
                                            self.m4.os_probe.remote_unlock_detail.as_str(),
                                            11.,
                                            pal().muted,
                                            false
                                        )
                                    ]
                                    .spacing(2)
                                    .width(Fill),
                                    choice(tr("Kiểm tra OS", "Probe OS"), false, Msg::M4(M4::RefreshOsProbe))
                                        .padding([6, 10])
                                ]
                                .spacing(8)
                                .align_y(Alignment::Center)
                            ]
                            .spacing(10),
                            pal().strong,
                            pal().panel,
                            pal().line,
                            9.,
                        )
                        .padding(16)
                        .width(Fill),
                    )
                    .push(
                        shaded(
                            column![
                                row![
                                    icon(ic::SECURITY, 16., pal().green),
                                    label("Kho bí mật Hệ điều hành (OS Credential Store)", 13.5, pal().fg, true)
                                ]
                                .spacing(8)
                                .align_y(Alignment::Center),
                                label(self.sec.os_secrets_status.as_str(), 12., pal().info, false),
                                label(
                                    "Tự động lưu an toàn phiên AMC Cloud, GitHub PAT, Gemini key, Telegram, AMC Relay và khoá Team QA Vault bằng cơ chế mã hóa của hệ điều hành (không lưu dạng thuần).",
                                    11.5,
                                    pal().muted,
                                    false
                                ),
                                row![
                                    choice(
                                        "Xoá GitHub PAT đã lưu",
                                        false,
                                        Msg::M2(M2::ClearOsCredential(secret_store::KEY_GITHUB_PAT))
                                    ),
                                    choice(
                                        "Xoá Gemini Key đã lưu",
                                        false,
                                        Msg::M2(M2::ClearOsCredential(secret_store::KEY_GEMINI_API_KEY))
                                    )
                                ]
                                .spacing(8)
                            ]
                            .spacing(10),
                            pal().strong,
                            pal().panel,
                            pal().line,
                            9.,
                        )
                        .padding(16)
                        .width(Fill),
                    )
                    .push(action(tr("Két sắt & Team QA Vault", "Vault & Team QA Vault"), Msg::Go(Safe)))
                    .push(action(tr("Khoá ứng dụng", "App Guard"), Msg::Go(Guard)));
            }
            _ => panel = panel.push(self.analytics_panel()).push(self.account()),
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
            surface(menu, pal().panel_alt, pal().line, 0.)
                .padding(14)
                .height(Fill),
            scrolling(container(panel).padding(20))
                .width(Fill)
                .height(Fill)
        ];
        container(
            surface(
                column![container(heading).padding([12, 18]), divider(), content],
                pal().panel,
                pal().line,
                11.,
            )
            .height(Fill),
        )
        .padding(14)
        .into()
    }
}

impl App {
    fn pro_billing_panel(&self) -> El<'_> {
        use crate::milestone3::M3;
        use amc_core::tools_core::{PRO_PLANS, build_vietqr_payload, format_vnd};

        let b = &self.m3.billing;
        let ent = &b.entitlement;
        let plan = PRO_PLANS[self.m3.billing_plan_idx];
        let memo = self.current_vietqr_memo();
        let qr_payload = build_vietqr_payload(
            &b.payment_config.bank_bin,
            &b.payment_config.account_number,
            Some(plan.price_vnd),
            &memo,
        );

        let mut col = column![
            row![
                icon(ic::KEY, 18., pal().yellow),
                label(
                    format!("Gói hiện tại: {}", ent.display_label()),
                    14.5,
                    if ent.is_pro() { pal().green } else { pal().fg },
                    true
                ),
                spacer(),
                choice("Kiểm tra trạng thái Pro", false, Msg::M3(M3::BillingLoad)).padding([6, 11])
            ]
            .spacing(8)
            .align_y(Alignment::Center),
        ]
        .spacing(12);

        if let Some(exp) = &ent.expires_at
            && !exp.is_empty()
        {
            col = col.push(label(
                format!("Hạn dùng đến: {exp}"),
                11.5,
                pal().info,
                false,
            ));
        }
        if !self.m3.billing_notice.is_empty() {
            col = col.push(
                surface(
                    label(self.m3.billing_notice.as_str(), 12., pal().info, false),
                    pal().high,
                    pal().blue.scale_alpha(0.45),
                    7.,
                )
                .padding([7, 11])
                .width(Fill),
            );
        }

        // Plan selector
        let mut plan_row = Row::new().spacing(8);
        for (i, p) in PRO_PLANS.iter().enumerate() {
            let on = i == self.m3.billing_plan_idx;
            plan_row = plan_row.push(
                btn(
                    column![
                        label(p.label, 12.5, if on { pal().blue } else { pal().fg }, true),
                        label(format_vnd(p.price_vnd, false), 14., pal().yellow, true),
                        label(p.duration_label, 10.5, pal().muted, false)
                    ]
                    .spacing(3),
                    Some(Msg::M3(M3::BillingSelectPlan(i))),
                    if on { pal().high } else { pal().panel },
                    if on { pal().blue } else { pal().line },
                    8.,
                )
                .padding(11)
                .width(Fill),
            );
        }
        col = col.push(plan_row);

        // VietQR Transfer Info
        let cfg = &b.payment_config;
        let qr_box = if cfg.is_configured() {
            column![
                label(
                    "Chuyển khoản VietQR (EMVCo / NAPAS QRIBFTTA)",
                    13.,
                    pal().fg,
                    true
                ),
                label(
                    format!(
                        "Ngân hàng: {} ({}) · STK: {} · Chủ TK: {}",
                        cfg.bank_short_name, cfg.bank_bin, cfg.account_number, cfg.account_name
                    ),
                    12.,
                    pal().fg,
                    false
                ),
                label(
                    format!(
                        "Số tiền: {} · Nội dung CK: {memo}",
                        format_vnd(plan.price_vnd, false)
                    ),
                    12.,
                    pal().yellow,
                    true
                )
                .font(Font::MONOSPACE),
                label(
                    format!("EMVCo Payload: {}", cut(&qr_payload, 72)),
                    10.5,
                    pal().muted,
                    false
                )
                .font(Font::MONOSPACE),
                row![
                    action("Mở ảnh VietQR", Msg::M3(M3::BillingOpenVietQrImage)).padding([6, 12]),
                    choice(
                        "Copy chuỗi EMVCo",
                        false,
                        Msg::M3(M3::BillingCopyVietQrPayload)
                    )
                    .padding([6, 11]),
                    choice(
                        "Copy nội dung CK",
                        false,
                        Msg::M2(crate::milestone2::M2::CopySecretText(memo))
                    )
                    .padding([6, 11]),
                ]
                .spacing(8)
                .wrap()
            ]
            .spacing(6)
        } else {
            column![
                label("Thông tin chuyển khoản VietQR", 13., pal().fg, true),
                label(
                    format!(
                        "Chưa cấu hình tài khoản ngân hàng trên server. Mã định danh chuyển khoản của bạn: {memo}"
                    ),
                    12.,
                    pal().muted,
                    false
                )
            ]
            .spacing(5)
        };
        col = col.push(
            surface(qr_box, pal().panel, pal().line, 8.)
                .padding(12)
                .width(Fill),
        );

        // License key redeem
        col = col.push(
            surface(
                column![
                    label(
                        "Kích hoạt bằng License Key (AMC-PRO-XXXX-XXXX-XXXX)",
                        12.5,
                        pal().fg,
                        true
                    ),
                    row![
                        text_input("AMC-PRO-XXXX-XXXX-XXXX", self.value(Field::ProLicenseKey))
                            .on_input(|v| Msg::Type(Field::ProLicenseKey, v))
                            .style(entry_style)
                            .size(12.5)
                            .padding(9),
                        action("Kích hoạt Pro", Msg::M3(M3::BillingRedeem)).padding([8, 14])
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center)
                ]
                .spacing(8),
                pal().panel,
                pal().line,
                8.,
            )
            .padding(12)
            .width(Fill),
        );

        // Owner Admin panel
        if b.is_admin {
            let mut admin_plans = Row::new().spacing(6);
            for (i, p) in PRO_PLANS.iter().enumerate() {
                admin_plans = admin_plans.push(
                    choice(
                        p.label,
                        self.m3.billing_admin_plan_idx == i,
                        Msg::M3(M3::BillingAdminPlan(i)),
                    )
                    .padding([5, 9]),
                );
            }
            let mut admin_col = column![
                heading(ic::SECURITY, "QUẢN TRỊ LICENSE KEY & VIETQR (OWNER)"),
                admin_plans.wrap(),
                row![
                    text_input("Ghi chú mã / cấp quyền…", self.value(Field::AdminKeyNote))
                        .on_input(|v| Msg::Type(Field::AdminKeyNote, v))
                        .style(entry_style)
                        .size(12)
                        .padding(8),
                    action("Phát hành mã Pro mới", Msg::M3(M3::BillingAdminCreateKey))
                        .padding([7, 12])
                ]
                .spacing(8),
                row![
                    text_input(
                        "Email người nhận cấp Pro trực tiếp…",
                        self.value(Field::AdminGrantEmail)
                    )
                    .on_input(|v| Msg::Type(Field::AdminGrantEmail, v))
                    .style(entry_style)
                    .size(12)
                    .padding(8),
                    choice("Cấp trực tiếp", false, Msg::M3(M3::BillingAdminGrant)).padding([7, 12])
                ]
                .spacing(8),
                row![
                    text_input("Bank BIN (970422)", self.value(Field::BankBin))
                        .on_input(|v| Msg::Type(Field::BankBin, v))
                        .style(entry_style)
                        .size(11.5)
                        .padding(7),
                    text_input("Tên NH (MB)", self.value(Field::BankShort))
                        .on_input(|v| Msg::Type(Field::BankShort, v))
                        .style(entry_style)
                        .size(11.5)
                        .padding(7),
                    text_input("Số TK", self.value(Field::BankAccNum))
                        .on_input(|v| Msg::Type(Field::BankAccNum, v))
                        .style(entry_style)
                        .size(11.5)
                        .padding(7),
                    text_input("Chủ TK", self.value(Field::BankAccName))
                        .on_input(|v| Msg::Type(Field::BankAccName, v))
                        .style(entry_style)
                        .size(11.5)
                        .padding(7),
                    text_input("Liên hệ hỗ trợ", self.value(Field::BankSupport))
                        .on_input(|v| Msg::Type(Field::BankSupport, v))
                        .style(entry_style)
                        .size(11.5)
                        .padding(7),
                    choice("Lưu VietQR", false, Msg::M3(M3::BillingAdminSavePayment))
                        .padding([6, 10])
                ]
                .spacing(6),
            ]
            .spacing(8);

            if !self.m3.billing_last_created_key.is_empty() {
                admin_col = admin_col.push(
                    row![
                        label(
                            format!("Mã vừa tạo: {}", self.m3.billing_last_created_key),
                            12.,
                            pal().green,
                            true
                        )
                        .font(Font::MONOSPACE)
                        .width(Fill),
                        choice(
                            "Copy mã",
                            false,
                            Msg::M2(crate::milestone2::M2::CopySecretText(
                                self.m3.billing_last_created_key.clone()
                            ))
                        )
                        .padding([4, 9])
                    ]
                    .align_y(Alignment::Center),
                );
            }

            for k in self.m3.billing_admin_keys.iter().take(12) {
                let mut r = row![
                    label(&k.code_prefix, 11.5, pal().fg, true).font(Font::MONOSPACE),
                    label(
                        format!("{} · {}", k.plan_id, k.status),
                        11.,
                        pal().muted,
                        false
                    )
                    .width(Fill),
                ]
                .spacing(8)
                .align_y(Alignment::Center);
                if k.status == "active" {
                    r = r.push(
                        action("Thu hồi", Msg::M3(M3::BillingAdminRevokeKey(k.id.clone())))
                            .style(button::danger)
                            .padding([4, 8]),
                    );
                }
                admin_col = admin_col.push(
                    surface(r, pal().strong, pal().line, 6.)
                        .padding([6, 9])
                        .width(Fill),
                );
            }
            col = col.push(
                surface(admin_col, pal().panel, pal().yellow.scale_alpha(0.45), 8.)
                    .padding(12)
                    .width(Fill),
            );
        }

        shaded(col, pal().strong, pal().panel, pal().line, 9.)
            .padding(16)
            .width(Fill)
            .into()
    }

    fn analytics_panel(&self) -> El<'_> {
        use crate::milestone3::{ANALYTICS_DAYS, ANALYTICS_PLATFORMS, M3};

        let mut filters = Row::new().spacing(6);
        for (i, d) in ANALYTICS_DAYS.iter().enumerate() {
            filters = filters.push(
                choice(
                    format!("{d} ngày"),
                    self.m3.analytics_days_idx == i,
                    Msg::M3(M3::AnalyticsDays(i)),
                )
                .padding([5, 10]),
            );
        }
        filters = filters.push(space().width(8));
        for (i, (lbl, _)) in ANALYTICS_PLATFORMS.iter().enumerate() {
            filters = filters.push(
                choice(
                    *lbl,
                    self.m3.analytics_platform_idx == i,
                    Msg::M3(M3::AnalyticsPlatform(i)),
                )
                .padding([5, 9]),
            );
        }
        if !self.m3.analytics_access.teams.is_empty() {
            filters = filters.push(space().width(8));
            if self.m3.analytics_access.global {
                filters = filters.push(
                    choice(
                        "Toàn hệ thống",
                        self.m3.analytics_team_idx == 0,
                        Msg::M3(M3::AnalyticsTeam(0)),
                    )
                    .padding([5, 9]),
                );
            }
            for (idx, t) in self.m3.analytics_access.teams.iter().enumerate() {
                filters = filters.push(
                    choice(
                        &t.name,
                        self.m3.analytics_team_idx == idx + 1,
                        Msg::M3(M3::AnalyticsTeam(idx + 1)),
                    )
                    .padding([5, 9]),
                );
            }
        }

        let mut col = column![
            row![
                heading(ic::QUERY_STATS, "THỐNG KÊ TÍNH NĂNG (AMC ANALYTICS)"),
                spacer(),
                action("Tải dữ liệu", Msg::M3(M3::AnalyticsLoad)).padding([6, 12])
            ]
            .align_y(Alignment::Center),
            filters.wrap(),
        ]
        .spacing(10);

        if !self.m3.analytics_notice.is_empty() {
            col = col.push(label(
                self.m3.analytics_notice.as_str(),
                11.5,
                pal().info,
                false,
            ));
        }

        if let Some(rep) = &self.m3.analytics_report {
            let total_opens: u64 = rep.features.iter().map(|f| f.opens).sum();
            let total_uses: u64 = rep.features.iter().map(|f| f.uses).sum();
            let total_ok: u64 = rep.features.iter().map(|f| f.completed).sum();
            let kpis = row![
                surface(
                    column![
                        label("Người dùng hoạt động", 10.5, pal().muted, false),
                        label(rep.active_users.to_string(), 17., pal().blue, true)
                            .font(Font::MONOSPACE)
                    ]
                    .spacing(3),
                    pal().panel,
                    pal().line,
                    8.
                )
                .padding(11)
                .width(Fill),
                surface(
                    column![
                        label("Lượt mở tính năng", 10.5, pal().muted, false),
                        label(total_opens.to_string(), 17., pal().fg, true).font(Font::MONOSPACE)
                    ]
                    .spacing(3),
                    pal().panel,
                    pal().line,
                    8.
                )
                .padding(11)
                .width(Fill),
                surface(
                    column![
                        label("Lượt thực thi / Hoàn tất", 10.5, pal().muted, false),
                        label(format!("{total_uses} / {total_ok}"), 17., pal().green, true)
                            .font(Font::MONOSPACE)
                    ]
                    .spacing(3),
                    pal().panel,
                    pal().line,
                    8.
                )
                .padding(11)
                .width(Fill),
            ]
            .spacing(10);
            col = col.push(kpis);

            for f in &rep.features {
                let rate = (f.completed * 100)
                    .checked_div(f.uses)
                    .map_or_else(|| "—".into(), |pct| format!("{pct}%"));
                col = col.push(
                    surface(
                        row![
                            column![
                                label(&f.name, 12.5, pal().fg, true),
                                label(&f.id, 10.5, pal().muted, false).font(Font::MONOSPACE)
                            ]
                            .spacing(2)
                            .width(Fill),
                            label(
                                format!("{} user ({} quay lại)", f.users, f.returning_users),
                                11.,
                                pal().info,
                                false
                            ),
                            label(
                                format!("Mở: {} · Dùng: {}", f.opens, f.uses),
                                11.,
                                pal().fg,
                                false
                            ),
                            label(
                                format!("Đạt: {rate} (Lỗi {})", f.failed),
                                11.,
                                if f.failed > 0 {
                                    pal().yellow
                                } else {
                                    pal().green
                                },
                                true
                            )
                        ]
                        .spacing(12)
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
            col = col.push(label(
                "Bấm \"Tải dữ liệu\" sau khi đăng nhập AMC Cloud để xem biểu đồ sử dụng tính năng theo 7 / 30 / 90 ngày.",
                12.,
                pal().muted,
                false
            ));
        }

        shaded(col, pal().strong, pal().panel, pal().line, 9.)
            .padding(16)
            .width(Fill)
            .into()
    }

    pub(super) fn finance(&self) -> El<'_> {
        use crate::milestone3::{FLOW_TX_FILTERS, FLOW_TX_TYPES, M3};
        use amc_core::tools_core::format_vnd;

        let signed = self.flow_session.is_some();
        let (name, host) = net::FLOW_ENV[self.flow_env];
        let title = row![
            heading(ic::ACCOUNT_BALANCE_WALLET, "FLOWFIN"),
            spacer(),
            btn(
                row![
                    label(name, 13., pal().fg, true),
                    icon(ic::KEYBOARD_ARROW_DOWN, 15., pal().muted)
                ]
                .spacing(9),
                (!signed).then_some(Msg::FlowEnv((self.flow_env + 1) % 3)),
                pal().strong,
                pal().yellow,
                7.
            )
            .padding([7, 12]),
            choice("Kiểm tra", false, Msg::FlowFetch("/health")).padding([6, 11]),
            mini(ic::CLOSE, pal().fg, 33., Some(Msg::CloseTool))
        ]
        .spacing(10)
        .align_y(Alignment::Center);

        let output = self.output.get(&Finance).map(AsRef::as_ref).unwrap_or("");
        let status = if self.busy(Finance) {
            "Đang tải…"
        } else if !self.m3.flow_notice.is_empty() {
            self.m3.flow_notice.as_str()
        } else {
            output
        };

        let body: El = if signed {
            let nav = row![
                choice("Tổng quan", self.m3.flow_tab == 0, Msg::M3(M3::FlowTab(0)))
                    .padding([7, 13]),
                choice(
                    format!("Giao dịch ({})", self.m3.flow_txs.items.len()),
                    self.m3.flow_tab == 1,
                    Msg::M3(M3::FlowTab(1))
                )
                .padding([7, 13]),
                choice(
                    format!("Ví & Ngân sách ({})", self.m3.flow_bootstrap.wallets.len()),
                    self.m3.flow_tab == 2,
                    Msg::M3(M3::FlowTab(2))
                )
                .padding([7, 13]),
                spacer(),
                action("Đồng bộ", Msg::M3(M3::FlowRefreshAll)).padding([7, 12]),
                choice("Đăng xuất", false, Msg::FlowFetch("/v1/auth/logout")).padding([7, 12])
            ]
            .spacing(8)
            .align_y(Alignment::Center);

            let mut pane = Column::new().spacing(12).width(Fill);
            if !status.is_empty() {
                pane = pane.push(
                    surface(
                        label(cut(status, 240), 11.5, pal().info, false),
                        pal().high,
                        pal().line,
                        7.,
                    )
                    .padding([7, 11])
                    .width(Fill),
                );
            }

            match self.m3.flow_tab {
                0 => {
                    let st = &self.m3.flow_stats;
                    pane = pane.push(
                        row![
                            surface(
                                column![
                                    label("Tổng số dư ví", 11., pal().muted, false),
                                    label(
                                        format_vnd(st.total_balance_minor, false),
                                        18.,
                                        pal().blue,
                                        true
                                    )
                                    .font(Font::MONOSPACE)
                                ]
                                .spacing(4),
                                pal().panel,
                                pal().line,
                                9.
                            )
                            .padding(14)
                            .width(Fill),
                            surface(
                                column![
                                    label("Thu nhập tháng này", 11., pal().muted, false),
                                    label(
                                        format_vnd(st.income_minor, true),
                                        18.,
                                        pal().green,
                                        true
                                    )
                                    .font(Font::MONOSPACE)
                                ]
                                .spacing(4),
                                pal().panel,
                                pal().line,
                                9.
                            )
                            .padding(14)
                            .width(Fill),
                            surface(
                                column![
                                    label("Chi tiêu tháng này", 11., pal().muted, false),
                                    label(
                                        format_vnd(-st.expense_minor.abs(), false),
                                        18.,
                                        pal().danger,
                                        true
                                    )
                                    .font(Font::MONOSPACE)
                                ]
                                .spacing(4),
                                pal().panel,
                                pal().line,
                                9.
                            )
                            .padding(14)
                            .width(Fill),
                            surface(
                                column![
                                    label("Chênh lệch ròng", 11., pal().muted, false),
                                    label(
                                        format_vnd(st.net_minor, true),
                                        18.,
                                        if st.net_minor >= 0 {
                                            pal().green
                                        } else {
                                            pal().yellow
                                        },
                                        true
                                    )
                                    .font(Font::MONOSPACE)
                                ]
                                .spacing(4),
                                pal().panel,
                                pal().line,
                                9.
                            )
                            .padding(14)
                            .width(Fill),
                        ]
                        .spacing(10),
                    );

                    if !self.m3.flow_bootstrap.insight_title.is_empty() {
                        pane = pane.push(
                            surface(
                                column![
                                    label(
                                        format!(
                                            "AI Insight · {}",
                                            self.m3.flow_bootstrap.insight_title
                                        ),
                                        13.,
                                        pal().yellow,
                                        true
                                    ),
                                    label(
                                        self.m3.flow_bootstrap.insight_summary.as_str(),
                                        12.,
                                        pal().fg,
                                        false
                                    )
                                ]
                                .spacing(5),
                                pal().panel,
                                pal().yellow.scale_alpha(0.45),
                                9.,
                            )
                            .padding(13)
                            .width(Fill),
                        );
                    }

                    let mut w_row = Row::new().spacing(10);
                    for w in &self.m3.flow_bootstrap.wallets {
                        let bal = st
                            .wallet_balances
                            .get(&w.id)
                            .copied()
                            .unwrap_or(w.initial_balance_minor);
                        w_row = w_row.push(
                            surface(
                                column![
                                    label(&w.name, 13., pal().fg, true),
                                    label(&w.wallet_type, 10.5, pal().muted, false),
                                    label(format_vnd(bal, false), 14., pal().info, true)
                                        .font(Font::MONOSPACE)
                                ]
                                .spacing(4),
                                pal().panel,
                                pal().line,
                                8.,
                            )
                            .padding(12)
                            .width(210),
                        );
                    }
                    pane = pane.push(w_row.wrap());
                }
                1 => {
                    // Add transaction quick form
                    let wallet_lbl = self
                        .m3
                        .flow_bootstrap
                        .wallets
                        .get(self.m3.flow_new_tx_wallet_idx)
                        .or_else(|| self.m3.flow_bootstrap.wallets.first())
                        .map(|w| w.name.as_str())
                        .unwrap_or("Chưa có ví");
                    let tx_type_code = FLOW_TX_TYPES[self.m3.flow_new_tx_type].1;
                    let cat_lbl = self
                        .m3
                        .flow_bootstrap
                        .categories
                        .iter()
                        .filter(|c| c.kind == tx_type_code)
                        .nth(self.m3.flow_new_tx_cat_idx)
                        .or_else(|| {
                            self.m3
                                .flow_bootstrap
                                .categories
                                .iter()
                                .find(|c| c.kind == tx_type_code)
                        })
                        .map(|c| c.name.as_str())
                        .unwrap_or("Không danh mục");

                    let mut type_bar = Row::new().spacing(6);
                    for (i, (lbl, _)) in FLOW_TX_TYPES.iter().enumerate() {
                        type_bar = type_bar.push(
                            choice(
                                *lbl,
                                self.m3.flow_new_tx_type == i,
                                Msg::M3(M3::FlowNewTxType(i)),
                            )
                            .padding([5, 10]),
                        );
                    }
                    let mut add_row = row![
                        text_input("Số tiền VND (vd: 65000)", self.value(Field::FlowAmount))
                            .on_input(|v| Msg::Type(Field::FlowAmount, v))
                            .style(entry_style)
                            .size(12.5)
                            .padding(9),
                        text_input("Ghi chú giao dịch…", self.value(Field::FlowNote))
                            .on_input(|v| Msg::Type(Field::FlowNote, v))
                            .style(entry_style)
                            .size(12.5)
                            .padding(9),
                        text_input("Ngày YYYY-MM-DD", self.value(Field::FlowDate))
                            .on_input(|v| Msg::Type(Field::FlowDate, v))
                            .style(entry_style)
                            .size(12)
                            .padding(9)
                            .width(135),
                        choice(
                            format!("Ví: {wallet_lbl}"),
                            false,
                            Msg::M3(M3::FlowNewTxWallet(self.m3.flow_new_tx_wallet_idx + 1))
                        )
                        .padding([7, 10]),
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center);
                    if tx_type_code == "transfer" {
                        let to_lbl = self
                            .m3
                            .flow_bootstrap
                            .wallets
                            .get(self.m3.flow_new_tx_to_wallet_idx)
                            .map(|w| w.name.as_str())
                            .unwrap_or("Ví đích");
                        add_row = add_row.push(
                            choice(
                                format!("→ {to_lbl}"),
                                false,
                                Msg::M3(M3::FlowNewTxToWallet(
                                    self.m3.flow_new_tx_to_wallet_idx + 1,
                                )),
                            )
                            .padding([7, 10]),
                        );
                    } else {
                        add_row = add_row.push(
                            choice(
                                format!("Mục: {cat_lbl}"),
                                false,
                                Msg::M3(M3::FlowNewTxCategory(self.m3.flow_new_tx_cat_idx + 1)),
                            )
                            .padding([7, 10]),
                        );
                    }
                    add_row = add_row
                        .push(action("Thêm giao dịch", Msg::M3(M3::FlowCreateTx)).padding([8, 14]));

                    pane = pane.push(
                        surface(
                            column![type_bar, add_row].spacing(8),
                            pal().panel,
                            pal().line,
                            8.,
                        )
                        .padding(12)
                        .width(Fill),
                    );

                    // Filters
                    let mut flt = Row::new().spacing(6);
                    for (i, (lbl, _)) in FLOW_TX_FILTERS.iter().enumerate() {
                        flt = flt.push(
                            choice(
                                *lbl,
                                self.m3.flow_tx_filter == i,
                                Msg::M3(M3::FlowTxFilter(i)),
                            )
                            .padding([5, 10]),
                        );
                    }
                    pane = pane.push(
                        row![
                            flt,
                            text_input("Tìm ghi chú giao dịch…", self.value(Field::FlowSearch))
                                .on_input(|v| Msg::Type(Field::FlowSearch, v))
                                .on_submit(Msg::M3(M3::FlowRefreshAll))
                                .style(entry_style)
                                .size(12)
                                .padding(8)
                                .width(220),
                            choice("Tìm", false, Msg::M3(M3::FlowRefreshAll)).padding([6, 10])
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                    );

                    for tx in &self.m3.flow_txs.items {
                        let wname = self
                            .m3
                            .flow_bootstrap
                            .wallets
                            .iter()
                            .find(|w| w.id == tx.wallet_id)
                            .map(|w| w.name.as_str())
                            .unwrap_or(&tx.wallet_id);
                        let cname = tx
                            .category_id
                            .as_deref()
                            .and_then(|cid| {
                                self.m3
                                    .flow_bootstrap
                                    .categories
                                    .iter()
                                    .find(|c| c.id == cid)
                            })
                            .map(|c| c.name.as_str())
                            .unwrap_or(tx.tx_type.as_str());
                        let (amt_str, col) = match tx.tx_type.as_str() {
                            "income" => (format_vnd(tx.amount_minor, true), pal().green),
                            "transfer" => (format_vnd(tx.amount_minor, false), pal().info),
                            _ => (format_vnd(-tx.amount_minor.abs(), false), pal().danger),
                        };
                        pane = pane.push(
                            surface(
                                row![
                                    column![
                                        label(
                                            if tx.note.is_empty() { cname } else { &tx.note },
                                            12.5,
                                            pal().fg,
                                            true
                                        ),
                                        label(
                                            format!("{} · {} · {cname}", tx.local_date, wname),
                                            11.,
                                            pal().muted,
                                            false
                                        )
                                    ]
                                    .spacing(2)
                                    .width(Fill),
                                    label(amt_str, 13., col, true).font(Font::MONOSPACE),
                                    action(
                                        "Xóa",
                                        Msg::M3(M3::FlowDeleteTx(tx.id.clone(), tx.version))
                                    )
                                    .style(button::danger)
                                    .padding([5, 9])
                                ]
                                .spacing(10)
                                .align_y(Alignment::Center),
                                pal().panel,
                                pal().line,
                                7.,
                            )
                            .padding([8, 12])
                            .width(Fill),
                        );
                    }
                }
                _ => {
                    // Wallets & Budgets tab
                    pane = pane.push(
                        surface(
                            row![
                                text_input(
                                    "Tên ví mới (vd: Vietcombank)",
                                    self.value(Field::FlowWalletName)
                                )
                                .on_input(|v| Msg::Type(Field::FlowWalletName, v))
                                .style(entry_style)
                                .size(12.5)
                                .padding(9),
                                text_input("Số dư ban đầu VND", self.value(Field::FlowWalletInit))
                                    .on_input(|v| Msg::Type(Field::FlowWalletInit, v))
                                    .style(entry_style)
                                    .size(12.5)
                                    .padding(9)
                                    .width(190),
                                action("Tạo ví mới", Msg::M3(M3::FlowCreateWallet))
                                    .padding([8, 14])
                            ]
                            .spacing(8)
                            .align_y(Alignment::Center),
                            pal().panel,
                            pal().line,
                            8.,
                        )
                        .padding(12)
                        .width(Fill),
                    );
                    for w in &self.m3.flow_bootstrap.wallets {
                        let bal = self
                            .m3
                            .flow_stats
                            .wallet_balances
                            .get(&w.id)
                            .copied()
                            .unwrap_or(w.initial_balance_minor);
                        pane = pane.push(
                            surface(
                                row![
                                    column![
                                        label(&w.name, 13., pal().fg, true),
                                        label(
                                            format!("{} · {}", w.wallet_type, w.currency),
                                            11.,
                                            pal().muted,
                                            false
                                        )
                                    ]
                                    .width(Fill),
                                    label(format_vnd(bal, false), 13.5, pal().info, true)
                                        .font(Font::MONOSPACE)
                                ]
                                .align_y(Alignment::Center),
                                pal().panel,
                                pal().line,
                                8.,
                            )
                            .padding([10, 14])
                            .width(Fill),
                        );
                    }
                    if !self.m3.flow_bootstrap.budgets.is_empty() {
                        pane = pane.push(label("NGÂN SÁCH", 11.5, pal().muted, true));
                        for b in &self.m3.flow_bootstrap.budgets {
                            pane = pane.push(
                                surface(
                                    row![
                                        label(
                                            format!("{} · {}", b.scope, b.period_key),
                                            12.5,
                                            pal().fg,
                                            true
                                        )
                                        .width(Fill),
                                        label(
                                            format_vnd(b.limit_minor, false),
                                            12.5,
                                            pal().yellow,
                                            true
                                        )
                                        .font(Font::MONOSPACE)
                                    ],
                                    pal().panel,
                                    pal().line,
                                    7.,
                                )
                                .padding([8, 12])
                                .width(Fill),
                            );
                        }
                    }
                }
            }

            column![nav, scrolling(pane).height(Fill)]
                .spacing(12)
                .into()
        } else {
            let mut form = column![
                label("Đăng nhập FlowFin", 15., pal().fg, true),
                label(format!("{host}/v1"), 11., pal().muted, false).font(Font::MONOSPACE)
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
                        container(label("Đăng nhập", 13., pal().base, true))
                            .center_x(Fill)
                            .center_y(31),
                        (!self.demo && !self.busy(Finance)).then_some(Msg::FlowSignIn),
                        pal().blue,
                        NONE,
                        7.,
                    )
                    .width(Fill),
                )
                .push(label(cut(status, 220), 12., pal().muted, false));
            container(form).center(Fill).into()
        };
        container(
            surface(
                column![title, body].spacing(10),
                pal().panel_alt,
                pal().line,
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
