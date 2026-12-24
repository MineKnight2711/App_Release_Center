/// High-level bucket an installed/system mobile app belongs to.
enum MobileAppCategory {
  user('Người dùng'),
  system('Hệ thống'),
  disabled('Đã tắt'),
  uninstalledSystem('Đã gỡ (Khôi phục)');

  const MobileAppCategory(this.label);

  final String label;
}

/// How safe it is to uninstall or disable a package on an unrooted Android device.
enum SystemAppSafety {
  /// User app or well-known OEM/carrier bloatware safe to remove.
  safe('An toàn'),

  /// Functional OEM/Google app: safe only if you do not rely on that feature.
  caution('Cẩn thận'),

  /// Uncatalogued or framework-adjacent system component.
  expert('Chuyên sâu'),

  /// Critical OS/OEM component whose removal can break calls, UI, or bootloop.
  coreLocked('Lõi hệ thống');

  const SystemAppSafety(this.label);

  final String label;
}

/// Filter chips in the Apps & System Apps tab.
enum MobileAppFilter {
  all('Tất cả'),
  user('Người dùng'),
  system('Hệ thống'),
  safeSystem('An toàn gỡ'),
  disabled('Đã tắt'),
  uninstalledSystem('Đã gỡ (Khôi phục)');

  const MobileAppFilter(this.label);

  final String label;
}

/// Sort orders in the Apps & System Apps tab.
enum MobileAppSort {
  sizeDesc('Dung lượng giảm dần'),
  nameAsc('Tên A–Z'),
  safetyAsc('Độ an toàn');

  const MobileAppSort(this.label);

  final String label;
}

/// Actions the user can invoke on one or more apps.
enum MobileAppAction { uninstall, disable, restore, clearData, backupApk }

/// Metadata and storage breakdown for one application package on a mobile device.
class MobileAppInfo {
  const MobileAppInfo({
    required this.packageName,
    required this.displayName,
    this.apkPath = '',
    this.versionName = '',
    this.installerPackage = '',
    this.isSystem = false,
    this.isUpdatedSystemApp = false,
    this.isDisabled = false,
    this.isUninstalledForUser = false,
    this.codeBytes = 0,
    this.dataBytes = 0,
    this.cacheBytes = 0,
    this.safety = SystemAppSafety.safe,
    this.safetyNote = '',
    this.vendorGroup = '',
  });

  final String packageName;
  final String displayName;
  final String apkPath;
  final String versionName;
  final String installerPackage;
  final bool isSystem;
  final bool isUpdatedSystemApp;
  final bool isDisabled;

  /// True for a system app uninstalled for user 0 (`pm uninstall -k --user 0`),
  /// still present on `/system` and restorable via `cmd package install-existing`.
  final bool isUninstalledForUser;

  final int codeBytes;
  final int dataBytes;
  final int cacheBytes;
  final SystemAppSafety safety;
  final String safetyNote;
  final String vendorGroup;

  int get totalBytes => codeBytes + dataBytes + cacheBytes;

  /// Hard-locked system packages cannot be ticked, disabled, or uninstalled.
  bool get isLocked => safety == SystemAppSafety.coreLocked;

  bool get canSelectForRemoval => !isLocked && !isUninstalledForUser;

  bool get canRestore => isDisabled || isUninstalledForUser;

  MobileAppCategory get category {
    if (isUninstalledForUser) return MobileAppCategory.uninstalledSystem;
    if (isDisabled) return MobileAppCategory.disabled;
    if (isSystem) return MobileAppCategory.system;
    return MobileAppCategory.user;
  }

  MobileAppInfo copyWith({
    String? displayName,
    String? apkPath,
    String? versionName,
    String? installerPackage,
    bool? isSystem,
    bool? isUpdatedSystemApp,
    bool? isDisabled,
    bool? isUninstalledForUser,
    int? codeBytes,
    int? dataBytes,
    int? cacheBytes,
    SystemAppSafety? safety,
    String? safetyNote,
    String? vendorGroup,
  }) {
    return MobileAppInfo(
      packageName: packageName,
      displayName: displayName ?? this.displayName,
      apkPath: apkPath ?? this.apkPath,
      versionName: versionName ?? this.versionName,
      installerPackage: installerPackage ?? this.installerPackage,
      isSystem: isSystem ?? this.isSystem,
      isUpdatedSystemApp: isUpdatedSystemApp ?? this.isUpdatedSystemApp,
      isDisabled: isDisabled ?? this.isDisabled,
      isUninstalledForUser: isUninstalledForUser ?? this.isUninstalledForUser,
      codeBytes: codeBytes ?? this.codeBytes,
      dataBytes: dataBytes ?? this.dataBytes,
      cacheBytes: cacheBytes ?? this.cacheBytes,
      safety: safety ?? this.safety,
      safetyNote: safetyNote ?? this.safetyNote,
      vendorGroup: vendorGroup ?? this.vendorGroup,
    );
  }
}
