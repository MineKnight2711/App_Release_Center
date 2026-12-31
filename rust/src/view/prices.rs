use super::*;
use amc_core::market::{PRODUCTS, Price, format_number};
use iced::widget::{column, mouse_area};

fn gold_sell(p: crate::theme::Palette) -> Color {
    if p.is_light {
        iced::color!(0xb4690e)
    } else {
        iced::color!(0xf5c451)
    }
}
fn gold_buy(p: crate::theme::Palette) -> Color {
    if p.is_light {
        iced::color!(0x1d5fbf)
    } else {
        iced::color!(0x79aaff)
    }
}
fn fuel_z1(p: crate::theme::Palette) -> Color {
    if p.is_light {
        iced::color!(0x0f766e)
    } else {
        iced::color!(0x2dd4bf)
    }
}
fn fuel_z2(p: crate::theme::Palette) -> Color {
    if p.is_light {
        iced::color!(0x2563eb)
    } else {
        iced::color!(0x93c5fd)
    }
}
fn active_accent(gold: bool, p: crate::theme::Palette) -> Color {
    if gold { gold_sell(p) } else { fuel_z1(p) }
}
fn alt_accent(gold: bool, p: crate::theme::Palette) -> Color {
    if gold { fuel_z1(p) } else { gold_sell(p) }
}
fn secondary_accent(gold: bool, p: crate::theme::Palette) -> Color {
    if gold { gold_buy(p) } else { fuel_z2(p) }
}

