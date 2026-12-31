# AMC Rust Refactor — Milestone Tracker

> **Mục đích:** Ghi nhận chi tiết trạng thái hoàn thành của từng chặng chuyển đổi AMC sang Rust trên nhánh `codex/amc-rust` để mọi phiên làm việc sau (hoặc khi cần tiếp tục sau khi hết ngữ cảnh/token) có thể nối tiếp chính xác, không làm lại phần đã xong.
>
> **Quy tắc làm việc bắt buộc:**
> - **Không mở popup window khi kiểm thử:** mọi bài test UI chạy hoàn toàn headless (`cargo test --workspace --locked --release`, `cargo clippy -- -D warnings`, `cargo build --release`).
> - **Giữ an toàn dữ liệu bản Flutter:** dùng thư mục cô lập `amc-rust/` (chỉ đọc khi import/đối chiếu DB Flutter, không sửa đè DB đang chạy của Flutter).
> - **Không đụng các file Flutter/Android đang sửa dở** trong working tree (trừ khi người dùng yêu cầu).
> - **Giữ `Cargo.lock` ổn định (`--locked`)** khi chưa thực sự cần thêm crate ngoài.

---

## Tổng quan tiến độ

| Chặng | Phạm vi | Trạng thái | Kiểm thử xác nhận |
|---|---|---|---|
| **Chặng 0** (Codex nền tảng) | Khung Iced Console, 16 màn hình mẫu, Giá vàng/xăng + widget nổi, tối ưu D1 Rust/Wasm cho `amc-api` & `amc-relay` | **HOÀN TẤT** (`amc-api` & `amc-relay` đã deploy 26/12/2026) | `amc-api` 82/82, `amc-relay` 66/66 |
| **Chặng 1** | Lõi Desktop hằng ngày: Projects/Release + AI Notes + Auto-Healer, Git Manager + GitHub PR, Plan Studio đầy đủ, API Tool persistence + Quick Requests + Team Sync | **HOÀN TẤT** (26/12/2026) | `cargo fmt` PASS · `clippy -D warnings` 0 lỗi · `cargo test --release` **33/33 PASS** · `amc-desktop.exe` `20,9 MB` |
| **Chặng 2** | Dữ liệu & Bảo mật: tương thích đọc/mở Két sắt Flutter cũ, chia sẻ link E2E (`/v1/shares`), Team QA Vault (`/v1/teams/:teamId/qa-vault/*`), lưu credential OS (Windows DPAPI / macOS encrypted store) | **HOÀN TẤT** (26/12/2026) | `cargo fmt` PASS · `clippy -D warnings` 0 lỗi · `cargo test --release` **41/41 PASS** (khớp byte-exact vector `amc-share.v1` + DPAPI) · `amc-desktop.exe` `21,95 MB` |
| **Chặng 3** | Công cụ dọn dẹp & tiện ích: Disk Cleaner xóa thật + Mobile Cleaner ADB, Mail Cleaner thật (xóa/di chuyển/lọc), AAB Check chữ ký & cài thử, FlowFin đầy đủ, Analytics & AMC Pro Billing | **HOÀN TẤT** (26/12/2026) | `cargo fmt` PASS · `clippy -D warnings` 0 lỗi · `cargo test --release` **49/49 PASS** (headless, 0 popup) · `amc-desktop.exe` `23,01 MB` |
| **Chặng 4** | Đồng bộ UI/Theme & Tích hợp OS: đủ 9 theme động (Console, Cyber, Default, Clay Sáng/Tối, Glass Sáng/Tối, Pro Basic Sáng/Tối) + song ngữ VI/EN, tự khởi động OS, App Guard (Argon2id + dò `AmcAppGuard`), Telegram Bot, AMC Remote (`amc-relay`) & tài liệu | **HOÀN TẤT** (26/12/2026) | `cargo fmt` PASS · `clippy -D warnings` 0 lỗi · `cargo test --release` **52/52 PASS** (headless 9 theme × VI/EN, 0 popup) · `amc-desktop.exe` `23,72 MB` |

---

## Chi tiết Chặng 1 — ĐÃ HOÀN TẤT (26/12/2026)

### 1. Lớp domain dùng chung (`rust/core/src/`)
- `rust/core/src/lib.rs`: export `api_tool`, `git`, `healer`, `market`, `plan`, `project`.
- `rust/core/src/project.rs`: nhận diện `applicationId` (`build.gradle(.kts)`), `ANDROID_FLAVOR` (`android/env.properties`), `bundleId` (`project.pbxproj`), tách `versionName+versionCode`, `ProjectReleaseConfig`, cắt & ghi changelog CH Play (`<= 500` ký tự vào `{code}.txt` và `default.txt`).
- `rust/core/src/healer.rs`:
  - **Tier 0 Exclusion Guard** (chạy đầu tiên, tuyệt đối không tự sửa): `play_store_permission_denied`, `apple_store_permission_denied`, `signing_or_keystore_error`, `store_policy_or_review_block`.
  - **13 Playbook Tier 1** (`AndroidDuplicateVersionCode`, `IosDuplicateBuildNumber`, `GradleCleanCache`, `GradleDaemonOom`, `GradleWrapperChmod`, `PodInstallSync`, `PodRepoUpdate`, `PodUtf8`, `IosCleanPubPod`, `FlutterCleanPubGet`, `FastlaneBundleInstall`, `FastlaneTrimChangelog`, `TransientNetworkRetry` — tắt với bước upload).
  - **Workspace Guard** (`is_forbidden_path`, `is_allowed_cache_dir`) chặn `.git/**`, `.env*`, `key.properties`, `*.jks`, `*.p8`, `*service-account*.json`…
  - AI Release Note prompt builder, cleaner (xóa code fence & prefix conventional commit), quality validator (độ dài >= 45, tên app, CTA, cấm thuật ngữ kỹ thuật nội bộ), và fallback.
