//! Frameless Auth Gate views matching Flutter:
//! - `lib/app/views/auth_gate.dart` (`_AuthLoadingView`)
//! - `lib/app/views/login_view.dart` (`LoginView` & `TeamSetupView`)
//! - `lib/app/views/window_chrome.dart` (`StandaloneWindowTitleBar`)

use super::shell::backdrop_shell;
use super::*;
use iced::widget::{column, mouse_area};

impl App {
    pub(super) fn standalone_title_bar(&self) -> El<'_> {
        let drag_strip = mouse_area(
            row![
                image(amc_logo()).width(20).height(20).border_radius(5.),
                label("App Management Center", 12., pal().fg, true),
                spacer(),
            ]
            .spacing(9)
            .align_y(Alignment::Center)
            .width(Fill),
        )
        .on_press(Msg::DragMain)
        .on_double_click(Msg::MaximizeMain);

        surface(
            row![
                drag_strip,
                windows_caption_buttons(true, self.is_maximized, self.is_focused)
            ]
            .align_y(Alignment::Center)
            .width(Fill),
            pal().chrome(),
            pal().line,
            0.,
        )
        .padding([0, 12])
        .center_y(44)
        .width(Fill)
        .into()
    }

    pub(super) fn auth_loading_view(&self) -> El<'_> {
        let card = surface(
            column![
                container(
                    surface(
                        image(amc_logo()).width(52).height(52).border_radius(13.),
                        pal().panel,
                        pal().blue.scale_alpha(0.45),
                        14.,
                    )
                    .padding(3)
                )
                .center_x(Fill),
                label("App Management Center", 18., pal().fg, true),
                label(
                    tr(
                        "Đang khôi phục phiên đăng nhập…",
                        "Restoring your AMC session…"
                    ),
                    13.,
                    pal().muted,
                    false,
                ),
            ]
            .spacing(12)
            .align_x(Alignment::Center),
            pal().panel,
            pal().line,
            16.,
        )
        .padding(28)
        .max_width(360);

        let body = column![
            self.standalone_title_bar(),
            container(card).center(Fill).width(Fill).height(Fill)
        ]
        .width(Fill)
        .height(Fill);

        wrap_resize_edges(backdrop_shell(body), self.is_maximized)
    }

    pub(super) fn login_view(&self) -> El<'_> {
        let p = pal();
        let busy = self.busy(Account);

        let logo_box =
            container(image(amc_logo()).width(44).height(44).border_radius(11.)).style(move |_| {
                container::Style {
                    border: Border {
                        color: Color::WHITE.scale_alpha(0.24),
                        width: 1.,
                        radius: 12.0.into(),
                    },
                    shadow: iced::Shadow {
                        color: iced::color!(0x3b82f6, 0.34),
                        offset: iced::Vector::new(0., 4.),
                        blur_radius: 14.,
                    },
                    ..Default::default()
                }
            });

        let header = row![
            logo_box,
            column![
                label("App Management Center", 19., p.fg, true),
                label(
                    tr(
                        "Đăng nhập tài khoản nhóm để đồng bộ cấu hình, giấy phép & công cụ.",
                        "Sign in with your team account to sync settings, licenses & tools."
                    ),
                    12.,
                    p.muted,
                    false
                )
            ]
            .spacing(3)
            .width(Fill)
        ]
        .spacing(12)
        .align_y(Alignment::Center);

        let mode_segment = surface(
            row![
                auth_seg_btn(
                    ic::KEY,
                    tr("Đăng nhập", "Sign in"),
                    !self.auth_register,
                    Msg::AuthMode(false)
                ),
                auth_seg_btn(
                    ic::AUTO_AWESOME,
                    tr("Đăng ký", "Register"),
                    self.auth_register,
                    Msg::AuthMode(true)
                ),
            ]
            .spacing(4),
            p.well(),
            p.line,
            10.,
        )
        .padding(4)
        .width(Fill);

        let email_row = auth_field(
            ic::MARK_EMAIL_UNREAD,
            text_input(tr("Email", "Email"), self.value(Field::Email))
                .on_input(|v| Msg::Type(Field::Email, v))
                .on_submit(Msg::AuthSubmit)
                .size(13.5)
                .padding([10, 8])
                .style(auth_input_style)
                .width(Fill),
            None,
        );

        let eye_btn = btn(
            label(
                if self.auth_show_password {
                    tr("Ẩn", "Hide")
                } else {
                    tr("Hiện", "Show")
                },
                11.,
                p.muted,
                true,
            ),
            Some(Msg::AuthTogglePassword),
            NONE,
            NONE,
            6.,
        )
        .padding([4, 8]);

        let password_row = auth_field(
            ic::LOCK_OUTLINE,
            text_input(tr("Mật khẩu", "Password"), self.value(Field::Password))
                .on_input(|v| Msg::Type(Field::Password, v))
                .on_submit(Msg::AuthSubmit)
                .secure(!self.auth_show_password)
                .size(13.5)
                .padding([10, 8])
                .style(auth_input_style)
                .width(Fill),
            Some(eye_btn.into()),
        );

        let mut form = column![
            header,
            gap(6.),
            mode_segment,
            gap(2.),
            email_row,
            password_row,
        ]
        .spacing(10);

        if self.auth_register {
            form = form.push(auth_field(
                ic::NOTES,
                text_input(tr("Tên hiển thị", "Display name"), self.value(Field::Name))
                    .on_input(|v| Msg::Type(Field::Name, v))
                    .on_submit(Msg::AuthSubmit)
                    .size(13.5)
                    .padding([10, 8])
                    .style(auth_input_style)
                    .width(Fill),
                None,
            ));

            let target_seg = surface(
                row![
                    auth_seg_btn(
                        ic::WORKSPACES,
                        tr("Tạo nhóm", "Create team"),
                        !self.auth_join_invite,
                        Msg::AuthRegisterTarget(false)
                    ),
                    auth_seg_btn(
                        ic::KEY,
                        tr("Vào bằng mã mời", "Join invite"),
                        self.auth_join_invite,
                        Msg::AuthRegisterTarget(true)
                    ),
                ]
                .spacing(4),
                p.base.scale_alpha(if p.is_light { 0.85 } else { 0.72 }),
                p.line,
                10.,
            )
            .padding(4)
            .width(Fill);

            form = form.push(target_seg);
            if !self.auth_join_invite {
                form = form.push(auth_field(
                    ic::WORKSPACES,
                    text_input(tr("Tên nhóm", "Team name"), self.value(Field::TeamName))
                        .on_input(|v| Msg::Type(Field::TeamName, v))
                        .on_submit(Msg::AuthSubmit)
                        .size(13.5)
                        .padding([10, 8])
                        .style(auth_input_style)
                        .width(Fill),
                    None,
                ));
            } else {
                form = form.push(auth_field(
                    ic::KEY,
                    text_input(tr("Mã mời", "Invite code"), self.value(Field::InviteCode))
                        .on_input(|v| Msg::Type(Field::InviteCode, v))
                        .on_submit(Msg::AuthSubmit)
                        .size(13.5)
                        .padding([10, 8])
                        .style(auth_input_style)
                        .width(Fill),
                    None,
                ));
            }
        }

        if !self.auth_error.is_empty() {
            form = form.push(auth_alert(&self.auth_error, true));
        }

        let submit_text = if busy {
            tr("Đang xử lý…", "Signing in…")
        } else if self.auth_register {
            tr("Đăng ký", "Register")
        } else {
            tr("Đăng nhập", "Login")
        };

        form = form.push(
            btn(
                container(
                    row![
                        icon(
                            if self.auth_register {
                                ic::AUTO_AWESOME
                            } else {
                                ic::ROCKET_LAUNCH
                            },
                            16.,
                            p.on_accent
                        ),
                        label(submit_text, 13.5, p.on_accent, true)
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                )
                .center_x(Fill)
                .center_y(40),
                (!busy).then_some(Msg::AuthSubmit),
                p.blue,
                p.blue,
                10.,
            )
            .width(Fill),
        );

        form = form.push(divider()).push(
            row![
                spacer(),
                btn(
                    label(
                        tr(
                            "Tiếp tục chế độ Offline (công cụ cục bộ)",
                            "Continue Offline (local tools only)"
                        ),
                        11.5,
                        p.muted,
                        false
                    ),
                    Some(Msg::AuthContinueOffline),
                    NONE,
                    NONE,
                    6.
                )
                .padding([5, 10]),
                spacer()
            ]
            .align_y(Alignment::Center),
        );

        let panel = container(card_3d(container(form).padding(24).width(Fill), true, 16.))
            .max_width(460)
            .width(Fill);

        let body = column![
            self.standalone_title_bar(),
            container(scrolling(container(panel).padding(20).center_x(Fill)).width(Fill))
                .center(Fill)
                .width(Fill)
                .height(Fill)
        ]
        .width(Fill)
        .height(Fill);

        wrap_resize_edges(backdrop_shell(body), self.is_maximized)
    }

    pub(super) fn team_setup_view(&self) -> El<'_> {
        let p = pal();
        let busy = self.busy(Account);

        let target_seg = surface(
            row![
                auth_seg_btn(
                    ic::WORKSPACES,
                    tr("Tạo nhóm", "Create team"),
                    !self.auth_join_invite,
                    Msg::AuthRegisterTarget(false)
                ),
                auth_seg_btn(
                    ic::KEY,
                    tr("Vào bằng mã mời", "Join invite"),
                    self.auth_join_invite,
                    Msg::AuthRegisterTarget(true)
                ),
            ]
            .spacing(4),
            p.well(),
            p.line,
            10.,
        )
        .padding(4)
        .width(Fill);

        let mut form = column![
            label(
                tr("Chọn nhóm làm việc", "Choose your team"),
                19.,
                p.fg,
                true
            ),
            label(self.user.as_str(), 12.5, p.muted, false),
            gap(6.),
            target_seg,
        ]
        .spacing(10);

        if !self.auth_join_invite {
            form = form.push(auth_field(
                ic::WORKSPACES,
                text_input(tr("Tên nhóm", "Team name"), self.value(Field::TeamName))
                    .on_input(|v| Msg::Type(Field::TeamName, v))
                    .on_submit(Msg::AuthTeamSubmit)
                    .size(13.5)
                    .padding([10, 8])
                    .style(auth_input_style)
                    .width(Fill),
                None,
            ));
        } else {
            form = form.push(auth_field(
                ic::KEY,
                text_input(tr("Mã mời", "Invite code"), self.value(Field::InviteCode))
                    .on_input(|v| Msg::Type(Field::InviteCode, v))
                    .on_submit(Msg::AuthTeamSubmit)
                    .size(13.5)
                    .padding([10, 8])
                    .style(auth_input_style)
                    .width(Fill),
                None,
            ));
        }

        if !self.auth_error.is_empty() {
            form = form.push(auth_alert(&self.auth_error, true));
        }

        form = form.push(
            row![
                choice(tr("Đăng xuất", "Sign out"), false, Msg::Logout)
                    .padding([10, 14])
                    .width(Fill),
                btn(
                    container(label(
                        if busy {
                            tr("Đang xử lý…", "Saving…")
                        } else {
                            tr("Tiếp tục", "Continue")
                        },
                        13.,
                        p.on_accent,
                        true
                    ))
                    .center_x(Fill)
                    .center_y(38),
                    (!busy).then_some(Msg::AuthTeamSubmit),
                    p.blue,
                    p.blue,
                    9.,
                )
                .width(Fill),
            ]
            .spacing(10),
        );

        let panel = container(card_3d(container(form).padding(24).width(Fill), true, 16.))
            .max_width(460)
            .width(Fill);

        let body = column![
            self.standalone_title_bar(),
            container(panel)
                .center(Fill)
                .padding(20)
                .width(Fill)
                .height(Fill)
        ]
        .width(Fill)
        .height(Fill);

        wrap_resize_edges(backdrop_shell(body), self.is_maximized)
    }
}