fn fmt(value: i64, gold: bool) -> String {
    if gold {
        format!("{:.2}", value as f64 / 1000000.).replace('.', ",")
    } else {
        format_number(value)
    }
}
fn day(s: &str) -> String {
    let parts = s.split('-').collect::<Vec<_>>();
    if let [_, m, d] = parts[..] {
        format!("{d}/{m}")
    } else {
        s.into()
    }
}
fn stamp(ts: i64, compact: bool) -> String {
    let Ok(t) = time::OffsetDateTime::from_unix_timestamp(ts) else {
        return "—".into();
    };
    let local = t.to_offset(time::UtcOffset::from_hms(7, 0, 0).unwrap());
    let s = format!(
        "{:02}:{:02} · {:02}/{:02}",
        local.hour(),
        local.minute(),
        local.day(),
        local.month() as u8
    );
    if compact {
        s
    } else {
        format!("{s}/{}", local.year())
    }
}
fn segment<'a>(glyph: char, name: &str, on: bool, accent: Color, msg: Msg) -> El<'a> {
    let p = pal();
    let on_bg = if p.is_light {
        Color::WHITE
    } else {
        mix(p.high, accent, 0.16)
    };
    btn(
        row![
            icon(glyph, 14., if on { accent } else { p.muted }),
            label(name, 12.5, if on { p.fg } else { p.muted }, on)
        ]
        .spacing(7)
        .align_y(Alignment::Center),
        Some(msg),
        if on { on_bg } else { NONE },
        if on {
            accent.scale_alpha(if p.is_light { 0.36 } else { 0.48 })
        } else {
            NONE
        },
        8.,
    )
    .padding([7, 12])
    .into()
}
fn change(now: i64, before: i64) -> String {
    if before == 0 {
        return "—".into();
    }
    format!("{:+.2}%", (now - before) as f64 * 100. / before as f64).replace('.', ",")
}
fn values(report: &Report, period: usize) -> &[(String, Price)] {
    if period == 1 {
        &report.intraday
    } else {
        &report.daily[report.daily.len().saturating_sub(period)..]
    }
}
fn stat<'a>(
    name: &str,
    left_side: bool,
    value: Option<i64>,
    base: Option<i64>,
    gold: bool,
    small: bool,
) -> El<'a> {
    let p = pal();
    // Matches Flutter GoldDesktopWidgetCard:
    // - Gold: left = Mua vào (unhighlighted, blue), right = Bán ra (highlighted, gold)
    // - Fuel: left = Vùng 1 (highlighted, teal), right = Vùng 2 (unhighlighted, blue)
    let highlight = if gold { !left_side } else { left_side };
    let color = match (gold, left_side) {
        (true, true) => gold_buy(p),
        (true, false) => gold_sell(p),
        (false, true) => fuel_z1(p),
        (false, false) => fuel_z2(p),
    };
    let bg = if highlight {
        mix(p.strong, color, if p.is_light { 0.06 } else { 0.09 })
    } else if p.is_light {
        p.strong
    } else {
        p.strong.scale_alpha(0.76)
    };
    let border = if highlight {
        color.scale_alpha(if p.is_light {
            0.42
        } else if p.has_glow {
            0.72
        } else {
            0.48
        })
    } else {
        p.line.scale_alpha(if p.has_glow { 0.45 } else { 0.85 })
    };
    let price = value.map(|v| fmt(v, gold)).unwrap_or("—".into());
    let diff = value.zip(base).map(|(a, b)| (change(a, b), a - b));
    let (pct, delta) = diff.unwrap_or(("—".into(), 0));
    let trend = if delta > 0 {
        p.green
    } else if delta < 0 {
        p.danger
    } else {
        p.muted
    };
    let content = if small {
        column![
            row![
                surface(gap(6.), color, NONE, 3.).width(6),
                label(name, 10.8, p.muted, true),
                spacer(),
                label(pct, 10.2, trend, true)
            ]
            .align_y(Alignment::Center)
            .spacing(4),
            label(
                price,
                20.,
                if highlight && !p.is_light {
                    color
                } else {
                    p.fg
                },
                true
            )
            .line_height(iced::widget::text::LineHeight::Relative(1.15))
        ]
        .spacing(3)
    } else {
        let swatch = if left_side == gold {
            "• • •"
        } else {
            "━━"
        };
        column![
            row![
                label(swatch, 12., color, true),
                label(name, 13., p.muted, false)
            ]
            .spacing(8)
            .align_y(Alignment::Center),
            label(
                price,
                34.,
                if highlight && !p.is_light {
                    mix(p.fg, color, 0.62)
                } else {
                    p.fg
                },
                true
            ),
            row![
                surface(
                    row![
                        icon(
                            if delta < 0 {
                                ic::TRENDING_DOWN
                            } else {
                                ic::TRENDING_UP
                            },
                            14.,
                            trend
                        ),
                        label(pct, 11.5, trend, true)
                    ]
                    .spacing(5),
                    trend.scale_alpha(0.14),
                    trend.scale_alpha(0.5),
                    5.
                )
                .padding([3, 8]),
                label(
                    format!(
                        "{}{} {}",
                        if delta > 0 { "+" } else { "" },
                        fmt(delta, gold),
                        if gold { "tr" } else { "đ" }
                    ),
                    12.,
                    p.muted,
                    false
                )
            ]
            .spacing(7)
            .align_y(Alignment::Center)
        ]
        .spacing(4)
    };
    let top_fill = if small {
        bg
    } else if highlight {
        mix(p.high, color, if p.is_light { 0.06 } else { 0.10 })
    } else {
        p.high
    };
    shaded(
        content,
        top_fill,
        if small { bg } else { p.strong },
        border,
        if small { 10. } else { 14. },
    )
    .width(Length::FillPortion(if small { 1 } else { 12 }))
    .height(if small { 56 } else { 121 })
    .padding(if small { [6, 9] } else { [14, 14] })
    .into()
}
impl App {
    fn cells(&self, report: &Report, small: bool) -> El<'_> {
        let gold = self.product.is_gold();
        let rows = values(report, self.period);
        let first = rows.first().map(|(_, p)| p).unwrap_or(&report.latest);
        let a = report.latest.primary;
        let b = report.latest.secondary;
        let mut cells = row![
            stat(
                if gold { "Mua vào" } else { "Vùng 1" },
                true,
                Some(a),
                Some(first.primary),
                gold,
                small
            ),
            stat(
                if gold { "Bán ra" } else { "Vùng 2" },
                false,
                b,
                first.secondary,
                gold,
                small
            )
        ]
        .spacing(if small { 8 } else { 10 });
        if !small {
            let prices = rows.iter().filter_map(|(_, p)| p.secondary);
            let low = prices.clone().min().unwrap_or(a);
            let high = prices.max().unwrap_or(a);
            let pct = b
                .map(|v| format!("{:.2}%", 100. * (v - a) as f64 / v as f64).replace('.', ","))
                .unwrap_or("—".into());
            let spread = b.map(|v| fmt(v - a, gold)).unwrap_or("—".into());
            let p = pal();
            let accent = active_accent(gold, p);
            let well = p.base.scale_alpha(if p.is_light { 0.85 } else { 0.62 });
            cells = cells.push(
                surface(
                    column![
                        row![
                            label("Chênh lệch", 13., p.muted, false),
                            spacer(),
                            surface(label(pct, 10., p.muted, false), well, p.line, 5.)
                                .padding([3, 6])
                        ],
                        label(spread, 25., p.fg, true),
                        gap(4.),
                        row![
                            label(format!("Thấp {}", fmt(low, gold)), 11., p.muted, false),
                            spacer(),
                            label(format!("Cao {}", fmt(high, gold)), 11., p.muted, false)
                        ],
                        iced::widget::progress_bar(
                            0.0..=1.0,
                            if high > low {
                                ((b.unwrap_or(low) - low) as f32 / (high - low) as f32)
                                    .clamp(0., 1.)
                            } else {
                                0.5
                            }
                        )
                        .girth(4)
                        .style(move |_| {
                            iced::widget::progress_bar::Style {
                                background: pal().high.into(),
                                bar: accent.into(),
                                border: edge(NONE, 4.),
                            }
                        })
                    ]
                    .spacing(4),
                    p.panel_alt,
                    p.line,
                    14.,
                )
                .padding(13)
                .height(121)
                .width(Length::FillPortion(10)),
            )
        }
        cells.into()
    }
    pub(super) fn market(&self) -> El<'_> {
        let gold = self.product.is_gold();
        let p = self.product;
        let pal_now = pal();
        let accent = active_accent(gold, pal_now);
        let well = pal_now
            .base
            .scale_alpha(if pal_now.is_light { 0.78 } else { 0.62 });
        let group = surface(
            row![
                segment(
                    ic::TOLL,
                    "Vàng",
                    gold,
                    gold_sell(pal_now),
                    Msg::Select(Product::Bullion)
                ),
                segment(
                    ic::LOCAL_GAS_STATION,
                    "Xăng dầu",
                    !gold,
                    fuel_z1(pal_now),
                    Msg::Select(Product::Ron95)
                )
            ]
            .spacing(4),
            pal_now.base,
            pal_now.line,
            11.,
        )
        .padding(3);
        let subtitle = if !gold {
            "Giá bán lẻ · Đồng/lít"
        } else if p == Product::Ring {
            "Nhẫn SJC · Triệu đồng/lượng"
        } else {
            "1L – 10L · 99,99% · Triệu đồng/lượng"
        };
        let title = row![
            surface(
                container(icon(
                    if gold {
                        ic::TOLL
                    } else {
                        ic::LOCAL_GAS_STATION
                    },
                    22.,
                    accent
                ))
                .center(40),
                accent.scale_alpha(if pal_now.is_light { 0.14 } else { 0.22 }),
                accent.scale_alpha(if pal_now.is_light { 0.36 } else { 0.48 }),
                12.
            ),
            column![
                label(
                    if gold {
                        "Giá vàng"
                    } else {
                        "Giá xăng dầu"
                    },
                    18.,
                    pal_now.fg,
                    true
                ),
                label(subtitle, 12., pal_now.muted, false)
            ]
            .spacing(2),
            spacer(),
            group,
            spacer(),
            btn(
                row![
                    icon(
                        if self.shown {
                            ic::WIDGETS_FILL
                        } else {
                            ic::WIDGETS
                        },
                        15.,
                        if self.shown { accent } else { pal_now.muted }
                    ),
                    label("Widget", 12., pal_now.fg, true),
                    surface(
                        label(
                            if self.shown { "● BẬT" } else { "● TẮT" },
                            10.,
                            if self.shown {
                                pal_now.green
                            } else {
                                pal_now.muted
                            },
                            true
                        ),
                        pal_now.base,
                        pal_now.line,
                        10.
                    )
                    .padding([2, 7])
                ]
                .spacing(6)
                .align_y(Alignment::Center),
                self.quotes.contains_key(&p).then_some(Msg::Popup),
                pal_now.strong,
                if self.shown {
                    accent.scale_alpha(0.55)
                } else {
                    pal_now.line
                },
                9.
            )
            .padding([8, 12]),
            btn(
                container(icon(ic::CLOSE, 19., pal_now.muted)).center(36),
                Some(Msg::CloseTool),
                pal_now.strong,
                pal_now.line,
                8.
            )
        ]
        .spacing(10)
        .align_y(Alignment::Center);
        let mut choices = Row::new().spacing(3);
        for product in PRODUCTS.into_iter().filter(|v| v.is_gold() == gold) {
            choices = choices.push(segment(
                if product == Product::Bullion {
                    ic::VIEW_AGENDA
                } else if gold {
                    ic::TRIP_ORIGIN
                } else {
                    ic::LOCAL_GAS_STATION
                },
                match product {
                    Product::Bullion => "Miếng SJC",
                    Product::Ring => "Nhẫn SJC",
                    _ => product.label(),
                },
                product == p,
                accent,
                Msg::Select(product),
            ))
        }
        let categories = row![
            surface(choices, pal_now.base, pal_now.line, 10.).padding(3),
            spacer(),
            label(
                if gold {
                    "SJC 99,99% · Triệu đ/lượng"
                } else {
                    "Petrolimex · Đ/lít"
                },
                12.,
                pal_now.muted,
                false
            )
        ]
        .align_y(Alignment::Center);
        let mut list = column![title, divider(), categories].spacing(13);
        if let Some(e) = self.failures.get(&p) {
            list = list.push(line(e))
        }
        if let Some((_, r)) = self.quotes.get(&p) {
            let rows = values(r, self.period);
            let date = if let (Some(f), Some(l)) = (rows.first(), rows.last()) {
                format!("{} – {}", day(&f.0), day(&l.0))
            } else {
                "—".into()
            };
            let mut choices = Row::new();
            for (n, name) in [(1, "Ngày"), (7, "Tuần"), (30, "Tháng"), (365, "Năm")] {
                let on = n == self.period;
                choices = choices.push(
                    btn(
                        label(name, 12.5, if on { pal_now.fg } else { pal_now.muted }, on),
                        Some(Msg::Period(n)),
                        if on { pal_now.high } else { NONE },
                        if on { pal_now.border } else { NONE },
                        8.,
                    )
                    .padding([7, 14]),
                )
            }
            list = list.push(self.cells(r, false)).push(
                row![
                    surface(
                        row![
                            icon(ic::CALENDAR_TODAY, 14., pal_now.muted),
                            label(date, 12., pal_now.muted, false)
                        ]
                        .spacing(6),
                        well,
                        pal_now.line,
                        8.
                    )
                    .padding([6, 10]),
                    spacer(),
                    surface(choices, pal_now.base, pal_now.line, 10.).padding(3)
                ]
                .align_y(Alignment::Center),
            );
            list = list.push(
                surface(
                    canvas(Chart {
                        rows,
                        gold,
                        small: false,
                    })
                    .width(Fill)
                    .height(224),
                    well,
                    pal_now.line,
                    13.,
                )
                .width(Fill),
            );
            list = list.push(
                row![
                    icon(ic::PUBLIC, 14., pal_now.muted),
                    label(
                        if gold {
                            "Vàng.Today"
                        } else {
                            "Giá xăng hôm nay"
                        },
                        12.,
                        pal_now.muted,
                        false
                    ),
                    spacer(),
                    self.status(r),
                    spacer(),
                    icon(ic::SCHEDULE, 14., pal_now.muted),
                    label(stamp(r.checked_at, false), 12., pal_now.muted, false),
                    mini(ic::REFRESH, pal_now.muted, 31., Some(Msg::Refresh))
                ]
                .spacing(6)
                .align_y(Alignment::Center),
            );
        } else if self.token.is_empty() && !self.demo {
            list = list.push(
                row![
                    line("Đăng nhập AMC để xem giá và mở widget."),
                    action("Đăng nhập", Msg::OpenLoginGate)
                ]
                .spacing(12)
                .align_y(Alignment::Center),
            )
        } else if self.loading.contains(&p) {
            list = list.push(line("Đang đồng bộ bảng giá…"))
        } else {
            list = list.push(action("Tải lại", Msg::Refresh))
        }
        let panel_top = if pal_now.is_light {
            Color::WHITE
        } else {
            mix(
                pal_now.strong,
                accent,
                if pal_now.has_glow { 0.065 } else { 0.04 },
            )
        };
        let panel = shaded(
            list,
            panel_top,
            pal_now.panel,
            if pal_now.has_glow {
                accent.scale_alpha(0.46)
            } else {
                pal_now.line
            },
            14.,
        )
        .padding([16, 24])
        .max_width(1080)
        .width(Fill);
        scrolling(container(panel).padding(14).center_x(Fill))
            .height(Fill)
            .into()
    }
    fn status(&self, r: &Report) -> El<'_> {
        let (msg, c) = if self.demo {
            ("Dữ liệu mẫu", pal().yellow)
        } else if self.loading.contains(&self.product) {
            ("Đang tải", pal().muted)
        } else if time::OffsetDateTime::now_utc().unix_timestamp() - r.checked_at > 900 {
            ("Dữ liệu chậm", pal().yellow)
        } else {
            ("Đã cập nhật", pal().green)
        };
        surface(
            label(msg, 10.5, c, true),
            c.scale_alpha(0.12),
            c.scale_alpha(0.42),
            8.,
        )
        .padding([3, 7])
        .into()
    }
    pub(super) fn widget(&self) -> El<'_> {
        let p = self.product;
        let gold = p.is_gold();
        let pal_now = pal();
        let primary_color = active_accent(gold, pal_now);
        let alt_color = alt_accent(gold, pal_now);
        let next = if gold {
            if p == Product::Bullion {
                Product::Ring
            } else {
                Product::Bullion
            }
        } else {
            PRODUCTS[2 + (PRODUCTS.iter().position(|&x| x == p).unwrap() - 1) % 4]
        };

        // Top draggable header matching Flutter `GoldDesktopWidgetCard`
        let header = row![
            mouse_area(
                row![
                    surface(
                        container(icon(
                            if gold {
                                ic::TOLL
                            } else {
                                ic::LOCAL_GAS_STATION
                            },
                            14.,
                            primary_color
                        ))
                        .center(24),
                        primary_color.scale_alpha(if pal_now.is_light { 0.14 } else { 0.22 }),
                        primary_color.scale_alpha(0.42),
                        7.
                    ),
                    label(
                        if gold { "Vàng SJC" } else { "Xăng dầu" },
                        12.5,
                        pal_now.fg,
                        true
                    ),
                    spacer(),
                ]
                .align_y(Alignment::Center)
                .spacing(6)
                .width(Fill)
            )
            .on_press(Msg::DragPopup),
            btn(
                row![
                    label(
                        if p == Product::Bullion {
                            "Miếng SJC"
                        } else {
                            p.label()
                        },
                        11.,
                        pal_now.fg,
                        true
                    ),
                    icon(ic::SWAP_HORIZ, 12., primary_color)
                ]
                .align_y(Alignment::Center)
                .spacing(3),
                Some(Msg::Select(next)),
                primary_color.scale_alpha(if pal_now.is_light { 0.10 } else { 0.14 }),
                primary_color.scale_alpha(0.36),
                7.
            )
            .padding([3, 7]),
            mini(
                if gold {
                    ic::LOCAL_GAS_STATION
                } else {
                    ic::TOLL
                },
                alt_color,
                22.,
                Some(Msg::Select(if gold {
                    Product::Ron95
                } else {
                    Product::Bullion
                }))
            ),
            mini(
                if self.topmost {
                    ic::PUSH_PIN_FILL
                } else {
                    ic::PUSH_PIN
                },
                if self.topmost {
                    primary_color
                } else {
                    pal_now.muted
                },
                22.,
                Some(Msg::PinPopup)
            ),
            mini(ic::OPEN_IN_NEW, pal_now.muted, 22., Some(Msg::Expand)),
            mini(ic::CLOSE, pal_now.muted, 21., Some(Msg::Popup))
        ]
        .align_y(Alignment::Center)
        .spacing(2);

        let mut list = column![header].spacing(8);
        if let Some((_, r)) = self.quotes.get(&p) {
            let delta = r
                .latest
                .secondary
                .map(|v| fmt(v - r.latest.primary, gold))
                .unwrap_or("—".into());
            let period = match self.period {
                1 => "Ngày",
                7 => "Tuần",
                365 => "Năm",
                _ => "Tháng",
            };
            let spark_well = pal_now
                .base
                .scale_alpha(if pal_now.is_light { 0.72 } else { 0.55 });
            let warning_badge: Option<&'static str> = if self.demo {
                Some("Mẫu")
            } else if time::OffsetDateTime::now_utc().unix_timestamp() - r.checked_at > 900 {
                Some("Chậm")
            } else {
                None
            };
            let mut footer = row![
                label("Chênh ", 10.8, pal_now.muted, false),
                label(
                    format!("{delta} {}", if gold { "tr" } else { "đ" }),
                    10.8,
                    pal_now.fg,
                    true
                ),
                space().width(4),
                btn(
                    label(period, 10., pal_now.muted, true),
                    Some(Msg::Period(match self.period {
                        1 => 7,
                        7 => 30,
                        30 => 365,
                        _ => 1,
                    })),
                    pal_now
                        .base
                        .scale_alpha(if pal_now.is_light { 0.9 } else { 0.65 }),
                    primary_color.scale_alpha(0.32),
                    5.
                )
                .padding([2, 6]),
                spacer(),
            ]
            .spacing(2)
            .align_y(Alignment::Center);
            if let Some(warn) = warning_badge {
                footer = footer.push(
                    surface(
                        label(warn, 9.8, pal_now.yellow, true),
                        pal_now.yellow.scale_alpha(0.14),
                        NONE,
                        4.,
                    )
                    .padding([1, 5]),
                );
                footer = footer.push(space().width(4));
            }
            footer = footer
                .push(label(stamp(r.checked_at, true), 10.5, pal_now.muted, false))
                .push(mini(ic::REFRESH, pal_now.muted, 20., Some(Msg::Refresh)));

            list = list
                .push(self.cells(r, true))
                .push(
                    btn(
                        canvas(Chart {
                            rows: values(r, self.period),
                            gold,
                            small: true,
                        })
                        .width(Fill)
                        .height(Fill),
                        Some(Msg::Expand),
                        spark_well,
                        pal_now.line.scale_alpha(0.65),
                        9.,
                    )
                    .padding([4, 6])
                    .width(Fill)
                    .height(Fill),
                )
                .push(footer);
        } else {
            list = list.push(
                container(
                    column![
                        label(
                            self.failures
                                .get(&p)
                                .cloned()
                                .unwrap_or_else(|| "Đang tải…".into()),
                            12.,
                            pal_now.muted,
                            false
                        ),
                        btn(
                            label("Thử lại", 12., primary_color, true),
                            Some(Msg::Refresh),
                            primary_color.scale_alpha(0.12),
                            primary_color.scale_alpha(0.4),
                            6.
                        )
                        .padding([4, 12])
                    ]
                    .spacing(8)
                    .align_x(Alignment::Center),
                )
                .center(Fill)
                .height(Fill),
            );
        }

        let card_top = if pal_now.is_light {
            Color::WHITE
        } else {
            mix(
                pal_now.strong,
                primary_color,
                if pal_now.has_glow { 0.08 } else { 0.05 },
            )
        };
        let card_bottom = if pal_now.is_light {
            mix(pal_now.base, primary_color, 0.04)
        } else {
            pal_now.base
        };
        let card_border = if pal_now.has_glow {
            primary_color.scale_alpha(0.46)
        } else {
            pal_now.border
        };

        // On Windows 11, DWM clips the frameless popup cleanly with `DWMWCP_ROUND` (8 dip)
        // + smooth native shadow. Match that exact 8px outer radius (unscaled by theme `radius_scale`)
        // so there are zero dark square corner triangles or double-rounded rim artifacts.
        let win_radius: f32 = if cfg!(target_os = "windows") {
            8.0
        } else {
            16.0
        };
        let card = container(list)
            .style(move |_| container::Style {
                background: Some(
                    iced::Gradient::Linear(
                        iced::gradient::Linear::new(iced::Radians(
                            std::f32::consts::FRAC_PI_4 * 3.,
                        ))
                        .add_stop(0.0, card_top)
                        .add_stop(1.0, card_bottom),
                    )
                    .into(),
                ),
                border: Border {
                    color: card_border,
                    width: 1.0,
                    radius: win_radius.into(),
                },
                ..Default::default()
            })
            .width(Fill)
            .height(Fill)
            .padding([10, 12]);
        let unscaled_for_overlay = win_radius / pal_now.radius_scale.max(0.5);
        let decorated = material::decorate_material(card, unscaled_for_overlay, true, 0.85);
        if cfg!(target_os = "windows") {
            // Paint window backdrop with `card_bottom` under the 8px card so DWM's 8px rounded clip
            // blends seamlessly at the corners even on Windows 10 or fractional DPI scaling.
            container(decorated)
                .style(move |_| container::Style {
                    background: Some(card_bottom.into()),
                    ..Default::default()
                })
                .width(Fill)
                .height(Fill)
                .into()
        } else {
            decorated
        }
    }
}
struct Chart<'a> {
    rows: &'a [(String, Price)],
    gold: bool,
    small: bool,
}

