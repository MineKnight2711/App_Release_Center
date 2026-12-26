use super::*;
use iced::widget::column;

fn small<'a>(symbol: char, title: &str, msg: Msg, main: bool) -> El<'a> {
    let color = if main { BASE } else { FG };
    btn(
        row![icon(symbol, 15., color), label(title, 12., color, true)]
            .spacing(7)
            .align_y(Alignment::Center),
        Some(msg),
        if main { BLUE } else { STRONG },
        LINE,
        7.,
    )
    .padding([8, 13])
    .into()
}
impl App {
    pub(super) fn developer(&self) -> El<'_> {
        match self.page {
            Bundle => self.bundle_view(),
            Git => self.git_view(),
            Http => self.http_view(),
            Monitor => self.monitor(),
            _ => unreachable!(),
        }
    }
    fn developer_input(&self, key: Field, hint: &str) -> El<'_> {
        text_input(hint, self.value(key))
            .secure(key == Field::Bearer)
            .on_input(move |v| Msg::Type(key, v))
            .size(13)
            .padding(11)
            .style(entry_style)
            .into()
    }
    fn result(&self, page: Page, empty: &str) -> El<'_> {
        if self.busy(page) {
            return container(label("Đang xử lý…", 13., MUTED, false))
                .center(Fill)
                .into();
        }
        if let Some(v) = self.output.get(&page) {
            let display = &v[..v.floor_char_boundary(32000)];
            return scrolling(label(display, 12., FG, false).font(Font::MONOSPACE))
                .height(Fill)
                .width(Fill)
                .into();
        }
        container(
            column![
                icon(ic::TERMINAL, 31., FAINT),
                label(empty, 12., MUTED, false)
            ]
            .align_x(Alignment::Center)
            .spacing(14),
        )
        .center(Fill)
        .into()
    }
    fn bundle_view(&self) -> El<'_> {
        let title = surface(
            row![
                label("Kiểm tra AAB", 15., FG, true),
                spacer(),
                mini(ic::CLOSE, MUTED, 32., Some(Msg::CloseTool))
            ]
            .align_y(Alignment::Center),
            PANEL,
            LINE,
            0.,
        )
        .padding([11, 16]);
        let picker = surface(
            column![
                icon(ic::ARCHIVE, 32., BORDER),
                label("Kéo file .aab vào đây", 13., FG, true),
                label(
                    "Đọc tại chỗ, không giải nén ra đĩa, không gửi đi đâu.",
                    12.,
                    MUTED,
                    false
                ),
                gap(5.),
                small(ic::FOLDER, "Chọn file…", Msg::PickFile(Bundle), true)
            ]
            .spacing(10)
            .align_x(Alignment::Center),
            STRONG,
            LINE,
            9.,
        )
        .padding(21)
        .width(Fill);
        let left = column![
            picker,
            surface(
                column![
                    label("LỊCH SỬ", 11., MUTED, true),
                    label(
                        if self.output.contains_key(&Bundle) {
                            "Kết quả gần nhất"
                        } else {
                            "Chưa kiểm file nào."
                        },
                        12.,
                        MUTED,
                        false
                    )
                ]
                .spacing(9),
                STRONG,
                LINE,
                8.
            )
            .padding(14)
            .width(Fill),
            small(ic::FACT_CHECK, "SHA-256", Msg::Go(Hash), false)
        ]
        .spacing(16)
        .width(306);
        let right: El = if self.busy(Bundle) || self.output.contains_key(&Bundle) {
            surface(
                column![
                    row![
                        heading(ic::FACT_CHECK, "Kiểm tra AAB"),
                        spacer(),
                        mini(ic::COPY, MUTED, 24., Some(Msg::Copy))
                    ],
                    self.result(Bundle, "")
                ]
                .spacing(16),
                PANEL,
                LINE,
                10.,
            )
            .padding(20)
            .height(Fill)
            .width(Fill)
            .into()
        } else {
            let mut content =
                column![label("Thả một AAB bên trái để bắt đầu", 15., FG, true)].spacing(18);
            for (glyph, title, detail) in [
                (
                    ic::TASK_ALT,
                    "Cấu trúc gói",
                    "Đọc BundleConfig.pb và AndroidManifest.xml trong gói.",
                ),
                (
                    ic::KEY,
                    "Đường dẫn",
                    "Kiểm tra đường dẫn bất thường trong danh mục tệp.",
                ),
                (
                    ic::PLAY_CIRCLE_OUTLINE,
                    "Thư viện native",
                    "Thống kê dung lượng theo thư mục và các tệp .so.",
                ),
            ] {
                content = content.push(
                    row![
                        icon(glyph, 18., BLUE),
                        column![
                            label(title, 13., FG, true),
                            label(detail, 12., MUTED, false)
                        ]
                        .spacing(2)
                    ]
                    .spacing(14),
                )
            }
            surface(content, STRONG, LINE, 10.)
                .padding(22)
                .width(Fill)
                .into()
        };
        column![
            title,
            container(row![left, right].spacing(16))
                .padding(16)
                .height(Fill)
        ]
        .into()
    }
    fn git_view(&self) -> El<'_> {
        const GROUPS: [&str; 6] = [
            "Mọi nhóm",
            "Mobile App",
            "Mini App",
            "Kiosk",
            "Legacy",
            "Extended",
        ];
        const MAINTAIN: [&str; 4] = ["Chưa xác định", "Còn maintain", "Tạm dừng", "Đã shutdown"];
        const DEPLOYMENT: [&str; 3] = ["Chưa xác định", "Đã triển khai", "Chưa triển khai"];
        let deployed = |i: usize| match self.repo_status[i][1] {
            0 if repos::REPOS[i].deployed => 1,
            v => v,
        };
        let count = (0..repos::REPOS.len())
            .filter(|&i| deployed(i) == 1)
            .count();
        let title = row![
            heading(ic::ACCOUNT_TREE, "Git Manager"),
            label(
                format!("21 repo · {} local", self.board.recents.len()),
                11.,
                INFO,
                false
            ),
            spacer(),
            small(ic::FOLDER, "Liên kết thư mục", Msg::Pick, false),
            mini(ic::REFRESH, MUTED, 32., Some(Msg::Git(0)))
        ]
        .spacing(12)
        .align_y(Alignment::Center);
        let mut repos =
            column![self.developer_input(Field::RepoSearch, "Tìm repo, owner, đường dẫn…")]
                .spacing(9);
        let mut chips = Row::new().spacing(7);
        for (index, name) in [
            format!("Đã triển khai ({count})"),
            "Còn maintain".into(),
            "Tạm dừng".into(),
            "Đã shutdown".into(),
        ]
        .into_iter()
        .enumerate()
        {
            let active = if index == 0 {
                self.deployed_only
            } else {
                self.git_filter[1] == index
            };
            chips = chips.push(
                btn(
                    label(name, 12., if active { BLUE } else { MUTED }, false),
                    Some(if index == 0 {
                        Msg::Deployed
                    } else {
                        Msg::MaintenanceFilter(index)
                    }),
                    if active { HIGH } else { PANEL },
                    if active { BLUE } else { BORDER },
                    7.,
                )
                .padding([6, 10]),
            );
        }
        let selector = |name: &str, msg: Msg| {
            btn(
                row![
                    label(name, 11.5, FG, true),
                    spacer(),
                    icon(ic::KEYBOARD_ARROW_DOWN, 14., MUTED)
                ]
                .align_y(Alignment::Center),
                Some(msg),
                PANEL,
                LINE,
                7.,
            )
            .width(Fill)
            .padding([8, 10])
        };
        repos = repos.push(chips.wrap()).push(
            row![
                selector(GROUPS[self.git_filter[0]], Msg::GitFilter(0)),
                selector(
                    [
                        "Tất cả nguồn",
                        "Đã triển khai",
                        "Chưa triển khai",
                        "Chưa xác định"
                    ][self.git_filter[2]],
                    Msg::GitFilter(2)
                )
            ]
            .spacing(6),
        );
        let filter = self.value(Field::RepoSearch).to_lowercase();
        for (index, repo) in repos::REPOS.iter().enumerate() {
            if self.deployed_only && deployed(index) != 1
                || (self.git_filter[0] != 0 && repo.group != GROUPS[self.git_filter[0]])
                || (self.git_filter[1] != 0 && self.repo_status[index][0] != self.git_filter[1])
                || (self.git_filter[2] != 0 && self.git_filter[2] % 3 != deployed(index))
                || !format!("{} {} {}", repo.name, repo.group, repo.url)
                    .to_lowercase()
                    .contains(&filter)
            {
                continue;
            }
            let selected = self.repo == Some(index);
            repos = repos.push(
                btn(
                    column![
                        row![
                            label(repo.name, 13., FG, true),
                            spacer(),
                            label(repo.group, 11., MUTED, false)
                        ],
                        label(
                            repo.url.trim_start_matches("https://github.com/"),
                            11.,
                            MUTED,
                            false
                        ),
                        label(
                            if self.repo_status[index][0] == 0 {
                                DEPLOYMENT[deployed(index)]
                            } else {
                                MAINTAIN[self.repo_status[index][0]]
                            },
                            10.,
                            MUTED,
                            false
                        )
                    ]
                    .spacing(5),
                    Some(Msg::SelectRepo(index)),
                    if selected { HIGH } else { PANEL },
                    if selected { BLUE } else { LINE },
                    8.,
                )
                .padding(11)
                .width(Fill),
            )
        }
        for root in self.board.recents.iter().filter(|p| {
            p.to_string_lossy().to_lowercase().contains(&filter)
                && self.git_filter == [0; 3]
                && !self.deployed_only
        }) {
            let selected = self.project.as_ref().is_some_and(|p| &p.path == root);
            repos = repos.push(
                btn(
                    column![
                        label(
                            root.file_name()
                                .unwrap_or_default()
                                .to_string_lossy()
                                .into_owned(),
                            13.,
                            FG,
                            true
                        ),
                        label(root.display().to_string(), 11., MUTED, false)
                    ]
                    .spacing(3),
                    Some(Msg::Open(root.clone())),
                    if selected { HIGH } else { PANEL },
                    if selected { BLUE } else { LINE },
                    8.,
                )
                .padding(12)
                .width(Fill),
            )
        }
        let side = surface(scrolling(repos), SUBTLE, LINE, 0.)
            .padding(10)
            .height(Fill)
            .width(360);
        let main: El = if let Some(i) = self.repo {
            let repo = &repos::REPOS[i];
            let header = column![
                row![
                    column![
                        row![
                            label(repo.name, 15., FG, true),
                            label(repo.group, 11., BLUE, true)
                        ]
                        .spacing(10),
                        label(
                            repo.url.trim_start_matches("https://github.com/"),
                            12.,
                            MUTED,
                            false
                        )
                    ]
                    .spacing(6)
                    .width(Length::FillPortion(3)),
                    column![
                        label("Bảo trì", 10., MUTED, false),
                        selector(MAINTAIN[self.repo_status[i][0]], Msg::GitStatus(i, false))
                    ]
                    .width(Fill),
                    column![
                        label("Triển khai", 10., MUTED, false),
                        selector(DEPLOYMENT[deployed(i)], Msg::GitStatus(i, true))
                    ]
                    .width(Fill)
                ]
                .spacing(7),
                row![
                    small(ic::OPEN_IN_NEW, "GitHub", Msg::OpenLink(repo.url), false),
                    small(ic::FOLDER, "Liên kết thư mục", Msg::Pick, true),
                    small(
                        ic::PLAY_CIRCLE_OUTLINE,
                        "Clone repo",
                        Msg::CloneRepo(i),
                        true
                    )
                ]
                .spacing(9)
            ]
            .spacing(9);
            column![
                surface(header, STRONG, LINE, 0.).padding(15).width(Fill),
                container(
                    surface(
                        column![
                            icon(ic::FOLDER_OFF, 32., FAINT),
                            label(
                                format!("Chưa có thư mục local cho {}", repo.name),
                                15.,
                                FG,
                                true
                            ),
                            label(
                                if self.demo {
                                    "Chạy không kèm --demo để liên kết hoặc clone."
                                } else {
                                    "Liên kết thư mục có sẵn hoặc clone mới."
                                },
                                12.,
                                MUTED,
                                false
                            ),
                            row![
                                small(ic::FOLDER, "Liên kết thư mục sẵn có", Msg::Pick, true),
                                small(
                                    ic::PLAY_CIRCLE_OUTLINE,
                                    "Clone từ GitHub",
                                    Msg::CloneRepo(i),
                                    true
                                )
                            ]
                            .spacing(10),
                            small(ic::OPEN_IN_NEW, "Mở GitHub", Msg::OpenLink(repo.url), false)
                        ]
                        .spacing(14)
                        .align_x(Alignment::Center),
                        STRONG,
                        LINE,
                        9.
                    )
                    .padding(24)
                    .center_x(460)
                )
                .center(Fill)
            ]
            .width(Fill)
            .into()
        } else if self.project.is_none() || self.demo {
            container(
                surface(
                    column![
                        icon(ic::FOLDER_OFF, 32., FAINT),
                        label("Chưa có thư mục local", 15., FG, true),
                        label("Liên kết thư mục có sẵn để xem Git.", 12., MUTED, false),
                        small(ic::FOLDER, "Liên kết thư mục sẵn có", Msg::Pick, true)
                    ]
                    .spacing(15)
                    .align_x(Alignment::Center),
                    STRONG,
                    LINE,
                    9.,
                )
                .padding(28)
                .center_x(460),
            )
            .center(Fill)
            .into()
        } else {
            let mut tabs = Row::new().spacing(5);
            for (i, (title, _)) in tools::GIT.iter().enumerate() {
                tabs = tabs.push(
                    btn(
                        label(*title, 12., FG, true),
                        Some(Msg::Git(i)),
                        HIGH,
                        LINE,
                        6.,
                    )
                    .padding([8, 10]),
                )
            }
            column![
                surface(
                    column![
                        row![
                            label(self.path(), 14., FG, true),
                            spacer(),
                            mini(ic::COPY, MUTED, 20., Some(Msg::Copy))
                        ],
                        tabs
                    ]
                    .spacing(9),
                    STRONG,
                    LINE,
                    0.
                )
                .padding(14)
                .width(Fill),
                container(self.result(Git, "Chọn trạng thái để đọc Git."))
                    .padding(16)
                    .height(Fill)
            ]
            .width(Fill)
            .into()
        };
        column![
            surface(title, PANEL, LINE, 0.)
                .padding([10, 16])
                .width(Fill),
            row![side, main].height(Fill)
        ]
        .into()
    }
    fn monitor(&self) -> El<'_> {
        let head = row![
            heading(ic::QUERY_STATS, "Giám sát API"),
            small(
                ic::OPEN_IN_NEW,
                "Dashboard",
                Msg::OpenLink("https://flow-api.hieupham101097.workers.dev/admin/dashboard"),
                false
            ),
            mini(ic::REFRESH, FG, 30., Some(Msg::Send)),
            self.developer_input(Field::MonitorUrl, "https://…"),
            mini(ic::COPY, MUTED, 32., Some(Msg::Copy)),
            mini(ic::CLOSE, MUTED, 32., Some(Msg::CloseTool))
        ]
        .align_y(Alignment::Center)
        .spacing(10);
        container(
            surface(
                column![
                    surface(head, PANEL, LINE, 9.).padding(10),
                    container(
                        self.result(Monitor, "Nhập URL và bấm làm mới để kiểm tra HTTP GET.")
                    )
                    .padding(20)
                    .height(Fill)
                ],
                BASE,
                LINE,
                10.,
            )
            .height(Fill),
        )
        .padding(10)
        .into()
    }
    fn http_view(&self) -> El<'_> {
        let title = row![
            heading(ic::API, "API Tool"),
            label("Workspace ở máy", 12., MUTED, false),
            spacer(),
            label("Collection mặc định", 12., MUTED, true),
            mini(ic::CLOSE, MUTED, 30., Some(Msg::CloseTool))
        ]
        .spacing(10)
        .align_y(Alignment::Center);
        let method = btn(
            row![
                label(self.method, 13., GREEN, true),
                icon(ic::KEYBOARD_ARROW_DOWN, 14., GREEN)
            ]
            .spacing(12),
            Some(Msg::MethodMenu),
            PANEL,
            LINE,
            7.,
        )
        .padding(9);
        let url = surface(
            row![
                method,
                self.developer_input(Field::Url, "https://api.example.com/users"),
                small(ic::SEND, "Gửi", Msg::Send, true)
            ]
            .spacing(9)
            .align_y(Alignment::Center),
            PANEL,
            BLUE.scale_alpha(0.5),
            9.,
        )
        .padding(6);
        let mut rows = column![title, url].spacing(10);
        if self.methods {
            let mut bar = Row::new().spacing(6);
            for m in ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"] {
                bar = bar.push(choice(m, self.method == m, Msg::Method(m)))
            }
            rows = rows.push(bar)
        }
        let mut history = column![
            heading(ic::FOLDER, "Collection"),
            small(ic::CODE, "Mới", Msg::NewRequest, false),
            self.developer_input(Field::CollectionFilter, "Tìm request"),
            label("Lịch sử phiên", 11., MUTED, true)
        ]
        .spacing(9);
        let filter = self.value(Field::CollectionFilter).to_lowercase();
        for (i, request) in self.history.iter().enumerate() {
            let name = request.get(Field::RequestName);
            let title = if name.is_empty() {
                request.get(Field::Url)
            } else {
                name
            };
            if !title.to_lowercase().contains(&filter) {
                continue;
            }
            history = history.push(
                btn(
                    column![
                        label(request.method, 11., GREEN, true),
                        label(cut(title, 45), 12., FG, false)
                    ]
                    .spacing(4),
                    Some(Msg::History(i)),
                    PANEL,
                    LINE,
                    8.,
                )
                .padding(10)
                .width(Fill),
            )
        }
        let mut tabs = Row::new().spacing(5);
        for (i, name) in ["Params", "Headers", "Auth", "Body"].iter().enumerate() {
            tabs = tabs.push(
                btn(
                    label(*name, 12., if self.tab == i { BLUE } else { MUTED }, true),
                    Some(Msg::ApiTab(i)),
                    if self.tab == i { HIGH } else { NONE },
                    LINE,
                    7.,
                )
                .padding([10, 12]),
            )
        }
        let form = match self.tab {
            0 => row![
                self.developer_input(Field::ParamKey, "Key"),
                self.developer_input(Field::ParamValue, "Giá trị")
            ]
            .spacing(9)
            .into(),
            1 => self.developer_input(Field::Headers, "Content-Type: application/json"),
            2 => self.developer_input(Field::Bearer, "Bearer token"),
            _ => self.developer_input(Field::Request, "Nội dung request"),
        };
        let editor = column![
            row![
                heading(ic::TUNE, "REQUEST"),
                spacer(),
                small(ic::SAVE, "Lưu", Msg::SaveRequest, false)
            ]
            .align_y(Alignment::Center),
            self.developer_input(Field::RequestName, "Tên request"),
            tabs,
            form
        ]
        .spacing(12);
        let response = column![
            row![
                heading(ic::NOTES, "RESPONSE"),
                spacer(),
                mini(ic::COPY, MUTED, 22., Some(Msg::Copy))
            ],
            self.result(Http, "Gửi một request để xem response.")
        ]
        .spacing(14);
        let body = row![
            scrolling(history)
                .width(Length::FillPortion(22))
                .height(Fill),
            surface(editor, PANEL, LINE, 9.)
                .padding(14)
                .width(Length::FillPortion(42))
                .height(Fill),
            surface(response, PANEL, LINE, 9.)
                .padding(14)
                .width(Length::FillPortion(36))
                .height(Fill)
        ]
        .spacing(14)
        .height(Fill);
        container(
            surface(rows.push(divider()).push(body), STRONG, LINE, 10.)
                .padding(14)
                .height(Fill)
                .width(Fill),
        )
        .padding(10)
        .into()
    }
}
const SUBTLE: Color = iced::color!(0x141923);
