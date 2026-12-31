# AMC desktop bằng Rust

Bản chuyển đổi đang phát triển trên nhánh `codex/amc-rust`. Giao diện và xử lý desktop đều viết bằng Rust. Dùng Iced, ưu tiên GPU, có thể build với tiny-skia khi cần. Dùng lại logo gốc trong repo. Chưa thay thế bản Flutter. Chưa có bộ cài ký số hoặc di chuyển dữ liệu cũ.

## Chạy thử trên macOS hoặc Windows

Cài Rust stable bằng rustup. Trên macOS cần Xcode Command Line Tools, trên Windows cần Visual Studio Build Tools với C++ và Windows SDK. Chạy từ thư mục gốc của repo.

```sh
cd rust
cargo run --locked --release -- --demo
```

Trên Mac cũng có thể chạy `bash tool/amc_macos.sh` **từ thư mục gốc**. Lệnh build một gói `.app` ký ad hoc trong thư mục mới ở `rust/target/` và chạy chế độ mẫu. Dùng `bash tool/amc_macos.sh --measure` để ghi hai lượt đo, hai bảng Markdown và 16 ảnh vào thư mục riêng. Đây là gói thử trên máy phát triển. Chưa ký Developer ID hay công chứng để phát hành.

Bỏ `--demo` để mở thư mục thật hoặc đăng nhập. Bản mẫu dùng dữ liệu giả lập về giá và ổ đĩa, không đọc hồ sơ thật. Chỉ chạy lệnh release của dự án bạn tin tưởng. Script chạy trong thư mục dự án và phải hỗ trợ chế độ không tương tác. Các công cụ ngoài như git, bash, dart và fastlane cần có trong PATH cho tác vụ liên quan. Chỉ chạy các công cụ khi đã cấu hình môi trường phù hợp.

## So sánh giao diện và hiệu năng

```sh
cargo test --workspace --locked --release
cargo run --locked --release -- --screenshots amc-captures
cargo run --locked --release -- --benchmark amc-times.json
cargo run --locked --release -- --benchmark amc-settled.json --settled
```

Dùng thư mục ảnh trống, tên JSON mới. Để cửa sổ hiện cho đến khi ứng dụng tự thoát. Bài đo dùng dữ liệu mẫu. Cần kiểm tra `complete` và 165 phần tử `samples`. `redrawUs` tính đến lúc bắt đầu xử lý redraw, `handledUs` tính đến khi ứng dụng nhận lại sự kiện vẽ. Cả hai đều tính từ lúc gửi thông điệp Rust. Không đo thời gian từ chuột vật lý tới màn hình. Bài `--settled` chờ thêm trước khi bấm widget để kiểm tra cửa sổ đã chuẩn bị sau khi đã ổn định ở trang giá 1,2 giây. Trường `widgetPrepared` cho biết cửa sổ đã được yêu cầu tạo trước lúc bấm. Thêm `--no-default-features` trước `--` để so sánh khi chỉ dùng CPU. Bản build riêng cho CPU dùng màu nền trung bình trên các khung lớn để giảm chi phí vẽ. Bản mặc định giữ nền chuyển màu. Dùng [tiện ích đối chiếu](../tool/amc_audit/README.md) để đọc JSON và tạo trang so sánh ảnh.

Dữ liệu công việc, trạng thái repo, các mục ghim, trạng thái mở rộng thanh bên và cấu hình xem trước mặt kính nằm trong `amc-rust/studio.sqlite3` thuộc thư mục dữ liệu cục bộ của người dùng. Phiên AMC chỉ giữ trong RAM. Biến `AMC_API_BASE_URL` dành cho máy chủ thử nghiệm tin cậy. Mặc định dùng máy chủ AMC. Tránh gửi thông tin thật khi thử nghiệm.

[Phạm vi và tiêu chí chuyển đổi](../docs/performance-optimization-plan.md)

## Ghi công

Các ký hiệu trong `assets/amc-icons.otf` là tập con của Material Icons do Google cung cấp cùng Flutter SDK, tạo bằng font-subset. [Giấy phép CC BY 4.0](assets/materialicons_license.txt).

## Báo cáo Cloudflare D1

Worker `cloudflare/amc-api` dùng `api/` để chọn truy vấn theo phạm vi team và kiểm tra số ngày báo cáo. Cài đích Wasm cho Rust stable trước khi chạy Worker. Wrangler tự build module trong `.wrangler/rust`. Lệnh sau chạy từ thư mục `rust/`.

```sh
rustup target add wasm32-unknown-unknown
cd ../cloudflare/amc-api
npm ci
npm run typecheck
npm test
npx wrangler deploy --dry-run
```