- `rust/core/src/git.rs`: chuẩn hóa SSH/HTTPS/SCP về canonical key `host/owner/repo`, parser `git status --porcelain=v1 -b -uall`, model `GitHubUser`, `RepoAccess`, `PullRequestSummary`, `scrub_token`.
- `rust/core/src/plan.rs`: `WorkItem` + `PlanReminder` chuẩn JSON `schemaVersion 3` của Flutter, kiểm tra ràng buộc nghiệp vụ (`blockedReason`, checklist hoàn tất trước `review`/`done`, chặn đóng `plan` còn task con mở), `parse_quick_add` (`!p0..p3`, `#tag`, `^mai 15:00`), `DueState`.
- `rust/core/src/api_tool.rs`: struct JSON khớp 100% `cloudflare/amc-api/src/apiTools.ts` (`ApiToolSnapshot`, `ApiToolCollection`, `ApiToolEnvironment`, `ApiToolFolder`, `ApiToolRequest`, `ApiToolAuth`, `ApiToolQuickRequest`, `ApiToolHistoryEntry`), bộ nội suy `interpolate_template` (`{{var}}`), và `merge_snapshots`.

### 2. Lớp ứng dụng Desktop (`rust/src/`)
- `rust/src/store.rs`: mở rộng `amc-rust/studio.sqlite3` thêm bảng `reminders`, `project_release_config`, `release_ledger`, `git_repo_links`, `api_tool_store`, `api_tool_history`; hỗ trợ `Edit::QuickAdd`, `Edit::Move` (reorder + optimistic lock), `Edit::ToggleCheck`, `Edit::AddNote`, `Edit::Archive`, `Edit::Delete`, `add_reminder` (max 3 active), `act_reminder` (`ack` có recurrence, `snooze`, `start`, `done`, `cancel`), `reconcile_reminders_tx`, `import_from_flutter_plan_db` (mở `SQLITE_OPEN_READ_ONLY`), `export_plan_backup` (JSON v3).
- `rust/src/net.rs`:
  - `login` gọi `/v1/me` lấy `AuthSession` gồm `team_id`, `team_name`, `team_role`.
  - `generate_release_notes`: Gemini 3.5 Flash (`POST .../v1beta/interactions`) → tự động fallback `POST /v1/ai/release-notes` (Workers AI) khi 429 hoặc chưa có Gemini key → 1 lần quality retry → fallback Git commits.
  - GitHub REST API (`github_verify`, `github_repo_access`, `github_list_prs`, `github_create_pr` kèm auto-lookup PR mở khi gặp HTTP 422).
  - AMC Team API Tools sync (`team_load_api_tools`, `team_replace_api_tools`, `team_delete_api_collection`, `team_import_local_api_tools`) và `execute_api_tool_request` (hỗ trợ `{{var}}`, Auth `none|bearer|basic|apiKey`, Body `raw|urlEncoded`, giới hạn 2 MiB).
- `rust/src/tools.rs`: chạy lệnh release có biến môi trường (`PLAY_TRACK`, `UPLOAD_PLAY_IMAGES`, `SKIP_PLAY_IMAGE_CHECK`, `ANDROID_PACKAGE_NAME`, `ANDROID_FLAVOR`), hỗ trợ gửi stdin và hủy lệnh qua `watch::Receiver<bool>`; bộ thao tác Git CLI đầy đủ kèm HTTPS PAT `http.extraHeader` + scrub token; `collect_release_commits`; `execute_playbook` kèm backup snapshot & `rollback_snapshot`.
- `rust/src/ledger.rs`: lưu bền vững 500 bản ghi lỗi đã làm sạch vào SQLite, gắn rule/category/playbook và ghi nhận kết quả tự sửa/rollback.
- `rust/src/milestone1.rs`: toàn bộ state & message dispatcher `M1` cho 4 cụm tính năng Chặng 1.
- `rust/src/main.rs`, `rust/src/view.rs`, `rust/src/view/projects.rs`, `rust/src/view/personal.rs`, `rust/src/view/developer.rs`, `rust/src/view/workspace.rs`: nối đầy đủ giao diện tương tác Console + test cây UI headless cho 16 màn hình & mọi sub-tab (`headless_ui_tests`).

### 3. Lệnh kiểm chứng lại Chặng 1 (headless)
```powershell
$env:Path = "$env:USERPROFILE\.cargo\bin;$env:Path"
cargo fmt --manifest-path rust/Cargo.toml --all -- --check
cargo clippy --manifest-path rust/Cargo.toml --workspace --locked --all-targets -- -D warnings
cargo test --manifest-path rust/Cargo.toml --workspace --locked --release
cargo build --manifest-path rust/Cargo.toml --workspace --locked --release
```

---

## Chi tiết Chặng 2 — ĐÃ HOÀN TẤT (26/12/2026)

### 1. Lớp bảo mật dùng chung (`rust/core/src/security.rs`)
- Model đầy đủ `SafeItemRecord` (đủ 6 loại Flutter: `password | apiKey | env | jsonKey | note | file`, kèm `url`, `notes`, `fileName`, `project`, `source`, `favorite`, `createdAt`, `updatedAt`) và `SafeSettings` (clamped `autoLockMinutes`, `lockOnClose`, `clipboardSeconds`).
- `zip_safe_segment` (bỏ dấu tiếng Việt và ký tự đường dẫn không an toàn khớp `safe_zip_packer.dart`) + `build_project_kit` dựng cấu trúc `README.txt`, `secrets.txt` và đường dẫn tương đối cho các tệp cấu hình/keystore.
- `validate_share_password` (ASCII in được >= 8 ký tự), `build_single_share_payload` và `build_bundle_share_payload` (loại bỏ `source` cục bộ, chỉ gửi `notes` khi bật tùy chọn).
- Model đầy đủ cho `/v1/shares` (`ShareSummary`, `ShareMeta`) và `/v1/teams/:teamId/qa-vault/*` (`QaVaultMeta`, `QaVaultKdf`, `QaAccountDoc`, `QaAccountSecret`, `QaAccountStatus`, `QaAccountLease`, `QaVaultSnapshot`).