impl canvas::Program<Msg> for Chart<'_> {
    type State = ();
    fn draw(
        &self,
        _: &(),
        renderer: &Renderer,
        _: &Theme,
        bounds: Rectangle,
        cursor: mouse::Cursor,
    ) -> Vec<canvas::Geometry> {
        let mut f = canvas::Frame::new(renderer, bounds.size());
        let rows = self.rows;
        if rows.is_empty() {
            return vec![];
        }
        let factor = if self.gold { 1e6 } else { 1. };
        let mut min = f64::INFINITY;
        let mut max = f64::NEG_INFINITY;
        for (_, p) in rows {
            for n in [Some(p.primary), p.secondary].into_iter().flatten() {
                min = min.min(n as f64 / factor);
                max = max.max(n as f64 / factor)
            }
        }
        let (bottom, top, stride) = limits(min, max, self.gold, self.small);
        let timeline = Timeline::new(rows);
        let (left, right, y0, y1) = if self.small {
            (11., f.width() - 13., 9., f.height() - 9.)
        } else {
            (20., f.width() - 56., 26., f.height() - 43.)
        };
        if right <= left || y1 <= y0 {
            return vec![];
        }
        let x = |i| left + timeline.ratio(i) * (right - left);
        let y = |v: f64| y0 + (y1 - y0) * ((top - v) / (top - bottom)) as f32;
        let txt = |content: String, x, y, c| canvas::Text {
            content,
            position: Point::new(x, y),
            color: c,
            size: 12.5.into(),
            font: face(false),
            ..Default::default()
        };
        if !self.small {
            for n in 0..=((top - bottom) / stride).round() as i32 {
                let price = bottom + n as f64 * stride;
                let h = y(price);
                let path = canvas::Path::line(Point::new(left, h), Point::new(right, h));
                let mut pen = canvas::Stroke::default().with_color(pal().line.scale_alpha(0.52));
                if n > 0 {
                    pen.line_dash = canvas::LineDash {
                        segments: &[3., 3.],
                        offset: 0,
                    }
                }
                f.stroke(&path, pen);
                let value = if self.gold {
                    let s = format!("{price:.2}").replace('.', ",");
                    s.strip_suffix('0').unwrap_or(&s).to_string()
                } else {
                    format_number(price as i64)
                };
                f.fill_text(txt(value, right + 11., h - 7., pal().muted));
            }
            let n = (rows.len() - 1).min(6).min(((right - left) / 68.) as usize);
            for i in 0..=n {
                let ratio = if n > 0 { i as f32 / n as f32 } else { 0.5 };
                let t = timeline.tick(ratio);
                let len = t.len() as f32 * 6.4;
                let xpos =
                    (left + (right - left) * ratio - len * 0.5).clamp(12., (right - len).max(12.));
                f.fill_text(txt(t, xpos, y1 + 15., pal().muted));
            }
        }
        let p_now = pal();
        let (solid, dashes) = (
            active_accent(self.gold, p_now),
            secondary_accent(self.gold, p_now),
        );
        // One path per uninterrupted series keeps the dash pattern continuous.
        let mut start = 0;
        while start < rows.len() {
            let mut end = start;
            while end + 1 < rows.len()
                && (self.small || timeline.continuous(end + 1))
                && rows[end].1.secondary.is_some() == rows[end + 1].1.secondary.is_some()
            {
                end += 1
            }
            let points = |secondary: bool| {
                let mut path: Vec<Point> = Vec::with_capacity(2 * (end - start + 1));
                for (i, (_, p)) in rows.iter().enumerate().take(end + 1).skip(start) {
                    let value = if secondary {
                        p.secondary.unwrap_or(p.primary)
                    } else {
                        p.primary
                    };
                    if !timeline.daily
                        && !self.small
                        && let Some(prev) = path.last()
                    {
                        path.push(Point::new(x(i), prev.y))
                    }
                    path.push(Point::new(x(i), y(value as f64 / factor)));
                }
                path
            };
            let has_pair = rows[start].1.secondary.is_some();
            let first = points(self.gold && has_pair);
            let second = has_pair.then(|| points(!self.gold));
            if end > start {
                let band = canvas::Path::new(|b| {
                    b.move_to(first[0]);
                    for &p in &first[1..] {
                        b.line_to(p)
                    }
                    if let Some(low) = &second {
                        for &p in low.iter().rev() {
                            b.line_to(p)
                        }
                    } else {
                        b.line_to(Point::new(x(end), y1));
                        b.line_to(Point::new(x(start), y1))
                    }
                    b.close()
                });
                let shade =
                    canvas::gradient::Linear::new(Point::new(left, y0), Point::new(left, y1))
                        .add_stop(0., solid.scale_alpha(if self.small { 0.20 } else { 0.16 }))
                        .add_stop(
                            1.,
                            dashes.scale_alpha(if !has_pair {
                                0.
                            } else if self.small {
                                0.08
                            } else {
                                0.04
                            }),
                        );
                f.fill(&band, shade);
            }
            for (line, color, dashed) in [
                (Some(&first), solid, false),
                (second.as_ref(), dashes, true),
            ] {
                let Some(line) = line else { continue };
                let mut pen = canvas::Stroke::default()
                    .with_color(if self.small && dashed {
                        color.scale_alpha(0.72)
                    } else {
                        color
                    })
                    .with_line_join(canvas::LineJoin::Round)
                    .with_line_cap(canvas::LineCap::Round)
                    .with_width(match (self.small, dashed) {
                        (true, true) => 1.4,
                        (true, false) => 2.,
                        (false, true) => 2.1,
                        _ => 2.5,
                    });
                if dashed {
                    pen.line_dash = canvas::LineDash {
                        segments: if self.small { &[4., 3.] } else { &[5.5, 3.5] },
                        offset: 0,
                    };
                }
                if start < end {
                    f.stroke(
                        &canvas::Path::new(|b| {
                            b.move_to(line[0]);
                            for &p in &line[1..] {
                                b.line_to(p)
                            }
                        }),
                        pen,
                    );
                }
                if (start == end || end + 1 == rows.len()) && (!self.small || !dashed) {
                    let p = line[line.len() - 1];
                    if end + 1 == rows.len() {
                        f.fill(
                            &canvas::Path::circle(p, if self.small { 5. } else { 8.5 }),
                            color.scale_alpha(0.22),
                        );
                    }
                    if !self.small {
                        f.fill(&canvas::Path::circle(p, 5.3), pal().panel)
                    }
                    f.fill(
                        &canvas::Path::circle(p, if self.small { 2.7 } else { 3.6 }),
                        color,
                    );
                }
            }
            start = end + 1;
        }
        if !self.small
            && let Some(pos) = cursor.position_in(bounds)
            && pos.x >= left
            && pos.x <= right
        {
            let i = (0..rows.len())
                .min_by(|&i, &j| (x(i) - pos.x).abs().total_cmp(&(x(j) - pos.x).abs()))
                .unwrap();
            let (date, price) = &rows[i];
            let mut cross = canvas::Stroke::default().with_color(pal().muted.scale_alpha(0.7));
            cross.line_dash = canvas::LineDash {
                segments: &[3., 3.],
                offset: 0,
            };
            f.stroke(
                &canvas::Path::line(Point::new(x(i), y0), Point::new(x(i), y1)),
                cross,
            );
            let tip = format!(
                "{}    {}    {}",
                day(date),
                fmt(price.primary, self.gold),
                price
                    .secondary
                    .map(|p| fmt(p, self.gold))
                    .unwrap_or_default()
            );
            f.fill_text(txt(tip, x(i).min(right - 175.).max(left), 6., pal().fg))
        } else if !self.small && rows.len() > 1 {
            let extremes = rows.iter().enumerate().map(|(i, (_, p))| {
                (
                    i,
                    if self.gold {
                        p.secondary.unwrap_or(p.primary)
                    } else {
                        p.primary
                    },
                )
            });
            let (lo, hi) = extremes
                .clone()
                .fold(((0, i64::MAX), (0, i64::MIN)), |(lo, hi), v| {
                    (
                        if v.1 < lo.1 { v } else { lo },
                        if v.1 >= hi.1 { v } else { hi },
                    )
                });
            if lo.1 != hi.1 {
                for (arrow, (i, value), dy) in [("▼", lo, 6.), ("▲", hi, -25.)] {
                    let t = if self.gold {
                        format!("{:.1}", value as f64 / factor).replace('.', ",")
                    } else {
                        format_number(value)
                    };
                    let t = format!("{arrow} {t}");
                    let w = t.chars().count() as f32 * 6.5 + 9.;
                    let cx = x(i).min(right - w).max(left);
                    let cy = (y(value as f64 / factor) + dy).clamp(2., y1 - 19.);
                    let badge = canvas::Path::rounded_rectangle(
                        Point::new(cx, cy),
                        Size::new(w, 18.),
                        4_f32.into(),
                    );
                    f.fill(&badge, pal().panel);
                    f.stroke(
                        &badge,
                        canvas::Stroke::default().with_color(solid.scale_alpha(0.6)),
                    );
                    let mut tag = txt(t, cx + 4., cy + 2., pal().fg);
                    tag.size = 10.5.into();
                    tag.font = face(true);
                    f.fill_text(tag);
                }
            }
        }
        vec![f.into_geometry()]
    }
}

