import '../models/mobile_app_info.dart';

/// Classification entry from [AndroidBloatwareCatalog].
class AndroidAppClassification {
  const AndroidAppClassification({
    required this.safety,
    required this.note,
    this.friendlyName,
    this.vendorGroup = '',
  });

  final SystemAppSafety safety;
  final String note;
  final String? friendlyName;
  final String vendorGroup;
}

/// Curated Android package safety & display-name database (modeled after
/// Universal Android Debloater best practices).
///
/// Ensures critical Android/OEM components that can trigger bootloops are
/// hard-locked (`coreLocked`), while known pre-installed ads/telemetry/bloat
/// are marked `safe` with Vietnamese explanations.
class AndroidBloatwareCatalog {
  const AndroidBloatwareCatalog._();

  static AndroidAppClassification classify({
    required String packageName,
    required bool isSystem,
    String? nonLocalizedLabel,
  }) {
    final lower = packageName.toLowerCase();

    // 1. Hard-locked core OS & OEM anti-bootloop packages (always locked).
    final coreNote = _coreLockedPackages[lower];
    if (coreNote != null || _matchesCorePrefix(lower)) {
      return AndroidAppClassification(
        safety: SystemAppSafety.coreLocked,
        note:
            coreNote ??
            'Thành phần lõi hệ thống Android — bị khoá để tránh lỗi khởi động '
                '(bootloop) hoặc mất chức năng cơ bản.',
        friendlyName:
            _friendlyNames[lower] ??
            _cleanLabel(nonLocalizedLabel) ??
            formatPackageFallbackName(packageName),
        vendorGroup: _detectVendor(lower, isSystem: true),
      );
    }

    // 2. User-installed apps are safe to uninstall directly.
    if (!isSystem) {
      return AndroidAppClassification(
        safety: SystemAppSafety.safe,
        note: 'Ứng dụng người dùng cài đặt.',
        friendlyName:
            _friendlyNames[lower] ??
            _cleanLabel(nonLocalizedLabel) ??
            formatPackageFallbackName(packageName),
        vendorGroup: _detectVendor(lower, isSystem: false),
      );
    }

    // 3. Curated safe-to-remove preinstalled bloatware / ads / telemetry.
    final safeEntry = _safeSystemPackages[lower];
    if (safeEntry != null) {
      return AndroidAppClassification(
        safety: SystemAppSafety.safe,
        note: safeEntry.$2,
        friendlyName:
            safeEntry.$1 ??
            _friendlyNames[lower] ??
            _cleanLabel(nonLocalizedLabel) ??
            formatPackageFallbackName(packageName),
        vendorGroup: _detectVendor(lower, isSystem: true),
      );
    }

    // 4. Curated caution system apps (functional OEM/Google apps).
    final cautionEntry = _cautionSystemPackages[lower];
    if (cautionEntry != null) {
      return AndroidAppClassification(
        safety: SystemAppSafety.caution,
        note: cautionEntry.$2,
        friendlyName:
            cautionEntry.$1 ??
            _friendlyNames[lower] ??
            _cleanLabel(nonLocalizedLabel) ??
            formatPackageFallbackName(packageName),
        vendorGroup: _detectVendor(lower, isSystem: true),
      );
    }

    // 5. Curated high-risk expert system components (e.g. Play Services).
    final expertEntry = _expertSystemPackages[lower];
    if (expertEntry != null) {
      return AndroidAppClassification(
        safety: SystemAppSafety.expert,
        note: expertEntry.$2,
        friendlyName:
            expertEntry.$1 ??
            _friendlyNames[lower] ??
            _cleanLabel(nonLocalizedLabel) ??
            formatPackageFallbackName(packageName),
        vendorGroup: _detectVendor(lower, isSystem: true),
      );
    }

    // 6. Unknown system package defaults to `expert` so users review carefully.
    return AndroidAppClassification(
      safety: SystemAppSafety.expert,
      note:
          'Ứng dụng hệ thống chưa có trong danh mục — chỉ gỡ nếu bạn biết rõ '
          'chức năng (vẫn có thể khôi phục trong mục Đã gỡ).',
      friendlyName:
          _friendlyNames[lower] ??
          _cleanLabel(nonLocalizedLabel) ??
          formatPackageFallbackName(packageName),
      vendorGroup: _detectVendor(lower, isSystem: true),
    );
  }

