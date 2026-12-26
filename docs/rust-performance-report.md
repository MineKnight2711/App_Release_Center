# AMC · Kết quả chuyển sang Rust ngày 26/12/2026

Bản thử native trong [rust/](../rust/README.md) dùng Iced cho giao diện và Rust cho xử lý desktop. **Chưa đủ điều kiện thay thế Flutter.** Đã đối chiếu 16 màn hình và trạng thái ở theme Console trên Windows. Chưa đạt yêu cầu giống hệt toàn bộ UI. Nhánh `codex/amc-rust` giữ ứng dụng gốc để đối chiếu và quay lại. Mã chính dùng cho các phép đo nằm ở [da1785e](https://github.com/MineKnight2711/App_Release_Center/commit/da1785eca7057f9257e4f3787303b41e3e7e7bdf). Relay độc lập ở [1672bb9](https://github.com/MineKnight2711/AppReleaseCenterNotification/commit/1672bb9).

## Có thể dùng đến đâu

**Cả 12 công cụ trong Trung tâm công cụ đều chưa đạt đủ chức năng và giao diện như Flutter.** 11 công cụ có xử lý một phần. Khóa ứng dụng chỉ có màn hình trạng thái, chưa thực thi khóa. Không cộng lẫn số màn hình, số trạng thái widget và số công cụ. Chưa kiểm kê hết từng thao tác nhỏ, hàng loạt tích hợp nền và các chức năng mobile.

Đã có thể chạy thử riêng trên máy. Tiếp tục dùng Flutter cho dữ liệu thật, phát hành ứng dụng, quản lý khóa và tác vụ cần độ tin cậy. Bản Rust sử dụng hồ sơ SQLite khác. Không dùng bí mật thật hoặc chuyển két cũ vào bản thử.

## Bản Flutter đã tối ưu để thử trước

Chạy `flutter run -d windows --release` hoặc `flutter run -d macos --release` từ thư mục gốc. Không cần cài Rust cho bản Flutter. Khởi động lại ứng dụng để nạp thay đổi native. Chưa deploy Cloudflare.

### Kết quả Flutter Windows

Hai lượt profile trên cùng máy và cùng kịch bản 165 thao tác, cửa sổ 2.240 × 1.260 pixel, Console, tỉ lệ 175%, 240 Hz, giá mẫu 365 ngày. Mỗi cột p95 được tính độc lập trên từng nhóm. Cột giảm so sánh p95, làm tròn. Số liệu không bao gồm thời gian mạng hoặc D1.

| Thao tác | Mẫu mỗi lượt | p95 cũ (ms) | p95 mới (ms) | Giảm |
|---|---:|---:|---:|---:|
| Quay lại Dự án | 20 | 289,71 | 115,37 | 60% |
| Mở lại Trung tâm công cụ | 20 | 318,91 | 122,43 | 62% |
| Mở lại Giá vàng & xăng | 20 | 502,07 | 110,98 | 78% |
| Đổi kỳ biểu đồ | 21 | 165,76 | 37,17 | 78% |
| Hiện lại widget | 20 | 33,73 | 13,12 | 61% |
| Ẩn widget | 21 | 322,57 | 70,88 | 78% |
| Về Công cụ khi widget còn hiện | 20 | 329,34 | 93,10 | 72% |

Bật widget lần đầu giảm từ 2.066,03 xuống 1.093,82 ms. Mỗi bản chỉ có một lần bật đầu. Vẫn có độ trễ do mở cửa sổ Flutter riêng. Kịch bản bấm widget để mở rộng biểu đồ có chèn thời gian chờ cố định nên chưa có số trực tiếp cho thao tác đó. Raster p95 giảm từ 220,59 xuống 69,86 ms. Chưa đạt ngân sách 4,17 ms mỗi khung ở 240 Hz.

Bộ chạy Flutter Windows release vẫn gồm 44 tệp, tăng từ 49.579.407 lên 49.596.303 byte, chênh 16,5 KiB. Bản build tại máy gồm cả các thay đổi Flutter có sẵn trong thư mục làm việc. Commit tối ưu chỉ chứa các thay đổi liên quan tới đợt này.

- Tách vùng vẽ của thanh trên, thanh bên và từng trang. Giữ nguyên bố cục, trạng thái và thao tác khóa khi rời công cụ nhạy cảm.
- Chỉ mở bộ hẹn giờ cho mục giá đang xem. Tab ẩn dừng tải định kỳ. Khi quay lại hoặc hiện widget, dùng lại giá vừa tải thành công trong một phút. Nút làm mới vẫn gửi yêu cầu. Widget có lịch riêng khi hiển thị.
- Bỏ các lần gửi trùng dữ liệu biểu đồ qua kênh native. Trên Windows giảm gọi đổi vị trí, đổi kích thước và ép vẽ lại. Trên macOS tránh đưa cửa sổ nổi lên trước ở mỗi lần cập nhật dữ liệu.
- 55 kiểm thử giá vàng, xăng và lịch vẽ đã qua. Khi mở widget từ biểu đồ đã có giá, kiểm thử xác nhận chỉ một lần gửi trạng thái hiển thị và không thêm lần gọi API. Thử chuyển từ vàng sang xăng và trở lại đã xác nhận tab ẩn không tiếp tục tải theo chu kỳ.
- Lượt profile mới ghi đủ 165 thao tác, 1.711 khung, không có lỗi Flutter được ghi nhận. Cả hai lần trình đo đều kết thúc với mã Windows `-1073740771` sau khi lưu JSON. Có một phiên AMC Debug đang mở trong lúc đo. Mỗi bản đo một lượt, chưa chứng minh mức cải thiện trên máy khác. Bản Release bổ sung bỏ một lần ép vẽ sau khi widget báo đã vẽ xong. Chưa đo lại thay đổi cuối này, chưa đo trên Mac.

## Mốc trước khi tối ưu Flutter và số đo Rust

Windows 11, i9-14900HX, màn hình 240 Hz, tỉ lệ hiển thị 175%. Kịch bản dùng dự án mẫu, lịch sử 365 ngày, không chờ mạng. Flutter có 1 lượt 165 thao tác. Rust có 6 lượt hoàn tất, tổng 990 thao tác, gồm 3 lượt bấm ngay và 3 lượt có thời gian chờ để chuẩn bị cửa sổ trước lần bật widget đầu tiên. p95 là giá trị ở vị trí làm tròn lên của 95% số mẫu đã sắp xếp. Các số dưới đây tính bằng mili giây. Hiệu năng có thể đổi khi chạy trên máy khác, dùng dự án lớn hoặc có dịch vụ nền.

| Thao tác | Mẫu Flutter / Rust | Flutter profile p50 / p95 | Rust release mặc định p50 / p95 |
|---|---:|---:|---:|
| Quay lại Dự án | 20 / 120 | 140,52 / 289,71 | 2,25 / 7,48 |
| Mở lại Trung tâm công cụ | 20 / 120 | 189,50 / 318,91 | 1,92 / 3,73 |
| Mở lại Giá vàng & xăng | 20 / 120 | 200,88 / 502,07 | 2,25 / 5,02 |
| Đổi kỳ 7 và 30 ngày | 21 / 126 | 83,59 / 165,76 | 1,52 / 3,33 |
| Hiện lại widget | 20 / 120 | 17,06 / 33,73 | 17,89 / 51,94 |
| Ẩn widget | 21 / 126 | 122,47 / 322,57 | 10,52 / 22,02 |
| Bấm widget để mở biểu đồ | 20 / 120 | Chưa có mốc vẽ tương đương | 15,45 / 53,81 |

**Cách đo khác nhau.** Flutter tính từ sự kiện con trỏ giả lập đến lúc raster xong khung có nội dung. Với widget Windows, mốc mở là tín hiệu visible + ready. Kịch bản mở rộng widget Flutter có khoảng chờ cố định 300 ms, nên không dùng để suy luận độ trễ. Rust tính từ lúc gửi thông điệp nội bộ đến lúc xử lý sự kiện redraw của đúng cửa sổ (`handledUs`). Sự kiện này không xác nhận màn hình vật lý đã hiển thị. Kích thước cửa sổ cũng có thể thay đổi theo hệ điều hành. Không suy ra phần trăm tăng tốc Flutter → Rust từ bảng này. Probe Flutter ghi đủ dữ liệu và không báo FlutterError trong bài đo, nhưng trình chạy Windows kết thúc với mã -1073740771 sau khi ghi JSON. Cần kiểm tra tiếp quy trình thoát của probe.

- Flutter ghi được 749 khung hình. Thời gian build trung vị 2,06 ms, raster trung vị 47,37 ms và raster p95 220,60 ms. Cả 749 mẫu raster đều vượt 4,17 ms. Khâu vẽ cần được ưu tiên kiểm tra trên máy này. Chưa xác định mức ảnh hưởng của driver hoặc môi trường chạy probe.
- Flutter mở đầu Trung tâm công cụ mất 92,21 ms, biểu đồ 294,15 ms, widget 2.066,03 ms. Mỗi số chỉ có một mẫu. Trung vị 6 lần khởi động độc lập của Rust cho hai trang lần lượt là 19,82 và 10,30 ms.
- Rust mở widget lần đầu khi bấm ngay mất **104,82 – 126,06 ms**, trung vị 116,87 ms. Khi ở trang giá ổn định 1,2 giây, Rust yêu cầu tạo trước cửa sổ ẩn. Kịch bản `--settled` chờ 2,1 giây, kết quả **23,63 – 52,64 ms**, trung vị 24,14 ms. Chỉ 3 mẫu mỗi trường hợp. Đây là dời chi phí khởi tạo ra trước thời điểm bấm. Chưa đo chi phí bộ nhớ hoặc khựng lúc tạo cửa sổ ẩn.
- Vẫn có lúc khựng. Bấm widget mở biểu đồ có mẫu đến 142,45 ms, ẩn cửa sổ có mẫu đến 432,13 ms. Không suy luận hết khựng từ các lần nhanh nhất.
- Bản chỉ dùng CPU ở da1785e có p95 mở lại công cụ 1.169,39 ms, trang giá 185,93 ms. Sau đó đã thay nền chuyển màu trên các khung lớn bằng màu trung bình riêng ở build CPU. Đã dừng lượt đo bản CPU mới theo yêu cầu, chưa có số đo sau thay đổi này. Bản mặc định vẫn dùng nền chuyển màu.
- Rust giữ cửa sổ widget để hiện lại, dùng chung dữ liệu giá trong RAM, gộp yêu cầu trùng theo sản phẩm và không tải mạng khi chỉ đổi kỳ. Đồng hồ tải lại giá chỉ chạy khi có phiên và trang giá hoặc widget đang hiển thị. Tác vụ SQLite, đọc thư mục, phân tích gói, dẫn xuất khóa và lệnh hệ thống chạy ngoài luồng vẽ.
- Cần đo thêm thao tác chuột thật đến khung hiển thị đầu tiên, thời gian CPU/GPU, bộ nhớ và tỉ lệ khung quá hạn. Ở 240 Hz, ngân sách một khung khoảng 4,17 ms. Các phép đo `handledUs` chưa đủ để kết luận ứng dụng hết khựng.

## Đối chiếu giao diện trên Windows

16 cặp ảnh chụp trực tiếp từ ứng dụng, theme Console, tỉ lệ 175%. 15 cặp có cùng kích thước 2.560 × 1.516 pixel. Widget Flutter là 556 × 336, Rust là 557 × 336. Đối chiếu theo tọa độ gốc trên vùng chung, không thay đổi kích thước. Cột «Khác RGB» đếm mọi pixel có giá trị RGB khác nhau. Cột «Lệch > 12» đếm pixel có ít nhất một kênh R, G hoặc B chênh hơn 12 trên 255. Bỏ qua alpha. Mức 12 chỉ dùng để tìm những vùng khác màu rõ, không phải ngưỡng nghiệm thu. Màu nền chuyển sắc, cách khử răng cưa, kiểu chữ, thời gian, trạng thái ghim, dữ liệu đăng nhập và đường dẫn đều ảnh hưởng kết quả. Một nền tối rộng có thể khiến chỉ số lệch nhỏ dù màn hình còn thiếu chức năng, như API Monitor.

**Chưa có cặp nào trùng từng pixel.** Chưa kiểm tra đủ các theme, hộp thoại, chế độ thu gọn, DPI và trạng thái dữ liệu. Ảnh tham chiếu Flutter có thể chứa thông tin cá nhân, chỉ lưu cục bộ. Dùng [amc-audit](../tool/amc_audit/README.md) để tạo báo cáo ảnh tương tác ngay trên máy.

| Màn hình | Khác RGB | Lệch > 12 | Hiện trạng |
|---|---:|---:|---|
| Dự án | 87,07% | 9,99% | Khung 3 cột và log. Chưa có liên kết store, upload và tạo ghi chú bằng AI. |
| Trung tâm công cụ | 85,45% | 5,94% | 12 thẻ thuộc 3 nhóm. Kiểu chữ, ô tìm kiếm và nhãn tài khoản còn khác. |
| Giá vàng & xăng | 97,04% | 7,02% | Cùng chuỗi mẫu 365 ngày. Đã có nhãn biên, dải mua và bán, ngắt ngày thiếu dữ liệu. Màu, cách làm tròn và thời điểm cập nhật còn khác. |
| Widget nổi | 96,96% | 14,54% | Widget dùng chung dữ liệu giá. Kích thước ảnh lệch một pixel chiều ngang, các nút và chữ còn khác. |
| Git Manager | 85,05% | 11,97% | Danh mục 21 repo. Lọc theo nhóm và trạng thái, mở thư mục và Git cục bộ. Chưa có đủ liên kết GitHub và pull request. |
| API Tool | 95,15% | 10,55% | Có Params, Headers, Auth và Body. Chỉ lưu lịch sử trong phiên. |
| API Monitor | 96,54% | 9,26% | Đọc phản hồi HTTP hoặc mở dashboard trong trình duyệt. Chưa nhúng WebView. |
| Kiểm tra AAB | 90,71% | 6,07% | Chỉ đọc cấu trúc và dung lượng gói. Chưa cài thử hoặc kiểm tra chữ ký. |
| Sổ lỗi Release | 37,46% | 5,39% | Hộp thoại lọc lỗi trong phiên theo dự án và nền tảng. Nhận biết lệnh chạy lại thành công. Chưa tự sửa và rollback. |
| Plan Studio | 34,84% | 9,18% | Có 6 cột, thêm, tìm, sửa, lọc theo loại và ưu tiên. Chưa có nhắc việc và kéo thả. |
| Dọn ổ cứng | 77,75% | 18,37% | Bản mẫu hiển thị ổ đĩa giả lập. Bản thường chỉ phân tích dung lượng, chưa xóa tệp hay quản lý thiết bị. |
| Dọn hộp thư | 87,49% | 9,99% | Chỉ đọc UID và dung lượng. Không xóa thư, không lưu mật khẩu. |
| Két sắt | 89,48% | 16,40% | Đã vẽ lại cửa két bằng Rust. Núm xoay, màu và hiệu ứng còn khác. Dữ liệu thử tách riêng, chưa mở két Flutter. |
| Khoá ứng dụng | 90,97% | 3,03% | Đang hiển thị trạng thái chưa tích hợp với dịch vụ OS. |
| FlowFin | 90,67% | 3,69% | Đăng nhập, kiểm tra dịch vụ, xem bootstrap và danh sách giao dịch. |
| Cài đặt | 95,81% | 16,78% | Theme Console. Tám theme còn lại ở dạng xem trước. Thanh trượt chỉnh bản xem trước mặt kính. |

Sau khi chỉnh bố cục, so với ảnh Rust của commit da394c7 trong cùng bài đối chiếu, tỉ lệ pixel lệch trên 12 mức ở Sổ lỗi giảm từ 31,28% còn 5,39%, Dọn ổ cứng từ 37,70% còn 18,37%, Cài đặt từ 26,72% còn 16,78%, widget từ 25,80% còn 14,54%. Ở FlowFin chỉ số này tăng từ 3,50% lên 3,69%. Đây là thống kê khác biệt hình ảnh ở các trạng thái thử, không dùng làm phần trăm hoàn thành việc chuyển đổi.

## D1

Ảnh dashboard Daily ngày 26/12 cho thấy riêng `amc-relay` có khoảng 16.740 truy vấn, 43.440 dòng đọc. Tổng trên tài khoản là 43.490 dòng. Không dùng ảnh này làm số liệu hai ngày. Trong cửa sổ Insights 24 giờ lúc 11 giờ 18 ngày 26/12 theo giờ Việt Nam, nhóm truy vấn tìm lệnh chạy 16.873 lần và đọc 42.410 trong tổng 57.352 dòng của các nhóm thu được, xấp xỉ 74%. Hệ thống kiểm tra hai hàng đợi ngay cả khi không có người thao tác. Số của Insights và số dashboard có khung giờ và cách tổng hợp khác nhau.

| Phép thử cục bộ | Trước | Sau | Kết quả |
|---|---:|---:|---|
| Số truy vấn hàng đợi trống trong 12 giây, cả hai luồng | 26 | 16 | Giảm 38,5% |
| Dòng đọc một lần hỏi hàng đợi trống trong D1 thử nghiệm | 2 | 0 | Tính trên 300 lệnh đã xong |
| Dòng đọc mỗi lần lấy 10 lệnh trong 100 lệnh khớp | 36 | 11 | Giảm 69,4% |
| Dòng đọc phần tổng hợp theo tính năng và lệnh chưa hoàn tất trên 95 sự kiện | 768 | 329 | Giảm 57,2%, cùng kết quả |

- Relay dùng Rust/Wasm để lập lịch và cấp SQL. `UNION ALL` gộp hai dải có thứ tự của index hiện có, cho lệnh gửi riêng và lệnh cũ không gắn máy. EXPLAIN cục bộ cho thấy hai lần tìm theo index, không cần bảng tạm sắp xếp. Kiểm thử bao gồm lệnh trùng thời điểm, chọn đúng máy, đúng luồng, giới hạn và thứ tự.
- Chờ tối đa giữa các lần thăm dò tăng từ 1 giây lên 1,5 giây với điều khiển và 3 giây với release. Mô phỏng lệnh đến mỗi 100 ms trong cửa sổ 12 giây cho độ trễ xấu nhất tương ứng 1,4 và 2,9 giây, chưa tính mạng hoặc D1. Giảm truy vấn có thể làm chậm nhận lệnh từ điện thoại.
- [Báo cáo analytics](../rust/api/src/lib.rs) tổng hợp theo người dùng rồi theo tính năng. Ghép sự kiện kết thúc qua index chỉ một lần, lấy luôn số lệnh chưa hoàn tất. Truy vấn đếm người dùng hoạt động vẫn tách riêng. [Kiểm thử đối chiếu](../cloudflare/amc-api/test/report-benchmark.test.ts) dùng 40 sự kiện bắt đầu, 35 hoàn tất và 20 lần mở.
- Đã chạy cục bộ và đóng gói `--dry-run`. **Chưa deploy**, chưa đổi schema hay dữ liệu production. Khi triển khai thử, đo lại theo cùng khung giờ, thời gian máy kết nối, số lệnh thực và độ trễ nhận lệnh. Không nhân trực tiếp các tỉ lệ thử nghiệm với 43.440 dòng trên dashboard.

## Bộ chạy và mã nguồn

| Windows x64 release | Tệp | Dung lượng |
|---|---:|---:|
| Flutter, toàn thư mục runner, gồm plugin và App Guard | 44 | 49.579.407 byte, 47,28 MiB |
| Rust, chương trình desktop mặc định | 1 | 19.970.048 byte, 19,04 MiB |
| Rust, bản chỉ dùng CPU | 1 | 13.124.096 byte, 12,52 MiB |

Chênh lệch bộ chạy mặc định là **28,24 MiB, khoảng 59,7%**. Bản Rust chưa có đủ chức năng, tích hợp và tài nguyên của Flutter. Chênh lệch gồm tác động của phạm vi tính năng và công nghệ. Không tính trình cài đặt, toolchain, dữ liệu người dùng hay Git, Bash, Dart, Fastlane cài ngoài. Bản thực thi macOS của da1785e lấy từ GitHub Actions, giải nén 15.972.992 byte, 15,23 MiB. Chưa đo cả gói .app hay đối chiếu dung lượng Flutter macOS.

| Phạm vi | Số tệp | Dòng vật lý | Dòng không trống |
|---|---:|---:|---:|
| Dart hiện hành trong `lib/` ở máy phát triển | 382 | 177.563 | 165.535 |
| Desktop và core trong `rust/src` và `rust/core/src` | 21 | 8.600 | 8.519 |
| Phần Rust/Wasm của amc-api | 1 | 68 | 64 |
| Phần Rust/Wasm của relay | 1 | 65 | 58 |
| Tiện ích đối chiếu trong `tool/amc_audit` | 1 | 198 | 191 |

Đếm theo dòng sau định dạng, gồm chú thích và test nội tuyến, bỏ thư viện ngoài, tệp khóa, mã build và tài sản. **Chưa giảm số dòng mã toàn repo.** Bản song song bổ sung 8.641 dòng Rust không trống trên hai repo cho ứng dụng và Worker, cộng 191 dòng cho tiện ích đối chiếu,, giữ toàn bộ mã Dart. Riêng phần nhận diện dự án có 162 dòng Rust trong `project.rs`, so với 287 dòng Dart trong dịch vụ catalog và ba model liên quan. Rust gom mô hình lệnh nhưng chưa bao gồm mọi getter, mô tả và tùy chọn cũ. Không dùng tỉ lệ này cho toàn bộ ứng dụng.

## Cách chạy

**Flutter** đã có bản sửa sau khi đo mốc ban đầu. Để đo lại bằng profile trên Windows, từ gốc dự án chạy `flutter run -d windows --profile`. Trên Mac dùng `flutter run -d macos --profile`. Với dữ liệu chưa commit ở máy phát triển, hai bản checkout có thể khác nhau.

**Rust** trên Mac cần Rust stable và Xcode Command Line Tools. Từ thư mục gốc của bản clone, chọn nhánh `codex/amc-rust`. Nếu đang ở nhánh này thì cập nhật bằng `git pull --ff-only`.

```sh
git fetch origin
git switch codex/amc-rust
cd rust
cargo run --locked --release -- --demo
```

Bỏ `--demo` để chọn thư mục thật. Từ thư mục gốc, có thể dùng `bash tool/amc_macos.sh` để tạo gói thử và mở demo. Đã kiểm tra cú pháp script và cấu trúc plist, chưa chạy script đóng gói trên Mac. Chi tiết ở [README Rust](../rust/README.md).

## Kiểm thử đã chạy và phần chưa hoàn tất

- [CI Windows và Mac](https://github.com/MineKnight2711/App_Release_Center/actions/runs/51901956073) tại da1785e đã qua bước test và build release cho cả hai nền tảng. Đã dừng workflow khi đến phần đo UI Mac theo yêu cầu tạm dừng kiểm thử. Chưa có kết luận hiệu năng hay độ khớp UI trên Mac. Chưa chạy lại CI sau chỉnh sửa riêng cho bản CPU, script đóng gói và tiện ích đối chiếu.
- Đã chạy kiểm tra định dạng, Clippy và test Rust cục bộ. Hai test tiện ích đối chiếu đã qua. Cargo cảnh báo `imap-proto 0.10.2` có thể không tương thích Rust trong tương lai. Chưa kết nối IMAP, FlowFin hoặc kho bí mật thật để nghiệm thu.
- Đã chạy 82 test Worker API và 66 test relay, kiểm tra Rust, kịch bản hàng đợi và D1 cục bộ. Mỗi Worker cần Rust target `wasm32-unknown-unknown`. [Mã relay và cách chạy](https://github.com/MineKnight2711/AppReleaseCenterNotification/tree/codex/amc-rust).
- Các phần còn thiếu ngoài 12 công cụ gồm các bước release và upload store, QA Vault, dịch vụ hệ điều hành, tray, Telegram, điều khiển từ xa, chuyển dữ liệu Flutter, giao diện mobile, phần còn lại của hai Worker và bản phân phối ký số. Chưa gỡ Flutter hay thay bản cài đang dùng.
