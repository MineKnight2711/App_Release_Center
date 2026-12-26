use super::*;
use amc_core::market::{PRODUCTS, Price, format_number};
use iced::widget::{column, mouse_area};
const GOLD: Color = iced::color!(0xffc343);
const GOLD_BG: Color = iced::color!(0x38352e);
const GOLD_LINE: Color = iced::color!(0x9e7c32);
const SUB: Color = iced::color!(0x161a22);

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
fn segment<'a>(glyph: char, name: &str, on: bool, msg: Msg) -> El<'a> {
    btn(
        row![
            icon(glyph, 14., if on { GOLD } else { MUTED }),
            label(name, 12.5, if on { FG } else { MUTED }, on)
        ]
        .spacing(7)
        .align_y(Alignment::Center),
        Some(msg),
        if on { GOLD_BG } else { NONE },
        if on { GOLD_LINE } else { NONE },
        8.,
    )
    .padding([8, 12])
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
    primary: bool,
    value: Option<i64>,
    base: Option<i64>,
    gold: bool,
    small: bool,
) -> El<'a> {
    let bg = if primary {
        STRONG
    } else {
        iced::color!(0x303237)
    };
    let border = if primary { LINE } else { GOLD_LINE };
    let color = if primary { INFO } else { GOLD };
    let price = value.map(|v| fmt(v, gold)).unwrap_or("—".into());
    let diff = value.zip(base).map(|(a, b)| (change(a, b), a - b));
    let (pct, delta) = diff.unwrap_or(("—".into(), 0));
    let trend = if delta < 0 {
        iced::color!(0xe5556e)
    } else {
        GREEN
    };
    let content = if small {
        column![
            row![
                label("●", 9., color, true),
                label(name, 11., MUTED, false),
                spacer(),
                label(pct, 10., trend, true)
            ]
            .align_y(Alignment::Center)
            .spacing(4),
            label(price, 20., if primary { FG } else { GOLD }, true)
        ]
        .spacing(2)
    } else {
        column![
            row![
                label(if primary { "• • •" } else { "━━" }, 12., color, true),
                label(name, 13., MUTED, false)
            ]
            .spacing(8)
            .align_y(Alignment::Center),
            label(
                price,
                36.,
                if primary { FG } else { iced::color!(0xf0e1b7) },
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
                    trend.scale_alpha(0.15),
                    trend.scale_alpha(0.6),
                    5.
                )
                .padding([4, 8]),
                label(
                    format!(
                        "{}{} {}",
                        if delta > 0 { "+" } else { "" },
                        fmt(delta, gold),
                        if gold { "tr" } else { "đ" }
                    ),
                    12.,
                    MUTED,
                    false
                )
            ]
            .spacing(7)
            .align_y(Alignment::Center)
        ]
        .spacing(4)
    };
    surface(content, bg, border, if small { 10. } else { 14. })
        .width(Length::FillPortion(if small { 1 } else { 12 }))
        .height(if small { 55 } else { 121 })
        .padding(if small { 9 } else { 14 })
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
            cells = cells.push(
                surface(
                    column![
                        row![
                            label("Chênh lệch", 13., MUTED, false),
                            spacer(),
                            surface(label(pct, 10., MUTED, false), SUB, NONE, 5.).padding([3, 6])
                        ],
                        label(spread, 25., FG, true),
                        gap(4.),
                        row![
                            label(format!("Thấp {}", fmt(low, gold)), 11., MUTED, false),
                            spacer(),
                            label(format!("Cao {}", fmt(high, gold)), 11., MUTED, false)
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
                        .style(|_| iced::widget::progress_bar::Style {
                            background: HIGH.into(),
                            bar: GOLD.into(),
                            border: edge(NONE, 4.)
                        })
                    ]
                    .spacing(4),
                    iced::color!(0x1e2430),
                    LINE,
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
        let group = surface(
            row![
                segment(ic::TOLL, "Vàng", gold, Msg::Select(Product::Bullion)),
                segment(
                    ic::LOCAL_GAS_STATION,
                    "Xăng dầu",
                    !gold,
                    Msg::Select(Product::Ron95)
                )
            ]
            .spacing(4),
            BASE,
            LINE,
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
                    GOLD
                ))
                .center(40),
                GOLD_BG,
                GOLD_LINE,
                12.
            ),
            column![
                label(
                    if gold {
                        "Giá vàng"
                    } else {
                        "Giá xăng dầu"
                    },
                    17.,
                    FG,
                    true
                ),
                label(subtitle, 12., MUTED, false)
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
                        MUTED
                    ),
                    label("Widget", 12., MUTED, true),
                    surface(
                        label(
                            if self.shown { "● BẬT" } else { "● TẮT" },
                            10.,
                            if self.shown { GREEN } else { MUTED },
                            true
                        ),
                        BASE,
                        LINE,
                        10.
                    )
                    .padding([2, 7])
                ]
                .spacing(6)
                .align_y(Alignment::Center),
                self.quotes.contains_key(&p).then_some(Msg::Popup),
                STRONG,
                LINE,
                9.
            )
            .padding([9, 12]),
            btn(
                container(icon(ic::CLOSE, 19., MUTED)).center(38),
                Some(Msg::CloseTool),
                STRONG,
                LINE,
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
                Msg::Select(product),
            ))
        }
        let categories = row![
            surface(choices, BASE, LINE, 10.).padding(3),
            spacer(),
            label(
                if gold {
                    "SJC 99,99% · Triệu đ/lượng"
                } else {
                    "Petrolimex · Đ/lít"
                },
                12.,
                MUTED,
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
                        label(name, 12.5, if on { FG } else { MUTED }, on),
                        Some(Msg::Period(n)),
                        if on { HIGH } else { NONE },
                        if on { BORDER } else { NONE },
                        8.,
                    )
                    .padding([8, 14]),
                )
            }
            list = list.push(self.cells(r, false)).push(
                row![
                    surface(
                        row![
                            icon(ic::CALENDAR_TODAY, 14., MUTED),
                            label(date, 12., MUTED, false)
                        ]
                        .spacing(6),
                        SUB,
                        LINE,
                        8.
                    )
                    .padding([6, 10]),
                    spacer(),
                    surface(choices, BASE, LINE, 10.).padding(3)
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
                    .height(221),
                    SUB,
                    LINE,
                    13.,
                )
                .width(Fill),
            );
            list = list.push(
                row![
                    icon(ic::PUBLIC, 14., MUTED),
                    label(
                        if gold {
                            "Vàng.Today"
                        } else {
                            "Giá xăng hôm nay"
                        },
                        12.,
                        MUTED,
                        false
                    ),
                    spacer(),
                    self.status(r),
                    spacer(),
                    icon(ic::SCHEDULE, 14., MUTED),
                    label(stamp(r.checked_at, false), 12., MUTED, false),
                    mini(ic::REFRESH, MUTED, 31., Some(Msg::Refresh))
                ]
                .spacing(6)
                .align_y(Alignment::Center),
            );
        } else if self.token.is_empty() && !self.demo {
            list = list.push(
                row![
                    line("Đăng nhập AMC để xem giá và mở widget."),
                    action("Đăng nhập", Msg::Go(Account))
                ]
                .spacing(12)
                .align_y(Alignment::Center),
            )
        } else if self.loading.contains(&p) {
            list = list.push(line("Đang tải giá…"))
        } else {
            list = list.push(action("Tải lại", Msg::Refresh))
        }
        let panel = surface(list, iced::color!(0x1a1f28), LINE, 12.)
            .padding([12, 24])
            .max_width(1080)
            .width(Fill);
        scrolling(container(panel).padding(14).center_x(Fill))
            .height(Fill)
            .into()
    }
    fn status(&self, r: &Report) -> El<'_> {
        let (msg, c) = if self.demo {
            ("Dữ liệu mẫu", YELLOW)
        } else if self.loading.contains(&self.product) {
            ("Đang tải", MUTED)
        } else if time::OffsetDateTime::now_utc().unix_timestamp() - r.checked_at > 900 {
            ("Dữ liệu chậm", YELLOW)
        } else {
            ("Đã cập nhật", GREEN)
        };
        surface(
            label(msg, 10.5, c, true),
            c.scale_alpha(0.1),
            c.scale_alpha(0.4),
            8.,
        )
        .padding([3, 6])
        .into()
    }
    pub(super) fn widget(&self) -> El<'_> {
        let p = self.product;
        let gold = p.is_gold();
        let next = if gold {
            if p == Product::Bullion {
                Product::Ring
            } else {
                Product::Bullion
            }
        } else {
            PRODUCTS[2 + (PRODUCTS.iter().position(|&x| x == p).unwrap() - 1) % 4]
        };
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
                            GOLD
                        ))
                        .center(24),
                        GOLD_BG,
                        GOLD_LINE,
                        7.
                    ),
                    label(if gold { "Vàng SJC" } else { "Xăng dầu" }, 12., FG, true)
                ]
                .align_y(Alignment::Center)
                .spacing(5)
            )
            .on_press(Msg::DragPopup),
            spacer(),
            btn(
                row![
                    label(
                        if p == Product::Bullion {
                            "Miếng SJC"
                        } else {
                            p.label()
                        },
                        10.5,
                        FG,
                        true
                    ),
                    icon(ic::SWAP_HORIZ, 12., GOLD)
                ]
                .spacing(3),
                Some(Msg::Select(next)),
                GOLD_BG,
                GOLD_LINE,
                6.
            )
            .padding([5, 7]),
            mini(
                if gold {
                    ic::LOCAL_GAS_STATION
                } else {
                    ic::TOLL
                },
                GREEN,
                22.,
                Some(Msg::Select(if gold {
                    Product::Ron95
                } else {
                    Product::Bullion
                }))
            ),
            mini(
                ic::PUSH_PIN_FILL,
                if self.topmost { GOLD } else { MUTED },
                22.,
                Some(Msg::PinPopup)
            ),
            mini(ic::OPEN_IN_NEW, MUTED, 22., Some(Msg::Expand)),
            mini(ic::CLOSE, MUTED, 20., Some(Msg::Popup))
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
                        .height(44),
                        Some(Msg::Expand),
                        SUB,
                        LINE,
                        8.,
                    )
                    .width(Fill),
                )
                .push(
                    row![
                        label(format!("Chênh {delta}"), 10.5, FG, false),
                        btn(
                            label(period, 10., MUTED, true),
                            Some(Msg::Period(match self.period {
                                1 => 7,
                                7 => 30,
                                30 => 365,
                                _ => 1,
                            })),
                            SUB,
                            LINE,
                            4.
                        )
                        .padding([3, 5]),
                        spacer(),
                        self.status(r),
                        label(stamp(r.checked_at, true), 10.5, MUTED, false),
                        mini(ic::REFRESH, MUTED, 20., Some(Msg::Refresh))
                    ]
                    .spacing(4)
                    .align_y(Alignment::Center),
                );
        } else {
            list = list
                .push(line(
                    self.failures.get(&p).cloned().unwrap_or("Đang tải…".into()),
                ))
                .push(action("Tải lại", Msg::Refresh))
        }
        surface(list, iced::color!(0x1e232c), BORDER, 13.)
            .width(Fill)
            .height(Fill)
            .padding([11, 14])
            .into()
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
        let rough = ((max - min) / 3.).max(if self.gold { 0.01 } else { 1. });
        let step = 10f64.powf(rough.log10().floor());
        let stride = [1., 2., 2.5, 5., 10.]
            .into_iter()
            .map(|s| s * step)
            .find(|s| *s >= rough)
            .unwrap_or(rough);
        let bottom = (min / stride).floor() * stride;
        let top = ((max / stride).floor() + 1.) * stride;
        let (left, right, y0, y1) = if self.small {
            (10., f.width() - 10., 7., f.height() - 7.)
        } else {
            (20., f.width() - 56., 26., f.height() - 43.)
        };
        let x = |i| left + i as f32 * (right - left) / (rows.len() - 1).max(1) as f32;
        let y = |v: f64| y0 + (y1 - y0) * ((top - v) / (top - bottom)) as f32;
        let txt = |content: String, x, y, c| canvas::Text {
            content,
            position: Point::new(x, y),
            color: c,
            size: 11.5.into(),
            font: face(false),
            ..Default::default()
        };
        if !self.small {
            for n in 0..=((top - bottom) / stride).round() as i32 {
                let price = bottom + n as f64 * stride;
                let h = y(price);
                let path = canvas::Path::line(Point::new(left, h), Point::new(right, h));
                f.stroke(
                    &path,
                    canvas::Stroke::default().with_color(LINE.scale_alpha(0.6)),
                );
                f.fill_text(txt(
                    if self.gold {
                        format!("{price:.1}").replace('.', ",")
                    } else {
                        format_number(price as i64)
                    },
                    right + 10.,
                    h - 7.,
                    MUTED,
                ))
            }
            let ticks = rows.len().min(7);
            for i in 0..ticks {
                let idx = i * (rows.len() - 1) / (ticks - 1).max(1);
                f.fill_text(txt(day(&rows[idx].0), x(idx) - 13., y1 + 15., MUTED))
            }
        }
        for (second, color) in [(false, INFO), (true, GOLD)] {
            let mut previous = None;
            let mut last = None;
            for (i, (_, p)) in rows.iter().enumerate() {
                let Some(amount) = (if second { p.secondary } else { Some(p.primary) }) else {
                    previous = None;
                    continue;
                };
                let pt = Point::new(x(i), y(amount as f64 / factor));
                if let Some(start) = previous {
                    let mut stroke = canvas::Stroke::default()
                        .with_width(if self.small { 1.6 } else { 2.3 })
                        .with_color(color);
                    if !second {
                        stroke.line_dash = canvas::LineDash {
                            segments: &[6., 3.],
                            offset: 0,
                        }
                    }
                    f.stroke(&canvas::Path::line(start, pt), stroke);
                }
                previous = Some(pt);
                last = Some(pt);
            }
            if let Some(pt) = last
                && (!self.small || second)
            {
                f.fill(
                    &canvas::Path::circle(pt, if self.small { 5. } else { 8. }),
                    color.scale_alpha(0.2),
                );
                f.fill(&canvas::Path::circle(pt, 3.5), color);
            }
        }
        if !self.small
            && let Some(pos) = cursor.position_in(bounds)
            && pos.x >= left
            && pos.x <= right
        {
            let i = (((pos.x - left) / (right - left)) * (rows.len() - 1) as f32).round() as usize;
            let (date, price) = &rows[i];
            f.stroke(
                &canvas::Path::line(Point::new(x(i), y0), Point::new(x(i), y1)),
                canvas::Stroke::default().with_color(MUTED),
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
            f.fill_text(txt(tip, x(i).min(right - 175.), 6., FG))
        }
        vec![f.into_geometry()]
    }
}