  static bool _matchesCorePrefix(String lower) {
    const prefixes = [
      'com.android.providers.settings',
      'com.android.providers.telephony',
      'com.android.providers.media',
      'com.android.providers.contacts',
      'com.android.providers.downloads',
      'com.android.server.',
      'com.android.networkstack',
      'com.google.android.networkstack',
      'com.android.wifi.',
      'com.google.android.wifi.',
      'com.android.bluetooth',
      'com.google.android.bluetooth',
      'com.android.permissioncontroller',
      'com.google.android.permissioncontroller',
      'com.android.packageinstaller',
      'com.google.android.packageinstaller',
      'com.android.externalstorage',
      'com.android.se',
      'com.android.keychain',
      'com.android.localtransport',
      'com.android.systemui',
      'com.android.settings',
      'com.android.phone',
      'com.android.shell',
      'com.android.inputmethod.',
      'com.android.webview',
      'com.google.android.webview',
      'com.google.android.modulemetadata',
    ];
    for (final prefix in prefixes) {
      if (lower == prefix || lower.startsWith(prefix)) return true;
    }
    return false;
  }

  static String? _cleanLabel(String? label) {
    final trimmed = label?.trim() ?? '';
    if (trimmed.isEmpty || trimmed == 'null') return null;
    return trimmed;
  }

