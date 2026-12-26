# AMC desktop bằng Rust

Bản chuyển đổi đang phát triển trên nhánh `codex/amc-rust`. Giao diện và xử lý desktop đều viết bằng Rust. Dùng Iced, ưu tiên GPU, có thể build với tiny-skia khi cần. Dùng lại logo gốc trong repo. Chưa thay thế bản Flutter. Chưa có bộ cài ký số hoặc di chuyển dữ liệu cũ.

## Chạy thử trên macOS hoặc Windows

Cài Rust stable bằng rustup. Trên macOS cần Xcode Command Line Tools, trên Windows cần Visual Studio Build Tools với C++ và Windows SDK. Chạy từ thư mục gốc của repo.

```sh
cd rust
cargo run --locked --release -- --demo
```

Bỏ `--demo` để mở thư mục thật hoặc đăng nhập. Bản mẫu dùng dữ liệu giả lập về giá, không đọc hồ sơ thật. Chỉ chạy lệnh release của dự án bạn tin tưởng. Script chạy trong thư mục dự án và phải hỗ trợ chế độ không tương tác. Các công cụ ngoài như git, bash, dart và fastlane cần có trong PATH cho tác vụ liên quan. Chỉ chạy các công cụ khi đã cấu hình môi trường phù hợp.

## So sánh giao diện và hiệu năng

```sh
cargo test --workspace --locked --release
cargo run --locked --release -- --screenshots amc-captures
cargo run --locked --release -- --benchmark amc-times.json
```

Dùng thư mục ảnh trống, tên JSON mới. Để cửa sổ hiện cho đến khi ứng dụng tự thoát. Bài đo dùng dữ liệu mẫu. Cần kiểm tra `complete` và 165 phần tử `samples`. `redrawUs` tính đến lúc bắt đầu xử lý redraw, `handledUs` tính đến khi ứng dụng nhận lại sự kiện vẽ. Cả hai đều tính từ lúc gửi thông điệp Rust. Không đo thời gian từ chuột vật lý tới màn hình. Thêm `--no-default-features` trước `--` để so sánh khi chỉ dùng CPU.

Dữ liệu công việc nằm trong `amc-rust/studio.sqlite3` thuộc thư mục dữ liệu cục bộ của người dùng. Phiên AMC chỉ giữ trong RAM. Biến `AMC_API_BASE_URL` dành cho máy chủ thử nghiệm tin cậy. Mặc định dùng máy chủ AMC. Tránh gửi thông tin thật khi thử nghiệm.

[Phạm vi và tiêu chí chuyển đổi](../docs/performance-optimization-plan.md)

## Ghi công

Các ký hiệu trong `assets/amc-icons.otf` là tập con của Material Icons do Google cung cấp cùng Flutter SDK, tạo bằng font-subset. [Giấy phép CC BY 4.0](assets/materialicons_license.txt).