// Use elapsed time rather than the row index so gaps remain visible.
struct Timeline {
    at: Vec<i32>,
    daily: bool,
}
impl Timeline {
    fn new(rows: &[(String, Price)]) -> Self {
        let daily = rows.first().is_some_and(|r| r.0.contains('-'));
        let parse = |s: &str| -> Option<i32> {
            if daily {
                let mut parts = s.split('-');
                let (y, m, d) = (
                    parts.next()?.parse().ok()?,
                    parts.next()?.parse::<u8>().ok()?,
                    parts.next()?.parse().ok()?,
                );
                Some(
                    time::Date::from_calendar_date(y, time::Month::try_from(m).ok()?, d)
                        .ok()?
                        .to_julian_day(),
                )
            } else {
                let (h, m) = s.split_once(':')?;
                let t = time::Time::from_hms(h.parse().ok()?, m.parse().ok()?, 0).ok()?;
                Some(t.hour() as i32 * 60 + t.minute() as i32)
            }
        };
        let mut at = Vec::with_capacity(rows.len());
        for (s, _) in rows {
            let previous = at.last().copied().unwrap_or(0);
            let mut v = parse(s).unwrap_or(previous + 1);
            if !daily && v < previous % 1440 {
                v += 1440;
            }
            if !daily {
                v += (previous / 1440) * 1440;
            }
            at.push(v.max(previous));
        }
        Self { at, daily }
    }
    fn ratio(&self, i: usize) -> f32 {
        let duration = self.at[self.at.len() - 1] - self.at[0];
        if duration == 0 {
            0.5
        } else {
            (self.at[i] - self.at[0]) as f32 / duration as f32
        }
    }
    fn continuous(&self, i: usize) -> bool {
        i > 0 && self.at[i] - self.at[i - 1] <= if self.daily { 1 } else { 15 }
    }
    fn tick(&self, ratio: f32) -> String {
        let duration = self.at[self.at.len() - 1] - self.at[0];
        let value = self.at[0] + (duration as f32 * ratio).floor() as i32;
        if !self.daily {
            return format!("{:02}:{:02}", value / 60 % 24, value % 60);
        }
        let Ok(d) = time::Date::from_julian_day(value) else {
            return String::new();
        };
        if duration > 90 {
            format!("{:02}/{}", d.month() as u8, d.year())
        } else {
            format!("{:02}/{:02}", d.day(), d.month() as u8)
        }
    }
}