Relay thông báo có [nhánh riêng](https://github.com/MineKnight2711/AppReleaseCenterNotification/tree/codex/amc-rust). Cần build và phát hành từng Worker riêng. Không thay đổi schema của D1.

## Hiện trạng tính năng (đã hoàn tất Chặng 0 → Chặng 4)

- **Projects / Release & Auto-Healer:** Nhận diện `pubspec.yaml` (`versionName+versionCode`), `applicationId`/`ANDROID_FLAVOR`, `bundleId`, truyền biến môi trường release (`PLAY_TRACK`, `UPLOAD_PLAY_IMAGES`, `SKIP_PLAY_IMAGE_CHECK`), gửi stdin & hủy tiến trình, sinh AI Release Notes (Gemini 3.5 Flash → Workers AI `/v1/ai/release-notes` → Git fallback), ghi changelog CH Play `<= 500` ký tự, Tier-0 Exclusion Guard + 13 Tier-1 Playbooks kèm snapshot/rollback & Error Ledger SQLite (500 bản ghi).
- **Git Manager, Plan Studio & API Tool:** Liên kết thư mục local cho 21 repo, Git CLI đầy đủ với PAT + scrub token, GitHub PR API; Plan Studio đầy đủ quick-add (`!p0 #tag ^mai 15:00`), move/reorder optimistic lock, checklist/notes/due/blocked, tối đa 3 nhắc hẹn lặp, nhập chỉ đọc từ Flutter DB & backup JSON v3; API Tool lưu SQLite, Environments `{{var}}`, Quick Requests & đồng bộ Team `/v1/teams/:teamId/api-tools`.
- **Bảo mật & Dữ liệu (Chặng 2):** OS Credential Store (`amc-rust/secrets.enc.json` dùng Windows DPAPI / macOS Hardware UUID AES-256-GCM / Linux machine-id), Két sắt 6 loại + nhập chỉ đọc két Flutter `amc-safe.vault` + xuất ZIP dự án, Chia sẻ link E2E `amc-share.v1` (`/v1/shares`, khớp byte-exact test vector Flutter/Worker), và Team QA Vault (`qav1:` Argon2id + 11 endpoint).
- **Công cụ & Dịch vụ (Chặng 3):** Disk Cleaner quét cache hệ thống/Dev + build dự án và xóa an toàn có Path Guard & xác nhận + dọn Thùng rác; Mobile Cleaner qua ADB (USB/Wi-Fi, `df -k`, `pm trim-caches`, gỡ app, xóa tệp lớn); Mail Cleaner IMAP TLS (lọc/nhóm, chuyển Thùng rác `UID MOVE` hoặc xóa 2 bước `Flag + EXPUNGE`); AAB/APK Check (PKCS#7 DER SHA-256/SHA-1, ELF 16 KB `PT_LOAD`, `.env`/rò rỉ khoá, cài thử ADB/`bundletool`); FlowFin đầy đủ (auto-refresh 401, ví/ngân sách/giao dịch); AMC Pro Billing (EMVCo VietQR + Redeem + Owner Admin) & Feature Analytics (7/30/90 ngày).
- **Giao diện, Ngôn ngữ & OS (Chặng 4):** Đủ 9 theme động (`Console`, `Cyber`, `Default`, `Clay Sáng/Tối`, `Glass Sáng/Tối`, `Pro Basic Sáng/Tối`) kèm độ trong suốt/độ bóng mặt kính trực tiếp, song ngữ Tiếng Việt / English tức thì, Tự khởi động cùng OS (Windows HKCU Run / macOS LaunchAgent / Linux autostart), App Guard cô lập (Argon2id + khóa lũy tiến + dò dịch vụ `AmcAppGuard`), Telegram Bot và AMC Remote (`amc-relay`).

## Lưu ý còn lại trước khi phát hành thay thế Flutter

- **Kiểm thử thủ công trên macOS & ký số phân phối:** Toàn bộ kiểm thử tự động và build release đã được xác minh trên Windows (`x86_64`); cần build/chạy thử gói `.app` bằng `bash tool/amc_macos.sh` trên máy Mac và ký số Windows Authenticode / macOS Developer ID + notarization trước khi phát hành cho người dùng cuối.
- **Dữ liệu cô lập an toàn:** Bản Rust lưu dữ liệu riêng tại `amc-rust/` (`studio.sqlite3`, `vault.sqlite3`, `secrets.enc.json`, `app_guard.json`), chỉ đọc khi import từ Flutter và không ghi đè dữ liệu Flutter đang chạy.
- Theo dõi tiến độ chi tiết tại [docs/rust-refactor-milestones.md](../docs/rust-refactor-milestones.md).