fn auth_seg_btn<'a>(glyph: char, name: &'a str, active: bool, msg: Msg) -> El<'a> {
    let p = pal();
    let fg = if active { p.fg } else { p.muted };
    btn(
        container(
            row![
                icon(glyph, 15., if active { p.blue } else { p.muted }),
                label(name, 12.5, fg, active)
            ]
            .spacing(7)
            .align_y(Alignment::Center),
        )
        .center_x(Fill)
        .center_y(34),
        Some(msg),
        if active { p.high } else { NONE },
        if active {
            p.blue.scale_alpha(0.55)
        } else {
            NONE
        },
        8.,
    )
    .width(Fill)
    .into()
}

fn auth_field<'a>(glyph: char, input: impl Into<El<'a>>, suffix: Option<El<'a>>) -> El<'a> {
    let p = pal();
    let mut r = row![icon(glyph, 17., p.muted), input.into()]
        .spacing(6)
        .align_y(Alignment::Center);
    if let Some(s) = suffix {
        r = r.push(s);
    }
    surface(r, p.well(), p.line, 10.)
        .padding([2, 10])
        .width(Fill)
        .into()
}

fn auth_input_style(_: &Theme, _: text_input::Status) -> text_input::Style {
    text_input::Style {
        background: Color::TRANSPARENT.into(),
        border: Border::default(),
        icon: pal().muted,
        placeholder: pal().faint,
        value: pal().fg,
        selection: pal().blue.scale_alpha(0.35),
    }
}

fn auth_alert<'a>(message: &str, is_error: bool) -> El<'a> {
    let p = pal();
    let c = if is_error { p.danger } else { p.blue };
    surface(
        row![
            icon(ic::WARNING_AMBER, 17., c),
            label(message, 12., p.fg, false).width(Fill)
        ]
        .spacing(9)
        .align_y(Alignment::Center),
        c.scale_alpha(0.11),
        c.scale_alpha(0.42),
        9.,
    )
    .padding([10, 12])
    .width(Fill)
    .into()
}