fn limits(min: f64, max: f64, gold: bool, small: bool) -> (f64, f64, f64) {
    let pad = ((max - min) * if small { 0.12 } else { 0.045 }).max(if gold { 0.01 } else { 150. });
    if small {
        return (min - pad, max + pad, 1.);
    }
    let rough = (max - min + 2. * pad) / 5.;
    let scale = 10f64.powf(rough.log10().floor());
    let stride = [1., 2., 2.5, 5., 10.]
        .into_iter()
        .map(|n| n * scale)
        .find(|s| *s >= rough)
        .unwrap_or(rough);
    (
        ((min - pad) / stride).floor() * stride,
        ((max + pad) / stride).ceil() * stride,
        stride,
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    fn clock(values: &[&str]) -> Timeline {
        Timeline::new(
            &values
                .iter()
                .map(|s| {
                    (
                        s.to_string(),
                        Price {
                            primary: 1,
                            secondary: None,
                        },
                    )
                })
                .collect::<Vec<_>>(),
        )
    }
    #[test]
    fn do_not_connect_missing_quotes() {
        let daily = clock(&["2024-02-28", "2024-02-29", "2024-03-02"]);
        assert!(daily.continuous(1));
        assert!(!daily.continuous(2));
        assert!((daily.ratio(1) - 1. / 3.).abs() < 0.0001);
        assert_eq!(daily.tick(1.), "02/03");
        let minute = clock(&["23:55", "00:10", "00:26"]);
        assert!(minute.continuous(1));
        assert!(!minute.continuous(2));
        assert_eq!(minute.tick(1.), "00:26");
        assert_eq!(clock(&["12:30"]).ratio(0), 0.5);
    }
    #[test]
    fn chart_scale_reserves_space_for_both_series() {
        assert_eq!(limits(130.55, 136., true, false), (130., 138., 2.));
        let (low, high, _) = limits(132., 132., true, true);
        assert!(low < 132. && high > 132.);
    }
}