### 2. Mật mã, OS Credential Store, Két sắt & UI (`rust/src/`)
- `rust/src/secret_store.rs`: lưu bí mật theo OS vào `amc-rust/secrets.enc.json` (không thêm crate mới):
  - **Windows:** Win32 DPAPI (`crypt32.dll` `CryptProtectData` / `CryptUnprotectData`, user-scoped, `CRYPTPROTECT_UI_FORBIDDEN`, tự `LocalFree` và xóa vùng nhớ).
  - **macOS:** HKDF-SHA256 từ `IOPlatformUUID` (`amc.secret-store.v1`) + AES-256-GCM khớp định dạng `secrets.json` của Flutter; Linux dùng `/etc/machine-id`.
  - Tự động lưu & khôi phục: `auth.session_token` (tự đăng nhập qua `GET /v1/me` khi mở app), `amc.git_manager.github_pat`, `amc.gemini_api_key`, và cache khoá Team QA Vault `qa_desk.vault.<teamId>`.
- `rust/src/share_crypto.rs`:
  - **E2E Share (`amc-share.v1`):** `PBKDF2-HMAC-SHA256` (600.000 vòng) + `HKDF-SHA256` (`enc`/`access`) + `AES-256-GCM` (AAD `amc-share.v1:<id>`) + unpadded base64url + `accessHash = SHA-256(UTF-8(base64url(accessKey)))`. **Đã ghim test vector dùng chung `HGW-FZJe6hd71He22BrlUA` từ `test/safe_share_test.dart` và vượt qua 100% byte-exact.**
  - **Team QA Vault (`qav1:`):** `Argon2id` (`19456 KiB`, `2`, `1`) + `AES-256-GCM` (không AAD) + padded base64url khớp `VaultCipher` của Flutter (`check = "qa-desk-vault"`).
  - **Xuất ZIP dự án (`export_project_zip`)**: đóng gói `README.txt`, `secrets.txt` và các tệp đính kèm/env/jsonKey của dự án.
- `rust/src/vault.rs`: nâng cấp đầy đủ 6 loại `SafeItemRecord`, thêm `upsert`, `delete`, `toggle_favorite`, `change_code`, `read_file_attachment` (`<= 1 MB`), và **đọc/nhập chỉ đọc từ két Flutter `amc-safe.vault`** (`find_flutter_vault_paths`, `read_flutter_vault_items`, `merge_imported` — không bao giờ ghi đè tệp két Flutter).
- `rust/src/net.rs`: bổ sung `restore_session` (`GET /v1/me`), đầy đủ API `/v1/shares` (`create`, `list`, `revoke`, `open_safe_share_link`) và toàn bộ 11 endpoint `/v1/teams/:teamId/qa-vault/*` (`meta`, `accounts`, `statuses`, `leases`, `audit`).
- `rust/src/milestone2.rs`, `rust/src/view/personal.rs`, `rust/src/view/workspace.rs`, `rust/src/main.rs`:
  - Két sắt gồm 3 tab (**Két cá nhân** | **Chia sẻ link E2E** | **Team QA Vault**), giữ nguyên màn hình khoá cửa két `Dial`/`Door` cho chế độ đối chiếu, hỗ trợ lọc/tìm/sửa/xóa/yêu thích/đính kèm file/đổi mã/nhập Flutter `.vault`/xuất ZIP, tạo & thu hồi & giải mã kiểm thử link E2E, và quản lý đầy đủ Team QA Vault (tạo/mở/khoá, CRUD tài khoản mã hóa, giải mã, cập nhật status `ok|loginFailed|disabled`, mượn/trả lease 30 phút, ghi audit).
  - Mục **Cài đặt → Bảo mật & Khởi động** hiển thị trạng thái OS Credential Store và nút xoá PAT / Gemini key đã lưu.
  - Mở rộng `headless_ui_tests` phủ toàn bộ tab Két sắt, Link chia sẻ E2E và Team QA Vault không mở popup window.

---

## Chi tiết Chặng 3 — ĐÃ HOÀN TẤT (26/12/2026)

