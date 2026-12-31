/// Target mobile OS supported by the mobile storage cleaner.
enum MobilePlatform {
  android('Android'),
  ios('iOS');

  const MobilePlatform(this.label);

  final String label;
}

/// How AMC talks to the mobile device.
enum MobileConnectionType {
  usb('USB'),
  wifi('Wi-Fi'),
  emulator('Máy ảo'),
  local('Trên máy này');

  const MobileConnectionType(this.label);

  final String label;
}

/// Device authorization / transport readiness reported by ADB (or iOS tools in v2).
enum MobileDeviceState {
  ready('Sẵn sàng'),
  unauthorized('Chưa cấp quyền'),
  offline('Offline'),
  unknown('Không rõ');

  const MobileDeviceState(this.label);

  final String label;
}

/// One discovered mobile device attached via USB, Wi-Fi or local emulator.
class MobileDevice {
  const MobileDevice({
    required this.id,
    required this.platform,
    required this.state,
    required this.connectionType,
    this.model = '',
    this.manufacturer = '',
    this.brand = '',
    this.osVersion = '',
    this.sdkInt,
    this.product = '',
    this.transportId = '',
  });

  /// ADB serial (e.g. `R5CR123456A`, `192.168.1.12:5555`, `emulator-5554`).
  final String id;
  final MobilePlatform platform;
  final MobileDeviceState state;
  final MobileConnectionType connectionType;
  final String model;
  final String manufacturer;
  final String brand;
  final String osVersion;
  final int? sdkInt;
  final String product;
  final String transportId;

  bool get isReady => state == MobileDeviceState.ready;

  bool get isWireless => connectionType == MobileConnectionType.wifi;

  bool get isLocalDevice => connectionType == MobileConnectionType.local;

  /// Human-friendly hardware name without duplicating the manufacturer prefix.
  String get displayName {
    final cleanModel = model.replaceAll('_', ' ').trim();
    final cleanBrand = (manufacturer.isNotEmpty ? manufacturer : brand).trim();
    if (cleanModel.isEmpty && cleanBrand.isEmpty) return id;
    if (cleanBrand.isEmpty) return cleanModel;
    if (cleanModel.isEmpty) return cleanBrand;
    if (cleanModel.toLowerCase().startsWith(cleanBrand.toLowerCase())) {
      return cleanModel;
    }
    final capitalizedBrand =
        cleanBrand[0].toUpperCase() + cleanBrand.substring(1);
    return '$capitalizedBrand $cleanModel';
  }

  /// Concise dropdown label with OS version, connection type and status.
  String get label {
    final parts = <String>[displayName];
    if (osVersion.isNotEmpty) {
      parts.add('${platform.label} $osVersion');
    }
    final suffix = switch (state) {
      MobileDeviceState.ready => connectionType.label,
      MobileDeviceState.unauthorized => '${connectionType.label} · Chưa cấp quyền',
      MobileDeviceState.offline => '${connectionType.label} · Offline',
      MobileDeviceState.unknown => connectionType.label,
    };
    return '${parts.join(' · ')} ($suffix)';
  }

  /// Guidance shown when a device is visible but not ready to scan.
  String? get guidanceMessage => switch (state) {
    MobileDeviceState.ready => null,
    MobileDeviceState.unauthorized => isLocalDevice
        ? 'Cần cấp quyền "Truy cập tất cả tệp" để quét và dọn rác trực tiếp trên điện thoại này.'
        : 'Thiết bị $id chưa cho phép USB Debugging. Mở màn hình điện thoại và '
              'bấm "Cho phép" (Allow USB debugging), sau đó bấm Làm mới.',
    MobileDeviceState.offline =>
      'Thiết bị $id đang Offline. Thử rút cắm lại cáp USB hoặc kết nối lại '
          'ADB Wi-Fi.',
    MobileDeviceState.unknown =>
      'Thiết bị $id ở trạng thái không xác định. Hãy kiểm tra cáp hoặc khởi '
          'động lại USB Debugging.',
  };

  MobileDevice copyWith({
    MobileDeviceState? state,
    MobileConnectionType? connectionType,
    String? model,
    String? manufacturer,
    String? brand,
    String? osVersion,
    int? sdkInt,
    String? product,
    String? transportId,
  }) {
    return MobileDevice(
      id: id,
      platform: platform,
      state: state ?? this.state,
      connectionType: connectionType ?? this.connectionType,
      model: model ?? this.model,
      manufacturer: manufacturer ?? this.manufacturer,
      brand: brand ?? this.brand,
      osVersion: osVersion ?? this.osVersion,
      sdkInt: sdkInt ?? this.sdkInt,
      product: product ?? this.product,
      transportId: transportId ?? this.transportId,
    );
  }
}

/// Colour-coded storage breakdown buckets shown in the device storage bar.
enum StorageSegmentKind {
  images('Hình ảnh'),
  videos('Video'),
  apps('Ứng dụng'),
  documentsAudio('Tài liệu & Âm thanh'),
  apksArchives('APK & Tệp nén'),
  junk('Rác & Cache'),
  other('Hệ thống & Khác'),
  free('Trống');

  const StorageSegmentKind(this.label);

  final String label;
}

class StorageBreakdownSegment {
  const StorageBreakdownSegment({
    required this.kind,
    required this.bytes,
  });

  final StorageSegmentKind kind;
  final int bytes;

  String get label => kind.label;
}

/// Internal storage capacity reported by the mobile device (`df` + scan data).
class DeviceStorageUsage {
  const DeviceStorageUsage({
    required this.total,
    required this.used,
    required this.free,
    this.segments = const [],
  });

  static const empty = DeviceStorageUsage(total: 0, used: 0, free: 0);

  final int total;
  final int used;
  final int free;
  final List<StorageBreakdownSegment> segments;

  bool get hasData => total > 0;

  double get usedRatio => total > 0 ? (used / total).clamp(0.0, 1.0) : 0.0;

  DeviceStorageUsage withSegments(List<StorageBreakdownSegment> next) =>
      DeviceStorageUsage(
        total: total,
        used: used,
        free: free,
        segments: next,
      );
}
