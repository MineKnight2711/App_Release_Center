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
            mini(ic::CLOSE, MUTED, 29., Some(Msg::CloseTool))
        ]
        .align_y(Alignment::Center);
        let page:El=match self.page{
    Mail=>self.mail(),Safe=>self.safe_view(),
    _=>container(surface(row![icon(ic::WARNING_AMBER,16.,YELLOW),label("Khoá ứng dụng chưa được kết nối với dịch vụ hệ điều hành trong bản Rust.",12.,YELLOW,false)].spacing(9),iced::color!(0x332e24),iced::color!(0x684f25),8.).padding(14)).center(Fill).into()
   };
        column![surface(title, PANEL, LINE, 0.).padding([12, 16]), page].into()
    }
    fn private_input(&self, key: Field, hint: &str) -> El<'_> {
        let keypad = matches!(key, Field::Code | Field::Repeat);
        let input = text_input(hint, self.value(key))
            .size(13)
            .secure(matches!(
                key,
                Field::Code | Field::Repeat | Field::MailPassword | Field::Secret
            ))
            .style(move |theme, state| {
                if !keypad {
                    return entry_style(theme, state);
                }
                text_input::Style {
                    background: iced::color!(0x081912).into(),
                    border: edge(iced::color!(0x56806a), 7.),
                    value: GREEN,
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
    fn mail(&self) -> El<'_> {
        let mut options = Row::new().spacing(8);
        for (label, host) in [
            ("Email Pro GTEL", "pro216.emailserver.vn"),
            ("Google Gmail", "imap.gmail.com"),
            ("Tùy chỉnh", ""),
        ] {
            let on = self.value(Field::Host) == host;
            options = options.push(
                btn(
                    super::label(label, 12.5, if on { BLUE } else { FG }, true),
                    (!self.demo).then_some(Msg::Private(Private::MailHost(host))),
                    if on { BLUE.scale_alpha(0.11) } else { PANEL },
                    if on { BLUE } else { BORDER },
                    8.,
                )
                .padding([9, 15]),
            )
        }
        let form = column![
            row![
                self.private_input(Field::Host, "Máy chủ IMAP"),
                surface(label("993", 13., FG, false), STRONG, LINE, 7.)
                    .padding(11)
                    .width(100)
            ]
            .spacing(8),
            surface(row![icon(ic::ACCOUNT_BALANCE_WALLET,15.,MUTED),self.private_input(Field::MailUser,"Địa chỉ email")].align_y(Alignment::Center),STRONG,LINE,7.).padding([1,10]),
            surface(row![icon(ic::LOCK_OUTLINE,15.,MUTED),self.private_input(Field::MailPassword,"Mật khẩu ứng dụng")].align_y(Alignment::Center),STRONG,LINE,7.).padding([1,10]),
            label(
                "Mật khẩu chỉ dùng cho phiên này, không lưu xuống đĩa. Nếu máy chủ yêu cầu, hãy dùng mật khẩu ứng dụng.",
                12.,
                MUTED,
                false
            ),
            btn(
                container(label(
                    if self.busy(Mail) {
                        "Đang kết nối…"
                    } else {
                        "Bắt đầu kết nối"
                    },
                    13.,
                    BASE,
                    true
                ))
                .center_x(Fill)
                .center_y(33),
                (!self.busy(Mail) && !self.demo).then_some(Msg::Private(Private::Connect)),
                BLUE,
                NONE,
                7.
            )
            .width(Fill)
        ]
        .spacing(13);
        let mut content=column![label("Kết nối máy chủ",22.,FG,true),label("Chọn cấu hình máy chủ có sẵn hoặc tự nhập thông số IMAP.",13.,MUTED,false),options,
     surface(form,PANEL,LINE,9.).padding(20),
     surface(label("Đọc mã thư và dung lượng tối đa 500 thư gần nhất qua IMAP TLS. Không đọc nội dung hoặc xoá thư.",12.,YELLOW,false),iced::color!(0x332e24),iced::color!(0x684f25),8.).padding(13).width(Fill)].spacing(14).max_width(520);
        if let Some(v) = self.output.get(&Mail) {
            content = content.push(line(v.as_ref()))
        }
        scrolling(container(content).padding(18).center_x(Fill).center_y(695))
            .height(Fill)
            .into()
    }
    pub(super) fn ledger(&self) -> El<'_> {
        use ledger::Status::*;
        let data = &self.ledger;
        let title=row![
            icon(ic::TROUBLESHOOT,18.,BLUE),
            column![label("Sổ lỗi Release & Tự sửa (Error Ledger)",14.,FG,true),
                label("Lỗi build và Fastlane trong phiên này. Ghi nhận khi chạy lại thành công. Chưa bật tự sửa.",12.,MUTED,false)],
            spacer(),
            btn(container(icon(ic::CLOSE,17.,FG)).center(38),Some(Msg::CloseTool),STRONG,LINE,8.)
        ].align_y(Alignment::Center).spacing(12);
        let mut counters = Row::new().spacing(10);
        let red = iced::color!(0xe5556e);
        for (status, subtitle, glyph, color) in [
            (None, "Tổng lỗi đã ghi", ic::TROUBLESHOOT, BLUE),
            (Some(Resolved), "Đã xử lý", ic::TASK_ALT, GREEN),
            (
                Some(Excluded),
                "Loại trừ (Quyền/Signing)",
                ic::SECURITY,
                YELLOW,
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
                            label(n.to_string(), 15., FG, true).font(Font::MONOSPACE),
                            label(subtitle, 10.2, MUTED, false).font(Font::MONOSPACE)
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
                    icon(ic::SEARCH, 15., MUTED),
                    text_input("Tìm lỗi, dự án, rule...", self.value(Field::LedgerSearch))
                        .size(13)
                        .on_input(|s| Msg::Type(Field::LedgerSearch, s))
                        .padding(8)
                        .style(entry_style)
                ]
                .spacing(8)
                .align_y(Alignment::Center),
                STRONG,
                LINE,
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
                    label(name, 12., if on { FG } else { MUTED }, on),
                    Some(msg),
                    if on { GREEN.scale_alpha(0.13) } else { PANEL },
                    if on { GREEN.scale_alpha(0.35) } else { BORDER },
                    7.,
                )
                .padding([7, 12]),
            );
        }
        let query = self.value(Field::LedgerSearch).trim().to_lowercase();
        let mut list = Column::new().spacing(8);
        let mut empty = true;
        let project = self.project.as_ref().map(|v| v.path.as_path());
        for e in data
            .items
            .iter()
            .rev()
            .filter(|e| data.matches(e, project, &query))
        {
            empty = false;
            let (label_text, color) = match e.status {
                Resolved => ("Chạy lại thành công", GREEN),
                Excluded => ("Loại trừ", YELLOW),
                Open => ("Chưa xử lý", red),
            };
            list = list.push(
                surface(
                    row![
                        column![
                            label(format!("{} · {}", e.platform, e.reason), 14., FG, true),
                            label(
                                format!("{} · {}", e.project.display(), e.command),
                                12.,
                                MUTED,
                                false
                            )
                        ]
                        .spacing(6)
                        .width(Fill),
                        label(label_text, 12., color, true)
                    ]
                    .align_y(Alignment::Center),
                    PANEL,
                    LINE,
                    9.,
                )
                .padding(14)
                .width(Fill),
            );
        }
        let content: El = if empty {
            container(
                column![
                    icon(ic::TASK_ALT, 38., MUTED),
                    label(
                        if data.items.is_empty() {
                            "Chưa có sự cố release nào được ghi nhận."
                        } else {
                            "Không có lỗi nào khớp bộ lọc."
                        },
                        13.,
                        FG,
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
                surface(title, PANEL, LINE, 10.).padding([11, 17]),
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
            STRONG,
            BORDER,
            12.,
        )
        .width(Fill)
        .max_width(1220)
        .height(Fill)
        .max_height(850)
        .into()
    }
    fn safe_view(&self) -> El<'_> {
        let status = self.output.get(&Safe).map(AsRef::as_ref).unwrap_or("");
        if let Some(v) = self.vault.session.as_ref() {
            let mut items=column![row![heading(ic::LOCK_OUTLINE,"KÉT CÁ NHÂN"),spacer(),action("Khoá két",Msg::Private(Private::Lock))].align_y(Alignment::Center),
       line("Tự khóa sau 2 phút hoặc khi chuyển trang. Hồ sơ thử nghiệm tách biệt với Flutter."),
       self.private_input(Field::ItemName,"Tiêu đề"),
       self.private_input(Field::Username,"Tài khoản"),self.private_input(Field::Secret,"Mật khẩu"),
       action("Lưu mục",Msg::Private(Private::Save)),label(status,12.,YELLOW,false)].spacing(10);
            for (i, item) in v.items.iter().enumerate() {
                let show = self.vault.visible == Some(i);
                items = items.push(
                    surface(
                        row![
                            column![
                                label(&item.name, 15., FG, true),
                                line(&item.username),
                                line(if show {
                                    item.value.as_str()
                                } else {
                                    "••••••••"
                                })
                            ]
                            .spacing(6)
                            .width(Fill),
                            choice(
                                if show { "Ẩn" } else { "Hiện" },
                                false,
                                Msg::Private(Private::Reveal(i))
                            )
                        ]
                        .align_y(Alignment::Center),
                        PANEL,
                        LINE,
                        9.,
                    )
                    .padding(14)
                    .width(Fill),
                )
            }
            return scrolling(container(items.max_width(680)).padding(24).center_x(Fill))
                .height(Fill)
                .into();
        }
        let create = self.vault.exists != Some(true);
        let mut entry = column![
            gap(12.),
            canvas(Dial).height(164).width(285),
            shaded(
                column![
                    label("A M C", 13., BASE, true),
                    label(" K É T   C Á   N H Â N ", 9., BASE, true)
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
                FG,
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
                container(label(name, 12., FG, true))
                    .center_x(150)
                    .center_y(36),
                (!self.demo && !self.busy(Safe) && self.vault.exists.is_some())
                    .then_some(Msg::Private(Private::Unlock)),
                iced::color!(0x333943),
                BASE,
                8.,
            ))
            .push(label(status, 12., YELLOW, true))
            .push(label(
                "Két thử nghiệm độc lập. Chỉ dùng dữ liệu mẫu.",
                12.,
                FG,
                false,
            ));
        let frame = iced::widget::stack![
            canvas(Door).width(448).height(665),
            container(entry).padding([62, 0]).center_x(Fill)
        ];
        surface(
            scrolling(container(frame).padding(15).center_x(Fill)).height(Fill),
            iced::color!(0x181c23),
            NONE,
            0.,
        )
        .width(Fill)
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
            (73., BASE),
            (69., steel),
            (66., PANEL),
            (50., BASE),
            (38., STRONG),
            (28., steel),
            (22., FAINT),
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
                    .with_color(if i == 0 { iced::color!(0xe5556e) } else { FG }),
            )
        }
        for i in 0..10 {
            let a = i as f32 * std::f32::consts::TAU / 10.;
            f.fill_text(canvas::Text {
                content: (10 * i).to_string(),
                position: Point::new(center.x + 46. * a.sin() - 4., center.y - 46. * a.cos() - 5.),
                color: FG,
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
            iced::color!(0xe5556e),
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
            f.fill(&canvas::Path::circle(end, 8.), BASE);
            f.fill(
                &canvas::Path::circle(Point::new(end.x - 2., end.y - 2.), 3.),
                FAINT,
            )
        }
        f.fill(&canvas::Path::circle(hub, 14.), BASE);
        f.fill(&canvas::Path::circle(hub, 9.), FAINT);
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
            (15., h - 23., 38., 22., 5., BASE, LINE),
            (w - 53., h - 23., 38., 22., 5., BASE, LINE),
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
            (6., 103., 10., 73., 2., BORDER, steel),
            (6., h - 190., 10., 73., 2., BORDER, steel),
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
                    .add_stop(0., FG)
                    .add_stop(0.48, FAINT)
                    .add_stop(1., BASE),
                );
            }
        }
        vec![frame.into_geometry()]
    }
}
