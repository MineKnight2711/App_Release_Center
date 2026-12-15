# Giá vàng trong AMC

Đề xuất ngày 14/12/2026 · Chưa triển khai · Bản đầu cho Windows và macOS

**Mở Giá vàng để xem ngay cửa hàng mua và bán bao nhiêu một lượng, chênh lệch bao nhiêu và giá đang đi theo hướng nào.** Một màn hình, hai con số chính, một biểu đồ. Mở từ **Thêm thao tác → Giá vàng** cạnh FlowFin hoặc tìm `giá vàng`, `gia vang`, `SJC`, `gold` trong Ctrl/⌘ + K. Không cần chọn dự án hay cấu hình ví.

## 1. Trải nghiệm đề xuất

Mặc định **Miếng SJC · Tháng** để lần mở đầu đã có diễn biến 30 ngày. Cho đổi sang **Nhẫn SJC**. Nhớ loại vàng và kỳ xem gần nhất trên máy.

| Vị trí | Hiển thị và thao tác |
|---|---|
| Tiêu đề | Biểu tượng đồng vàng, **Giá vàng**, chọn loại vàng. Ghi đơn vị **triệu đồng/lượng** một lần. |
| Hàng giá | **Mua vào** và **Bán ra** là giá từ phía cửa hàng. Hiện số lớn, chữ số thẳng cột, dấu phẩy thập phân. Dưới mỗi giá là phần trăm thay đổi theo kỳ. **Chênh lệch** = bán − mua, nhỏ hơn hai số chính. |
| Biểu đồ | Chiếm phần lớn cửa sổ. Đường bán màu vàng hổ phách nét liền, đường mua màu xanh lam nét đứt, ký hiệu trùng với nhãn giá. Hai đường dùng chung trục. Chọn một nhãn để xem riêng, chọn lại để hiện cả hai. |
| Khi xem chi tiết | Rê chuột, chạm hoặc dùng ← → để chọn mốc gần nhất trên trục thời gian. Hiện giờ/ngày, giá mua và bán chính xác đến đồng. Giữ nguyên giá mới nhất phía trên. Escape hoặc rời vùng vẽ để bỏ chọn. |
| Chân trang | Tên nguồn có liên kết và thời điểm của bản tin theo giờ Việt Nam. Chỉ thêm nhãn cảnh báo khi dữ liệu chậm hoặc thiếu. |

Giao diện bám theo Console, Cyber và Default qua `AppCyberTheme.palette`. Dùng màu xanh lá/đỏ kèm dấu +/− cho biến động, màu trung tính cho mức 0. Khi thiếu chiều ngang, chuyển chênh lệch xuống hàng phụ, giữ mua và bán cạnh nhau nếu đủ chỗ. Không thêm tin tức, giao dịch, cảnh báo giá hoặc bảng nhiều thương hiệu trong bản đầu.

### Cách đọc ba kỳ

| Kỳ | Trục thời gian, theo Asia/Ho_Chi_Minh | Điểm vẽ |
|---|---|---|
| Ngày | Từ 00:00 hôm nay đến hiện tại | Các lần AMC quan sát được trong ngày, theo giờ thực tế. Dùng nét bậc thang cho giá niêm yết. |
| Tuần | Hôm nay và 6 ngày trước | Mỗi ngày một cặp mua/bán, ngày hiện tại dùng giá mới nhất. |
| Tháng | Hôm nay và 29 ngày trước | Cùng quy tắc với Tuần, giảm số nhãn trục để dễ đọc. |

- Phần trăm mỗi chiều = `(giá mới nhất − giá đầu kỳ) / giá đầu kỳ × 100`. Giá đầu kỳ là điểm hợp lệ đầu tiên trong cửa sổ. Hiển thị khoảng ngày thực tế khi thiếu lịch sử. Có ít hơn hai mốc thì hiện `—`. Hai số giá và chênh lệch không thay đổi khi đổi kỳ.
- Một điểm thì vẽ chấm, kèm **Đang tích lũy dữ liệu**. Ngày chưa có mẫu thì giữ giá gần nhất kèm ngày và cho chuyển thẳng sang Tuần. Không chia giá cuối ngày thành các điểm giả theo giờ, không biến dữ liệu thiếu thành 0. Ngắt đường ở ngày bị thiếu hoặc khoảng mất hơn 15 phút giữa hai lần lấy mẫu.
- Dùng VND/lượng dạng số nguyên trong kho và API. Giá chính hiển thị tối thiểu hai chữ số thập phân theo đơn vị triệu, tăng độ chính xác nếu có phần lẻ cần giữ. Nội dung chi tiết luôn dùng đồng/lượng.

