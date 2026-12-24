import '../models/mobile_app_info.dart';
import '../models/mobile_device.dart';
import '../models/mobile_file_entry.dart';

/// User-facing error raised by a [MobileCleanerBackend].
class MobileCleanerException implements Exception {
  const MobileCleanerException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Platform-agnostic contract for inspecting and cleaning a mobile device.
///
/// v1 ships [AndroidAdbBackend] over USB & Wireless ADB; v2 can add an iOS
/// desktop backend (`devicectl` / `libimobiledevice`) and a compact on-device
/// Android backend without rewriting the controller or UI.
abstract class MobileCleanerBackend {
  MobilePlatform get platform;

  /// Whether the required CLI toolchain (e.g. `adb`) is installed and usable.
  Future<bool> isToolchainAvailable();

  /// Path to the resolved executable, if applicable.
  String? get resolvedToolchainPath;

  /// Helpful installation instructions shown when the toolchain is missing.
  String get toolchainInstallHint;

  /// Lists all connected devices (including `unauthorized` and `offline`).
  Future<List<MobileDevice>> listDevices();

  /// Reads total/used/free storage on the device's internal user partition.
  Future<DeviceStorageUsage> storageUsage(String deviceId);

  /// Pairs an Android 11+ device over Wireless Debugging (`adb pair`).
  Future<String> pairWireless(String hostPort, String pairingCode);

  /// Connects to a device over Wireless ADB (`adb connect`).
  Future<String> connectWireless(String hostPort);

  /// Disconnects a Wireless ADB endpoint (`adb disconnect`).
  Future<void> disconnectWireless(String hostPort);

  /// Switches a USB-connected device to TCP/IP mode and connects over Wi-Fi.
  Future<String> enableTcpIpAndConnect(String usbDeviceId, {int port = 5555});

  /// Lists installed user apps, system apps, disabled apps, and uninstalled
  /// system apps (for restore) along with their storage sizes.
  Future<List<MobileAppInfo>> listApps(
    String deviceId, {
    void Function(String phase)? onPhase,
  });

  /// Walks the device's shared user storage and returns categorized files and
  /// removable empty directories.
  Future<MobileFilesScanResult> scanStorage(
    String deviceId, {
    required bool Function() isCancelled,
    void Function(String phase)? onPhase,
  });

  /// Uninstalls a user app or removes a system app for user 0 (`--user 0`).
  /// Must refuse [SystemAppSafety.coreLocked] packages.
  Future<void> uninstallApp(String deviceId, MobileAppInfo app);

  /// Disables a package for user 0 without uninstalling it.
  /// Must refuse [SystemAppSafety.coreLocked] packages.
  Future<void> disableApp(String deviceId, MobileAppInfo app);

  /// Restores an uninstalled system app (`install-existing`) or re-enables a
  /// disabled package.
  Future<void> restoreApp(String deviceId, MobileAppInfo app);

  /// Clears an app's user data and cache (`pm clear`).
  Future<void> clearAppData(String deviceId, MobileAppInfo app);

  /// Requests Android to trim temporary caches across all apps (`pm trim-caches`).
  /// Returns estimated bytes freed when measurable, or 0.
  Future<int> trimAllAppCaches(String deviceId);

  /// Pulls the package's APK (and split APKs if any) to [localDestDir].
  /// Returns the local file paths written.
  Future<List<String>> backupAppApks(
    String deviceId,
    String packageName,
    String localDestDir,
  );

  /// Computes content hashes (MD5 or SHA-256) directly on the device for
  /// [remotePaths], returning `canonicalRemotePath -> lowercaseHexDigest`.
  Future<Map<String, String>> hashRemoteFiles(
    String deviceId,
    List<String> remotePaths,
  );

  /// Pulls a single remote file to [localDestPath] and verifies it arrived.
  Future<String> pullFile(
    String deviceId,
    String remotePath,
    String localDestPath,
  );

  /// Deletes [remotePaths] safely inside allowed user storage, returning the
  /// paths that were deleted and any per-batch errors.
  Future<({List<String> deleted, List<String> errors})> deleteRemotePaths(
    String deviceId,
    List<String> remotePaths, {
    bool notifyMediaStore = true,
  });

  /// Removes empty directories deepest-first using `rmdir` (never recursive).
  Future<({List<String> deleted, List<String> errors})> deleteEmptyDirectories(
    String deviceId,
    List<String> dirPaths,
  );
}
