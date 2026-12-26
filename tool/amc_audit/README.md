# Đối chiếu AMC tại máy

Tiện ích Rust độc lập, chỉ đọc JSON và ảnh PNG đã có. Chạy từ thư mục gốc repo với Rust stable. Không cần kết nối dịch vụ AMC, tài khoản hay cơ sở dữ liệu.

## Đọc độ trễ

```sh
cargo run --release --locked --manifest-path tool/amc_audit/Cargo.toml -- rust/macos.json
```

Chương trình kiểm đủ 165 thao tác và số mẫu từng nhóm, sau đó in p50, p95 và tối đa theo mili giây. Nguồn là `handledUs` trong tệp của `--benchmark`. Giá trị của lần đầu chỉ có một mẫu trên mỗi lượt. Đo từ thông điệp Rust đến sự kiện vẽ, chưa bao gồm toàn bộ thời gian chuột và hiển thị vật lý.

## Tạo trang đối chiếu

Chuẩn bị hai thư mục ảnh RGB hoặc RGBA. Mỗi thư mục dùng cùng tên cho 16 trạng thái.

```text
projects.png  tools.png  gold.png  popup.png
git.png       api.png    monitor.png  aab.png
ledger.png    plan.png   disk.png  mail.png
safe.png      guard.png  flowfin.png  settings.png
```

Trong thư mục đầu đặt ảnh chụp phần nội dung Flutter. Thư mục thứ hai được tạo bằng tùy chọn `--screenshots` của AMC Rust. Chụp cùng kích thước vùng nội dung, thiết bị, DPI, theme, trạng thái mở và dữ liệu. Giữ riêng widget nổi. Dùng tên tệp HTML mới.

```sh
cargo run --release --locked --manifest-path tool/amc_audit/Cargo.toml -- flutter-captures rust/macos-captures amc-compare.html
```

Mở HTML trong trình duyệt. Chọn màn hình, kéo thanh chia hoặc đặt hai ảnh cạnh nhau. Ảnh đều được nhúng trong HTML. Giữ tệp này ở máy cá nhân nếu có thông tin tài khoản, dữ liệu giám sát hoặc đường dẫn nội bộ. Ảnh lệch kích thước được so sánh từ góc trái trên của vùng chung. Không tự động căn ảnh, đổi kích thước hay bỏ qua chữ. Bảng báo cả khác biệt tuyệt đối và pixel có một kênh RGB lệch hơn 12 mức. Chi tiết ở [báo cáo](../../docs/rust-performance-report.md).

```sh
cargo test --locked --release --manifest-path tool/amc_audit/Cargo.toml
```