  static String formatPackageFallbackName(String packageName) {
    final parts = packageName
        .split('.')
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (parts.isEmpty) return packageName;
    var candidate = parts.last;
    if ((candidate == 'android' ||
            candidate == 'app' ||
            candidate == 'mobile' ||
            candidate == 'client' ||
            candidate == 'global') &&
        parts.length >= 2) {
      candidate = parts[parts.length - 2];
    }
    final words = candidate
        .replaceAll('_', ' ')
        .replaceAll('-', ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1))
        .join(' ');
    return words.isEmpty ? packageName : words;
  }

  static String _detectVendor(String lower, {required bool isSystem}) {
    if (lower == 'android' || lower.startsWith('com.android.')) {
      return 'Android AOSP';
    }
    if (lower.startsWith('com.google.')) return 'Google';
    if (lower.startsWith('com.samsung.') || lower.startsWith('com.sec.')) {
      return 'Samsung';
    }
    if (lower.startsWith('com.miui.') ||
        lower.startsWith('com.xiaomi.') ||
        lower.startsWith('com.mi.')) {
      return 'Xiaomi / MIUI';
    }
    if (lower.startsWith('com.heytap.') ||
        lower.startsWith('com.coloros.') ||
        lower.startsWith('com.oplus.') ||
        lower.startsWith('com.oppo.') ||
        lower.startsWith('com.nearme.')) {
      return 'Oppo / ColorOS';
    }
    if (lower.startsWith('com.vivo.') || lower.startsWith('com.bbk.')) {
      return 'Vivo';
    }
    if (lower.startsWith('com.facebook.') || lower.startsWith('com.instagram.') ||
        lower.startsWith('com.whatsapp')) {
      return 'Meta';
    }
    if (lower.startsWith('com.microsoft.')) return 'Microsoft';
    return isSystem ? 'Hệ thống / OEM' : 'Bên thứ ba';
  }

  static const Map<String, String> _coreLockedPackages = {
    'android': 'Nhân framework hệ điều hành Android — không thể gỡ.',
    'com.android.systemui':
        'Giao diện hệ thống (thanh trạng thái, màn hình khoá, điều hướng).',
    'com.android.settings': 'Ứng dụng Cài đặt hệ thống Android.',
    'com.android.phone': 'Dịch vụ mạng di động và nghe gọi thoại.',
    'com.android.server.telecom': 'Quản lý cuộc gọi hệ thống.',
    'com.android.shell': 'Shell hệ thống — gỡ sẽ làm mất kết nối ADB.',
    'com.android.vending.overlay': 'Lớp giao diện hệ thống Play Store.',
    'com.android.documentsui': 'Trình chọn tệp hệ thống Android.',
    'com.google.android.documentsui': 'Trình chọn tệp hệ thống Android.',
    'com.android.certinstaller': 'Trình quản lý chứng chỉ bảo mật.',
    'com.android.vpndialogs': 'Hộp thoại xác nhận kết nối VPN hệ thống.',
    'com.android.storagemanager': 'Quản lý bộ nhớ hệ thống Android.',
    'com.android.launcher3': 'Trình khởi chạy màn hình chính mặc định.',
    // Xiaomi / MIUI / HyperOS critical anti-bootloop packages
    'com.miui.securitycenter':
        'Trung tâm bảo mật MIUI/HyperOS — gỡ sẽ gây bootloop trên máy Xiaomi.',
    'com.xiaomi.finddevice':
        'Dịch vụ Tìm thiết bị Xiaomi — gỡ sẽ gây bootloop trên máy Xiaomi.',
    'com.miui.home': 'Màn hình chính MIUI — không nên gỡ nếu chưa có launcher khác.',
    'com.miui.powerkeeper': 'Quản lý pin lõi trên MIUI/HyperOS.',
    'com.lbe.security.miui': 'Quản lý cấp quyền ứng dụng trên MIUI/HyperOS.',
    // Samsung critical packages
    'com.sec.android.app.launcher': 'One UI Home — màn hình chính Samsung.',
    'com.samsung.android.lool': 'Chăm sóc thiết bị lõi Samsung.',
    'com.samsung.android.knox.containercore': 'Lõi bảo mật Knox trên Samsung.',
    // Oppo / ColorOS / Vivo launchers
    'com.oppo.launcher': 'Màn hình chính ColorOS.',
    'com.android.launcher': 'Màn hình chính hệ thống.',
    'com.bbk.launcher2': 'Màn hình chính Funtouch/OriginOS.',
  };

  static const Map<String, (String?, String)> _safeSystemPackages = {
    // Meta / Facebook preinstall bloat
    'com.facebook.system': (
      'Facebook App Installer',
      'Dịch vụ nền tự cập nhật Facebook cài sẵn — gỡ hoàn toàn an toàn.',
    ),
    'com.facebook.appmanager': (
      'Facebook App Manager',
      'Dịch vụ nền cài sẵn của Meta — gỡ an toàn, không ảnh hưởng app Facebook.',
    ),
    'com.facebook.services': (
      'Facebook Services',
      'Dịch vụ nền quảng cáo/cập nhật Facebook cài sẵn — gỡ an toàn.',
    ),
    'com.facebook.katana': (
      'Facebook (cài sẵn)',
      'Ứng dụng Facebook cài sẵn theo máy — có thể cài lại từ CH Play.',
    ),
    // Xiaomi / MIUI / HyperOS bloat & ads
    'com.miui.analytics': (
      'MIUI Analytics',
      'Thu thập dữ liệu phân tích & quảng cáo Xiaomi — gỡ an toàn.',
    ),
    'com.miui.msa.global': (
      'MIUI System Ads (msa)',
      'Dịch vụ hiển thị quảng cáo hệ thống Xiaomi — gỡ an toàn.',
    ),
    'com.miui.daemon': (
      'MIUI Daemon',
      'Dịch vụ thống kê chạy nền trên Xiaomi — gỡ an toàn.',
    ),
    'com.miui.bugreport': (
      'Mi Feedback / Bug Report',
      'Công cụ gửi báo cáo lỗi MIUI — gỡ an toàn.',
    ),
    'com.miui.yellowpage': (
      'MIUI Yellow Pages',
      'Danh bạ dịch vụ Trung Quốc/quảng cáo — gỡ an toàn.',
    ),
    'com.miui.miservice': (
      'Dịch vụ & phản hồi Xiaomi',
      'App gửi phản hồi Xiaomi — gỡ an toàn.',
    ),
    'com.miui.hybrid': (
      'Quick Apps',
      'Dịch vụ ứng dụng nhanh của Xiaomi — gỡ an toàn.',
    ),
    'com.miui.hybrid.accessory': (
      'Quick Apps Accessory',
      'Phụ trợ Quick Apps của Xiaomi — gỡ an toàn.',
    ),
    'com.xiaomi.mipicks': (
      'GetApps (Xiaomi Store)',
      'Kho ứng dụng phụ của Xiaomi — gỡ an toàn nếu dùng CH Play.',
    ),
    'com.xiaomi.glgm': (
      'Xiaomi Games',
      'Trung tâm game cài sẵn của Xiaomi — gỡ an toàn.',
    ),
    'com.xiaomi.joyose': (
      'Xiaomi Joyose',
      'Dịch vụ quảng cáo/tối ưu game phụ trợ — gỡ an toàn.',
    ),
    'com.miui.player': (
      'Mi Music',
      'Trình phát nhạc mặc định có quảng cáo của Xiaomi — gỡ an toàn.',
    ),
    'com.miui.videoplayer': (
      'Mi Video',
      'Trình phát video cài sẵn của Xiaomi — gỡ an toàn.',
    ),
    'com.mi.globalminusscreen': (
      'App Vault (Xiaomi)',
      'Màn hình tin tức bên trái màn hình chính Xiaomi — gỡ an toàn.',
    ),
    'com.mi.health': (
      'Mi Fitness / Health',
      'Ứng dụng sức khoẻ cài sẵn của Xiaomi — gỡ an toàn nếu không dùng.',
    ),
    'com.xiaomi.payment': (
      'Mi Coin / Payment',
      'Dịch vụ thanh toán Mi Coin — gỡ an toàn.',
    ),
    // Samsung bloat
    'com.samsung.android.game.gametools': (
      'Game Booster',
      'Công cụ hỗ trợ chơi game Samsung — gỡ an toàn nếu không chơi game.',
    ),
    'com.samsung.android.game.gamehome': (
      'Gaming Hub (Game Launcher)',
      'Trung tâm game cài sẵn Samsung — gỡ an toàn.',
    ),
    'com.samsung.android.game.gos': (
      'Game Optimizing Service',
      'Dịch vụ giới hạn hiệu năng game Samsung — gỡ an toàn.',
    ),
    'com.samsung.android.app.spage': (
      'Samsung Free / Daily',
      'Trang tin tức bên trái màn hình chính Samsung — gỡ an toàn.',
    ),
    'com.samsung.android.aremoji': (
      'AR Emoji',
      'Hiệu ứng sticker AR cài sẵn Samsung — gỡ an toàn.',
    ),
    'com.samsung.android.arzone': (
      'AR Zone',
      'Bộ hiệu ứng AR cài sẵn Samsung — gỡ an toàn.',
    ),
    'com.samsung.android.bixby.wakeup': (
      'Bixby Voice Wakeup',
      'Lắng nghe giọng nói đánh thức Bixby — gỡ an toàn.',
    ),
    'com.samsung.android.bixby.agent': (
      'Bixby Voice',
      'Trợ lý ảo Bixby của Samsung — gỡ an toàn nếu không dùng.',
    ),
    'com.samsung.android.visionintelligence': (
      'Bixby Vision',
      'Nhận diện hình ảnh Bixby — gỡ an toàn.',
    ),
    'com.samsung.android.kidsinstaller': (
      'Samsung Kids Installer',
      'Bộ cài Samsung Kids — gỡ an toàn.',
    ),
    'com.samsung.android.app.tips': (
      'Samsung Tips',
      'Mẹo sử dụng cài sẵn Samsung — gỡ an toàn.',
    ),
    'com.samsung.android.scloud': (
      'Samsung Cloud',
      'Đồng bộ đám mây Samsung — gỡ an toàn nếu dùng Google Drive.',
    ),
    'com.samsung.android.ardrawing': (
      'AR Doodle',
      'Vẽ AR trong camera Samsung — gỡ an toàn.',
    ),
    'com.samsung.sree': (
      'Samsung Global Goals',
      'Ứng dụng quảng bá cài sẵn — gỡ an toàn.',
    ),
    // Oppo / Realme / OnePlus bloat
    'com.heytap.market': (
      'App Market (Oppo/Realme)',
      'Kho ứng dụng phụ của Oppo/Realme — gỡ an toàn nếu dùng CH Play.',
    ),
    'com.heytap.browser': (
      'HeyTap Browser',
      'Trình duyệt mặc định có tin tức — gỡ an toàn nếu dùng Chrome.',
    ),
    'com.heytap.music': (
      'HeyTap Music',
      'Trình phát nhạc cài sẵn — gỡ an toàn.',
    ),
    'com.heytap.cloud': (
      'HeyTap Cloud',
      'Đám mây Oppo/Realme — gỡ an toàn nếu không dùng.',
    ),
    'com.coloros.gamespace': (
      'Game Space',
      'Trung tâm game ColorOS — gỡ an toàn.',
    ),
    'com.oplus.games': (
      'Games (Oplus)',
      'Trung tâm game Oppo/OnePlus — gỡ an toàn.',
    ),
    'com.nearme.gamecenter': (
      'Game Center',
      'Cửa hàng game cài sẵn — gỡ an toàn.',
    ),
    'com.finshell.fin': (
      'FinShell Pay',
      'Ứng dụng tài chính cài sẵn trên Oppo/Realme — gỡ an toàn.',
    ),
    // Vivo bloat
    'com.vivo.appstore': (
      'V-Appstore',
      'Kho ứng dụng phụ Vivo — gỡ an toàn nếu dùng CH Play.',
    ),
    'com.vivo.browser': (
      'Vivo Browser',
      'Trình duyệt cài sẵn Vivo — gỡ an toàn nếu dùng Chrome.',
    ),
    'com.vivo.game': (
      'Vivo Game Center',
      'Trung tâm game Vivo — gỡ an toàn.',
    ),
    // Third-party preinstalled promos
    'com.netflix.partner.activation': (
      'Netflix Partner Activation',
      'Dịch vụ kích hoạt quảng cáo Netflix cài sẵn — gỡ an toàn.',
    ),
    'com.netflix.mediaclient': (
      'Netflix (cài sẵn)',
      'Ứng dụng Netflix cài sẵn — có thể cài lại từ CH Play.',
    ),
    'com.microsoft.skydrive': (
      'Microsoft OneDrive (cài sẵn)',
      'OneDrive cài sẵn theo máy — gỡ an toàn nếu không dùng.',
    ),
    'com.microsoft.office.officehubrow': (
      'Microsoft 365 (cài sẵn)',
      'Bộ Office cài sẵn — gỡ an toàn nếu không dùng.',
    ),
    'com.linkedin.android': (
      'LinkedIn (cài sẵn)',
      'LinkedIn cài sẵn theo máy — gỡ an toàn.',
    ),
    'com.spotify.music': (
      'Spotify (cài sẵn)',
      'Spotify cài sẵn — có thể cài lại từ CH Play.',
    ),
    'com.zhiliaoapp.musically': (
      'TikTok (cài sẵn)',
      'TikTok cài sẵn — có thể cài lại từ CH Play.',
    ),
    // Optional Google apps
    'com.google.android.videos': (
      'Google TV / Play Movies',
      'Ứng dụng xem phim Google TV — gỡ an toàn nếu không dùng.',
    ),
    'com.google.android.apps.books': (
      'Google Play Books',
      'Ứng dụng đọc sách Google — gỡ an toàn.',
    ),
    'com.google.android.apps.magazines': (
      'Google News',
      'Ứng dụng đọc tin tức Google News — gỡ an toàn.',
    ),
    'com.google.android.apps.podcasts': (
      'Google Podcasts',
      'Ứng dụng Podcasts cũ của Google — gỡ an toàn.',
    ),
    'com.google.android.apps.tachyon': (
      'Google Meet / Duo',
      'Ứng dụng gọi video Google Meet — gỡ an toàn nếu không dùng.',
    ),
    'com.google.android.apps.youtube.music': (
      'YouTube Music',
      'Ứng dụng nghe nhạc YouTube Music — gỡ an toàn nếu không dùng.',
    ),
    'com.google.android.feedback': (
      'Market Feedback Agent',
      'Gửi báo cáo phản hồi cho Google — gỡ an toàn.',
    ),
    'com.google.android.marvin.talkback': (
      'Android Accessibility Suite',
      'Bộ đọc màn hình TalkBack — gỡ an toàn nếu không dùng trợ năng.',
    ),
    'com.google.android.apps.wellbeing': (
      'Digital Wellbeing',
      'Thống kê thời gian dùng điện thoại — gỡ an toàn.',
    ),
    'com.google.android.projection.gearhead': (
      'Android Auto',
      'Kết nối màn hình ô tô Android Auto — gỡ an toàn nếu không dùng.',
    ),
    'com.google.android.apps.googleassistant': (
      'Google Assistant',
      'Trợ lý Google — gỡ an toàn nếu không dùng lệnh giọng nói.',
    ),
    'com.google.ar.lens': (
      'Google Lens',
      'Tìm kiếm bằng camera Google Lens — gỡ an toàn.',
    ),
    'com.google.android.play.games': (
      'Google Play Games',
      'Quản lý thành tích game Google Play — gỡ an toàn.',
    ),
  };

  static const Map<String, (String?, String)> _cautionSystemPackages = {
    'com.android.chrome': (
      'Google Chrome',
      'Trình duyệt chính — chỉ gỡ nếu máy đã cài trình duyệt khác.',
    ),
    'com.google.android.gm': (
      'Gmail',
      'Ứng dụng thư điện tử Gmail — gỡ nếu bạn dùng app mail khác.',
    ),
    'com.google.android.apps.maps': (
      'Google Maps',
      'Bản đồ & định vị Google Maps.',
    ),
    'com.google.android.youtube': (
      'YouTube',
      'Ứng dụng YouTube cài sẵn — có thể cài lại từ CH Play.',
    ),
    'com.google.android.apps.docs': (
      'Google Drive',
      'Lưu trữ đám mây Google Drive.',
    ),
    'com.google.android.apps.photos': (
      'Google Photos',
      'Thư viện ảnh & sao lưu Google Photos.',
    ),
    'com.google.android.calendar': (
      'Google Calendar',
      'Lịch Google — đảm bảo có app lịch thay thế nếu gỡ.',
    ),
    'com.google.android.googlequicksearchbox': (
      'Google App',
      'Tìm kiếm Google & widget thanh tìm kiếm (một số tính năng giọng nói '
          'phụ thuộc vào gói này).',
    ),
    'com.google.android.inputmethod.latin': (
      'Gboard',
      'Bàn phím Google — CHỈ gỡ nếu đã cài và kích hoạt bàn phím khác!',
    ),
    'com.sec.android.app.sbrowser': (
      'Samsung Internet',
      'Trình duyệt của Samsung — gỡ an toàn nếu đã có Chrome.',
    ),
    'com.sec.android.app.samsungapps': (
      'Galaxy Store',
      'Kho cập nhật ứng dụng hệ thống Samsung.',
    ),
    'com.samsung.android.spay': (
      'Samsung Wallet / Pay',
      'Thanh toán chạm Samsung Pay.',
    ),
    'com.sec.android.app.shealth': (
      'Samsung Health',
      'Theo dõi sức khoẻ & đồng hồ Galaxy Watch.',
    ),
    'com.mi.globalbrowser': (
      'Mi Browser',
      'Trình duyệt mặc định Xiaomi — gỡ được nếu đã có trình duyệt khác.',
    ),
    'com.miui.cloudservice': (
      'Xiaomi Cloud',
      'Đồng bộ danh bạ/ảnh Xiaomi Cloud — cẩn thận nếu đang bật đồng bộ.',
    ),
    'com.miui.gallery': (
      'Mi Gallery',
      'Thư viện ảnh mặc định MIUI — cần cài thư viện ảnh khác trước khi gỡ.',
    ),
  };

  static const Map<String, (String?, String)> _expertSystemPackages = {
    'com.google.android.gms': (
      'Google Play Services',
      'CẢNH BÁO: Hầu hết ứng dụng Android, thông báo đẩy, bản đồ và đăng nhập '
          'Google đều phụ thuộc vào dịch vụ này!',
    ),
    'com.google.android.gsf': (
      'Google Services Framework',
      'CẢNH BÁO: Khung dịch vụ nền Google — gỡ sẽ làm lỗi CH Play và nhiều app.',
    ),
    'com.android.vending': (
      'Google Play Store (CH Play)',
      'Cửa hàng ứng dụng CH Play — gỡ sẽ không thể tải/cập nhật app từ CH Play.',
    ),
    'com.google.android.tts': (
      'Speech Services by Google',
      'Tổng hợp giọng nói cho chỉ đường và trợ năng.',
    ),
  };

  static const Map<String, String> _friendlyNames = {
    'com.zing.zalo': 'Zalo',
    'com.facebook.orca': 'Messenger',
    'com.instagram.android': 'Instagram',
    'com.whatsapp': 'WhatsApp',
    'org.telegram.messenger': 'Telegram',
    'com.viber.voip': 'Viber',
    'com.ss.android.ugc.trill': 'TikTok',
    'com.shopee.vn': 'Shopee',
    'com.lazada.android': 'Lazada',
    'com.grabtaxi.passenger': 'Grab',
    'com.mservice.momotransfer': 'MoMo',
    'com.VCB': 'VCB Digibank',
    'com.vcb': 'VCB Digibank',
    'com.mbmobile': 'MB Bank',
    'vn.com.techcombank.bb.app': 'Techcombank Mobile',
    'com.lemon.lvoverseas': 'CapCut',
    'com.example.app_release_center': 'AMC Remote',
  };
}