### 1. Lớp domain & parser thuần (`rust/core/src/tools_core.rs`)
- **Disk Cleaner Path Guard (`is_disk_delete_allowed`):** chặn ổ gốc (`C:\`, `/`), thư mục hệ thống Windows/macOS, thư mục cá nhân gốc (`Desktop`, `Documents`, `Downloads`, `.ssh`, `.git`, `AppData/Local/Temp` gốc…), đường dẫn `..`; chỉ cho phép xóa mục con bên trong vùng an toàn.
- **Mobile Cleaner (ADB):** `canonicalize_android_path`, `is_android_path_allowed` (bảo vệ `/storage/emulated/0` cùng `DCIM`, `Pictures`, `Download`, `Android/data`…), `quote_posix_arg`, `is_valid_android_package_name`, `is_valid_host_port`, các parser `parse_adb_devices`, `parse_df_kilobytes`, `parse_pm_packages_with_paths`, `parse_dumpsys_diskstats`.
- **Mail Cleaner:** `compress_uid_ranges`, `batch_uid_ranges`, `group_mail_by_sender`, chuẩn hóa tiêu đề tiếng Việt `normalize_mail_subject`, bộ bảo vệ thư trả lời `is_reply_mail_subject` (`RE:`/`FW:`/`FWD:`/`TRA LOI:`).
- **AAB / APK Check:** parser thuần Rust `parse_elf_header` đọc `PT_LOAD` `p_align` kiểm tra căn lề 16 KB (Android 15+), `parse_env_text`, `mask_env_value`, `is_non_prod_url_value`, `is_suspicious_secret_asset`, `contains_private_key_material`, `normalize_fingerprint`.
- **FlowFin & Pro Billing / Analytics:** định dạng tiền tệ VND số nguyên minor (`format_vnd`, `parse_vnd_input`), model FlowFin, bộ dựng **EMVCo / NAPAS VietQR (`QRIBFTTA` + CRC-16/CCITT-FALSE)** khớp 1:1 `viet_qr_builder.dart`, và model Analytics/Billing.

### 2. Lớp dịch vụ & giao diện Desktop (`rust/src/`)
- `rust/src/cleaners.rs`: quét cache hệ thống/Dev Windows & macOS + thư mục build dự án (`build`, `.dart_tool`, `target`, `.next`, `.turbo`, `node_modules`), xóa vĩnh viễn có xác nhận & tolerant entry-by-entry (không đi theo symlink/junction), dọn Thùng rác (`Clear-RecycleBin` / `~/.Trash`), cùng đầy đủ backend **Mobile Cleaner ADB** (tự dò `adb`, liệt kê USB/Wi-Fi, kết nối Wi-Fi ADB, xem bộ nhớ `df -k`, `pm trim-caches`, danh sách app & gỡ cài đặt, quét & xóa tệp lớn có xác nhận).
- `rust/src/mail_cleaner.rs`: kết nối IMAP TLS thật, kiểm tra capability (`UIDPLUS`, `MOVE`, `X-GM-EXT-1`, `\Trash`), liệt kê thư mục, giải mã tiêu đề RFC 2047 (`B`/`Q`), lọc theo dung lượng/từ khóa, nhóm theo người gửi, chuyển Thùng rác (`UID MOVE`) khi server hỗ trợ hoặc xóa 2 bước an toàn (`UID STORE +FLAGS (\Deleted)` → hoàn tác → xác nhận `EXPUNGE`), hỗ trợ tùy chọn lưu thông số IMAP vào OS Credential Store (`secret_store`).
- `rust/src/aab_check.rs`: parser ASN.1 DER + **PKCS#7 SignedData** thuần Rust đọc trực tiếp chứng chỉ ký `META-INF/*.RSA|EC|DSA` ra `Subject`, `SHA-256`, `SHA-1`, `notBefore/notAfter` và chặn debug keystore; kiểm tra cấu trúc `B01`, chữ ký `B04`, Flutter AOT release `B06`, ABI 64-bit `B07`, căn lề 16 KB `B08`, R8 mapping `B12`, `.env` đóng gói `E00/E02`, rò rỉ bí mật `E06`, và cài thử lên thiết bị ADB (`adb install` / `bundletool`).
- `rust/src/net.rs`: nâng cấp hoàn chỉnh **FlowFin** (tự động `POST /v1/auth/refresh` khi 401, lưu phiên vào `secret_store`, `/v1/bootstrap`, `/v1/stats/overview`, CRUD `/v1/transactions` kèm `id`/`clientMutationId`/`baseVersion` & tiền dạng chuỗi, `/v1/wallets`), toàn bộ **AMC Pro Billing** (`/v1/billing/status`, `/v1/billing/redeem`, admin keys/grant/payment-config), và **Feature Analytics** (`/v1/analytics/access`, `/v1/analytics/features`).
- `rust/src/milestone3.rs`, `rust/src/view/{workspace,developer,personal}.rs`, `rust/src/main.rs`: nối giao diện đầy đủ 5 cụm tính năng (Dọn ổ cứng + ADB, Mail Cleaner, AAB Check, FlowFin, Cài đặt Pro Billing & Analytics) và mở rộng `headless_ui_tests` đạt **49/49 PASS** (0 popup window), `clippy -D warnings` 0 lỗi, `amc-desktop.exe` `23,01 MB`.

---

## Chi tiết Chặng 4 — ĐÃ HOÀN TẤT (26/12/2026)

### 1. Hệ thống 9 Theme động & Song ngữ VI/EN (`rust/src/theme.rs`, `rust/src/l10n.rs`)
- `rust/src/theme.rs`: ánh xạ chính xác đủ **9 bảng màu Flutter** (`Console`, `Cyber`, `Default`, `Clay Sáng`, `Clay Tối`, `Glass Sáng`, `Glass Tối`, `Pro Basic Sáng`, `Pro Basic Tối`) kèm điều chỉnh bo góc theo phong cách (`radius_scale`) và áp dụng trực tiếp 2 thanh trượt **Độ trong suốt / Độ bóng mặt kính** khi dùng Glass Sáng/Tối. Toàn bộ 7 file view (`view.rs`, `shell.rs`, `projects.rs`, `developer.rs`, `workspace.rs`, `personal.rs`, `prices.rs`) đã chuyển từ hằng màu tĩnh sang bảng màu động `pal()` và đồng bộ với `iced::Theme::custom` ở cấp daemon.
- `rust/src/l10n.rs`: chuyển đổi tức thì **Tiếng Việt / English (`vi`/`en`)** không cần khởi động lại, lưu bền vững cùng `theme` trong `ui_settings` (`studio.sqlite3`), phủ Shell, thanh bên, Trung tâm công cụ, Cài đặt, tiêu đề cửa sổ và trạng thái.

### 2. Tích hợp Hệ điều hành, App Guard, Telegram & AMC Remote (`rust/src/os_bridge.rs`, `rust/src/milestone4.rs`, `rust/src/net.rs`)
- **Tự khởi động cùng OS (`os_bridge.rs`):** đọc/ghi `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` (`AppManagementCenterRust`) trên Windows, `~/Library/LaunchAgents/vn.tommyhuyn.amc.rust.plist` trên macOS, và `~/.config/autostart/amc-rust.desktop` trên Linux; bật/tắt trực tiếp tại **Cài đặt → Bảo mật & Khởi động**.
- **App Guard (`Page::Guard` trong `view/personal.rs` & `os_bridge.rs`):**
  - Dò trạng thái Windows `AmcAppGuard` SYSTEM service (`sc.exe query AmcAppGuard`) và Windows Remote Unlock Credential Provider (`%ProgramData%\AppManagementCenter\RemoteUnlock\public-key.json`) chỉ đọc, không ảnh hưởng bản Flutter.
  - Cấu hình App Guard cô lập tại `amc-rust/app_guard.json` với băm mật khẩu **Argon2id** (`19456 KiB / 2 / 1`) + so sánh hằng thời gian + cơ chế khóa lũy tiến sau 5 lần sai (`30s → 60s → 120s → ... → 900s`), tự khóa lại khi rời tab, thêm/bật/tắt/gỡ danh sách ứng dụng bảo vệ.
- **Telegram Bot (`Projects → Tùy chọn → Telegram`):** lưu `Bot Token` + `Chat ID` mã hóa trong OS Credential Store (`secret_store`), gửi tin nhắn kiểm thử và gửi trực tiếp Release Note qua Telegram Bot API (`sendMessage`).
- **AMC Remote & Thông báo đẩy (`Projects → Tùy chọn → Thông báo` & `Điều khiển`):** lưu URL `amc-relay` + `DESKTOP_API_TOKEN` trong `secret_store`, hỗ trợ gửi heartbeat (`POST /api/desktop/heartbeat`, tự động mỗi 30 giây khi bật nhận lệnh nền), tạo mã ghép đôi 10 phút (`POST /api/pairings`), xem & gỡ điện thoại liên kết (`GET/DELETE /api/devices`), gửi thông báo đẩy thử (`POST /api/test-notifications`), đọc hàng đợi lệnh từ xa (`GET /api/desktop/commands` & `/api/desktop/control-commands`), và khóa màn hình máy trực tiếp (`LockWorkStation` / `pmset`).
- **Tài liệu & Kiểm chứng:** cập nhật `rust/README.md`, mở rộng `headless_ui_tests` dựng cây giao diện qua **tất cả 9 theme × 2 ngôn ngữ VI/EN**, App Guard khóa/mở và các panel Telegram/Relay:
  - `cargo fmt --all -- --check`: **PASS**
  - `cargo clippy --workspace --locked --all-targets -- -D warnings`: **0 cảnh báo**
  - `cargo test --workspace --locked --release`: **52/52 PASS** (`amc-api-report`: 1 · `amc-core`: 23 · `amc-desktop`: 28 · 0 popup window)
  - `cargo build --workspace --locked --release`: **PASS** → `rust/target/release/amc-desktop.exe` (`24,871,936 bytes` / `23,72 MB`)
  - `rust/Cargo.toml` & `rust/Cargo.lock`: **giữ nguyên 100% (`--locked`)**, không thêm crate ngoài.

### Các hạng mục hậu kỳ tùy chọn (ngoài mã nguồn Windows hiện tại)
- Chạy kiểm thử build `.app` thực tế trên máy macOS (`bash tool/amc_macos.sh`) và ký số phân phối (Authenticode Windows / Developer ID + notarization macOS) khi sẵn sàng đóng gói phát hành thay thế bản Flutter.

---

## Chi tiết Đợt đồng bộ UI Flutter & Sửa lỗi Billing (UI Fidelity Pass — 26/12/2026)

### 1. Sửa lỗi parse JSON null trên `GET /v1/billing/status` (Founder Lifetime)
- `rust/core/src/tools_core.rs`: thêm custom serde deserializer `deser_null_str` cho các chuỗi trong `BillingEntitlement`, `VietQrPaymentConfig`, `BillingStatus`, `BillingLicenseKey`, `AnalyticsTeamOption`, `AnalyticsAccess`, `AnalyticsFeatureRow`, `AnalyticsFeaturesReport` để xử lý đúng JSON `null` (như `"grantedAt": null` trên tài khoản `founder_lifetime` từ Cloudflare Worker).
- Tự động gọi `M3::BillingLoad` ngay khi đăng nhập (`Msg::Session`) hoặc tự khôi phục phiên (`M2::SessionRestored`) để badge trên top bar hiển thị ngay `FOUNDER` / `PRO` thay vì `ID`.

### 2. Trang Đăng nhập / Auth Gate toàn màn hình (`rust/src/view/auth.rs`, `rust/src/net.rs`)
- Bổ sung đầy đủ cổng xác thực khớp Flutter (`auth_gate.dart` + `login_view.dart`):
  - **Màn hình chờ khôi phục phiên (`auth_loading_view`)** trong lúc đọc phiên từ OS Credential Store.
  - **Trang Đăng nhập / Đăng ký (`login_view`)** không viền (frameless `StandaloneWindowTitleBar`), thẻ trung tâm 460px có logo AMC, chuyển đổi `Đăng nhập` / `Đăng ký`, hiện/ẩn mật khẩu, tùy chọn `Tạo nhóm` (`POST /v1/teams`) hoặc `Vào bằng mã mời` (`POST /v1/teams/join`), khung báo lỗi mềm và lối thoát `Tiếp tục chế độ Offline (công cụ cục bộ)`.
  - **Màn hình chọn nhóm (`team_setup_view`)** khi tài khoản đã đăng nhập nhưng chưa thuộc Team.

### 3. Đồng bộ giao diện Floating Widget Giá vàng & Xăng dầu (`rust/src/view/prices.rs`)
- Gỡ bỏ toàn bộ màu tối hardcode (`GOLD_BG`, `SUB`, `0x303237`, `0x2c3037`, `0x222f3d`…), thay bằng bảng màu theo theme khớp 1:1 `gold_widget_window.dart` và `gold_dialog.dart` (`gold_sell`/`gold_buy`/`fuel_z1`/`fuel_z2` sáng & tối + `Color.lerp`).
- Đồng bộ highlight đúng bên theo từng loại tài sản (**Vàng**: nổi bật `Bán ra`; **Xăng dầu**: nổi bật `Vùng 1` màu xanh ngọc), icon + nút đổi loại sản phẩm + chip kỳ xem ăn theo màu tài sản, tăng độ rõ dải gradient sparkline (`0.20 → 0.08`), và làm gọn thanh chân widget để không bị chật/cắt chữ ở kích thước `324×198`.

### 4. Frameless Window Chrome, vật liệu 9 Theme & Read-Only Seed từ Flutter
- **Khung cửa sổ không viền (`main.rs`, `view/shell.rs`, `view.rs`):** `decorations: false`, kích thước mặc định `1440×860`, vùng kéo cửa sổ trên top bar (`Msg::DragMain`) và 3 nút điều khiển Windows tích hợp (`—`, `□`, `×` đỏ `#E81123` khi hover) khớp `window_chrome.dart`.
- **Nâng cấp vật liệu 9 Theme (`theme.rs`, `view.rs`, `shell.rs`):**
  - **Clay Sáng / Clay Tối:** bổ sung bóng nổi 3D (`iced::Shadow`) + gradient mặt trên/dưới (`clay_surface_top → clay_surface_bottom`).
  - **Glass Sáng / Glass Tối:** bổ sung nền 3 quả cầu cực quang **Aurora Frost** (`AuroraBackdrop` canvas) phía sau các panel mờ trong suốt + viền sáng tinh thể (`glass_rim_top`).
  - **Cyber:** bóng phát sáng neon nhẹ (`has_glow`).
  - **Hệ nút bấm & thanh tiến trình:** thay toàn bộ nút xám mặc định của Iced (`action()`, `choice()`, `tile()`) bằng nút bo góc ăn theo palette, và vẽ lại **thanh pin phân đoạn (`BatteryBar` canvas)** ở footer khớp `_BatteryChargePainter` của Flutter.
- **Đọc-chỉ seed lần đầu từ Flutter (`store.rs`):** khi `amc-rust` chưa lưu theme hoặc danh sách dự án gần đây, đọc chỉ-đọc `%APPDATA%\com.example\App Management Center\shared_preferences.json` để kế thừa theme đang dùng (vd: `clayDark`) và các thư mục dự án gần đây (không bao giờ ghi sửa file của Flutter).

### 5. Kiểm chứng sau đợt đồng bộ UI
- `cargo fmt --all -- --check`: **PASS**
- `cargo clippy --workspace --locked --all-targets -- -D warnings`: **0 cảnh báo**
- `cargo test --workspace --locked --release`: **52/52 PASS** (mở rộng `headless_ui_tests` dựng thêm `auth_loading_view`, `login_view`, `team_setup_view`, Floating Gold & Fuel Widget qua đủ 9 theme, và regression test JSON `null` của `founder_lifetime`; 0 popup window)
- `cargo build --workspace --locked --release`: **PASS** → `rust/target/release/amc-desktop.exe` (`24,937,472 bytes` / `23,78 MB`)
- `rust/Cargo.toml`, `rust/Cargo.lock`, và toàn bộ mã nguồn Flutter/Android: **không bị sửa đổi**.

---

## Kế hoạch Chuẩn hoá Toàn diện (Chặng A → F)

### Chặng A — Icon `.exe`/Taskbar & Sửa 3 lỗi gốc — ĐÃ HOÀN TẤT (27/12/2026)
- `rust/build.rs` *(mới)*: đọc trực tiếp `windows/runner/resources/app_icon.ico` và sinh Win32 `.res` resource (`RT_ICON` + `RT_GROUP_ICON` ID 1) thuần Rust không thêm crate ngoài (`--locked`), tự động link vào `amc-desktop.exe` (xác minh icon nhúng thành công bằng `ExtractAssociatedIcon`).
- `rust/src/main.rs`: thêm `app_window_icon()` giải mã `assets/images/amc_logo.png` (64×64 RGBA8) truyền vào `window::Settings::icon` cho cả cửa sổ chính và floating widget (đồng bộ Taskbar & `Alt+Tab`), kèm unit test kiểm chứng.
- `rust/src/view/shell.rs`, `rust/src/theme.rs`, `rust/src/milestone4.rs`, `rust/src/view/workspace.rs`:
  - Sửa lỗi `backdrop_shell()` xếp lớp nền đục che kín `AuroraBackdrop` trên Glass Sáng/Tối.
  - Sửa công thức ngược dấu của thanh trượt **Độ trong suốt** (độ trong suốt cao → alpha thấp hơn, khớp `cyber_theme.dart`) và mặc định `[26, 65]`.
  - Đồng bộ lại cờ `glass_light` theo `palette.is_light` mỗi khi đổi theme và khi nạp cài đặt.
- Kiểm chứng: `cargo fmt --check` PASS · `cargo clippy --workspace --locked --all-targets -- -D warnings` **0 cảnh báo** · `cargo test --workspace --locked --release` **52/52 PASS** · `amc-desktop.exe` (`25,282,560 bytes`, có icon Win32).

### Chặng B — Vật liệu 3D thật cho Clay, Glass Aurora & Cyber — ĐÃ HOÀN TẤT (27/12/2026)
- `rust/src/theme.rs`: bổ sung đầy đủ token vật liệu khớp `clay_light.dart`, `clay_dark.dart`, `glass_light.dart`, `glass_dark.dart`, `cyber.dart` (`clay_shadow_light`, `clay_inner_highlight`, `clay_inner_shadow`, `clay_well`, `card_border`, `glass_rim_bottom`, `glass_sheen`, `glass_well`, `glass_gloss`, `has_scanlines`, `has_corner_brackets`, cùng helper `well()` và `chrome()`).
- `rust/src/view/material.rs` *(mới)*: lớp phủ vector không chặn click (`MaterialOverlay` + `ShellBackdropCanvas`):
  - **Clay Sáng/Tối:** vát sáng cạnh trên bên trong (`clay_inner_highlight`), gờ bóng dày cạnh dưới bên trong (`clay_inner_shadow`), viền sáng hướng trên→dưới, kết hợp bóng nổi ngoài và nền hốc lõm `clay_well` cho ô nhập/tab/log + 2 quầng sáng studio nền.
  - **Glass Sáng/Tối:** 4 quả cầu cực quang nhiều vòng mềm, ánh sáng góc trên-trái, vệt phản chiếu chéo Liquid Glass theo thanh Độ bóng, catchline mảnh cạnh trên, viền khúc xạ chuyển sắc và 3 preset kính nhanh (`Siêu trong` / `Cân bằng` / `Mờ mịn`).
  - **Cyber:** 2 quầng neon xanh cyan/xanh lá, lưới tọa độ HUD `32×42px`, đường quét scanlines và 4 dấu ngoặc góc `┏ ┓ ┗ ┛`.
- `rust/src/view.rs`, `rust/src/view/{shell,auth,projects,workspace,prices}.rs`: nâng cấp `tile()`, `card_3d()`, `panel_box()`, sửa lỗi hover xám đục của `btn()`, thêm độ nổi/nhấn 3D khi hover/press trên nút Clay, và phủ hiệu ứng vật liệu lên cả Floating Gold/Fuel Widget.
- Kiểm chứng: `cargo fmt --check` PASS · `cargo clippy --workspace --locked --all-targets -- -D warnings` **0 cảnh báo** · `cargo test --workspace --locked --release` **52/52 PASS** · `amc-desktop.exe` (`25,266,688 bytes`).

### Chặng C — Thao tác nhỏ (Micro-interactions & Window Ergonomics) — ĐÃ HOÀN TẤT (27/12/2026)
- `rust/src/view/palette.rs` *(mới)* & `rust/core/src/security.rs`: bổ sung **Command Palette Modal thực thụ (`Ctrl+K` / `Ctrl+P`)** với bộ chấm điểm tìm mờ không dấu tiếng Việt (`fold_vietnamese_text` + `fuzzy_score`), quét Dự án gần đây, Hành động Release, Lane Fastlane, Script `auto/`, 12 Công cụ, 9 Theme, Ngôn ngữ VI/EN, Cài đặt và bật/tắt bố cục; hỗ trợ đầy đủ `↑`/`↓`/`Enter`/`Esc` và lưu lịch sử MRU.
- `rust/src/view.rs`, `rust/src/view/{shell,auth}.rs`, `rust/src/main.rs`:
  - **Resize cửa sổ không viền 8 hướng** (`wrap_resize_edges` với 4 cạnh + 4 góc `window::drag_resize` + con trỏ `Resizing*`), **double-click thanh tiêu đề phóng to/khôi phục**, đồng bộ trạng thái `is_maximized` (`□ ↔ ❐`) và làm mờ nhẹ nút caption khi mất focus (`is_focused`), bấm logo AMC quay về Dự án.
  - **Global Toast / Snackbar** tự ẩn sau 2,6 giây cho các thao tác Sao chép/Lưu, **Tooltip** trên nút icon (`tip()`), thay thanh cuộn ẩn bằng **thanh cuộn mảnh 5px** ăn theo palette.
  - **Activity Rail** bổ sung vạch chỉ báo `3px` bên trái, chấm cam khi chạy lệnh ở nền, chấm trạng thái công cụ đang mở và nút đóng nhanh `×` khi mở rộng.
  - **Account Popover** trên top bar hiển thị tên/email thật, gói/hạn dùng, nút *Nâng cấp Pro* (khi Free), mở nhanh Billing/Analytics/Settings/Đăng xuất; bổ sung phím tắt `Esc`, `Ctrl+S`, `Ctrl+Enter`, `Ctrl+L` và xác nhận trước khi xóa ticket Plan Studio.
- Kiểm chứng: `cargo fmt --check` PASS · `cargo clippy --workspace --locked --all-targets -- -D warnings` **0 cảnh báo** · `cargo test --workspace --locked --release` **53/53 PASS** (thêm unit test fuzzy palette & overlay headless) · `amc-desktop.exe` (`25,552,896 bytes`).

### Chặng D — Core Release App (Phần 1): Live Streaming Log, Stdin thật, Sửa 4 Tab & 7 Tác vụ — ĐÃ HOÀN TẤT (27/12/2026)
- `rust/src/tools.rs`: bổ sung `execute_streaming()` truyền `stdout`/`stderr` trực tiếp theo thời gian thực qua `mpsc` (hỗ trợ cả dòng nhắc không có `\n`), bộ nhận diện prompt xác nhận `detect_yes_no_prompt()`, kênh `stdin_rx` ghi thẳng vào tiến trình đang chạy không khởi động lại, `kill_process_tree()` (`taskkill /F /T /PID` trên Windows), `generate_android_keystore()` (`keytool`), và `scaffold_android_cicd()`.
- `rust/src/milestone1.rs`, `rust/src/main.rs`, `rust/src/view/shell.rs`: gom dòng log mỗi 60ms mượt mà không giật UI, gắn tiến độ thật + trạng thái Hoàn tất/Thất bại vào thanh pin phân đoạn `BatteryBar` ở footer, bổ sung bộ lọc/xoá/sao chép/mở rộng khung Log và thanh xác nhận 1 chạm **Có (y) / Không (n)**.
- `rust/src/view/projects.rs`: sửa dứt điểm lỗi hiển thị trùng 4 tab trung tâm với badge số lượng (`Bản trên store`, `Luồng tự động` cho script `auto/`, `Lệnh Fastlane` lưới 2 cột theo nền tảng Android/iOS, `Tác vụ & Git (7)` với Git Manager + Pull nhánh inline + `flutter clean` + `flutter pub get` + Update Fastlane + Clone CI/CD Thích ứng/Dự phòng + Tạo Keystore `.jks` inline); nâng cấp danh sách Dự án gần đây có lọc, dấu tích dự án đang mở, nút mở thư mục và gỡ mục cũ.
- Kiểm chứng: `cargo fmt --check` PASS · `cargo clippy --workspace --locked --all-targets -- -D warnings` **0 cảnh báo** · `cargo test --workspace --locked --release` **54/54 PASS** (thêm test live streaming stdin + prompt detection) · `amc-desktop.exe` (`25,833,472 bytes`).

### Chặng E — Core Release App (Phần 2): Guided 8-Step Release Pipeline, Live CH Play, CI/CD Doctor & Tài nguyên — ĐÃ HOÀN TẤT (27/12/2026)
- `rust/src/release_workflow.rs` *(mới)*, `rust/src/secret_store.rs`, `rust/src/store.rs`:
  - **Guided 8-Step Release Pipeline (`release_workflow_modal`):** hộp chọn mục tiêu **Android (CH Play)** / **iOS (TestFlight / Remote Mac via AMC Relay)** khi dự án có cả 2 nền tảng; tự chạy **Preflight** (kiểm tra Git, nhánh, `pubspec.yaml`, `Fastfile`, Google Play JSON, phiên bản CH Play hiện tại và đề xuất `nextName+nextCode`), sau đó chạy tuần tự 8 bước (*Preflight → Version Code → Version Name → Release Notes → Commit & Push → Build AAB → Upload CH Play → Xác nhận & Telegram*), có nút **Dừng**, **Thử lại bước lỗi**, và cập nhật tiến độ thật `BƯỚC X/8` xuống thanh pin footer.
  - **Live CH Play Version Check (`fetch_ch_play_store_version`):** lưu mã hoá **Google Play Service Account JSON** (`KEY_GOOGLE_PLAY_JSON`) vào OS Credential Store, tự ghi tệp tạm (dọn sạch bằng RAII `Drop`), chạy Fastlane kiểm tra `STORE_CODE_ONLY`, và hiển thị badge so sánh **Mới hơn / Trùng / Thấp hơn CH Play** ngay ở tab *Bản trên store*.
  - **CI/CD Environment Doctor (`run_cicd_doctor`):** quét song song 10 công cụ (`flutter`, `dart`, `git`, `java`, `keytool`, `ruby`, `bundle`, `fastlane`, `adb`, `bash`) ngay trong `Tùy chọn → Thiết lập` kèm thanh sức khỏe và bộ lọc mục thiếu.
  - **Danh mục Tài nguyên dự án (`project_resources` trong SQLite):** thêm/tìm kiếm/lọc theo 6 loại (`Link`, `Store`, `Figma`, `API Docs`, `Tài khoản`, `Ghi chú`), mở URL, copy (kèm Toast) và xoá trong `Tùy chọn → Tài nguyên`.
- Kiểm chứng: `cargo fmt --check` PASS · `cargo clippy --workspace --locked --all-targets -- -D warnings` **0 cảnh báo** · `cargo test --workspace --locked --release` **56/56 PASS** (thêm unit test `STORE_CODE_ONLY`, `compute_next_version`, `update_pubspec_version` và render headless modal Release / Doctor / Tài nguyên) · `amc-desktop.exe` (`26,183,680 bytes`).

### Chặng F — Chế độ Pro Basic Tối giản, System Tray Windows & App Guard Quit Veto — ĐÃ HOÀN TẤT (27/12/2026)
- `rust/src/view/pro_basic.rs` *(mới)*, `rust/src/os_bridge.rs`, `rust/src/view/shell.rs`, `rust/src/view/projects.rs`, `rust/src/view.rs`, `rust/src/milestone4.rs`, `rust/src/main.rs`:
  - **Pro Basic Dedicated Workspace (Themes 7 & 8 — `pal().is_pro_basic`):** chuyển toàn bộ khung sang layout tối giản kiểu IDE/Linear gồm thanh tiêu đề `44px` có inline Project Switcher + menu `···`, Rail `48px` chỉ icon (tối đa 5 ghim), màn hình Dự án 1 cột `1080px` có dải Store strip ghim đầu + danh sách hàng phẳng `40px` (`Luồng tự động` | `Fastlane` | `Tác vụ & Git`), ngăn **Tùy chọn trượt phải `376px`** (đóng bằng `Esc`/scrim), **Console `30px` thu gọn** kèm thanh tiến độ `2px` tự mở rộng khi chạy lệnh, và Tools Hub dạng danh sách phẳng `920px`.
  - **Windows Native System Tray (`Shell_NotifyIconW` FFI thuần, 0 crate mới):** tạo luồng cửa sổ ẩn Windows nạp đúng icon `ID 1` của `amc-desktop.exe`, hỗ trợ click/double-click mở lại cửa sổ, menu chuột phải (*Mở App Management Center*, *Tạm dừng / Tiếp tục nhắc hẹn*, *Thoát hoàn toàn*), tự dọn icon (`NIM_DELETE`) khi thoát.
  - **Close-to-Tray & App Guard Quit Veto:** bấm nút `×` khi App Guard đang bật & khoá sẽ mở hộp thoại `quit_guard_modal` yêu cầu nhập mật khẩu Argon2id để thoát hẳn hoặc bấm **Thu gọn xuống khay**; khi có nhắc hẹn Plan Studio / AMC Remote / Widget nổi đang chạy nền, bấm `×` sẽ ẩn cửa sổ xuống khay hệ thống thay vì tắt hẳn.
- Kiểm chứng cuối cùng (toàn bộ 6 Chặng A → F): `cargo fmt --all` PASS · `cargo clippy --workspace --locked --all-targets -- -D warnings` **0 cảnh báo** · `cargo test --workspace --locked --release` **56/56 PASS** (headless, 0 popup) · `EXE_ICON=32x32` · `rust/Cargo.toml` & `rust/Cargo.lock` giữ nguyên 0 crate mới · `rust/target/release/amc-desktop.exe` (`26,496,512 bytes`).