## 2. Nguồn đã kiểm tra

Ngày 14/12/2026, hai trang [bảng giá SJC](https://www.sjc.com.vn/gia-vang-online) và [tra cứu SJC](https://www.sjc.com.vn/bieu-do-gia-vang) trả HTTP 403 khi gọi trực tiếp từ máy phát triển. Dùng bảng chính thức để đối chiếu thủ công. Đề xuất Worker thu thập JSON định kỳ từ [API công khai của Vàng.Today](https://www.vang.today/vi/api). Nguồn này công bố đơn vị VND/lượng cho vàng trong nước và chu kỳ cập nhật 5 phút. Đây là nguồn tổng hợp, có thể trễ so với cửa hàng.

| Lần gọi thử | Kết quả quan sát và cách dùng |
|---|---|
| [Bảng hiện tại](https://www.vang.today/api/prices) | HTTP 200. Một lần gọi lấy cả `prices.SJL1L10` (miếng) và `prices.SJ9999` (nhẫn). Đọc `buy`, `sell`, `currency` trong từng mã và `timestamp` (giây Unix) ở cấp bản tin. |
| [30 ngày miếng](https://www.vang.today/api/prices?type=SJL1L10&days=30) và [30 ngày nhẫn](https://www.vang.today/api/prices?type=SJ9999&days=30) | Mỗi mã trả 30 dòng từ 15/11 đến 14/12/2026, mới trước. Đọc `history[].date` và `history[].prices[code]`, sắp xếp tăng dần. |
| [Một ngày nhẫn](https://www.vang.today/api/prices?type=SJ9999&days=1) | Một dòng tổng hợp. `updates` là số lần cập nhật, không có chuỗi giá từng giờ. AMC phải tự lưu mẫu trong ngày. |

Phản hồi thực tế khác ví dụ `data[]` trong tài liệu. Trước khi bật lịch, lưu mẫu kiểm thử tối giản cho từng dạng phản hồi, kiểm tra lại từ môi trường Worker, kiểm tra điều kiện sử dụng và đối chiếu hai mã với bảng SJC cùng thời điểm. Ghi đúng **Vàng.Today** và giờ bản tin, không gán giờ đó cho lần SJC đổi giá.

Nếu nguồn chính không đáp ứng, [iGold](https://igoldvn.com/api-cong-khai) là phương án riêng cho **miếng SJC 1 lượng tại TP.HCM**. Đã thử được giá mới nhất và 30 ngày. Phải hiển thị [Dữ liệu: iGold](https://igoldvn.com/) theo điều khoản. Không thay ngầm nhà cung cấp, ghép giá khác khu vực hoặc dùng giá miếng cho nhẫn.

## 3. Luồng dữ liệu

**Vàng.Today → Cloudflare Worker của AMC → D1 → API AMC → Flutter.** Worker lấy một bảng giá chung cho mọi người, kể cả khi AMC đóng. Đổi kỳ chỉ lọc trên máy.

1. **Lấy mẫu.** Bổ sung lịch `*/5 * * * *` trong `cloudflare/amc-api/wrangler.jsonc`. Phân nhánh theo `event.cron` trong `src/index.ts`, giữ `cleanupAnalytics` ở lịch `17 * * * *` hiện có. Một lượt gọi cho cả hai mã mỗi 5 phút, tương đương 288 lượt/ngày trước khi tính đồng bộ lịch sử. Không gọi nguồn theo số người mở ứng dụng.
2. **Kiểm tra.** Trong `src/gold.ts`, chỉ gọi URL cố định, giới hạn thời gian chờ, kiểm tra trạng thái, mã, VND, thời gian và số nguyên dương với mua ≤ bán. Bỏ riêng mã lỗi. Bản tin cũ hơn bản đang có không được ghi đè giá mới. Khi 429, tôn trọng `Retry-After`. Khi lỗi mạng hoặc sai cấu trúc, giữ bản tốt gần nhất và thử ở lượt sau.
3. **Lưu.** Đề xuất migration `0005_gold_prices.sql` sau khi kiểm tra lại số thứ tự. Lưu `gold_samples` với khóa duy nhất (nguồn, mã, khoảng 5 phút UTC), thời điểm quan sát, thời điểm bản tin, mua và bán. Cùng khoảng chỉ giữ lần hợp lệ mới nhất. Lưu `gold_daily` với khóa (nguồn, mã, ngày Việt Nam), mua, bán và loại dữ liệu. Giữ mẫu 3 ngày và bản ngày 45 ngày, dọn theo chỉ mục mỗi ngày. Không lưu người dùng, dự án hoặc ví vào bảng giá.
4. **Khởi tạo và đối soát.** Lấy lịch sử 30 ngày cho từng mã khi khởi tạo, sau đó mỗi ngày một lần sau nửa đêm giờ Việt Nam. Chỉ nhập ngày đã qua. Ưu tiên bản ngày từ nguồn, dùng mẫu hợp lệ cuối cùng AMC quan sát nếu chưa có bản ngày, ghi rõ xuất xứ. Hôm nay lấy từ mẫu trong ngày. Tác vụ chạy lại không nhân đôi điểm. Nếu lịch sử lỗi, giá hiện tại vẫn dùng được và lịch sử được thử lại sau.
5. **Đọc.** Thêm route có phiên đăng nhập `GET /v1/gold?product=SJL1L10`. Chỉ chấp nhận hai mã trên. Trả `product`, `source`, `unit`, `latest`, `sourceAt`, `checkedAt`, `intraday[]` và `daily[]`. Mỗi điểm có mốc thời gian hoặc ngày và hai giá nguyên. Giới hạn 288 mẫu hôm nay và 30 ngày. Đọc D1 theo mã và khoảng thời gian. Đường đọc không kích hoạt thu thập.
6. **Hiển thị.** Trong `lib/app/modules/gold_price/`, tách model, repository, GetX controller, view và bộ vẽ biểu đồ. Dùng `AmcApiClient.get('/gold?product=…')` vì client tự thêm `/v1`. Dùng `CustomPainter` với lớp tương tác và ngữ nghĩa truy cập. Đăng ký qua `lib/app/bindings/app_binding.dart` khi có API. Nối vào `home_view.dart`, `home_widgets/flow_panel.dart` và `home_widgets/command_palette.dart` với ID `tool.gold_price`.
7. **Vòng đời.** Hiện bản gần nhất trong bộ nhớ theo từng mã, đọc lại khi mở, khi trở lại cửa sổ và mỗi 5 phút khi đang xem. Hủy bộ hẹn giờ lúc đóng, bỏ phản hồi đến muộn của mã cũ. Không đổi `sourceAt` khi chỉ kiểm tra lại. Quá 15 phút không lấy được mẫu hợp lệ thì hiện **Dữ liệu chậm**. Nếu giờ bản tin thuộc ngày trước thì ghi rõ **Giá gần nhất** kèm ngày. Chưa có dữ liệu và lỗi kết nối thì hiện **Thử lại**.

## 4. Thứ tự triển khai và nghiệm thu

Ước tính cho một người, nếu Worker truy cập được nguồn và hợp đồng dữ liệu ổn định.

| Mốc | Công việc | Điều kiện hoàn tất |
|---|---|---|
| 1 · 0,5 ngày | Xác minh nguồn trên Worker và viết kiểm thử đọc JSON | Khớp hai mã, đơn vị, giờ và lịch sử. Sai cấu trúc không sinh giá mới. |
| 2 · 1–1,5 ngày | Migration, lịch thu thập, nhập lịch sử và API | Chạy hai lần cùng mốc không tạo trùng. API có xác thực. Lịch analytics giữ nguyên. Có dữ liệu khi tắt client. |
| 3 · 1,5–2 ngày | Giao diện Flutter, đổi loại, đổi kỳ, xem từng điểm | Đổi kỳ không gọi mạng. Giá cuối khớp hàng giá khi có mẫu hôm nay. Đọc được ở ba theme và cửa sổ hẹp. |
| 4 · 1 ngày | Kiểm thử tích hợp, theo dõi thử và phát hành | Qua mốc 00:00 Việt Nam, mạng lỗi, dữ liệu cũ, thiếu một mã, mở đóng nhiều lần. Đo tần suất gọi và tải D1. |

**Tổng dự kiến 4–5 ngày công.** Bắt đầu thu thập ở môi trường thử sau mốc 2 để có dữ liệu kiểm tra trong lúc dựng UI. Chạy `npm run typecheck` và `npm test` ở Worker, `flutter analyze` và `flutter test` cho module, menu, biểu đồ và tính toán. Kiểm tra co giãn chữ 80–160%, tỷ lệ giao diện 80–140%, chuột và bàn phím.

Phát hành theo thứ tự migration → Worker → đối chiếu một ngày dữ liệu → bật mục Giá vàng trên desktop. Nếu phát sinh lỗi, tắt riêng lịch lấy giá và ẩn mục này, giữ dữ liệu để kiểm tra. Bản Android có thể dùng lại API và biểu đồ sau khi duyệt bố cục desktop.
