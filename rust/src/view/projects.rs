use super::*;
use iced::widget::column;
fn wide<'a>(symbol: char, s: &str, msg: Option<Msg>, primary: bool) -> El<'a> {
    let c = if primary { BASE } else { FG };
    btn(
        container(
            row![icon(symbol, 16., c), label(s, 12., c, true)]
                .spacing(8)
                .align_y(Alignment::Center),
        )
        .center_x(Fill)
        .center_y(30),
        msg,
        if primary { BLUE } else { STRONG },
        if primary { BLUE } else { LINE },
        8.,
    )
    .width(Fill)
    .into()
}
fn tag<'a>(symbol: char, s: &str, strong: bool) -> El<'a> {
    surface(
        row![
            icon(symbol, 13., if strong { BLUE } else { MUTED }),
            label(s, 11.5, if strong { FG } else { MUTED }, strong)
        ]
        .spacing(6)
        .align_y(Alignment::Center),
        if strong {
            BLUE.scale_alpha(0.13)
        } else {
            STRONG
        },
        if strong { BLUE.scale_alpha(0.5) } else { LINE },
        6.,
    )
    .padding([5, 9])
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
            container(surface(space().width(44).height(2), BORDER, NONE, 1.))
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
                mini(ic::CHEVRON_LEFT, FG, 30., Some(Msg::ToggleLeft))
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
                        container(icon(ic::DASHBOARD, 15., BLUE)).center(28),
                        BLUE.scale_alpha(0.12),
                        BLUE.scale_alpha(0.4),
                        6.
                    ),
                    label(cut(&name, 18), 15., FG, true),
                    spacer(),
                    mini(ic::COPY, FG, 28., Some(Msg::CopyPath))
                ]
                .align_y(Alignment::Center)
                .spacing(8),
                label(self.path(), 11.5, MUTED, false).font(Font::MONOSPACE),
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
            if p.play {
                card = card.push(row![tag(ic::ANDROID, "CH Play", false)])
            }
            card = card.push(wide(
                ic::TASK_ALT,
                "Thiết lập store",
                Some(Msg::Options(1)),
                false,
            ));
            list = list.push(surface(card, PANEL, LINE, 9.).padding(12).width(Fill));
        }
        list = list.push(heading(ic::HISTORY, "GẦN ĐÂY"));
        if self.board.recents.is_empty() {
            list = list.push(
                container(
                    column![
                        icon(ic::FOLDER_OFF, 22., FAINT),
                        label("Chưa lưu dự án nào", 12., MUTED, false)
                    ]
                    .align_x(Alignment::Center)
                    .spacing(8),
                )
                .center_x(Fill)
                .center_y(350),
            )
        } else {
            for path in &self.board.recents {
                list = list.push(
                    btn(
                        label(path.display().to_string(), 11.5, MUTED, false),
                        Some(Msg::Open(path.clone())),
                        STRONG,
                        LINE,
                        6.,
                    )
                    .padding(8)
                    .width(Fill),
                )
            }
        }
        surface(scrolling(list), iced::color!(0x1e2430), LINE, 10.)
            .padding(13)
            .width(width)
            .height(Fill)
            .into()
    }
    fn flows(&self) -> El<'_> {
        let mut tabs = Row::new().spacing(3);
        for (i, (glyph, name)) in [
            (ic::PLAY_CIRCLE_OUTLINE, "Bản trên store"),
            (ic::ACCOUNT_TREE, "Luồng Fastlane"),
            (ic::CODE, "Lệnh Fastlane"),
            (ic::CONSTRUCTION, "Tác vụ & Git"),
        ]
        .into_iter()
        .enumerate()
        {
            tabs = tabs.push(token(glyph, name, self.flow == i, Some(Msg::Flow(i))))
        }
        let mut body = Column::new().spacing(10);
        if let Some(s) = &self.confirm {
            body=body.push(heading(ic::WARNING_AMBER,"Xác nhận chạy lệnh")).push(line(s.directory.display().to_string())).push(text(s.title()))
   .push(line("Lệnh có thể sửa hoặc phát hành dự án. Chỉ chạy script không yêu cầu nhập liệu."))
   .push(row![action("Chạy",Msg::Confirm).style(button::danger),choice("Hủy",false,Msg::Cancel)].spacing(10))
        } else if let Some(p) = &self.project {
            if self.flow == 0 {
                let name = p.path.file_name().unwrap_or_default().to_string_lossy();
                body = body.push(
                    row![
                        icon(ic::ARCHIVE, 16., MUTED),
                        label(
                            format!("{} - chưa thiết lập", cut(&name, 22)),
                            12.,
                            MUTED,
                            true
                        ),
                        spacer(),
                        btn(
                            row![
                                icon(ic::REFRESH, 16., FAINT),
                                label("Làm mới", 12., FAINT, true)
                            ]
                            .spacing(7),
                            (!self.demo).then(|| Msg::Open(p.path.clone())),
                            NONE,
                            LINE,
                            7.
                        )
                        .padding([7, 13])
                    ]
                    .spacing(7)
                    .align_y(Alignment::Center),
                );
                body = body.push(
                    surface(
                        column![
                            row![
                                surface(
                                    container(icon(ic::TASK_ALT, 16., BLUE)).center(28),
                                    BLUE.scale_alpha(0.14),
                                    NONE,
                                    7.
                                ),
                                label(
                                    format!("{} chưa thiết lập store nào", cut(&name, 25)),
                                    12.,
                                    FG,
                                    true
                                )
                            ]
                            .spacing(9)
                            .align_y(Alignment::Center),
                            label(
                                "Chưa cấu hình store · Bấm Thiết lập store.",
                                11.5,
                                MUTED,
                                false
                            ),
                            wide(
                                ic::TASK_ALT,
                                "Thiết lập store",
                                Some(Msg::Options(1)),
                                false
                            )
                        ]
                        .spacing(9),
                        PANEL,
                        LINE,
                        9.,
                    )
                    .padding(12)
                    .width(Fill),
                )
            } else {
                let fast = self.flow < 3;
                let mut count = 0;
                for s in p
                    .commands
                    .iter()
                    .filter(|s| (s.program == "fastlane") == fast)
                {
                    count += 1;
                    body = body.push(
                        btn(
                            column![line(s.title()), label(&s.description, 12., MUTED, false)],
                            (!self.busy(Projects)).then(|| Msg::Run(s.clone())),
                            HIGH,
                            LINE,
                            7.,
                        )
                        .width(Fill)
                        .padding(10),
                    )
                }
                if count == 0 {
                    body = body.push(line(if fast {
                        "Không tìm thấy lane trong Fastfile."
                    } else {
                        "Không tìm thấy script trong auto/."
                    }))
                }
                if !fast {
                    body = body.push(wide(
                        ic::ACCOUNT_TREE,
                        "Git Manager",
                        Some(Msg::Go(Git)),
                        false,
                    ))
                }
            }
        } else {
            body = body.push(
                container(
                    column![
                        icon(ic::FOLDER, 34., BLUE),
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
        surface(
            column![
                surface(tabs, iced::color!(0x181d27), LINE, 10.).padding([7, 5]),
                scrolling(body).height(Fill)
            ]
            .spacing(10),
            iced::color!(0x1e2430),
            LINE,
            10.,
        )
        .padding(13)
        .height(Length::FillPortion(64))
        .width(Fill)
        .into()
    }
    fn log_panel(&self) -> El<'_> {
        let log = self
            .output
            .get(&Projects)
            .map(AsRef::as_ref)
            .unwrap_or("Chưa có output");
        let log = if log.len() > 24000 {
            &log[..log.floor_char_boundary(24000)]
        } else {
            log
        };
        let title = row![
            heading(ic::NOTES, "LOG"),
            spacer(),
            mini(ic::COPY, MUTED, 24., Some(Msg::Copy)),
            mini(ic::TROUBLESHOOT, MUTED, 24., Some(Msg::Go(Ledger)))
        ]
        .align_y(Alignment::Center);
        let output = surface(
            scrolling(label(log, 12., MUTED, false).font(Font::MONOSPACE)).height(Fill),
            PANEL,
            LINE,
            9.,
        )
        .padding(11)
        .width(Fill)
        .height(Fill);
        let input = row![
            surface(
                row![
                    icon(ic::CHEVRON_RIGHT, 16., MUTED),
                    label("Gửi cho script", 12., MUTED, false)
                ]
                .spacing(13),
                STRONG,
                LINE,
                7.
            )
            .padding(11)
            .width(Fill),
            tag(ic::SEND, "Gửi", false),
            tag(ic::STOP_CIRCLE, "Dừng", false)
        ]
        .spacing(8)
        .align_y(Alignment::Center);
        surface(
            column![title, output, divider(), input].spacing(6),
            iced::color!(0x1e2430),
            LINE,
            10.,
        )
        .padding(10)
        .height(Length::FillPortion(36))
        .width(Fill)
        .into()
    }
    fn options(&self, width: f32) -> El<'_> {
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
                mini(ic::CHEVRON_RIGHT, FG, 30., Some(Msg::ToggleRight))
            ]
            .align_y(Alignment::Center),
            surface(tabs, iced::color!(0x1e2430), LINE, 9.).padding(5)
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
            options = options.push(
                surface(
                    column![
                        label("Upload CH Play", 13., FG, true),
                        surface(upload, PANEL, LINE, 18.),
                        gap(3.),
                        row![
                            label("Release note", 12., FG, true),
                            spacer(),
                            icon(ic::AUTO_AWESOME, 16., FAINT),
                            label("Tạo bằng AI", 13., FAINT, true)
                        ]
                        .spacing(5),
                        text_input(
                            "Nội dung thay đổi gửi lên CH Play…",
                            self.value(Field::ReleaseNote)
                        )
                        .on_input(|v| Msg::Type(Field::ReleaseNote, v))
                        .size(12)
                        .padding([20, 10])
                        .style(entry_style)
                    ]
                    .spacing(9),
                    PANEL,
                    LINE,
                    9.,
                )
                .padding(10),
            );
            options=options.push(surface(column![row![icon(ic::KEYBOARD_ARROW_DOWN,16.,MUTED),heading(ic::AUTO_AWESOME,"GEMINI AI"),spacer(),tag(ic::KEY,"Chưa có key",false)].spacing(5).align_y(Alignment::Center),
       surface(row![icon(ic::KEY,16.,MUTED),label("Gemini API Key",12.,MUTED,false)].spacing(10),STRONG,LINE,8.).padding(12).width(Fill),
       surface(column![label("Prompt tuỳ chỉnh",10.,MUTED,false),label("Write concise Vietnamese Google Play release notes for app users. Start with a warm thank-you sentence using the app name.",11.5,FG,false).font(Font::MONOSPACE)],STRONG,LINE,8.).padding(9).width(Fill),
       row![tag(ic::SAVE,"Lưu API key",false),tag(ic::AUTO_AWESOME,"Tạo",false)].spacing(10)].spacing(10),PANEL,LINE,8.).padding(11).width(Fill));
            options = options.push(
                surface(
                    label("□      Upload ảnh Play và icon app", 13., FG, false),
                    PANEL,
                    LINE,
                    9.,
                )
                .padding(16)
                .width(Fill),
            );
        } else if self.options == 2 {
            options = options
                .push(wide(
                    ic::FACT_CHECK,
                    "Kiểm tra AAB",
                    Some(Msg::Go(Bundle)),
                    false,
                ))
                .push(wide(ic::KEY, "SHA-256", Some(Msg::Go(Hash)), false));
        } else {
            options = options.push(line(format!(
                "{} chưa được kết nối trong bản Rust.",
                entries[self.options].1
            )))
        }
        surface(scrolling(options), iced::color!(0x1e2430), LINE, 10.)
            .padding(13)
            .width(width)
            .height(Fill)
            .into()
    }
}
