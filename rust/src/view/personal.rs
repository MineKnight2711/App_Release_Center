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
    Mail=>self.mail(),Safe=>self.safe_view(),Ledger=>self.ledger(),
    _=>container(surface(row![icon(ic::WARNING_AMBER,16.,YELLOW),label("Khoá ứng dụng chưa được kết nối với dịch vụ hệ điều hành trong bản Rust.",12.,YELLOW,false)].spacing(9),iced::color!(0x332e24),iced::color!(0x684f25),8.).padding(14)).center(Fill).into()
   };
        column![surface(title, PANEL, LINE, 0.).padding([12, 16]), page].into()
    }
    fn private_input(&self, key: Field, hint: &str) -> El<'_> {
        let input = text_input(hint, self.value(key))
            .size(13)
            .secure(matches!(
                key,
                Field::Code | Field::Repeat | Field::MailPassword | Field::Secret
            ))
            .style(entry_style)
            .padding(11);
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
            options = options.push(
                choice(
                    label,
                    self.value(Field::Host) == host,
                    Msg::Private(Private::MailHost(host)),
                )
                .padding([7, 13]),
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
            self.private_input(Field::MailUser, "Địa chỉ email"),
            self.private_input(Field::MailPassword, "Mật khẩu ứng dụng"),
            label(
                "Chỉ dùng mật khẩu trong lần kết nối này. Không ghi mật khẩu xuống đĩa.",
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
        scrolling(container(content).padding(18).center_x(Fill).center_y(615))
            .height(Fill)
            .into()
    }
    fn ledger(&self) -> El<'_> {
        let mut rows = column![
            label("Sổ lỗi Release & Tự sửa (Error Ledger)", 16., FG, true),
            label(
                "Nhật ký phiên hiện tại · Chưa bật tự sửa hoặc rollback.",
                12.,
                MUTED,
                false
            ),
            divider()
        ]
        .spacing(14);
        if let Some(out) = self.output.get(&Projects) {
            rows = rows.push(label(cut(out, 16000), 12., FG, false).font(Font::MONOSPACE));
        } else {
            rows = rows.push(
                container(
                    column![
                        icon(ic::TASK_ALT, 36., MUTED),
                        line("Chưa có sự cố release nào được ghi nhận.")
                    ]
                    .spacing(16)
                    .align_x(Alignment::Center),
                )
                .center(Fill),
            )
        }
        container(
            surface(scrolling(rows).height(Fill), STRONG, LINE, 14.)
                .padding(20)
                .height(Fill)
                .max_width(1220)
                .width(Fill),
        )
        .padding(18)
        .center(Fill)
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
            canvas(Dial).height(164).width(285),
            surface(
                label("A M C     ·     K É T   C Á   N H Â N", 11., BASE, true),
                iced::color!(0xe7c477),
                iced::color!(0x977c41),
                5.
            )
            .padding([11, 16]),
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
            self.private_input(Field::Code, "Mã két")
        ]
        .align_x(Alignment::Center)
        .spacing(10)
        .width(286);
        if create {
            entry = entry.push(self.private_input(Field::Repeat, "Nhập lại mã"))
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
        let frame = surface(
            surface(entry, iced::color!(0x505862), iced::color!(0x9299a2), 14.).padding([30, 38]),
            iced::color!(0x242931),
            BASE,
            18.,
        )
        .padding(14);
        scrolling(container(frame).padding(14).center_x(Fill).center_y(600))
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
            f.fill(&canvas::Path::circle(center, r), c)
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
