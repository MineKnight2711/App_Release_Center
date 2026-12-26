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

## Giới hạn bản thử

- Sổ lỗi theo dõi tối đa 250 lần chạy lệnh thất bại trong phiên và nhận biết lần chạy lại thành công. Chưa hỗ trợ tự sửa hoặc rollback.
- Các bộ lọc Git và Plan Studio chuyển qua các lựa chọn bằng cách bấm liên tiếp. Trạng thái bảo trì và triển khai chỉ lưu trong hồ sơ Rust cục bộ.

- Chỉ dùng dữ liệu giả khi thử Két sắt. Dữ liệu thử thuộc `amc-rust/vault.sqlite3`. Chưa kiểm tra việc trao đổi két giữa hai phiên bản. Đóng trang sẽ khóa két. Chưa có bảo vệ bằng App Guard.
- IMAP chỉ đọc UID và kích thước của tối đa 500 thư. Chưa kiểm thử máy chủ thật. API Tool giữ request, header và token trong RAM của phiên. Tránh dùng bí mật thật trong bản thử.
- Danh mục, lọc và thao tác Git hỗ trợ kiểm tra cục bộ. Máy cần có Git trong PATH. Để clone, chọn thư mục cha rồi kiểm tra lệnh trước khi xác nhận.
- `--screenshots` chụp 16 trạng thái với dữ liệu mẫu. Không cung cấp quyền phát hành, kết nối IMAP, mã két hoặc thông tin người dùng cho kịch bản này.
- `--demo` dùng dữ liệu giá mẫu và khóa các thao tác liên quan đến hồ sơ. API Tool và nút mở liên kết vẫn có thể truy cập mạng khi người dùng chủ động chọn.
