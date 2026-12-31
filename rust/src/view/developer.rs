use super::*;
use crate::{
    milestone1::{M1, catalog_repo_key},
    tools::GitOp,
};
use amc_core::api_tool::{API_METHODS, AUTH_TYPES};
use iced::widget::column;

fn small<'a>(symbol: char, title: &str, msg: Msg, main: bool) -> El<'a> {
    small_opt(symbol, title, Some(msg), main)
}

fn small_opt<'a>(symbol: char, title: &str, msg: Option<Msg>, main: bool) -> El<'a> {
    let color = if main { pal().base } else { pal().fg };
    btn(
        row![icon(symbol, 15., color), label(title, 12., color, true)]
            .spacing(7)
            .align_y(Alignment::Center),
        msg,
        if main { pal().blue } else { pal().strong },
        pal().line,
        7.,
    )
    .padding([7, 11])
    .into()
}

fn chip<'a>(title: &str, active: bool, msg: Option<Msg>) -> El<'a> {
    btn(
        label(
            title,
            11.5,
            if active { pal().blue } else { pal().muted },
            active,
        ),
        msg,
        if active { pal().high } else { pal().panel },
        if active { pal().blue } else { pal().border },
        6.,
    )
    .padding([5, 9])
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
            .secure(matches!(
                key,
                Field::Bearer | Field::GitHubPat | Field::AuthPass | Field::ApiKeyValue
            ))
            .on_input(move |v| Msg::Type(key, v))
            .size(12.5)
            .padding(9)
            .style(entry_style)
            .into()
    }

    fn result(&self, page: Page, empty: &str) -> El<'_> {
        if self.busy(page) {
            return container(label("Đang xử lý…", 13., pal().muted, false))
                .center(Fill)
                .into();
        }
        if let Some(v) = self.output.get(&page) {
            let display = &v[..v.floor_char_boundary(32000)];
            return scrolling(label(display, 12., pal().fg, false).font(Font::MONOSPACE))
                .height(Fill)
                .width(Fill)
                .into();
        }
        container(
            column![
                icon(ic::TERMINAL, 31., pal().faint),
                label(empty, 12., pal().muted, false)
            ]
            .align_x(Alignment::Center)
            .spacing(14),
        )
        .center(Fill)
        .into()
    }

    fn bundle_view(&self) -> El<'_> {
        use crate::milestone3::M3;
        use amc_core::tools_core::{CheckStatus, format_bytes};

        let title = surface(
            row![
                label("Kiểm tra AAB / APK", 15., pal().fg, true),
                spacer(),
                mini(ic::CLOSE, pal().muted, 32., Some(Msg::CloseTool))
            ]
            .align_y(Alignment::Center),
            pal().panel,
            pal().line,
            0.,
        )
        .padding([11, 16]);

        let picker = surface(
            column![
                icon(ic::ARCHIVE, 32., pal().blue),
                label("Kéo file .aab / .apk vào đây", 13., pal().fg, true),
                label(
                    "Đọc trực tiếp PKCS#7, ELF 16 KB, .env & rò rỉ khoá — không tải lên máy chủ.",
                    11.5,
                    pal().muted,
                    false
                ),
                self.developer_input(Field::ExpectedSha256, "SHA-256 chữ ký kỳ vọng (tùy chọn)…"),
                small(
                    ic::FOLDER,
                    "Chọn file .aab / .apk…",
                    Msg::PickFile(Bundle),
                    true
                )
            ]
            .spacing(10)
            .align_x(Alignment::Center),
            pal().strong,
            pal().line,
            9.,
        )
        .padding(18)
        .width(Fill);

        let mut history_col = column![label("LỊCH SỬ KIỂM TRA", 11., pal().muted, true)].spacing(6);
        if self.m3.bundle_history.is_empty() {
            history_col = history_col.push(label("Chưa kiểm file nào.", 11.5, pal().muted, false));
        } else {
            for p in &self.m3.bundle_history {
                let short = std::path::Path::new(p)
                    .file_name()
                    .map(|s| s.to_string_lossy().into_owned())
                    .unwrap_or_else(|| p.clone());
                history_col = history_col.push(
                    btn(
                        label(cut(&short, 32), 11.5, pal().info, false).font(Font::MONOSPACE),
                        (!self.demo).then(|| Msg::M3(M3::BundleInspect(PathBuf::from(p)))),
                        pal().panel,
                        pal().line,
                        6.,
                    )
                    .padding([5, 8])
                    .width(Fill),
                );
            }
        }

        let left = column![
            picker,
            surface(history_col, pal().strong, pal().line, 8.)
                .padding(14)
                .width(Fill),
            small(
                ic::FACT_CHECK,
                "Tính SHA-256 tệp bất kỳ",
                Msg::Go(Hash),
                false
            )
        ]
        .spacing(14)
        .width(320);

        let right: El = if self.busy(Bundle) {
            surface(
                container(label(
                    "Đang đọc cấu trúc ZIP, PKCS#7 & ELF 16 KB…",
                    13.,
                    pal().muted,
                    false,
                ))
                .center(Fill),
                pal().panel,
                pal().line,
                10.,
            )
            .padding(20)
            .height(Fill)
            .width(Fill)
            .into()
        } else if let Some(rep) = &self.m3.bundle_report {
            let pass_n = rep
                .checks
                .iter()
                .filter(|c| c.status == CheckStatus::Pass)
                .count();
            let warn_n = rep
                .checks
                .iter()
                .filter(|c| c.status == CheckStatus::Warn)
                .count();
            let fail_n = rep
                .checks
                .iter()
                .filter(|c| c.status == CheckStatus::Fail)
                .count();

            let mut body = column![
                row![
                    heading(
                        ic::FACT_CHECK,
                        if rep.is_aab {
                            "BÁO CÁO KIỂM TRA AAB"
                        } else {
                            "BÁO CÁO KIỂM TRA APK"
                        }
                    ),
                    spacer(),
                    surface(
                        label(format!("✓ {pass_n} đạt"), 11., pal().green, true),
                        pal().green.scale_alpha(0.14),
                        pal().green.scale_alpha(0.4),
                        6.
                    )
                    .padding([3, 8]),
                    surface(
                        label(format!("⚠ {warn_n} cảnh báo"), 11., pal().yellow, true),
                        pal().yellow.scale_alpha(0.14),
                        pal().yellow.scale_alpha(0.4),
                        6.
                    )
                    .padding([3, 8]),
                    surface(
                        label(format!("✕ {fail_n} lỗi"), 11., pal().danger, true),
                        pal().danger.scale_alpha(0.14),
                        pal().danger.scale_alpha(0.4),
                        6.
                    )
                    .padding([3, 8]),
                    small_opt(
                        ic::ANDROID,
                        "Cài thử lên ADB",
                        (!self.demo).then_some(Msg::M3(M3::BundleAskInstall(true))),
                        false
                    )
                ]
                .spacing(8)
                .align_y(Alignment::Center),
                surface(
                    column![
                        label(&rep.file_path, 12., pal().fg, true).font(Font::MONOSPACE),
                        label(
                            format!(
                                "Dung lượng: {} · {} mục · Modules: {} · File SHA-256: {}",
                                format_bytes(rep.file_size),
                                rep.entry_count,
                                rep.modules.join(", "),
                                cut(&rep.sha256, 32)
                            ),
                            11.,
                            pal().muted,
                            false
                        )
                        .font(Font::MONOSPACE)
                    ]
                    .spacing(4),
                    pal().strong,
                    pal().line,
                    8.
                )
                .padding(11)
                .width(Fill),
            ]
            .spacing(10);

            if self.m3.bundle_confirm_install {
                body = body.push(
                    surface(
                        row![
                            icon(ic::WARNING_AMBER, 16., pal().yellow),
                            label(
                                "Xác nhận cài thử gói này lên thiết bị Android đang kết nối qua ADB?",
                                12.,
                                pal().yellow,
                                true
                            )
                            .width(Fill),
                            action("Cài ngay", Msg::M3(M3::BundleRunInstall)).padding([6, 12]),
                            choice("Hủy", false, Msg::M3(M3::BundleAskInstall(false)))
                                .padding([6, 10])
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                        iced::color!(0x2e2618),
                        pal().yellow.scale_alpha(0.55),
                        8.,
                    )
                    .padding(10)
                    .width(Fill),
                );
            }
            if !self.m3.bundle_install_log.is_empty() {
                body = body.push(
                    surface(
                        label(self.m3.bundle_install_log.as_str(), 11.5, pal().info, false)
                            .font(Font::MONOSPACE),
                        pal().strong,
                        pal().blue.scale_alpha(0.45),
                        8.,
                    )
                    .padding(10)
                    .width(Fill),
                );
            }

            if let Some(cert) = &rep.signer {
                body = body.push(
                    surface(
                        column![
                            row![
                                icon(
                                    ic::SECURITY,
                                    15.,
                                    if cert.is_android_debug {
                                        pal().danger
                                    } else {
                                        pal().green
                                    }
                                ),
                                label("Chữ ký số (PKCS#7 X.509)", 12.5, pal().fg, true),
                                spacer(),
                                choice(
                                    "Copy SHA-256",
                                    false,
                                    Msg::M2(crate::milestone2::M2::CopySecretText(
                                        cert.sha256.clone()
                                    ))
                                )
                                .padding([4, 8])
                            ]
                            .spacing(7)
                            .align_y(Alignment::Center),
                            label(
                                format!("Subject: {}", cert.subject_line),
                                11.5,
                                pal().fg,
                                false
                            )
                            .font(Font::MONOSPACE),
                            label(format!("SHA-256: {}", cert.sha256), 11., pal().info, false)
                                .font(Font::MONOSPACE),
                            label(format!("SHA-1  : {}", cert.sha1), 11., pal().muted, false)
                                .font(Font::MONOSPACE),
                            label(
                                format!(
                                    "Hiệu lực: {} → {}",
                                    cert.not_before.as_deref().unwrap_or("?"),
                                    cert.not_after.as_deref().unwrap_or("?")
                                ),
                                11.,
                                pal().muted,
                                false
                            )
                        ]
                        .spacing(4),
                        pal().strong,
                        pal().line,
                        8.,
                    )
                    .padding(12)
                    .width(Fill),
                );
            }

            for chk in &rep.checks {
                let (badge, col) = match chk.status {
                    CheckStatus::Pass => ("ĐẠT", pal().green),
                    CheckStatus::Warn => ("CẢNH BÁO", pal().yellow),
                    CheckStatus::Fail => ("LỖI", pal().danger),
                    CheckStatus::Info => ("THÔNG TIN", pal().info),
                };
                body = body.push(
                    surface(
                        row![
                            surface(
                                label(format!("{} · {badge}", chk.id), 10., col, true)
                                    .font(Font::MONOSPACE),
                                col.scale_alpha(0.14),
                                col.scale_alpha(0.45),
                                5.
                            )
                            .padding([3, 7]),
                            column![
                                label(&chk.title, 12.5, pal().fg, true),
                                label(&chk.detail, 11.5, pal().muted, false)
                            ]
                            .spacing(2)
                            .width(Fill)
                        ]
                        .spacing(10)
                        .align_y(Alignment::Center),
                        pal().strong,
                        pal().line,
                        8.,
                    )
                    .padding(10)
                    .width(Fill),
                );
            }

            if !rep.env_preview.is_empty() {
                let mut env_col = column![label(
                    "BIẾN .ENV ĐÓNG GÓI (ĐÃ CHE GIÁ TRỊ)",
                    11.,
                    pal().info,
                    true
                )]
                .spacing(3);
                for line_str in rep.env_preview.iter().take(25) {
                    env_col = env_col
                        .push(label(line_str, 11., pal().muted, false).font(Font::MONOSPACE));
                }
                body = body.push(
                    surface(env_col, pal().strong, pal().line, 8.)
                        .padding(11)
                        .width(Fill),
                );
            }

            if !rep.native_libs_sample.is_empty() {
                let mut libs_col = column![label(
                    format!(
                        "THƯ VIỆN NATIVE (.so) · HIỂN THỊ {}",
                        rep.native_libs_sample.len()
                    ),
                    11.,
                    pal().muted,
                    true
                )]
                .spacing(3);
                for lib in &rep.native_libs_sample {
                    libs_col =
                        libs_col.push(label(lib, 10.8, pal().muted, false).font(Font::MONOSPACE));
                }
                body = body.push(
                    surface(libs_col, pal().strong, pal().line, 8.)
                        .padding(11)
                        .width(Fill),
                );
            }

            surface(scrolling(body).height(Fill), pal().panel, pal().line, 10.)
                .padding(16)
                .height(Fill)
                .width(Fill)
                .into()
        } else if self.output.contains_key(&Bundle) {
            surface(
                column![
                    heading(ic::WARNING_AMBER, "Lỗi kiểm tra gói"),
                    self.result(Bundle, "")
                ]
                .spacing(12),
                pal().panel,
                pal().line,
                10.,
            )
            .padding(20)
            .height(Fill)
            .width(Fill)
            .into()
        } else {
            let mut content = column![label(
                "Thả một tệp .aab hoặc .apk bên trái để bắt đầu",
                15.,
                pal().fg,
                true
            )]
            .spacing(16);
            for (glyph, title, detail) in [
                (
                    ic::SECURITY,
                    "Chữ ký số PKCS#7 (B04)",
                    "Giải mã trực tiếp META-INF/*.RSA|EC|DSA ra SHA-256/SHA-1, chặn debug key.",
                ),
                (
                    ic::PLAY_CIRCLE_OUTLINE,
                    "ABI 64-bit & Căn lề 16 KB (B06–B08)",
                    "Đọc ELF header của mọi .so, kiểm tra Flutter AOT release và chuẩn Android 15+.",
                ),
                (
                    ic::KEY,
                    "Kiểm tra .env & rò rỉ khoá (E00–E06)",
                    "Phát hiện URL dev/staging, file .jks/.pem/service-account JSON đóng nhầm vào assets.",
                ),
                (
                    ic::ANDROID,
                    "Cài thử lên thiết bị ADB",
                    "Hỗ trợ cài trực tiếp .apk qua adb install hoặc .aab qua bundletool.",
                ),
            ] {
                content = content.push(
                    row![
                        icon(glyph, 18., pal().blue),
                        column![
                            label(title, 13., pal().fg, true),
                            label(detail, 12., pal().muted, false)
                        ]
                        .spacing(2)
                    ]
                    .spacing(14),
                )
            }
            surface(content, pal().strong, pal().line, 10.)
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
        let deployed_count = (0..repos::REPOS.len())
            .filter(|&i| deployed(i) == 1)
            .count();
        let linked_count = self.git_mgr.links.len();
        let title = row![
            heading(ic::ACCOUNT_TREE, "Git Manager"),
            label(
                format!("21 repo · {linked_count} đã liên kết"),
                11.,
                pal().info,
                false
            ),
            spacer(),
            small(ic::FOLDER, "Mở thư mục local", Msg::Pick, false),
            mini(ic::REFRESH, pal().muted, 32., Some(Msg::M1(M1::GitInspect)))
        ]
        .spacing(12)
        .align_y(Alignment::Center);

        let mut repos_col =
            column![self.developer_input(Field::RepoSearch, "Tìm repo, owner, đường dẫn…")]
                .spacing(9);
        let mut chips = Row::new().spacing(7);
        for (index, name) in [
            format!("Đã triển khai ({deployed_count})"),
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
            chips = chips.push(chip(
                &name,
                active,
                Some(if index == 0 {
                    Msg::Deployed
                } else {
                    Msg::MaintenanceFilter(index)
                }),
            ));
        }
        let selector = |name: &str, msg: Msg| {
            btn(
                row![
                    label(name, 11.5, pal().fg, true),
                    spacer(),
                    icon(ic::KEYBOARD_ARROW_DOWN, 14., pal().muted)
                ]
                .align_y(Alignment::Center),
                Some(msg),
                pal().panel,
                pal().line,
                7.,
            )
            .width(Fill)
            .padding([7, 10])
        };
        repos_col = repos_col.push(chips.wrap()).push(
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
            let linked = self.git_mgr.links.contains_key(&catalog_repo_key(index));
            repos_col = repos_col.push(
                btn(
                    column![
                        row![
                            label(repo.name, 13., pal().fg, true),
                            spacer(),
                            label(
                                if linked { "● local" } else { repo.group },
                                10.5,
                                if linked { pal().green } else { pal().muted },
                                linked
                            )
                        ],
                        label(
                            repo.url.trim_start_matches("https://github.com/"),
                            11.,
                            pal().muted,
                            false
                        ),
                        label(
                            if self.repo_status[index][0] == 0 {
                                DEPLOYMENT[deployed(index)]
                            } else {
                                MAINTAIN[self.repo_status[index][0]]
                            },
                            10.,
                            pal().muted,
                            false
                        )
                    ]
                    .spacing(4),
                    Some(Msg::SelectRepo(index)),
                    if selected { pal().high } else { pal().panel },
                    if selected { pal().blue } else { pal().line },
                    8.,
                )
                .padding(10)
                .width(Fill),
            )
        }

        for root in self.board.recents.iter().filter(|p| {
            p.to_string_lossy().to_lowercase().contains(&filter)
                && self.git_filter == [0; 3]
                && !self.deployed_only
        }) {
            let selected =
                self.repo.is_none() && self.project.as_ref().is_some_and(|p| &p.path == root);
            repos_col = repos_col.push(
                btn(
                    column![
                        label(
                            root.file_name()
                                .unwrap_or_default()
                                .to_string_lossy()
                                .into_owned(),
                            13.,
                            pal().fg,
                            true
                        ),
                        label(root.display().to_string(), 11., pal().muted, false)
                    ]
                    .spacing(3),
                    Some(Msg::Open(root.clone())),
                    if selected { pal().high } else { pal().panel },
                    if selected { pal().blue } else { pal().line },
                    8.,
                )
                .padding(11)
                .width(Fill),
            )
        }

        let side = surface(scrolling(repos_col), SUBTLE, pal().line, 0.)
            .padding(10)
            .height(Fill)
            .width(345);

        let local_dir = self.active_git_dir();
        let header: El = if let Some(i) = self.repo {
            let repo = &repos::REPOS[i];
            let mut action_row = Row::new().spacing(8).align_y(Alignment::Center);
            action_row = action_row
                .push(small(
                    ic::OPEN_IN_NEW,
                    "GitHub",
                    Msg::OpenLink(repo.url),
                    false,
                ))
                .push(small_opt(
                    ic::FOLDER,
                    if local_dir.is_some() {
                        "Đổi thư mục"
                    } else {
                        "Liên kết thư mục"
                    },
                    (!self.demo).then_some(Msg::M1(M1::LinkCatalogRepo(i))),
                    local_dir.is_none(),
                ));
            if local_dir.is_some() {
                action_row = action_row.push(small_opt(
                    ic::CLOSE,
                    "Hủy liên kết",
                    (!self.demo).then_some(Msg::M1(M1::UnlinkCatalogRepo(i))),
                    false,
                ));
            } else {
                action_row = action_row.push(small_opt(
                    ic::PLAY_CIRCLE_OUTLINE,
                    "Clone repo",
                    (!self.demo).then_some(Msg::CloneRepo(i)),
                    true,
                ));
            }
            column![
                row![
                    column![
                        row![
                            label(repo.name, 15., pal().fg, true),
                            label(repo.group, 11., pal().blue, true)
                        ]
                        .spacing(10),
                        label(
                            local_dir
                                .as_ref()
                                .map(|p| p.display().to_string())
                                .unwrap_or_else(|| repo
                                    .url
                                    .trim_start_matches("https://github.com/")
                                    .to_string()),
                            11.5,
                            pal().muted,
                            false
                        )
                    ]
                    .spacing(4)
                    .width(Length::FillPortion(3)),
                    column![
                        label("Bảo trì", 10., pal().muted, false),
                        selector(MAINTAIN[self.repo_status[i][0]], Msg::GitStatus(i, false))
                    ]
                    .width(Fill),
                    column![
                        label("Triển khai", 10., pal().muted, false),
                        selector(DEPLOYMENT[deployed(i)], Msg::GitStatus(i, true))
                    ]
                    .width(Fill)
                ]
                .spacing(7),
                action_row.wrap()
            ]
            .spacing(8)
            .into()
        } else {
            row![
                column![
                    label(
                        local_dir
                            .as_ref()
                            .map(|p| p.display().to_string())
                            .unwrap_or_else(|| "Chưa chọn thư mục local".into()),
                        14.,
                        pal().fg,
                        true
                    ),
                    label(
                        self.git_mgr
                            .status
                            .as_ref()
                            .map(|s| format!("origin: {}", s.origin_url))
                            .unwrap_or_default(),
                        11.,
                        pal().muted,
                        false
                    )
                ]
                .spacing(4)
                .width(Fill),
                small_opt(
                    ic::REFRESH,
                    "Tải lại",
                    (!self.demo).then_some(Msg::M1(M1::GitInspect)),
                    false
                )
            ]
            .align_y(Alignment::Center)
            .into()
        };

        let mut git_tabs = Row::new().spacing(6);
        for (idx, name) in [
            "Thay đổi & Commit",
            "Nhánh & Stash",
            "Pull Requests (GitHub)",
            "Log & Diff",
        ]
        .iter()
        .enumerate()
        {
            git_tabs = git_tabs.push(chip(
                name,
                self.git_mgr.active_tab == idx,
                Some(Msg::M1(M1::GitTab(idx))),
            ));
        }

        let mut workspace_body = Column::new().spacing(10);
        if !self.git_mgr.notice.is_empty() {
            workspace_body = workspace_body.push(
                surface(
                    label(self.git_mgr.notice.as_str(), 12., pal().info, false),
                    pal().high,
                    pal().blue.scale_alpha(0.45),
                    7.,
                )
                .padding([8, 12])
                .width(Fill),
            );
        }

        match self.git_mgr.active_tab {
            0 => {
                if let Some(st) = &self.git_mgr.status {
                    let mut bar = row![
                        label(
                            format!(
                                "Nhánh: {} ({}) · ↑{} ↓{}",
                                st.branch, st.head_sha, st.ahead, st.behind
                            ),
                            12.5,
                            pal().green,
                            true
                        ),
                        spacer(),
                        small_opt(
                            ic::REFRESH,
                            "Fetch",
                            (!self.busy(Git)).then_some(Msg::M1(M1::GitAction(GitOp::Fetch))),
                            false
                        ),
                        small_opt(
                            ic::ARROW_BACK,
                            "Pull",
                            (!self.busy(Git)).then_some(Msg::M1(M1::GitAction(GitOp::Pull))),
                            false
                        ),
                        small_opt(
                            ic::UPLOAD,
                            "Push",
                            (!self.busy(Git)).then_some(Msg::M1(M1::GitAction(GitOp::Push))),
                            true
                        )
                    ]
                    .spacing(7)
                    .align_y(Alignment::Center);
                    if st.merge_in_progress {
                        bar = bar.push(small(
                            ic::BLOCK,
                            "Hủy Merge",
                            Msg::M1(M1::GitAction(GitOp::AbortMerge)),
                            false,
                        ));
                    }
                    workspace_body = workspace_body.push(bar);

                    // Commit bar
                    workspace_body = workspace_body.push(
                        row![
                            self.developer_input(Field::GitCommitMsg, "Commit message…"),
                            small_opt(
                                ic::TASK_ALT,
                                "Stage tất cả",
                                (!self.busy(Git))
                                    .then_some(Msg::M1(M1::GitAction(GitOp::StageAll))),
                                false
                            ),
                            small_opt(
                                ic::BLOCK,
                                "Bỏ stage",
                                (!self.busy(Git))
                                    .then_some(Msg::M1(M1::GitAction(GitOp::UnstageAll))),
                                false
                            ),
                            small_opt(
                                ic::SEND,
                                &format!("Commit ({})", st.staged_count()),
                                (!self.busy(Git) && st.staged_count() > 0).then(|| Msg::M1(
                                    M1::GitAction(GitOp::Commit(
                                        self.value(Field::GitCommitMsg).to_string()
                                    ))
                                )),
                                true
                            )
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                    );

                    // Changed files list
                    if st.files.is_empty() {
                        workspace_body = workspace_body.push(
                            surface(
                                label(
                                    "Working tree sạch · Không có file thay đổi.",
                                    12.,
                                    pal().muted,
                                    false,
                                ),
                                pal().panel,
                                pal().line,
                                8.,
                            )
                            .padding(14)
                            .width(Fill),
                        );
                    } else {
                        let mut flist = Column::new().spacing(6);
                        for f in st.files.iter().take(60) {
                            let badge = format!("{}{}", f.index_status, f.worktree_status);
                            let color = if f.is_conflicted() {
                                pal().danger
                            } else if f.is_staged() {
                                pal().green
                            } else if f.is_untracked() {
                                pal().info
                            } else {
                                pal().yellow
                            };
                            let mut row_item = row![
                                label(badge, 11.5, color, true).font(Font::MONOSPACE),
                                label(&f.path, 12., pal().fg, false)
                                    .font(Font::MONOSPACE)
                                    .width(Fill),
                                chip(
                                    "Diff",
                                    false,
                                    Some(Msg::M1(M1::GitAction(GitOp::DiffFile(
                                        f.path.clone(),
                                        f.is_staged()
                                    ))))
                                )
                            ]
                            .spacing(8)
                            .align_y(Alignment::Center);
                            if f.is_staged() {
                                row_item = row_item.push(chip(
                                    "Unstage",
                                    false,
                                    Some(Msg::M1(M1::GitAction(GitOp::UnstageFile(
                                        f.path.clone(),
                                    )))),
                                ));
                            } else {
                                row_item = row_item.push(chip(
                                    "Stage",
                                    true,
                                    Some(Msg::M1(M1::GitAction(GitOp::StageFile(f.path.clone())))),
                                ));
                            }
                            flist = flist.push(
                                surface(row_item, pal().panel, pal().line, 7.)
                                    .padding([7, 10])
                                    .width(Fill),
                            );
                        }
                        workspace_body = workspace_body.push(flist);
                    }
                } else {
                    workspace_body = workspace_body.push(
                        surface(
                            column![
                                icon(ic::FOLDER_OFF, 28., pal().faint),
                                label("Chưa liên kết thư mục local cho repo này", 14., pal().fg, true),
                                label(
                                    "Bấm \"Liên kết thư mục\" hoặc \"Clone repo\" ở thanh trên, hoặc chuyển sang tab \"Pull Requests (GitHub)\" để quản lý PR trực tiếp.",
                                    12.,
                                    pal().muted,
                                    false
                                )
                            ]
                            .spacing(10)
                            .align_x(Alignment::Center),
                            pal().panel,
                            pal().line,
                            9.,
                        )
                        .padding(22)
                        .width(Fill),
                    );
                }
            }
            1 => {
                if let Some(st) = &self.git_mgr.status {
                    workspace_body = workspace_body.push(
                        row![
                            self.developer_input(
                                Field::GitNewBranch,
                                "Tên nhánh mới (vd: feat/xyz)…"
                            ),
                            small_opt(
                                ic::ACCOUNT_TREE,
                                "Tạo & Checkout",
                                (!self.busy(Git)
                                    && !self.value(Field::GitNewBranch).trim().is_empty())
                                .then(|| Msg::M1(M1::GitAction(GitOp::CreateBranch(
                                    self.value(Field::GitNewBranch).to_string()
                                )))),
                                true
                            ),
                            small_opt(
                                ic::ARCHIVE,
                                "Stash Push",
                                (!self.busy(Git)).then_some(Msg::M1(M1::GitAction(
                                    GitOp::StashPush(String::new())
                                ))),
                                false
                            ),
                            small_opt(
                                ic::REFRESH,
                                "Stash Pop",
                                (!self.busy(Git) && !st.stashes.is_empty())
                                    .then_some(Msg::M1(M1::GitAction(GitOp::StashPop))),
                                false
                            )
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                    );
                    let mut blist =
                        column![label("Nhánh local", 12., pal().muted, true)].spacing(6);
                    for b in &st.branches {
                        let current = *b == st.branch;
                        let mut brow = row![
                            label(
                                if current {
                                    format!("● {b}")
                                } else {
                                    b.clone()
                                },
                                12.5,
                                if current { pal().green } else { pal().fg },
                                current
                            )
                            .font(Font::MONOSPACE)
                            .width(Fill)
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center);
                        if !current {
                            brow = brow
                                .push(chip(
                                    "Checkout",
                                    false,
                                    Some(Msg::M1(M1::GitAction(GitOp::Checkout(b.clone())))),
                                ))
                                .push(chip(
                                    "Merge vào hiện tại",
                                    false,
                                    Some(Msg::M1(M1::GitAction(GitOp::Merge(b.clone())))),
                                ));
                        }
                        blist = blist.push(
                            surface(brow, pal().panel, pal().line, 7.)
                                .padding([7, 10])
                                .width(Fill),
                        );
                    }
                    workspace_body = workspace_body.push(blist);
                    if !st.stashes.is_empty() {
                        let mut slist = column![label("Stash", 12., pal().muted, true)].spacing(4);
                        for s in &st.stashes {
                            slist = slist.push(
                                label(s.as_str(), 11.5, pal().muted, false).font(Font::MONOSPACE),
                            );
                        }
                        workspace_body = workspace_body.push(
                            surface(slist, pal().panel, pal().line, 8.)
                                .padding(10)
                                .width(Fill),
                        );
                    }
                } else {
                    workspace_body = workspace_body
                        .push(line("Liên kết thư mục local để quản lý nhánh và stash."));
                }
            }
            2 => {
                // GitHub PR Panel
                let gh_badge = if let Some(u) = &self.git_mgr.gh_user {
                    format!(
                        "@{} · {}",
                        u.login,
                        self.git_mgr
                            .repo_access
                            .as_ref()
                            .map(|a| if a.can_push {
                                format!("Push OK · default: {}", a.default_branch)
                            } else {
                                "Chỉ đọc".into()
                            })
                            .unwrap_or_else(|| "Chưa kiểm tra repo".into())
                    )
                } else {
                    "Chưa xác thực GitHub PAT (giữ trong RAM phiên này)".into()
                };
                workspace_body = workspace_body.push(
                    surface(
                        column![
                            row![
                                heading(ic::KEY, "GITHUB AUTH & PULL REQUESTS"),
                                spacer(),
                                label(gh_badge, 11.5, pal().info, false)
                            ]
                            .align_y(Alignment::Center),
                            row![
                                self.developer_input(
                                    Field::GitHubPat,
                                    "GitHub Personal Access Token (ghp_...)"
                                ),
                                small_opt(
                                    ic::TASK_ALT,
                                    "Xác thực",
                                    (!self.demo).then_some(Msg::M1(M1::GhVerify)),
                                    true
                                ),
                                small_opt(
                                    ic::REFRESH,
                                    "Tải PR đang mở",
                                    (!self.demo).then_some(Msg::M1(M1::GhRefreshRepo)),
                                    false
                                )
                            ]
                            .spacing(8)
                            .align_y(Alignment::Center)
                        ]
                        .spacing(8),
                        pal().panel,
                        pal().line,
                        9.,
                    )
                    .padding(12)
                    .width(Fill),
                );

                // Create PR form
                workspace_body = workspace_body.push(
                    surface(
                        column![
                            label("Tạo Pull Request mới", 13., pal().fg, true),
                            self.developer_input(Field::PrTitle, "Tiêu đề PR…"),
                            row![
                                self.developer_input(Field::PrHead, "Nhánh nguồn (head)"),
                                self.developer_input(Field::PrBase, "Nhánh đích (base, vd: main)")
                            ]
                            .spacing(8),
                            self.developer_input(Field::PrBody, "Mô tả PR (tùy chọn)…"),
                            row![
                                chip(
                                    if self.git_mgr.pr_draft {
                                        "☑ Draft PR"
                                    } else {
                                        "☐ Draft PR"
                                    },
                                    self.git_mgr.pr_draft,
                                    Some(Msg::M1(M1::TogglePrDraft))
                                ),
                                chip(
                                    if self.git_mgr.push_before_pr {
                                        "☑ Push nhánh trước khi tạo PR"
                                    } else {
                                        "☐ Push trước khi tạo PR"
                                    },
                                    self.git_mgr.push_before_pr,
                                    Some(Msg::M1(M1::TogglePushBeforePr))
                                ),
                                spacer(),
                                small_opt(
                                    ic::SEND,
                                    if self.busy(Git) {
                                        "Đang tạo…"
                                    } else {
                                        "Tạo Pull Request"
                                    },
                                    (!self.demo && !self.busy(Git))
                                        .then_some(Msg::M1(M1::GhCreatePr)),
                                    true
                                )
                            ]
                            .spacing(8)
                            .align_y(Alignment::Center)
                        ]
                        .spacing(8),
                        pal().panel,
                        pal().line,
                        9.,
                    )
                    .padding(12)
                    .width(Fill),
                );

                // Open PR list
                let mut pr_list = column![label(
                    format!("PR đang mở ({})", self.git_mgr.prs.len()),
                    12.,
                    pal().muted,
                    true
                )]
                .spacing(6);
                if self.git_mgr.prs.is_empty() {
                    pr_list = pr_list.push(label(
                        "Chưa tải hoặc không có PR nào đang mở.",
                        12.,
                        pal().muted,
                        false,
                    ));
                } else {
                    for pr in &self.git_mgr.prs {
                        pr_list = pr_list.push(
                            surface(
                                row![
                                    column![
                                        label(
                                            format!(
                                                "#{} {}{}",
                                                pr.number,
                                                if pr.draft { "[Draft] " } else { "" },
                                                pr.title
                                            ),
                                            12.5,
                                            pal().fg,
                                            true
                                        ),
                                        label(
                                            format!("{} -> {} · @{}", pr.head, pr.base, pr.user),
                                            11.,
                                            pal().muted,
                                            false
                                        )
                                    ]
                                    .spacing(3)
                                    .width(Fill),
                                    small(
                                        ic::OPEN_IN_NEW,
                                        "Mở GitHub",
                                        Msg::M1(M1::OpenUrl(pr.html_url.clone())),
                                        false
                                    )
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
                workspace_body = workspace_body.push(pr_list);
            }
            _ => {
                let mut quick_cmds = Row::new().spacing(6);
                for (i, (name, _)) in tools::GIT.iter().enumerate() {
                    quick_cmds = quick_cmds.push(chip(name, false, Some(Msg::Git(i))));
                }
                workspace_body = workspace_body
                    .push(
                        row![
                            quick_cmds.wrap(),
                            spacer(),
                            mini(ic::COPY, pal().muted, 24., Some(Msg::Copy))
                        ]
                        .align_y(Alignment::Center),
                    )
                    .push(
                        surface(
                            self.result(Git, "Chọn file để xem Diff hoặc bấm một lệnh Git ở trên."),
                            pal().panel,
                            pal().line,
                            8.,
                        )
                        .padding(12)
                        .height(Length::Fixed(360.))
                        .width(Fill),
                    );
            }
        }

        let main = column![
            surface(
                column![header, git_tabs.wrap()].spacing(10),
                pal().strong,
                pal().line,
                0.
            )
            .padding(13)
            .width(Fill),
            container(scrolling(workspace_body).height(Fill))
                .padding(14)
                .height(Fill)
                .width(Fill)
        ]
        .width(Fill);

        column![
            surface(title, pal().panel, pal().line, 0.)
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
            mini(ic::REFRESH, pal().fg, 30., Some(Msg::Send)),
            self.developer_input(Field::MonitorUrl, "https://…"),
            mini(ic::COPY, pal().muted, 32., Some(Msg::Copy)),
            mini(ic::CLOSE, pal().muted, 32., Some(Msg::CloseTool))
        ]
        .align_y(Alignment::Center)
        .spacing(10);
        container(
            surface(
                column![
                    surface(head, pal().panel, pal().line, 9.).padding(10),
                    container(
                        self.result(Monitor, "Nhập URL và bấm làm mới để kiểm tra HTTP GET.")
                    )
                    .padding(20)
                    .height(Fill)
                ],
                pal().base,
                pal().line,
                10.,
            )
            .height(Fill),
        )
        .padding(10)
        .into()
    }

    fn http_view(&self) -> El<'_> {
        let workspace_label = if self.api.team_mode {
            format!(
                "Team: {}{}",
                if self.auth.team_name.is_empty() {
                    "AMC Team"
                } else {
                    &self.auth.team_name
                },
                if self.api.read_only {
                    " (chỉ đọc)"
                } else {
                    ""
                }
            )
        } else {
            "Workspace ở máy".into()
        };
        let title = row![
            heading(ic::API, "API Tool"),
            chip(
                &workspace_label,
                self.api.team_mode,
                Some(Msg::M1(M1::ApiToggleTeamMode))
            ),
            chip(
                "Tải từ Team",
                false,
                (!self.token.is_empty() && self.auth.team_id.is_some())
                    .then_some(Msg::M1(M1::ApiSyncPullTeam))
            ),
            chip(
                "Đẩy máy -> Team",
                false,
                (!self.demo && !self.token.is_empty() && self.auth.team_id.is_some())
                    .then_some(Msg::M1(M1::ApiImportLocalToTeam))
            ),
            spacer(),
            label(cut(&self.api.sync_status, 36), 11., pal().info, false),
            mini(ic::CLOSE, pal().muted, 30., Some(Msg::CloseTool))
        ]
        .spacing(8)
        .align_y(Alignment::Center);

        let method = btn(
            row![
                label(self.method, 13., pal().green, true),
                icon(ic::KEYBOARD_ARROW_DOWN, 14., pal().green)
            ]
            .spacing(12),
            Some(Msg::MethodMenu),
            pal().panel,
            pal().line,
            7.,
        )
        .padding(9);
        let url = surface(
            row![
                method,
                self.developer_input(Field::Url, "https://{{baseUrl}}/v1/items"),
                small_opt(
                    ic::SEND,
                    if self.busy(Http) {
                        "Đang gửi…"
                    } else {
                        "Gửi"
                    },
                    (!self.busy(Http)).then_some(Msg::Send),
                    true
                )
            ]
            .spacing(9)
            .align_y(Alignment::Center),
            pal().panel,
            pal().blue.scale_alpha(0.5),
            9.,
        )
        .padding(6);

        let mut rows = column![title, url].spacing(10);
        if self.methods {
            let mut bar = Row::new().spacing(6);
            for m in API_METHODS {
                bar = bar.push(choice(m, self.method == m, Msg::Method(m)))
            }
            rows = rows.push(bar)
        }
        if let Some(qr) = &self.api.confirm_quick {
            rows = rows.push(
                surface(
                    row![
                        icon(ic::WARNING_AMBER, 16., pal().yellow),
                        label(
                            format!(
                                "Xác nhận chạy Quick Request \"{}\": {} {}?",
                                qr.name, qr.request.method, qr.request.url
                            ),
                            12.,
                            pal().yellow,
                            true
                        )
                        .width(Fill),
                        small(
                            ic::SEND,
                            "Chạy ngay",
                            Msg::M1(M1::ApiConfirmQuickRequest),
                            true
                        ),
                        small(ic::CLOSE, "Hủy", Msg::M1(M1::ApiCancelQuickRequest), false)
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                    iced::color!(0x2e2618),
                    pal().yellow.scale_alpha(0.6),
                    8.,
                )
                .padding(10)
                .width(Fill),
            );
        }

        // Left sidebar: Collections + 4 sub-tabs (Requests | Quick | Env | History)
        let mut col_chips = Row::new().spacing(5);
        for c in &self.api.snapshot.collections {
            let active = c.id == self.api.selected_collection;
            col_chips = col_chips.push(chip(
                &cut(&c.name, 16),
                active,
                Some(Msg::M1(M1::ApiSelectCollection(c.id.clone()))),
            ));
        }

        let mut sidebar_tabs = Row::new().spacing(4);
        for (i, name) in ["Requests", "Quick", "Env", "Lịch sử"].iter().enumerate() {
            sidebar_tabs = sidebar_tabs.push(chip(
                name,
                self.api.sidebar_tab == i,
                Some(Msg::M1(M1::ApiSetSidebarTab(i))),
            ));
        }

        let mut left = column![
            row![
                heading(ic::FOLDER, "Collections"),
                spacer(),
                chip(
                    "Xóa",
                    false,
                    (self.api.snapshot.collections.len() > 1).then(|| Msg::M1(
                        M1::ApiDeleteCollection(self.api.selected_collection.clone())
                    ))
                )
            ]
            .align_y(Alignment::Center),
            col_chips.wrap(),
            row![
                self.developer_input(Field::NewCollectionName, "Collection mới…"),
                chip("+", true, Some(Msg::M1(M1::ApiCreateCollection)))
            ]
            .spacing(6)
            .align_y(Alignment::Center),
            sidebar_tabs.wrap()
        ]
        .spacing(8);

        let filter = self.value(Field::CollectionFilter).to_lowercase();
        match self.api.sidebar_tab {
            0 => {
                left = left
                    .push(row![
                        small(ic::CODE, "Request mới", Msg::NewRequest, false),
                        spacer()
                    ])
                    .push(self.developer_input(Field::CollectionFilter, "Tìm request…"));
                let mut count = 0;
                for req in self
                    .api
                    .snapshot
                    .requests
                    .iter()
                    .filter(|r| r.collection_id == self.api.selected_collection)
                {
                    let label_name = if req.name.is_empty() {
                        &req.url
                    } else {
                        &req.name
                    };
                    if !label_name.to_lowercase().contains(&filter)
                        && !req.url.to_lowercase().contains(&filter)
                    {
                        continue;
                    }
                    count += 1;
                    let active = self.api.selected_request.as_deref() == Some(req.id.as_str());
                    left = left.push(
                        surface(
                            row![
                                btn(
                                    column![
                                        label(&req.method, 10.5, pal().green, true),
                                        label(cut(label_name, 30), 12., pal().fg, active)
                                    ]
                                    .spacing(3),
                                    Some(Msg::M1(M1::ApiSelectRequest(req.id.clone()))),
                                    NONE,
                                    NONE,
                                    6.,
                                )
                                .width(Fill),
                                mini(
                                    ic::CLOSE,
                                    pal().muted,
                                    22.,
                                    Some(Msg::M1(M1::ApiDeleteRequest(req.id.clone())))
                                )
                            ]
                            .align_y(Alignment::Center),
                            if active { pal().high } else { pal().panel },
                            if active { pal().blue } else { pal().line },
                            7.,
                        )
                        .padding(8)
                        .width(Fill),
                    );
                }
                if count == 0 {
                    left = left.push(label(
                        "Chưa có request nào được lưu.",
                        11.5,
                        pal().muted,
                        false,
                    ));
                }
            }
            1 => {
                left = left.push(small(
                    ic::AUTO_AWESOME,
                    "Lưu thành Quick Request",
                    Msg::M1(M1::ApiSaveQuickRequest),
                    true,
                ));
                let mut count = 0;
                for qr in self.api.snapshot.quick_requests.iter().filter(|q| {
                    q.collection_id == self.api.selected_collection || q.collection_id.is_empty()
                }) {
                    count += 1;
                    left = left.push(
                        surface(
                            row![
                                column![
                                    label(cut(&qr.name, 26), 12., pal().fg, true),
                                    label(
                                        format!(
                                            "{} {}{}",
                                            qr.request.method,
                                            cut(&qr.request.url, 26),
                                            if qr.requires_confirmation {
                                                " · xác nhận"
                                            } else {
                                                ""
                                            }
                                        ),
                                        10.5,
                                        pal().muted,
                                        false
                                    )
                                ]
                                .spacing(3)
                                .width(Fill),
                                chip(
                                    "Chạy",
                                    true,
                                    Some(Msg::M1(M1::ApiRunQuickRequest(qr.id.clone())))
                                ),
                                mini(
                                    ic::CLOSE,
                                    pal().muted,
                                    22.,
                                    Some(Msg::M1(M1::ApiDeleteQuickRequest(qr.id.clone())))
                                )
                            ]
                            .spacing(5)
                            .align_y(Alignment::Center),
                            pal().panel,
                            pal().line,
                            7.,
                        )
                        .padding(8)
                        .width(Fill),
                    );
                }
                if count == 0 {
                    left = left.push(label(
                        "Lưu các lệnh gọi hay dùng để bấm chạy 1 lần.",
                        11.5,
                        pal().muted,
                        false,
                    ));
                }
            }
            2 => {
                if let Some(col) = self
                    .api
                    .snapshot
                    .collections
                    .iter()
                    .find(|c| c.id == self.api.selected_collection)
                {
                    let mut env_chips = Row::new().spacing(5);
                    for env in &col.environments {
                        env_chips = env_chips.push(chip(
                            &env.name,
                            env.id == col.active_environment_id,
                            Some(Msg::M1(M1::ApiSelectEnvironment(env.id.clone()))),
                        ));
                    }
                    left = left
                        .push(label("Environment ({{var}})", 11.5, pal().muted, true))
                        .push(env_chips.wrap())
                        .push(
                            row![
                                self.developer_input(Field::NewEnvName, "Env mới (Dev/Prod)…"),
                                chip("+", true, Some(Msg::M1(M1::ApiAddEnvironment)))
                            ]
                            .spacing(6)
                            .align_y(Alignment::Center),
                        )
                        .push(label(
                            "Biến môi trường (mỗi dòng KEY=VALUE)",
                            11.,
                            pal().muted,
                            false,
                        ))
                        .push(
                            self.developer_input(Field::EnvVars, "baseUrl=https://api.example.com"),
                        )
                        .push(small(
                            ic::SAVE,
                            "Lưu biến {{var}}",
                            Msg::M1(M1::ApiSaveEnvVars),
                            true,
                        ));
                }
            }
            _ => {
                if self.api.history.is_empty() {
                    left = left.push(label("Chưa có lịch sử gọi API.", 11.5, pal().muted, false));
                } else {
                    for (i, h) in self.api.history.iter().enumerate() {
                        let status_color = if h.status_code >= 200 && h.status_code < 300 {
                            pal().green
                        } else if h.status_code == 0 {
                            pal().danger
                        } else {
                            pal().yellow
                        };
                        left = left.push(
                            btn(
                                column![
                                    row![
                                        label(&h.request.method, 10.5, pal().blue, true),
                                        label(
                                            format!("{} · {} ms", h.status_code, h.duration_ms),
                                            10.5,
                                            status_color,
                                            true
                                        )
                                    ]
                                    .spacing(8),
                                    label(cut(&h.request.url, 32), 11.5, pal().fg, false)
                                ]
                                .spacing(3),
                                Some(Msg::M1(M1::ApiLoadHistory(i))),
                                pal().panel,
                                pal().line,
                                7.,
                            )
                            .padding(8)
                            .width(Fill),
                        );
                    }
                }
            }
        }

        // Middle pane: Request Editor
        let mut tabs = Row::new().spacing(5);
        for (i, name) in ["Params", "Headers", "Auth", "Body"].iter().enumerate() {
            tabs = tabs.push(
                btn(
                    label(
                        *name,
                        12.,
                        if self.tab == i {
                            pal().blue
                        } else {
                            pal().muted
                        },
                        true,
                    ),
                    Some(Msg::ApiTab(i)),
                    if self.tab == i { pal().high } else { NONE },
                    pal().line,
                    7.,
                )
                .padding([8, 12]),
            )
        }

        let form: El = match self.tab {
            0 => row![
                self.developer_input(Field::ParamKey, "Key"),
                self.developer_input(Field::ParamValue, "Giá trị (hỗ trợ {{var}})")
            ]
            .spacing(9)
            .into(),
            1 => column![
                label(
                    "Mỗi dòng dạng Header: Value (hỗ trợ {{var}})",
                    11.,
                    pal().muted,
                    false
                ),
                self.developer_input(Field::Headers, "Content-Type: application/json")
            ]
            .spacing(6)
            .into(),
            2 => {
                let mut auth_bar = Row::new().spacing(6);
                for (i, a) in AUTH_TYPES.iter().enumerate() {
                    auth_bar = auth_bar.push(chip(
                        a,
                        self.api.auth_type == i,
                        Some(Msg::M1(M1::ApiSetAuthType(i))),
                    ));
                }
                let auth_fields: El = match self.api.auth_type {
                    1 => self.developer_input(Field::Bearer, "Bearer token (hỗ trợ {{token}})"),
                    2 => row![
                        self.developer_input(Field::AuthUser, "Username"),
                        self.developer_input(Field::AuthPass, "Password")
                    ]
                    .spacing(8)
                    .into(),
                    3 => row![
                        self.developer_input(Field::ApiKeyName, "Header key (vd: X-API-Key)"),
                        self.developer_input(Field::ApiKeyValue, "API key value")
                    ]
                    .spacing(8)
                    .into(),
                    _ => label("Không dùng Authorization riêng.", 12., pal().muted, false).into(),
                };
                column![auth_bar.wrap(), auth_fields].spacing(9).into()
            }
            _ => {
                let mode_bar = row![
                    chip(
                        "Raw (JSON/Text)",
                        self.api.body_mode == 0,
                        Some(Msg::M1(M1::ApiSetBodyMode(0)))
                    ),
                    chip(
                        "URL-Encoded (key=val)",
                        self.api.body_mode == 1,
                        Some(Msg::M1(M1::ApiSetBodyMode(1)))
                    )
                ]
                .spacing(6);
                column![
                    mode_bar,
                    self.developer_input(
                        Field::Request,
                        if self.api.body_mode == 1 {
                            "key1=value1\nkey2=value2"
                        } else {
                            "{\"key\": \"{{value}}\"}"
                        }
                    )
                ]
                .spacing(8)
                .into()
            }
        };

        let editor = column![
            row![
                heading(ic::TUNE, "REQUEST"),
                spacer(),
                small(
                    ic::AUTO_AWESOME,
                    "Quick",
                    Msg::M1(M1::ApiSaveQuickRequest),
                    false
                ),
                small(ic::SAVE, "Lưu", Msg::SaveRequest, true)
            ]
            .spacing(6)
            .align_y(Alignment::Center),
            self.developer_input(Field::RequestName, "Tên request"),
            tabs,
            form
        ]
        .spacing(11);

        let response = column![
            row![
                heading(ic::NOTES, "RESPONSE"),
                spacer(),
                mini(ic::COPY, pal().muted, 22., Some(Msg::Copy))
            ],
            self.result(Http, "Gửi một request để xem response.")
        ]
        .spacing(12);

        let body = row![
            scrolling(left).width(Length::FillPortion(26)).height(Fill),
            surface(editor, pal().panel, pal().line, 9.)
                .padding(14)
                .width(Length::FillPortion(38))
                .height(Fill),
            surface(response, pal().panel, pal().line, 9.)
                .padding(14)
                .width(Length::FillPortion(36))
                .height(Fill)
        ]
        .spacing(12)
        .height(Fill);

        container(
            surface(
                rows.push(divider()).push(body),
                pal().strong,
                pal().line,
                10.,
            )
            .padding(14)
            .height(Fill)
            .width(Fill),
        )
        .padding(10)
        .into()
    }
}
const SUBTLE: Color = iced::color!(0x141923);
