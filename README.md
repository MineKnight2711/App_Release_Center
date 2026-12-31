# App Management Center (AMC)

AMC là ứng dụng desktop cho Windows và macOS để quản lý dự án Flutter, kiểm tra
bản build và phát hành lên Google Play (CH Play) hoặc App Store. **AMC Remote**
trên Android và iPhone dùng để gửi lệnh và theo dõi tiến trình trên máy build đã
ghép. AMC Desktop còn có các công cụ Git, HTTP, công việc cá nhân và bảo mật.

## Bắt đầu

1. Cài AMC Desktop hoặc [chạy từ mã nguồn](#phát-triển-từ-mã-nguồn).
2. Đăng nhập hoặc tạo tài khoản AMC. Để dùng workspace của nhóm, nhập mã mời do
   admin nhóm cấp.
3. Trong **Dự án**, chọn thư mục dự án Flutter. Mở **Bản trên store** để khai
   báo ứng dụng và kiểm tra version, hoặc **Luồng Fastlane** để cấu hình luồng
   phát hành. Các lệnh và thiết lập release phụ thuộc vào dự án đang chọn.
4. Mở **Công cụ** để dùng các tiện ích độc lập, hoặc tìm nhanh bằng
   **⌘K** trên macOS, **Ctrl+K** trên Windows. Có thể ghim công cụ thường dùng
   vào thanh bên.

| Bản AMC | Phù hợp với |
| --- | --- |
| Desktop cài trực tiếp (EXE hoặc DMG) | Chạy Git, Fastlane và toolchain cục bộ, quản lý dự án, làm máy nhận lệnh hoặc máy build. |
| Microsoft Store (MSIX) | Chạy AMC trên Windows. App Guard chạy trong tiến trình AMC. |
| Mac App Store (`ReleaseStore`) | Làm việc trong sandbox macOS. Chọn thư mục để cấp quyền, kiểm tra Git và chuyển build iOS sang máy Mac đã ghép. |
| AMC Remote (Android, iPhone) | Theo dõi máy tính, chạy tác vụ được cấp quyền, quản lý release và dùng tính năng Khóa app khi đã thiết lập. |

Các mục dưới đây mô tả tính năng trong mã nguồn. Xem phần
[đóng gói desktop](#đóng-gói-desktop) để tạo bộ cài hoặc gói gửi store.

## Quản lý dự án và phát hành

| Mục trong workspace dự án | Thao tác |
| --- | --- |
| **Bản trên store** | Cấu hình ứng dụng CH Play và App Store, tra cứu phiên bản theo track và kiểm tra build trên store. |
| **Luồng Fastlane** | Xem lại cấu hình release, chạy các bước build/upload, theo dõi log, dừng hoặc thử lại bước lỗi. |
| **Lệnh Fastlane** | Chọn và chạy lane của dự án. |
| **Tác vụ & Git** | Xem thông tin Git và pull nhánh, tạo keystore Android JKS hoặc sao chép cấu hình CI/CD Android giữa các dự án. |
| **Tùy chọn** | Cấu hình build, môi trường, tài nguyên, Telegram, thông báo và điều khiển từ xa. |

### Android và Google Play

- Cấu hình ứng dụng CH Play, thông tin xác thực, keystore và track đích. Với
  dự án dùng flavor, chọn đúng flavor khi chuẩn bị release. AMC sử dụng flavor
  đã chọn cho build release.
- Xem trước thay đổi version, release notes và cấu hình build trước khi chạy.
  Máy thực thi cần Flutter, Android SDK, JDK và Fastlane theo dự án. Dùng phần
  thiết lập để kiểm tra các công cụ còn thiếu.
- Dùng **Kiểm tra AAB** để kiểm tra artifact trước khi chuyển track. Khi đã cấu
  hình Telegram, AMC có thể gửi release notes và APK. Có thể dùng Google Drive
  để gửi link khi APK vượt giới hạn gửi file của Telegram.

### iOS, TestFlight và App Store

- Cấu hình bundle ID, khóa App Store Connect và thông tin build trong hộp thoại
  release iOS. Trên Mac có Xcode, Flutter và Fastlane, AMC Desktop có thể build
  IPA và upload lên TestFlight.
- Có thể chọn build mới hoặc build TestFlight đã upload, phân phối cho nhóm thử
  nghiệm, chuẩn bị bản gửi duyệt và theo dõi trạng thái App Store. Kiểm tra
  metadata và Export Compliance nếu Apple yêu cầu.
- Từ Windows hoặc bản AMC trên Mac App Store, mở **Máy build → Ghép Mac**.
  Trên máy Mac nhận build, dùng bản AMC cài trực tiếp, cấu hình cùng relay,
  bật **Nhận build iOS từ máy khác** và tạo mã trong
  **Ghép máy điều khiển build**. Đối chiếu fingerprint khi ghép.
- Push commit cần build lên origin để máy Mac checkout đúng mã nguồn. Khai báo
  các file cần gửi như `.env` ở **Cấu hình build → File gửi kèm**. Máy Mac
  dùng checkout riêng dưới `~/AMC/ios-workspaces`. Theo dõi log và trạng thái
  trong hộp thoại release. Xem [thiết kế build iOS từ xa](docs/remote-ios-build-plan.md).

### Thông báo và phân phối artifact

- **Telegram:** tạo bot với BotFather, thêm bot vào nhóm đích, rồi lưu bot token
  và chat ID trong mục **Telegram** của **Tùy chọn**. Dùng nút thử trước khi bật
  gửi tự động. AMC có thể gửi release notes, APK và bộ cài Windows.
- **Google Drive:** cấu hình OAuth client loại Desktop app đã bật Drive API,
  kết nối và thử tải lên trong mục Telegram. Khi bật fallback, APK vượt 50 MB
  được tải lên Drive và nhóm Telegram nhận link có quyền đọc. Nút **Build/Upload
  APK** cũng có thể gửi artifact riêng.
- **Release notes:** cấu hình `GEMINI_API_KEY` để tạo ghi chú bằng Gemini.
  Với người dùng đã đăng nhập, AMC có thể dùng Workers AI qua AMC API khi
  Gemini báo hết quota hoặc giới hạn tốc độ.

## Công cụ desktop

| Công cụ | Tính năng chính |
| --- | --- |
| **Git Manager** | Thêm repo từ thư mục hoặc quét thư mục, xem nhánh, diff và trạng thái thay đổi, thực hiện commit/pull/push và thao tác với PR. Bản Mac App Store dùng libgit2 để kiểm tra repo đã cấp quyền. |
| **API Tool** | Tạo collection HTTP, biến môi trường và Quick Request, nhập Postman, chạy request và xem response. Workspace nhóm chia sẻ cấu hình request. Lịch sử response lưu trên máy. |
| **API Monitor** | Mở dashboard giám sát dịch vụ và endpoint ngay trong AMC. |
| **Kiểm tra AAB** | Kiểm tra package, version, chữ ký, manifest, ABI, căn chỉnh 16 KB và cấu hình môi trường. Hỗ trợ tạo APK universal và cài chạy thử. |
| **Migration Flutter Android** | Quét nhiều dự án, xem diff, áp dụng bản vá và xác minh bằng toolchain theo profile. |
| **Sổ lỗi Release** | Xem lỗi build/upload theo nhóm, lịch sử sửa tự động và khôi phục thay đổi được hỗ trợ. |
| **Plan Studio** | Bảng Kanban cho Plan, Task và Note, có checklist, hạn, nhãn, nhắc hẹn và sao lưu. |
| **Dọn bộ nhớ** | Rà soát dung lượng trên macOS và dùng tab di động cho các tác vụ dọn dẹp được hỗ trợ, tùy thiết bị và kết nối. |
| **Mail Cleaner** | Kết nối IMAP, quét thư và duyệt danh sách trước khi dọn hàng loạt. |
| **Két sắt** | Lưu mật khẩu, API key và file đã mã hóa. Đóng gói hoặc tạo link chia sẻ có hạn dùng, giới hạn lượt xem và tùy chọn mật khẩu. |
| **App Guard** | Khóa ứng dụng desktop bằng mật khẩu hoặc theo lịch. Có thể ghép điện thoại tin cậy để duyệt yêu cầu được hỗ trợ. |
| **FlowFin** | Dùng tài khoản FlowFin để quản lý ví, giao dịch, ngân sách, thống kê, đối soát và nhập dữ liệu. |
| **Giá vàng & xăng** | Xem giá vàng SJC và giá xăng Petrolimex qua backend AMC. |
| **Thống kê sử dụng** | Xem số liệu tính năng đã gắn tracking. Người dùng bật chia sẻ trong Cài đặt. Quyền xem của admin phụ thuộc vào vai trò và phạm vi nhóm. |

### Kiểm tra AAB

1. Kéo file `.aab` vào công cụ hoặc chọn file. AMC phân tích tại máy và che
   giá trị biến môi trường trong báo cáo.
2. Chọn dự án để đối chiếu package, version, chữ ký và cấu hình Firebase.
   Có thể ghim chữ ký hoặc khai báo các biến phải có trong **Contract env**.
3. Dùng **Tải bundletool** để bật xác thực bundle, xuất APK universal hoặc
   **Chạy thử** trên emulator/thiết bị qua ADB. Chạy thử thu logcat và ảnh
   màn hình để hỗ trợ phát hiện crash và ANR. APK cài thử được ký bằng upload
   key đã cấu hình hoặc debug key của bundletool.
4. Nếu cần kiểm tra qua Telegram, cấu hình bot và danh sách chat được phép.
   Dùng `/aab` để chọn file gần đây, `/check` khi trả lời file hoặc `/status`
   để xem tiến trình. Dùng Bot API server cục bộ ở chế độ `--local` để tải
   AAB vượt giới hạn tải xuống của Bot API cloud.

### Migration Flutter Android

1. Chọn một hoặc nhiều dự án trong **Migration Flutter Android**. Profile đi
   kèm nhắm tới Flutter **3.50.3**, Dart **3.14.3** và JDK **21**, có quy tắc
   cho Gradle/AGP, `pubspec.yaml`, Material/Cupertino và bản địa hóa.
2. Quét và xem diff, chọn thay đổi cần áp dụng. AMC tạo bản sao lưu để có thể
   hoàn tác các thay đổi đã áp dụng khi nội dung file còn khớp.
3. Trên bản desktop cài trực tiếp, chuẩn bị toolchain được quản lý và duyệt
   giấy phép Android SDK nếu cần. Chọn các bước xác minh như `pub get`,
   `gen-l10n`, phân tích, widget test và build APK debug.
4. Trên Mac App Store, cấp quyền thư mục để quét, xem diff và áp dụng bản vá.
   Dùng bản desktop cài trực tiếp để cài toolchain và chạy xác minh cục bộ.

### Plan Studio, Két sắt và App Guard

- **Plan Studio:** chọn thư mục dự án, tạo thẻ và kéo qua các cột trạng thái.
  Dùng **Tạo hàng loạt** để nhập nhiều task hoặc kết nối Ollama cục bộ để soạn
  kế hoạch bằng AI. Nhắc hẹn hỗ trợ thời điểm cụ thể, đếm lùi hoặc lặp theo
  khoảng thời gian. Giữ AMC chạy để nhận nhắc hẹn; dùng menu bảng để
  xuất/nhập bản sao lưu JSON. Dữ liệu chính lưu cục bộ trong
  `plan_studio/studio.sqlite` dưới thư mục dữ liệu ứng dụng.
- **Két sắt:** chọn **Chia sẻ qua link** cho một mục hoặc **Đóng gói… → Link
  chia sẻ** cho bộ keys của dự án. Người gửi cần đăng nhập AMC, người nhận mở
  link bằng trình duyệt. Dùng danh sách **Link chia sẻ…** để theo dõi và thu hồi.
- **App Guard:** thiết lập ứng dụng cần khóa và cách mở khóa trong công cụ.
  Bản Windows cài trực tiếp có tùy chọn dịch vụ nền. Xem [hướng dẫn App Guard](docs/app-guard.md)
  và [checklist dịch vụ Windows](docs/app-guard-service-checklist.md).

## AMC Remote

AMC Remote dùng cùng địa chỉ relay với máy tính. Máy tính giữ checkout,
toolchain, khóa ký và quyền truy cập store. Điện thoại gửi yêu cầu và xem kết quả.

### Ghép điện thoại để chạy tác vụ

1. Trên AMC Desktop, mở **Điều khiển từ xa → Kết nối relay** và lưu endpoint
   cùng token desktop. Bật **Trung chuyển lệnh từ điện thoại** và tạo
   mã ghép điều khiển.
2. Trên Android hoặc iPhone, nhập endpoint và mã ghép. Nếu dùng relay mặc định,
   endpoint là `https://amc-relay.huynhphuocdat2.workers.dev/api`.
3. Mở **Máy tính** để xem kết nối hoặc **Chạy** để gửi script, lane Fastlane
   hoặc lệnh shell theo quyền được cấp. Lệnh chạy trong phạm vi thư mục dự án
   được máy tính cho phép. Dùng **Release** để mở các bước release được hỗ trợ
   và **Khóa app** để xem trạng thái App Guard khi đã ghép tin cậy.

Máy tính cần giữ AMC chạy và còn kết nối relay. Mở AMC Remote để xem tiến
trình release và cảnh báo App Guard. Bản Android này không nhận thông báo
đẩy khi ứng dụng đóng.

### Phát hành qua App Release Flow (ARF)

ARF chạy trên máy Mac có AMC Desktop, checkout, toolchain và thông tin xác
thực. Relay, AMC và ARF cần cùng hỗ trợ giao thức ARF. Kiểm tra chương trình
`arf` trong tài khoản macOS dùng để chạy AMC:

```sh
printf '%s\n' '{"v":1,"action":"doctor"}' | arf remote
```

1. Trên Mac, bật **AMC Remote · ARF** trong **Điều khiển từ xa**, sau đó dùng
   **Ghép AMC Remote** để tạo mã riêng cho chế độ này. Cấu hình cho phép Git
   và Production theo từng ứng dụng.
2. Trên điện thoại, chọn một hoặc nhiều app, nền tảng phát hành và chế độ.
   Dùng **Kiểm tra phiên bản** để xem nhánh, file thay đổi, commit chờ đồng bộ
   và version dự kiến trước khi xác nhận.
3. Theo dõi **Lịch sử** để xem chạy tới bước nào, hủy việc đang chờ hoặc thử lại
   bước lỗi. Trong **Trạng thái trên store**, xem track Google Play, build
   TestFlight và tình trạng duyệt. Với app có quyền Production, có thể gửi
   build iOS đủ điều kiện cho Apple duyệt.

| Chế độ | Kết quả |
| --- | --- |
| **Chỉ build** | Build AAB hoặc IPA từ code/version hiện tại và giữ artifact trên Mac. |
| **Thử nghiệm** | Upload lên Google Play Internal hoặc TestFlight. Với TestFlight có thể chọn chỉ upload hoặc phân phối vào nhóm nội bộ đã cấu hình. |
| **Production** | Phát hành Google Play Production hoặc gửi Apple duyệt theo luồng release. Cần quyền từng app trên Mac và xác nhận trên điện thoại. |

Hai chế độ upload có thể đồng bộ Git, cập nhật version và commit/push file
release. Kiểm tra cả thay đổi chưa commit trên Mac trước khi chạy. Với app đã
bật **Quản lý Git**, điện thoại có thể xem diff, chọn file để commit, push,
tạo PR nháp hoặc chuyển/gộp về main sau khi xem trước và xác nhận.

## Tài khoản, cài đặt và backend

- **Tài khoản và nhóm:** admin tạo mã mời thành viên để dùng workspace nhóm.
  Trong **Cài đặt → Bảo mật → Tài khoản AMC** có thao tác xóa tài khoản.
- **Cài đặt ứng dụng:** chọn giao diện, cỡ chữ và tỷ lệ UI, ghim công cụ hoặc
  điều chỉnh tự khởi động theo hệ điều hành. Điện thoại hỗ trợ khóa ứng dụng
  bằng sinh trắc học khi thiết bị đủ điều kiện. Bản Mac App Store ẩn AMC Pro,
  VietQR, nhập mã license và các tùy chọn giao diện Pro.
- **AMC API:** Worker trong [cloudflare/amc-api](cloudflare/amc-api) phục vụ
  tài khoản, nhóm, dữ liệu HTTP chia sẻ, link Két sắt, thống kê và dữ liệu
  thị trường. Dùng `AMC_API_BASE_URL` để ghi đè địa chỉ mặc định. Thứ tự ưu
  tiên là `--dart-define`, biến môi trường, rồi file `.env`. HTTP chỉ được
  chấp nhận với localhost.
- **AMC Pro:** trước khi phát hành Worker có thay đổi billing, áp dụng
  [migration quyền billing](cloudflare/amc-api/migrations/0009_billing_account_roles.sql)
  rồi tạo bản ghi `billing_account_roles` cho từng ID tài khoản AMC đã được
  xác minh độc lập. Đặt `is_admin = 1` cho người quản trị billing và
  `is_founder = 1` cho Founder Pro. Bảng ban đầu rỗng. Người dùng xem ID tại
  **Cài đặt → Bảo mật → Tài khoản AMC**. Bản AMC cập nhật dùng ID đó để cấp
  hoặc thu hồi Pro trực tiếp.
- **Relay và thông báo:** Worker nằm trong repository
  [AppReleaseCenterNotification](https://github.com/MineKnight2711/AppReleaseCenterNotification).
  Khi tự triển khai, cấu hình D1 và `DESKTOP_API_TOKEN` theo tài liệu repo relay.
- [Phạm vi thống kê và thứ tự cập nhật Worker](docs/feature-analytics-phase2.md).

## Phát triển từ mã nguồn

Dùng Flutter tương thích với ràng buộc Dart trong [pubspec.yaml](pubspec.yaml).
Windows cần Visual Studio với workload C++ desktop. macOS và iOS cần Xcode
và CocoaPods. Android cần Android SDK và JDK.

```sh
flutter doctor
flutter pub get
flutter devices
flutter analyze
flutter test
```

Chạy `flutter run -d windows` trên Windows hoặc `flutter run -d macos` trên
Mac. Để chạy AMC Remote, chọn ID thiết bị Android hoặc iOS từ `flutter devices`.
Có thể sao chép [`.env.example`](.env.example) thành `.env` để cấu hình AMC API
hoặc Gemini khi cần. Giữ token, file khóa ký và `.env` riêng tư.

### Phát triển AMC API

```sh
cd cloudflare/amc-api
npm ci
cp .dev.vars.example .dev.vars
npx wrangler d1 migrations apply amc-relay --local
npm test
npm run typecheck
npm run dev
```

Điền `PASSWORD_PEPPER` trong `.dev.vars` trước khi thử đăng ký. Để chạy AMC
desktop với Worker local, thêm
`--dart-define=AMC_API_BASE_URL=http://localhost:8787` vào lệnh `flutter run`.
Khi triển khai production, đặt secret trên Worker, áp dụng migration D1 bằng
`npx wrangler d1 migrations apply amc-relay --remote`, rồi chạy `npm run deploy`.

## Đóng gói desktop

### Windows EXE

```powershell
flutter build windows --release
powershell.exe -NoProfile -ExecutionPolicy Bypass -File installer\windows\build_installer.ps1
```

Bộ cài ở `build/installer`. Bản cài theo người dùng nằm dưới
`%LOCALAPPDATA%\Programs\App Management Center`. Có thể dùng workflow
[Desktop release installers](.github/workflows/desktop-release.yml) để tạo
artifact `AMC-Windows-Installer`. Nếu cache CMake còn trỏ tới tên cũ
`app_release_center`, chạy `flutter clean` và `flutter pub get` rồi build lại.

### Microsoft Store

Lấy thông tin định danh và tên hiển thị của app trong Partner Center. Chạy trên
Windows x64 với Flutter, Visual Studio và Windows SDK:

```powershell
./installer/windows/build_msix.ps1 `
  -PackageName '<Identity/Name>' `
  -Publisher '<Identity/Publisher>' `
  -PublisherDisplayName '<PublisherDisplayName>' `
  -DisplayName 'App Management Center' `
  -PackageVersion '<major.minor.patch.0>'
```

MSIX nằm trong `build/store`. Để tạo bằng CI, cấu hình các biến
`AMC_WINDOWS_STORE_*` theo [workflow Windows Store](.github/workflows/windows-store.yml),
chạy thủ công và dùng artifact `AMC-Windows-Store` để gửi Partner Center.

### macOS cài trực tiếp

```sh
installer/macos/install_local.sh
installer/macos/build_installer.sh
```

Lệnh đầu cài bản release lên máy hiện tại. Lệnh sau xuất DMG vào
`build/installer`. Để phân phối DMG đã ký và notarize, chạy script đóng gói với
`AMC_MACOS_SIGN_IDENTITY` và `AMC_NOTARY_PROFILE` đã cấu hình.

### Mac App Store

1. Đọc `FLUTTER_BUILD_NAME` và `FLUTTER_BUILD_NUMBER` từ
   [ReleaseStore.xcconfig](macos/Runner/Configs/ReleaseStore.xcconfig). Chạy
   `flutter build macos --release --config-only --build-name=<version> --build-number=<build>`
   với hai giá trị đó, rồi chạy `pod install` trong `macos/`.
2. Mở `macos/Runner.xcworkspace`, chọn scheme **ReleaseStore**. Dùng record
   App Store Connect có bundle ID `vn.tommyhuyn.amc`, chứng chỉ phân phối,
   chứng chỉ installer và provisioning profile **AMC Mac App Store**.
3. Chạy **Product → Archive**, rồi **Distribute App → App Store Connect**.
   Kiểm tra đăng nhập, xóa tài khoản, cấp quyền đọc repo và build iOS qua Mac
   build host trong môi trường sandbox trước khi gửi bản duyệt.
