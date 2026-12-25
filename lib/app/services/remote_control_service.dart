import 'dart:async';
import 'dart:io';

import '../modules/arf/catalog.dart';
import '../modules/arf/host.dart';
import 'app_background_service.dart';

import 'package:app_management_center/app/data/release_center_connect.dart';
import 'package:app_management_center/app/models/release_fastlane_lane.dart';
import 'package:app_management_center/app/models/release_project.dart';
import 'package:app_management_center/app/models/release_script.dart';
import 'package:app_management_center/app/models/remote_control.dart';
import 'package:app_management_center/app/models/wake_diagnostics.dart';
import 'package:app_management_center/app/modules/release_healer/services/release_auto_healer_service.dart';
import 'package:app_management_center/app/services/app_build_stamp.dart';
import 'package:app_management_center/app/services/ios_build_host_service.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:app_management_center/app/services/machine_power_service.dart';
import 'package:app_management_center/app/services/mobile_control_credential_store_service.dart';
import 'package:app_management_center/app/services/notification_credential_store_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/release_push_device.dart';
import 'package:app_management_center/app/services/remote_release_handler.dart';
import 'package:app_management_center/app/models/release_notification.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:app_management_center/app/services/remote_app_guard_handler.dart';
import 'package:app_management_center/app/services/remote_command_publisher.dart';
import 'package:app_management_center/app/services/remote_unlock_service.dart';
import 'package:app_management_center/app/services/script_catalog_service.dart';
import 'package:app_management_center/app/services/wake_diagnostics_service.dart';
import 'package:app_management_center/app/services/wake_probe_listener.dart';
import 'package:app_management_center/app/services/windows_auto_start_service.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

class RemoteControlService extends GetxService {
  static const relayEndpoint =
      'https://amc-relay.huynhphuocdat2.workers.dev/api';
  static const _legacyRelayHost =
      'app-release-center-notifications.onrender.com';

  RemoteControlService({
    required ProjectStoreService store,
    required ScriptCatalogService catalog,
    required ReleaseRunnerService runner,
    required ReleaseCenterConnect connect,
    required NotificationCredentialStoreService credentialStore,
    required MobileControlCredentialStoreService mobileCredentialStore,
    MachinePowerService? power,
    WakeDiagnosticsService? wakeDiagnostics,
    WindowsAutoStartService? autoStart,
    RemoteUnlockService? remoteUnlock,
    WakeProbeListener? wakeProbe,
    IosBuildHostService? iosBuildHost,
    ReleaseAutoHealerService? releaseHealer,
    ReleasePushDevice? releasePushDevice,
    this.arfOverride,
  }) : _store = store,
       _catalog = catalog,
       _runner = runner,
       _connect = connect,
       _credentialStore = credentialStore,
       _mobileCredentialStore = mobileCredentialStore,
       _power = power ?? MachinePowerService(),
       _wakeDiagnostics = wakeDiagnostics ?? WakeDiagnosticsService(),
       _autoStart = autoStart ?? WindowsAutoStartService(),
       _remoteUnlock = remoteUnlock ?? RemoteUnlockService(),
       _wakeProbe = wakeProbe ?? WakeProbeListener(),
       iosBuildHost =
           iosBuildHost ??
           IosBuildHostService(runner: runner, autoHealer: releaseHealer),
       releasePushDevice = releasePushDevice ?? ReleasePushDevice();

  final ArfHost? arfOverride;
  late final arf =
      arfOverride ??
      ArfHost(
        catalog: () => managedApps(_store),
        settings: () => settings.value,
        runner: _runner,
        pushProgress: _pushArfProgress,
      );

  final ProjectStoreService _store;
  final ScriptCatalogService _catalog;
  final ReleaseRunnerService _runner;
  final ReleaseCenterConnect _connect;
  final NotificationCredentialStoreService _credentialStore;
  final MobileControlCredentialStoreService _mobileCredentialStore;
  final MachinePowerService _power;
  final WakeDiagnosticsService _wakeDiagnostics;
  final WindowsAutoStartService _autoStart;
  final RemoteUnlockService _remoteUnlock;
  final WakeProbeListener _wakeProbe;

  /// Runs iOS steps a paired desktop sends to this Mac.
  final IosBuildHostService iosBuildHost;

  /// This phone's notification channels and FCM token.
  final ReleasePushDevice releasePushDevice;

  /// The desktop's release flows, registered by the home controller once it
  /// exists. Null until then, and on a phone.
  RemoteReleaseHandler? releaseHandler;

  /// App Guard's part of the agent (Phase 2C), registered once App Guard
  /// has started. Null until then, and on a phone.
  RemoteAppGuardHandler? appGuardHandler;

  /// What the phone says about release notifications, for its settings card.
  final releasePushStatus = ''.obs;
  final releasePushBusy = false.obs;

  final settings = const RemoteControlSettings().obs;
  final mobileSettings = const MobileControlSettings().obs;
  final agentStatus = 'Điều khiển từ xa đang chờ'.obs;
  final desktopState = Rxn<RemoteDesktopState>();
  final activeMobileCommand = Rxn<RemoteCommand>();
  final mobileStatus = ''.obs;
  final isMobileBusy = false.obs;

  /// A shutdown or restart the machine is counting down to, so the desktop can
  /// offer a cancel button to whoever is sitting in front of it.
  final pendingPowerCommand = Rxn<PendingPowerCommand>();

  Timer? _heartbeatTimer;
  bool _isPollingDesktop = false;
  bool _isPollingControl = false;
  MachineSleepSupport? _sleepSupport;
  WakeDiagnostics? _wake;
  DateTime? _wakeReadAt;

  /// How long a wake-readiness reading stays good for.
  ///
  /// Long enough that the heartbeat is not spawning PowerShell every few
  /// seconds, short enough that swapping Wi-Fi for a cable is picked up
  /// without restarting the app.
  static const _wakeCacheFor = Duration(minutes: 5);

  bool get _isWakeCacheStale {
    final readAt = _wakeReadAt;
    return readAt == null || DateTime.now().difference(readAt) > _wakeCacheFor;
  }

  bool _isExecutingRemoteCommand = false;
  String? _activeDesktopCommandId;
  String? _activeDesktopCommandType;

  /// What the command in progress reports besides its log, re-read for each
  /// progress update; for an iOS step, the run as it moves.
  Map<String, Object?>? Function()? _activeCommandResult;

  /// The log to report for the command in progress, when it is not this
  /// machine's runner log.
  List<String>? Function()? _activeCommandLog;

  /// Which release flow the command in progress drives, for its stop button.
  String? _activeReleasePlatform;
  int _lastInputSequence = 0;
  bool _stopRequested = false;
  Timer? _inputTimer;
  Timer? _publishTimer;
  bool _publishingProgress = false;
  late final _commandPublisher = RemoteCommandPublisher(
    send: _sendCommandState,
  );

  /// Loads settings before the first frame so the phone never flashes the
  /// pairing form at someone who is already linked.
  Future<RemoteControlService> init() async {
    await _migrateLegacyRelay();
    settings.value = _store.remoteControlSettings;
    mobileSettings.value = await _loadMobileSettings();
    // Tokens rotate while the app is closed; hand the current one over again.
    if (releasePushDevice.supported &&
        mobileSettings.value.isLinked &&
        mobileSettings.value.releasePushEnabled) {
      releasePushBusy.value = true;
      unawaited(
        _syncReleasePushToken(quiet: true).whenComplete(() {
          releasePushBusy.value = false;
        }),
      );
    }
    return this;
  }

  /// Moves the desktop off the retired Render relay.
  ///
  /// The two relays never shared a `DESKTOP_API_TOKEN`, so the token left over
  /// from Render cannot authenticate against the Worker. Leaving it in place
  /// turned every call into a bare `HTTP 401: Unauthorized.` that read like a
  /// server fault rather than a credential that has to be re-entered, so the
  /// migration drops it the same way [_loadMobileSettings] drops the phone's
  /// control token. The devices go with it: they lived in the old relay's
  /// store and did not come across.
  Future<void> _migrateLegacyRelay() async {
    final notificationSettings = _store.notificationSettings;
    if (!_usesLegacyRelay(notificationSettings.endpointBaseUrl)) return;

    await _store.saveNotificationSettings(
      notificationSettings.copyWith(
        endpointBaseUrl: relayEndpoint,
        selectedDeviceIds: const [],
      ),
    );
    await _store.saveLinkedNotificationDevices(const []);
    await _credentialStore.saveApiToken(null);
  }

  @override
  void onInit() {
    super.onInit();
    if (!Platform.isAndroid && !Platform.isIOS) {
      unawaited(_syncDesktopAgent());
    }
  }

  /// Reads the phone's link, moving a control token left in preferences by an
  /// older build into secure storage and scrubbing it from preferences.
  ///
  /// The scrub is what makes this worth doing: writing the token to its new
  /// home while leaving a copy in `shared_preferences.json` would add a
  /// storage location instead of replacing one.
  Future<MobileControlSettings> _loadMobileSettings() async {
    final stored = _store.mobileControlSettings;
    if (_usesLegacyRelay(stored.endpointBaseUrl)) {
      await _mobileCredentialStore.clearControlToken();
      const migrated = MobileControlSettings(endpointBaseUrl: relayEndpoint);
      await _store.saveMobileControlSettings(migrated);
      return migrated;
    }
    final secureToken = (await _mobileCredentialStore.readControlToken())
        ?.trim();
    final legacyToken = stored.deviceControlToken.trim();

    if (legacyToken.isEmpty) {
      return stored.copyWith(deviceControlToken: secureToken ?? '');
    }

    if (secureToken == null || secureToken.isEmpty) {
      await _mobileCredentialStore.saveControlToken(legacyToken);
    }
    // toJson no longer serialises the token, so this rewrite drops it.
    await _store.saveMobileControlSettings(stored);
    return stored.copyWith(
      deviceControlToken: secureToken == null || secureToken.isEmpty
          ? legacyToken
          : secureToken,
    );
  }

  static bool _usesLegacyRelay(String endpoint) {
    return Uri.tryParse(endpoint.trim())?.host.toLowerCase() ==
        _legacyRelayHost;
  }

  @override
  void onClose() {
    arf.stop();
    unawaited(_wakeProbe.stop());
    _heartbeatTimer?.cancel();
    _inputTimer?.cancel();
    _publishTimer?.cancel();
    super.onClose();
  }

  Future<void> setEnabled(bool enabled) async {
    final updated = settings.value.copyWith(enabled: enabled);
    await _store.saveRemoteControlSettings(updated);
    settings.value = updated;
    await _syncDesktopAgent();
  }

  Future<void> configureArf({
    bool? enabled,
    List<String>? productionApps,
    List<String>? gitApps,
    Map<String, String>? icons,
  }) async {
    if (enabled == true) {
      if ((_desktopEndpoint ?? '').isEmpty ||
          (await _credentialStore.readApiToken() ?? '').trim().isEmpty) {
        throw StateError('Cấu hình relay và token desktop trong Thông báo.');
      }
      await arf.doctor();
    }
    final current = settings.value;
    final updated = current.copyWith(
      allowArf: enabled,
      productionApps: productionApps,
      gitApps: gitApps,
      appIcons: icons,
      desktopId: enabled == true && current.desktopId == 'default'
          ? buildHostDesktopId()
          : null,
    );
    await _store.saveRemoteControlSettings(updated);
    settings.value = updated;
    if (enabled != null) {
      await _syncArf();
      await sendHeartbeatNow();
    }
  }

  Future<void> _syncArf() async {
    if (!Platform.isMacOS && arfOverride == null) return;
    if (arf.enabled) {
      await arf.start();
    } else {
      arf.stop();
    }
    if (arfOverride == null &&
        (arf.enabled || AppBackgroundService.shared.reasons.contains('arf'))) {
      await AppBackgroundService.shared.reason('arf', arf.enabled);
    }
  }

  Future<void> setAllowPowerControl(bool allowed) async {
    final updated = settings.value.copyWith(allowPowerControl: allowed);
    await _store.saveRemoteControlSettings(updated);
    settings.value = updated;
  }

  Future<void> setAllowWindowControl(bool allowed) async {
    final updated = settings.value.copyWith(allowWindowControl: allowed);
    await _store.saveRemoteControlSettings(updated);
    settings.value = updated;
  }

  Future<void> setAllowRemoteUnlock(bool allowed) async {
    final updated = settings.value.copyWith(allowRemoteUnlock: allowed);
    await _store.saveRemoteControlSettings(updated);
    settings.value = updated;
  }

  /// Opens this Mac to iOS builds from a desktop it pairs with.
  ///
  /// A host needs an id of its own: the desktop that drives it heartbeats too,
  /// and two machines answering to `default` would claim each other's work.
  Future<void> setAllowIosBuild(bool allowed) async {
    if (isMacStoreBuild && allowed) return;
    var updated = settings.value.copyWith(allowIosBuild: allowed);
    if (allowed && updated.desktopId == 'default') {
      updated = updated.copyWith(desktopId: buildHostDesktopId());
    }
    await _store.saveRemoteControlSettings(updated);
    settings.value = updated;
    if (updated.enabled) await _sendHeartbeat();
  }

  Future<void> installRemoteUnlockProvider() async {
    await _remoteUnlock.launchInstaller();
    agentStatus.value = 'Đã cài Credential Provider mở khóa Windows.';
  }

  Future<void> saveAllowedApps(List<String> apps) async {
    final normalized = apps
        .map((app) => app.trim())
        .where((app) => app.isNotEmpty)
        .map(p.normalize)
        .toSet()
        .toList();
    final updated = settings.value.copyWith(allowedApps: normalized);
    await _store.saveRemoteControlSettings(updated);
    settings.value = updated;
  }

  Future<void> saveAllowedRoots(List<String> roots) async {
    final normalized = roots
        .map((root) => root.trim())
        .where((root) => root.isNotEmpty)
        .map(p.normalize)
        .toSet()
        .toList();
    final updated = settings.value.copyWith(allowedRoots: normalized);
    await _store.saveRemoteControlSettings(updated);
    settings.value = updated;
  }

  Future<void> linkMobileDevice({
    required String endpointBaseUrl,
    required String pairingCode,
    String pairingId = '',
    String deviceName = 'Android phone',
  }) async {
    final endpoint = endpointBaseUrl.trim();
    if (endpoint.isEmpty || pairingCode.trim().isEmpty) {
      throw const RemoteControlException('Phải có endpoint và mã ghép.');
    }

    final response = await _connect.post(
      _endpoint(endpoint, 'control-devices'),
      {
        'pairingId': pairingId.trim(),
        'pairingCode': pairingCode.trim(),
        'deviceName': deviceName.trim().isEmpty
            ? 'Android phone'
            : deviceName.trim(),
        'platform': Platform.operatingSystem,
      },
      headers: const {'Content-Type': 'application/json'},
    );
    _ensureResponseOk(response.statusCode ?? 0, response.body, 'link device');

    final body = _bodyMap(response.body);
    final token = body['deviceControlToken']?.toString() ?? '';
    final device = body['device'] is Map
        ? Map<String, Object?>.from(body['device'] as Map)
        : const <String, Object?>{};
    if (token.isEmpty) {
      throw const RemoteControlException(
        'Phản hồi ghép nối không kèm control token.',
      );
    }

    final updated = MobileControlSettings(
      endpointBaseUrl: endpoint,
      deviceControlToken: token,
      deviceId: device['id']?.toString() ?? '',
      arfDesktopId:
          device['scopes'] is List && (device['scopes'] as List).contains('arf')
          ? body['desktopId']?.toString() ?? ''
          : '',
    );
    await _mobileCredentialStore.saveControlToken(token);
    await _store.saveMobileControlSettings(updated);
    mobileSettings.value = updated;
    mobileStatus.value = 'Đã liên kết với relay của máy tính.';
  }

  /// Turns release notifications on or off for this phone.
  ///
  /// On: asks for the notification permission, then hands the relay this
  /// phone's FCM token. Off: takes the token back, so the relay stops sending.
  Future<void> setReleasePushEnabled(bool enabled) async {
    if (releasePushBusy.value) return;
    releasePushBusy.value = true;
    try {
      if (enabled) {
        final status = await releasePushDevice.status();
        if (!status.available) {
          throw const RemoteControlException(
            'Bản app này chưa có cấu hình Firebase (google-services.json).',
          );
        }
        if (!await releasePushDevice.requestPermission()) {
          throw const RemoteControlException(
            'Chưa được phép hiện thông báo. Bật quyền thông báo cho app trong '
            'Cài đặt Android rồi thử lại.',
          );
        }
        await _syncReleasePushToken(quiet: false);
      } else {
        final isArf = mobileSettings.value.arfDesktopId.isNotEmpty;
        if (isArf) {
          await releasePushDevice.setArfRecipient('');
          await _saveMobileSettings(
            mobileSettings.value.copyWith(
              releasePushEnabled: false,
              releasePushToken: '',
            ),
          );
        }
        await _registerReleasePushToken('');
        if (!isArf) {
          await releasePushDevice.deleteToken();
          await _saveMobileSettings(
            mobileSettings.value.copyWith(
              releasePushEnabled: false,
              releasePushToken: '',
            ),
          );
        }
        releasePushStatus.value = 'Đã tắt thông báo release.';
      }
    } catch (error) {
      releasePushStatus.value = error.toString();
      rethrow;
    } finally {
      releasePushBusy.value = false;
    }
  }

  /// Shows the outcome's notification on this phone alone: the real sound
  /// and buzz, without involving the desktop or the relay.
  Future<void> testReleasePush(ReleasePushOutcome outcome) async {
    if (!await releasePushDevice.test(outcome)) {
      releasePushStatus.value =
          'Android đang chặn thông báo của app. Bật lại trong Cài đặt.';
    }
  }

  Future<void> _syncReleasePushToken({required bool quiet}) async {
    try {
      final token = await releasePushDevice.token();
      if (token.isEmpty) {
        throw const RemoteControlException('Firebase không cấp được token.');
      }
      final mobile = _requireMobileSettings();
      final isArf = mobile.arfDesktopId.isNotEmpty;
      if (isArf || token != mobile.releasePushToken || !quiet) {
        await _registerReleasePushToken(token);
        if (isArf) await releasePushDevice.setArfRecipient(mobile.deviceId);
        await _saveMobileSettings(
          mobile.copyWith(releasePushToken: token, releasePushEnabled: true),
        );
      }
      releasePushStatus.value = isArf
          ? 'Đang bật tiến trình release trong thông báo Android.'
          : 'Đang bật: máy tính báo khi release xong hoặc lỗi.';
    } catch (error) {
      releasePushStatus.value = 'Không đăng ký được thông báo: $error';
      if (!quiet) rethrow;
    }
  }

  Future<void> _pushArfProgress(ArfData update) async {
    final endpoint = _desktopEndpoint;
    if (endpoint == null) return;
    final response = await _connect
        .post(
          _endpoint(endpoint, 'arf-progress'),
          update,
          headers: await _desktopHeaders(),
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode == 404) return;
    _ensureResponseOk(
      response.statusCode ?? 0,
      response.body,
      'push ARF progress',
    );
  }

  Future<void> _registerReleasePushToken(String token) async {
    final settings = _requireMobileSettings();
    final response = await _connect.post(
      _endpoint(
        settings.endpointBaseUrl,
        settings.arfDesktopId.isEmpty
            ? 'mobile/push-token'
            : 'mobile/arf-push-token',
      ),
      {'token': token},
      headers: _mobileHeaders(settings),
    );
    _ensureResponseOk(
      response.statusCode ?? 0,
      response.body,
      'register push token',
    );
  }

  Future<void> _saveMobileSettings(MobileControlSettings updated) async {
    await _store.saveMobileControlSettings(updated);
    mobileSettings.value = updated;
  }

  Future<void> clearMobileLink() async {
    // The relay keeps the device after this phone forgets it; without this
    // it would keep buzzing a phone that unlinked.
    if (mobileSettings.value.isLinked &&
        mobileSettings.value.releasePushEnabled) {
      try {
        if (mobileSettings.value.arfDesktopId.isNotEmpty &&
            releasePushDevice.supported) {
          await releasePushDevice.setArfRecipient('');
        }
        await _registerReleasePushToken('');
      } catch (_) {
        // Unlinking must work offline too.
      }
    }
    const cleared = MobileControlSettings();
    await _mobileCredentialStore.clearControlToken();
    await _store.saveMobileControlSettings(cleared);
    mobileSettings.value = cleared;
    desktopState.value = null;
    activeMobileCommand.value = null;
  }

  Future<void> refreshMobileDesktopState() async {
    final settings = _requireMobileSettings();
    final response = await _connect.get(
      _endpoint(settings.endpointBaseUrl, 'mobile/desktop-state'),
      headers: _mobileHeaders(settings),
    );
    _ensureResponseOk(
      response.statusCode ?? 0,
      response.body,
      'load desktop state',
    );
    final body = _bodyMap(response.body);
    desktopState.value = body['desktop'] is Map
        ? RemoteDesktopState.fromJson(
            Map<String, Object?>.from(body['desktop'] as Map),
          )
        : null;
  }

  Future<RemoteCommand> enqueueShellCommand({
    required String command,
    required String workingDirectory,
  }) {
    return _enqueueMobileCommand({
      'type': 'shell',
      'payload': {'command': command, 'workingDirectory': workingDirectory},
    });
  }

  Future<RemoteCommand> enqueueScript({
    required RemoteProjectSummary project,
    required RemoteScriptSummary script,
  }) {
    return _enqueueMobileCommand({
      'type': 'script',
      'payload': {'projectPath': project.path, 'scriptPath': script.path},
    });
  }

  Future<RemoteCommand> enqueueFastlaneLane({
    required RemoteProjectSummary project,
    required RemoteFastlaneSummary lane,
  }) {
    return _enqueueMobileCommand({
      'type': 'fastlane',
      'payload': {'projectPath': project.path, 'laneKey': lane.key},
    });
  }

  /// Queues a power command for [desktopId].
  ///
  /// The desktop is named explicitly because the relay refuses a power command
  /// that does not say which machine it is for — there is no sane default for
  /// "shut down whichever one answered first".
  Future<RemoteCommand> enqueuePowerCommand({
    required String desktopId,
    required MachinePowerAction action,
    int delaySeconds = 0,
    bool force = false,
  }) {
    return _enqueueMobileCommand({
      'type': 'power',
      'targetDesktopId': desktopId,
      'payload': {
        'action': action.name,
        'delaySeconds': delaySeconds,
        'force': force,
      },
    });
  }

  Future<RemoteCommand> enqueueUnlockCommand({
    required String desktopId,
    required String encryptedEnvelope,
  }) {
    return _enqueueMobileCommand({
      'type': 'unlock',
      'targetDesktopId': desktopId,
      'payload': {'envelope': encryptedEnvelope},
    });
  }

  Future<RemoteCommand> refreshMobileCommand(String commandId) async {
    final settings = _requireMobileSettings();
    final response = await _connect.get(
      _endpoint(settings.endpointBaseUrl, 'mobile/commands/$commandId'),
      headers: _mobileHeaders(settings),
    );
    _ensureResponseOk(response.statusCode ?? 0, response.body, 'load command');
    final command = RemoteCommand.fromJson(
      Map<String, Object?>.from(_bodyMap(response.body)['command'] as Map),
    );
    activeMobileCommand.value = command;
    return command;
  }

  Future<void> sendMobileInput(String commandId, String value) async {
    final settings = _requireMobileSettings();
    final response = await _connect.post(
      _endpoint(settings.endpointBaseUrl, 'mobile/commands/$commandId/input'),
      {'value': value},
      headers: _mobileHeaders(settings),
    );
    _ensureResponseOk(response.statusCode ?? 0, response.body, 'send input');
  }

  Future<void> stopMobileCommand(String commandId) async {
    final settings = _requireMobileSettings();
    final response = await _connect.post(
      _endpoint(settings.endpointBaseUrl, 'mobile/commands/$commandId/stop'),
      const {},
      headers: _mobileHeaders(settings),
    );
    _ensureResponseOk(response.statusCode ?? 0, response.body, 'stop command');
  }

  Future<RemoteCommand> _enqueueMobileCommand(Map<String, Object?> body) async {
    final command = await _postMobileCommand(body);
    activeMobileCommand.value = command;
    return command;
  }

  Future<RemoteCommand> _postMobileCommand(Map<String, Object?> body) async {
    final settings = _requireMobileSettings();
    final response = await _connect.post(
      _endpoint(settings.endpointBaseUrl, 'mobile/commands'),
      body,
      headers: _mobileHeaders(settings),
    );
    _ensureResponseOk(
      response.statusCode ?? 0,
      response.body,
      'enqueue command',
    );
    return RemoteCommand.fromJson(
      Map<String, Object?>.from(_bodyMap(response.body)['command'] as Map),
    );
  }

  /// Reads a command without making it the Run tab's command.
  Future<RemoteCommand> fetchMobileCommand(String commandId) async {
    final settings = _requireMobileSettings();
    final response = await _connect.get(
      _endpoint(settings.endpointBaseUrl, 'mobile/commands/$commandId'),
      headers: _mobileHeaders(settings),
    );
    _ensureResponseOk(response.statusCode ?? 0, response.body, 'load command');
    return RemoteCommand.fromJson(
      Map<String, Object?>.from(_bodyMap(response.body)['command'] as Map),
    );
  }

  Future<Map<String, dynamic>> arfControl(Map<String, Object?> payload) async {
    final host = _requireMobileSettings().arfDesktopId;
    if (host.isEmpty) {
      throw const RemoteControlException(
        'Ghép lại bằng mã AMC Remote trên Mac.',
      );
    }
    final command = await _postMobileCommand({
      'type': 'arf',
      'targetDesktopId': host,
      'payload': payload,
    });
    final deadline = DateTime.now().add(
      Duration(
        seconds: switch (payload['action']) {
          'preview' || 'gitInspect' || 'storeStatus' => 180,
          'gitApply' || 'appleSubmit' => 300,
          _ => 25,
        },
      ),
    );
    do {
      await Future<void>.delayed(const Duration(milliseconds: 750));
      final response = await fetchMobileCommand(command.commandId);
      if (!response.isActive) {
        if (response.status == 'completed') {
          return Map<String, dynamic>.from(response.result);
        }
        throw RemoteControlException(response.error ?? 'Mac chưa trả kết quả.');
      }
    } while (DateTime.now().isBefore(deadline));
    throw const RemoteControlException(
      'Mac chưa phản hồi. Kiểm tra kết nối và lịch sử.',
    );
  }

  /// Runs one step of a desktop release flow: CH Play or App Store, the same
  /// steps the desktop's release dialogs offer. Follow it with
  /// [fetchMobileCommand]; stop it with [stopMobileCommand].
  Future<RemoteCommand> enqueueRelease(Map<String, Object?> payload) async =>
      _postMobileCommand({
        'type': 'release',
        'targetDesktopId': await _releaseDesktopId(),
        'payload': payload,
      });

  /// Asks the desktop about its releases, or stops one, on the control lane:
  /// answered even while a release holds the desktop's runner.
  Future<Map<String, Object?>> releaseControl(
    Map<String, Object?> payload, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final command = await _postMobileCommand({
      'type': 'releaseControl',
      'targetDesktopId': await _releaseDesktopId(),
      'payload': payload,
    });
    final deadline = DateTime.now().add(timeout);
    while (true) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final answer = await fetchMobileCommand(command.commandId);
      if (!answer.isActive) {
        if (answer.status == 'completed') return answer.result;
        throw RemoteControlException(
          answer.error ?? 'Máy tính không trả lời được.',
        );
      }
      if (DateTime.now().isAfter(deadline)) {
        throw const RemoteControlException(
          'Máy tính không phản hồi. Kiểm tra AMC trên máy tính đang mở và '
          'online.',
        );
      }
    }
  }

  /// Publishes this phone's App Guard keys, and the FCM token to buzz for
  /// alerts (empty: no buzz). The desktop pins the keys only after its owner
  /// compares the safety code on both screens.
  Future<Map<String, Object?>> publishAppGuardKeys({
    required String signPublicKey,
    required String boxPublicKey,
    String pushToken = '',
  }) async {
    final settings = _requireMobileSettings();
    final response = await _connect
        .post(_endpoint(settings.endpointBaseUrl, 'mobile/app-guard'), {
          'signPublicKey': signPublicKey,
          'boxPublicKey': boxPublicKey,
          'pushToken': pushToken,
        }, headers: _mobileHeaders(settings));
    _ensureResponseOk(
      response.statusCode ?? 0,
      response.body,
      'publish App Guard keys',
    );
    return _bodyMap(response.body);
  }

  /// Sends a signed App Guard answer on the control lane and waits for the
  /// desktop's verdict: the finished command, or an exception with the
  /// desktop's reason.
  Future<RemoteCommand> sendAppGuardCommand({
    required String desktopId,
    required Map<String, Object?> payload,
    Duration timeout = const Duration(seconds: 25),
    Duration step = const Duration(milliseconds: 500),
  }) async {
    final command = await _postMobileCommand({
      'type': 'appGuard',
      'targetDesktopId': desktopId,
      'payload': payload,
    });
    final deadline = DateTime.now().add(timeout);
    while (true) {
      await Future<void>.delayed(step);
      final answer = await fetchMobileCommand(command.commandId);
      if (!answer.isActive) {
        if (answer.status == 'completed') return answer;
        throw RemoteControlException(
          answer.error ?? 'Máy tính không trả lời được.',
        );
      }
      if (DateTime.now().isAfter(deadline)) {
        throw const RemoteControlException(
          'Máy tính không phản hồi. Kiểm tra AMC trên máy tính đang mở và '
          'online.',
        );
      }
    }
  }

  // ---- Desktop: App Guard (Phase 2C) ----------------------------------

  /// Phones linked to this relay that published App Guard keys.
  Future<List<RelayAppGuardPhone>> listAppGuardPhones() async {
    final endpoint = _desktopEndpoint;
    if (endpoint == null) {
      throw const RemoteControlException(
        'Chưa cấu hình relay. Bật điều khiển từ xa và nhập endpoint trước.',
      );
    }
    final response = await _connect.get(
      _endpoint(endpoint, 'devices'),
      headers: await _desktopHeaders(),
    );
    _ensureResponseOk(response.statusCode ?? 0, response.body, 'list phones');
    final devices = _bodyMap(response.body)['devices'];
    if (devices is! List) return const [];
    return [
      for (final device in devices)
        if (device is Map)
          ?RelayAppGuardPhone.fromDeviceJson(Map<String, Object?>.from(device)),
    ];
  }

  /// Hands sealed alerts to the relay, which buzzes the phones that asked.
  /// Returns how many went out.
  Future<int> postAppGuardAlerts(List<AppGuardRelayAlert> alerts) async {
    final endpoint = _desktopEndpoint;
    if (endpoint == null || alerts.isEmpty) return 0;
    final response = await _connect.post(
      _endpoint(endpoint, 'app-guard-alerts'),
      {
        'alerts': [for (final alert in alerts) alert.toJson()],
      },
      headers: await _desktopHeaders(),
    );
    _ensureResponseOk(
      response.statusCode ?? 0,
      response.body,
      'send App Guard alerts',
    );
    return _int(_bodyMap(response.body)['sent']) ?? 0;
  }

  bool _heartbeatRunning = false;
  bool _heartbeatAgain = false;

  /// Sends a heartbeat now instead of at the next tick: a phone waiting to
  /// approve a frozen app should not wait ten seconds to see it.
  Future<void> sendHeartbeatNow() async {
    if (!settings.value.enabled || Platform.isAndroid || Platform.isIOS) {
      return;
    }
    if (_heartbeatRunning) {
      _heartbeatAgain = true;
      return;
    }
    _heartbeatRunning = true;
    try {
      do {
        _heartbeatAgain = false;
        await _sendHeartbeat();
      } while (_heartbeatAgain);
    } finally {
      _heartbeatRunning = false;
    }
  }

  Future<String> _releaseDesktopId() async {
    if (desktopState.value == null) await refreshMobileDesktopState();
    final desktopId = desktopState.value?.desktopId ?? '';
    if (desktopId.isEmpty) {
      throw const RemoteControlException('Chưa thấy máy tính nào online.');
    }
    return desktopId;
  }

  Future<void> _syncDesktopAgent() async {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    try {
      await _syncArf();
    } catch (e) {
      _runner.appendSystemLog('Khởi động AMC Remote lỗi: $e');
    }

    if (Platform.isAndroid || Platform.isIOS || !settings.value.enabled) {
      agentStatus.value = 'Đã tắt điều khiển từ xa.';
      return;
    }

    agentStatus.value = 'Đã bật điều khiển từ xa.';
    await _sendHeartbeat();
    _heartbeatTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => unawaited(_sendHeartbeat()),
    );
    unawaited(_desktopPollLoop());
    unawaited(_controlPollLoop());
  }

  /// Drains the control lane.
  ///
  /// Deliberately does not wait on [_runner]: locking or shutting the machine
  /// down is most wanted exactly while a release holds the runner, which is
  /// the one moment [_desktopPollLoop] refuses to act.
  Future<void> _controlPollLoop() async {
    if (_isPollingControl || !settings.value.enabled) return;
    _isPollingControl = true;
    try {
      while (settings.value.enabled && !Platform.isAndroid && !Platform.isIOS) {
        final commands = await _fetchQueuedControlCommands();
        for (final command in commands) {
          if (command.type == 'arf' &&
              const [
                'preview',
                'gitInspect',
                'gitApply',
                'storeStatus',
                'appleSubmit',
              ].contains(command.payload['action'])) {
            unawaited(
              _claimAndExecuteControl(command).catchError((Object error) {
                agentStatus.value = 'Lỗi AMC Remote: $error';
              }),
            );
          } else {
            try {
              await _claimAndExecuteControl(command);
            } catch (e) {
              agentStatus.value = 'Lỗi trả kết quả điều khiển: $e';
            }
          }
        }
      }
    } finally {
      _isPollingControl = false;
    }
  }

  Future<List<RemoteCommand>> _fetchQueuedControlCommands() {
    return _longPollCommands(
      path: 'desktop/control-commands',
      label: 'lệnh điều khiển',
    );
  }

  /// Long-polls one of the relay's command queues.
  ///
  /// A poll that comes back with nothing is the normal idle case, not a
  /// failure: treating it as one used to paint an error across the agent
  /// status of a perfectly healthy machine and add a five second backoff
  /// before the next poll, which queued commands waited out.
  Future<List<RemoteCommand>> _longPollCommands({
    required String path,
    required String label,
  }) async {
    final endpoint = _desktopEndpoint;
    if (endpoint == null) {
      agentStatus.value = 'Chưa cấu hình endpoint điều khiển từ xa.';
      await Future<void>.delayed(const Duration(seconds: 5));
      return const [];
    }

    final startedAt = DateTime.now();
    try {
      final query =
          'desktopId=${Uri.encodeQueryComponent(settings.value.desktopId)}'
          '&waitMs=${remoteLongPollWindow.inMilliseconds}';
      final response = await _connect.get(
        _endpoint(endpoint, '$path?$query'),
        headers: await _desktopHeaders(),
      );
      _ensureResponseOk(response.statusCode ?? 0, response.body, 'load $label');

      final entries = _bodyMap(response.body)['commands'];
      if (entries is! List) return const [];
      return entries
          .whereType<Map>()
          .map(
            (entry) => RemoteCommand.fromJson(Map<String, Object?>.from(entry)),
          )
          .toList();
    } catch (error) {
      // A request that ran at least the whole window and then gave up is the
      // relay holding an idle connection, not a broken link.
      final elapsed = DateTime.now().difference(startedAt);
      if (elapsed >= remoteLongPollWindow) return const [];

      agentStatus.value = 'Lấy $label lỗi: $error';
      await Future<void>.delayed(const Duration(seconds: 5));
      return const [];
    }
  }

  Future<void> _claimAndExecuteControl(RemoteCommand command) async {
    final endpoint = _desktopEndpoint;
    if (endpoint == null) return;

    try {
      final claimResponse = await _connect.post(
        _endpoint(endpoint, 'desktop/commands/${command.commandId}/claim'),
        {'desktopId': settings.value.desktopId},
        headers: await _desktopHeaders(),
      );
      if ((claimResponse.statusCode ?? 0) == 409) return;
      _ensureResponseOk(
        claimResponse.statusCode ?? 0,
        claimResponse.body,
        'claim control command',
      );
    } catch (error) {
      agentStatus.value = 'Nhận lệnh điều khiển lỗi: $error';
      return;
    }

    final startedAt = DateTime.now();
    String? errorMessage;
    final log = <String>[];
    Map<String, Object?>? result;
    try {
      await _publishControlState(
        command.commandId,
        status: 'running',
        startedAt: startedAt,
      );
      if (command.type == 'iosQuery') {
        _requireIosBuildHost();
        final outcome = await iosBuildHost.query(command.payload);
        log.addAll(outcome.logLines);
        result = outcome.result;
      } else if (command.type == 'arf') {
        final created = DateTime.tryParse(command.createdAt);
        if ((!Platform.isMacOS && arfOverride == null) ||
            !arf.enabled ||
            command.targetDesktopId != settings.value.desktopId ||
            created == null ||
            DateTime.now().difference(created).abs() >
                const Duration(minutes: 3)) {
          throw const RemoteControlException(
            'Mac chưa bật AMC Remote hoặc lệnh đã hết hạn.',
          );
        }
        try {
          result = await arf.handle(command.createdByDeviceId, command.payload);
        } on StateError catch (e) {
          throw RemoteControlException(e.message);
        } catch (_) {
          throw const RemoteControlException(
            'Kiểm tra ARF và cấu hình dự án trên Mac.',
          );
        }
      } else if (command.type == 'releaseControl') {
        result = await _executeReleaseControl(command.payload);
      } else {
        log.addAll(await _executeControlCommand(command));
      }
    } catch (error) {
      errorMessage = error.toString();
      log.add(errorMessage);
    }

    // Whoever is at the machine should be able to see what the phone did,
    // successful or not. Questions answer with logs and state, which are the
    // asker's to read, not something that happened here.
    if (command.type != 'iosQuery' &&
        command.type != 'releaseControl' &&
        command.type != 'arf') {
      for (final line in log) {
        _runner.appendSystemLog(line);
      }
    }

    final finishedAt = DateTime.now();
    await _publishControlState(
      command.commandId,
      status: errorMessage == null ? 'completed' : 'failed',
      startedAt: startedAt,
      finishedAt: finishedAt,
      durationMs: finishedAt.difference(startedAt).inMilliseconds,
      exitCode: errorMessage == null ? 0 : 1,
      error: errorMessage,
      logLines: log,
      result: result,
    );
  }

  Future<List<String>> _executeControlCommand(RemoteCommand command) {
    switch (command.type) {
      case 'power':
        return _executePower(command.payload);
      case 'unlock':
        return _executeUnlock(command.payload);
      case 'appGuard':
        final handler = appGuardHandler;
        if (handler == null) {
          throw const RemoteControlException(
            'Máy tính này chưa bật Khoá ứng dụng.',
          );
        }
        return handler.handleCommand(command);
      default:
        throw RemoteControlException(
          'Lệnh điều khiển không hỗ trợ: ${command.type}.',
        );
    }
  }

  Future<List<String>> _executeUnlock(Map<String, Object?> payload) async {
    if (!settings.value.allowRemoteUnlock) {
      throw const RemoteControlException(
        'Máy tính chưa bật quyền mở khóa từ xa.',
      );
    }
    if (!await _power.isSessionLocked()) {
      throw const RemoteControlException(
        'Máy tính hiện không ở màn hình khóa.',
      );
    }
    final envelope = payload['envelope']?.toString().trim() ?? '';
    if (envelope.isEmpty) {
      throw const RemoteControlException('Thiếu payload mở khóa đã mã hóa.');
    }
    try {
      await _remoteUnlock.acceptEncryptedEnvelope(envelope);
    } on RemoteUnlockException catch (error) {
      throw RemoteControlException(error.message);
    }
    return const ['Đã chuyển yêu cầu mã hóa tới Windows LogonUI.'];
  }

  Future<List<String>> _executePower(Map<String, Object?> payload) {
    final action = machinePowerActionFromName(
      payload['action']?.toString() ?? '',
    );
    if (action == null) {
      throw RemoteControlException(
        'Hành động nguồn không hợp lệ: ${payload['action']}.',
      );
    }

    return applyPowerCommand(
      action: action,
      delaySeconds: _int(payload['delaySeconds']) ?? 0,
      force: payload['force'] == true,
    );
  }

  /// Runs a power action after checking it is allowed right now.
  ///
  /// Returns the lines to log. Throws [RemoteControlException] when the
  /// machine refuses, so the phone gets a reason rather than silence.
  Future<List<String>> applyPowerCommand({
    required MachinePowerAction action,
    int delaySeconds = 0,
    bool force = false,
  }) async {
    final rejection = powerCommandRejection(
      action: action,
      allowPowerControl: settings.value.allowPowerControl,
      powerSupported: _power.isSupported,
      runnerBusy: _runner.isBusy,
      force: force,
      runnerStatus: _runner.status.value,
    );
    if (rejection != null) throw RemoteControlException(rejection);

    if (action == MachinePowerAction.cancel) {
      await _power.perform(action);
      pendingPowerCommand.value = null;
      return ['Đã huỷ lệnh nguồn đang chờ.'];
    }

    final delay = delaySeconds < 0 ? 0 : delaySeconds;
    await _power.perform(action, delaySeconds: delay, force: force);

    if (isDelayablePowerAction(action) && delay > 0) {
      pendingPowerCommand.value = PendingPowerCommand(
        action: action,
        firesAt: DateTime.now().add(Duration(seconds: delay)),
      );
    }

    return [
      'Lệnh nguồn từ điện thoại: ${action.name}'
          '${delay > 0 ? ' sau ${delay}s' : ''}'
          '${force ? ' (buộc)' : ''}.',
    ];
  }

  /// Cancels a shutdown or restart that is still counting down.
  Future<void> cancelPendingPowerCommand() async {
    await _power.perform(MachinePowerAction.cancel);
    pendingPowerCommand.value = null;
    _runner.appendSystemLog('Đã huỷ lệnh nguồn tại máy.');
  }

  Future<void> _publishControlState(
    String commandId, {
    required String status,
    DateTime? startedAt,
    DateTime? finishedAt,
    int? durationMs,
    int? exitCode,
    String? error,
    List<String> logLines = const [],
    Map<String, Object?>? result,
  }) async {
    final endpoint = _desktopEndpoint;
    if (endpoint == null) return;

    try {
      final response = await _connect
          .post(_endpoint(endpoint, 'desktop/commands/$commandId/events'), {
            'status': status,
            'startedAt': startedAt?.toUtc().toIso8601String(),
            'finishedAt': finishedAt?.toUtc().toIso8601String(),
            'durationMs': durationMs,
            'exitCode': exitCode,
            'error': error,
            'logLines': RemoteCommandPublisher.logTail(logLines),
            'result': ?result,
          }, headers: await _desktopHeaders());
      _ensureResponseOk(
        response.statusCode ?? 0,
        response.body,
        'publish control state',
      );
    } catch (publishError) {
      // The machine may already be shutting down; losing the receipt must not
      // take the loop down with it.
      agentStatus.value = 'Báo trạng thái điều khiển lỗi: $publishError';
    }
  }

  Future<void> _desktopPollLoop() async {
    if (_isPollingDesktop || !settings.value.enabled) return;
    _isPollingDesktop = true;
    try {
      while (settings.value.enabled && !Platform.isAndroid && !Platform.isIOS) {
        if (_runner.isBusy || _isExecutingRemoteCommand) {
          await Future<void>.delayed(const Duration(seconds: 2));
          continue;
        }

        final commands = await _fetchQueuedDesktopCommands();
        for (final command in commands) {
          if (!_runner.isBusy && !_isExecutingRemoteCommand) {
            await _claimAndExecute(command);
          }
        }
      }
    } finally {
      _isPollingDesktop = false;
    }
  }

  Future<List<RemoteCommand>> _fetchQueuedDesktopCommands() {
    return _longPollCommands(path: 'desktop/commands', label: 'lệnh từ xa');
  }

  Future<void> _claimAndExecute(RemoteCommand queuedCommand) async {
    final endpoint = _desktopEndpoint;
    if (endpoint == null) return;

    final claimResponse = await _connect.post(
      _endpoint(endpoint, 'desktop/commands/${queuedCommand.commandId}/claim'),
      {'desktopId': settings.value.desktopId},
      headers: await _desktopHeaders(),
    );
    if ((claimResponse.statusCode ?? 0) == 409) return;
    _ensureResponseOk(
      claimResponse.statusCode ?? 0,
      claimResponse.body,
      'claim command',
    );

    _activeDesktopCommandId = queuedCommand.commandId;
    _activeDesktopCommandType = queuedCommand.type;
    _lastInputSequence = 0;
    _stopRequested = false;
    _isExecutingRemoteCommand = true;
    final startedAt = DateTime.now();
    if (queuedCommand.type == 'ios') {
      // An iOS step can sit queued behind a long build; a stop sent while it
      // waited must keep it from starting at all.
      await _pollCommandInputs(queuedCommand.commandId);
      _activeCommandResult = () => iosBuildHost.liveResult;
    } else if (queuedCommand.type == 'release') {
      _activeReleasePlatform = queuedCommand.payload['platform']?.toString();
      await _pollCommandInputs(queuedCommand.commandId);
      final handler = releaseHandler;
      _activeCommandResult = handler == null ? null : () => handler.live;
      _activeCommandLog = handler == null ? null : () => handler.liveLog;
    }
    _startInputPolling(queuedCommand.commandId);
    _startRunPublishing(queuedCommand.commandId, startedAt);

    int exitCode = -1;
    String? errorMessage;
    Map<String, Object?>? finalResult;
    try {
      await _publishCommandState(
        queuedCommand.commandId,
        status: 'running',
        startedAt: startedAt,
      );
      if (_stopRequested) {
        errorMessage = 'Đã hủy trước khi bắt đầu.';
      } else if (queuedCommand.type == 'ios') {
        finalResult = await _executeIos(queuedCommand);
        exitCode = 0;
      } else if (queuedCommand.type == 'release') {
        finalResult = await _requireReleaseHandler().run(queuedCommand.payload);
        exitCode = 0;
      } else {
        exitCode = await _executeRemoteCommand(queuedCommand);
      }
    } catch (error) {
      errorMessage = error.toString();
      _runner.appendSystemLog('Lệnh từ xa lỗi: $errorMessage');
    } finally {
      _inputTimer?.cancel();
      _publishTimer?.cancel();
      final finishedAt = DateTime.now();
      try {
        await _publishCommandState(
          queuedCommand.commandId,
          status: _stopRequested
              ? 'canceled'
              : exitCode == 0 && errorMessage == null
              ? 'completed'
              : 'failed',
          startedAt: startedAt,
          finishedAt: finishedAt,
          durationMs: finishedAt.difference(startedAt).inMilliseconds,
          exitCode: exitCode,
          error: errorMessage,
          result: finalResult,
        );
      } catch (error) {
        _runner.appendSystemLog('Gửi kết quả lệnh từ xa lỗi: $error');
        agentStatus.value = 'Gửi kết quả lệnh từ xa lỗi: $error';
      } finally {
        _activeDesktopCommandId = null;
        _activeDesktopCommandType = null;
        _activeCommandResult = null;
        _activeCommandLog = null;
        _activeReleasePlatform = null;
        _isExecutingRemoteCommand = false;
      }
      await _sendHeartbeat();
    }
  }

  RemoteReleaseHandler _requireReleaseHandler() {
    final handler = releaseHandler;
    if (handler == null) {
      throw const RemoteControlException(
        'Màn hình chính của AMC chưa mở xong trên máy tính; thử lại sau ít '
        'giây.',
      );
    }
    return handler;
  }

  Future<Map<String, Object?>> _executeReleaseControl(
    Map<String, Object?> payload,
  ) async {
    final handler = _requireReleaseHandler();
    switch (payload['action']) {
      case 'overview':
        return handler.overview();
      case 'project':
        return handler.iosProject(payload['projectId']?.toString() ?? '');
      case 'cancel':
        await handler.cancel(payload['platform']?.toString() ?? '');
        return const {'canceled': true};
      default:
        throw RemoteControlException(
          'Lệnh release không hỗ trợ: ${payload['action']}.',
        );
    }
  }

  Future<Map<String, Object?>> _executeIos(RemoteCommand command) async {
    _requireIosBuildHost();
    _runner.clearLog();
    final outcome = await iosBuildHost.execute(
      desktopId: settings.value.desktopId,
      payload: command.payload,
    );
    return outcome.result;
  }

  /// The switch is only offered on macOS, and the host refuses to build
  /// anywhere else, so the switch is the gate here.
  void _requireIosBuildHost() {
    if (isMacStoreBuild || !settings.value.allowIosBuild) {
      throw const RemoteControlException(
        'Máy này chưa bật nhận build iOS từ máy khác.',
      );
    }
  }

  Future<int> _executeRemoteCommand(RemoteCommand command) async {
    switch (command.type) {
      case 'shell':
        return _executeShell(command.payload);
      case 'script':
        return _executeScript(command.payload);
      case 'fastlane':
        return _executeFastlane(command.payload);
      default:
        throw RemoteControlException(
          'Lệnh từ xa không hỗ trợ: ${command.type}.',
        );
    }
  }

  Future<int> _executeShell(Map<String, Object?> payload) {
    final command = payload['command']?.toString().trim() ?? '';
    if (command.isEmpty) {
      throw const RemoteControlException('Lệnh shell từ xa trống.');
    }

    final workingDirectory = _allowedWorkingDirectory(
      payload['workingDirectory']?.toString() ?? '',
    );
    return _runner.runCommand(
      workingDirectory: workingDirectory,
      statusLabel: 'Shell từ xa',
      activePath: 'remote:shell:${DateTime.now().microsecondsSinceEpoch}',
      executable: Platform.isWindows ? 'powershell.exe' : 'sh',
      arguments: Platform.isWindows
          ? ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', command]
          : ['-lc', command],
      clearLog: true,
      projectName: p.basename(workingDirectory),
    );
  }

  Future<int> _executeScript(Map<String, Object?> payload) async {
    final project = await _projectFromPayload(payload);
    final scriptPath = payload['scriptPath']?.toString() ?? '';
    final script = _firstOrNull(
      project.scripts,
      (entry) =>
          _samePath(entry.path, scriptPath) || entry.fileName == scriptPath,
    );
    if (script == null) {
      throw RemoteControlException('Không có script: $scriptPath.');
    }

    return _runner.run(
      project: project,
      script: script,
      args: _stringList(payload['args']),
      clearLog: true,
      environment: const {
        'FASTLANE_SKIP_SCREEN': '1',
        'TTY_SCREEN_WIDTH': '120',
        'TTY_SCREEN_HEIGHT': '40',
      },
    );
  }

  Future<int> _executeFastlane(Map<String, Object?> payload) async {
    final project = await _projectFromPayload(payload);
    final laneKey = payload['laneKey']?.toString() ?? '';
    final lane = _firstOrNull(
      project.fastlaneLanes,
      (entry) => entry.key == laneKey || entry.name == laneKey,
    );
    if (lane == null) {
      throw RemoteControlException('Không có lane Fastlane: $laneKey.');
    }

    return _runner.runFastlaneLane(
      project: project,
      lane: lane,
      args: _stringList(payload['args']),
      clearLog: true,
      environment: const {
        'FASTLANE_SKIP_SCREEN': '1',
        'TTY_SCREEN_WIDTH': '120',
        'TTY_SCREEN_HEIGHT': '40',
      },
    );
  }

  Future<ReleaseProject> _projectFromPayload(Map<String, Object?> payload) {
    final projectPath = payload['projectPath']?.toString() ?? '';
    final allowedPath = _allowedWorkingDirectory(projectPath);
    return _catalog.inspect(allowedPath);
  }

  void _startInputPolling(String commandId) {
    _inputTimer?.cancel();
    _inputTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_pollCommandInputs(commandId)),
    );
  }

  Future<void> _pollCommandInputs(String commandId) async {
    final endpoint = _desktopEndpoint;
    if (endpoint == null) return;

    try {
      final response = await _connect.get(
        _endpoint(
          endpoint,
          'desktop/commands/$commandId/inputs?afterSequence=$_lastInputSequence',
        ),
        headers: await _desktopHeaders(),
      );
      _ensureResponseOk(
        response.statusCode ?? 0,
        response.body,
        'load command inputs',
      );
      final entries = _bodyMap(response.body)['inputs'];
      if (entries is! List) return;
      for (final entry in entries.whereType<Map>()) {
        final sequence = _int(entry['sequence']) ?? _lastInputSequence;
        _lastInputSequence = sequence > _lastInputSequence
            ? sequence
            : _lastInputSequence;
        final kind = entry['kind']?.toString() ?? '';
        if (kind == 'stdin') {
          _runner.sendInput(entry['value']?.toString() ?? '');
        } else if (kind == 'stop') {
          _stopRequested = true;
          if (_activeDesktopCommandType == 'ios') {
            await iosBuildHost.cancel();
          } else if (_activeDesktopCommandType == 'release') {
            await releaseHandler?.cancel(_activeReleasePlatform ?? '');
          } else {
            await _runner.stop();
          }
        }
      }
    } catch (error) {
      agentStatus.value = 'Lấy input từ xa lỗi: $error';
    }
  }

  void _startRunPublishing(String commandId, DateTime startedAt) {
    _publishTimer?.cancel();
    _publishTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (_publishingProgress) return;
      _publishingProgress = true;
      try {
        await _publishCommandState(
          commandId,
          status: 'running',
          startedAt: startedAt,
        );
      } catch (error) {
        agentStatus.value = 'Gửi tiến độ lệnh từ xa lỗi: $error';
      } finally {
        _publishingProgress = false;
      }
    });
  }

  Future<void> _publishCommandState(
    String commandId, {
    required String status,
    DateTime? startedAt,
    DateTime? finishedAt,
    int? durationMs,
    int? exitCode,
    String? error,
    Map<String, Object?>? result,
  }) async {
    final reported = result ?? _activeCommandResult?.call();
    await _commandPublisher.publish(commandId, {
      'status': status,
      'startedAt': startedAt?.toUtc().toIso8601String(),
      'finishedAt': finishedAt?.toUtc().toIso8601String(),
      'durationMs': durationMs,
      'exitCode': exitCode,
      'error': error,
      'yesNoPrompt': _runner.yesNoPrompt.value,
      'logLines': (_activeCommandLog?.call() ?? _runner.logLines)
          .takeLast(500)
          .toList(),
      'result': ?reported,
    });
  }

  Future<void> _sendCommandState(
    String commandId,
    Map<String, Object?> body,
  ) async {
    final endpoint = _desktopEndpoint;
    if (endpoint == null) return;
    final response = await _connect.post(
      _endpoint(endpoint, 'desktop/commands/$commandId/events'),
      body,
      headers: await _desktopHeaders(),
    );
    _ensureResponseOk(
      response.statusCode ?? 0,
      response.body,
      'publish command state',
    );
  }

  Future<void> _sendHeartbeat() async {
    final endpoint = _desktopEndpoint;
    if (endpoint == null || !settings.value.enabled) return;

    try {
      final response = await _connect
          .post(_endpoint(endpoint, 'desktop/heartbeat'), {
            'desktopId': settings.value.desktopId,
            'displayName': Platform.localHostname,
            'remoteControlEnabled': settings.value.enabled,
            'state': await _desktopStatePayload(),
          }, headers: await _desktopHeaders());
      _ensureResponseOk(
        response.statusCode ?? 0,
        response.body,
        'send heartbeat',
      );
      agentStatus.value = _activeDesktopCommandId == null
          ? 'Điều khiển từ xa đang online.'
          : 'Lệnh từ xa đang chạy.';
    } catch (error) {
      agentStatus.value = 'Tín hiệu điều khiển từ xa lỗi: $error';
    }
  }

  Future<Map<String, Object?>> _desktopStatePayload() async {
    // Sleep states are a machine property, not a per-heartbeat one; reading
    // powercfg every ten seconds would spawn a process for no new answer.
    _sleepSupport ??= await _power.readSleepSupport();
    // Same reasoning, plus one more: the phone needs these precisely when the
    // machine is asleep and cannot be asked, so they must already be up here.
    //
    // Re-read periodically rather than once per process. Plugging in an
    // Ethernet cable changes which adapter the packet has to be aimed at, and
    // a cache that never expired kept sending the phone a stale Wi-Fi MAC
    // until the app was restarted — with no sign that anything was wrong.
    if (_wake == null || _isWakeCacheStale) {
      _wake = await _wakeDiagnostics.read(
        autoStartEnabled: _autoStart.isEnabled(),
        sleepSupport: _sleepSupport!,
      );
      _wakeReadAt = DateTime.now();
      // Only now is the MAC known, and the listener needs it to tell this
      // machine's wake packets from a neighbour's.
      unawaited(_wakeProbe.start(_wake!.macAddress));
    }

    // Carried separately from the cached reading: this changes every time the
    // phone taps wake, which is the whole point of recording it.
    final wake = _wake!.withProbe(
      probeListening: _wakeProbe.isListening,
      lastPacketAt: _wakeProbe.lastPacketAt,
      lastPacketFrom: _wakeProbe.lastPacketFrom,
    );

    final sessionLocked = await _power.isSessionLocked();
    final remoteUnlock = await _remoteUnlock.diagnostics(
      sessionLocked: sessionLocked,
      enabled: settings.value.allowRemoteUnlock,
    );

    return {
      // Lets the phone show which build the desktop is on, so a stale copy is
      // visible rather than something to be inferred from missing behaviour.
      'buildStamp': const AppBuildStamp().read()?.toUtc().toIso8601String(),
      'wake': wake.toJson(),
      'sessionLocked': sessionLocked,
      'powerControlEnabled': settings.value.allowPowerControl,
      'windowControlEnabled': settings.value.allowWindowControl,
      'remoteUnlock': remoteUnlock.toJson(),
      'appGuard': ?await _appGuardState(),
      'iosBuildHost': await _iosBuildHostState(),
      'sleepSupport': _sleepSupport!.toJson(),
      'isRunning': _runner.isBusy,
      'status': _runner.status.value,
      'activeScriptPath': _runner.activeScriptPath.value,
      // Lets whoever sent a command tell "still working on it" from "the app
      // restarted and that command will never report back".
      'activeCommandId': _activeDesktopCommandId ?? '',
      'exitCode': _runner.exitCode.value,
      'yesNoPrompt': _runner.yesNoPrompt.value,
      'logLines': RemoteCommandPublisher.logTail(
        _runner.logLines.takeLast(80).toList(),
      ),
      'projects': await _projectSummaries(),
    };
  }

  Future<Map<String, Object?>?> _appGuardState() async {
    final handler = appGuardHandler;
    if (handler == null) return null;
    try {
      return await handler.heartbeatState(settings.value.desktopId);
    } catch (error) {
      // A guard that cannot be read must not cost the heartbeat.
      return {'v': 1, 'error': error.toString()};
    }
  }

  Future<Map<String, Object?>> _iosBuildHostState() async {
    try {
      return await iosBuildHost.heartbeat(
        enabled: !isMacStoreBuild && settings.value.allowIosBuild,
      );
    } catch (error) {
      // A key store that cannot be read must not cost the heartbeat.
      return {'enabled': false, 'error': error.toString()};
    }
  }

  Future<List<Map<String, Object?>>> _projectSummaries() async {
    final paths = <String>[
      if (_store.lastProjectPath != null) _store.lastProjectPath!,
      ..._store.recentProjectPaths,
    ];
    final seen = <String>{};
    final summaries = <Map<String, Object?>>[];

    for (final rawPath in paths) {
      final path = p.normalize(rawPath);
      if (!seen.add(path.toLowerCase())) continue;
      if (!Directory(path).existsSync()) continue;
      try {
        final project = await _catalog.inspect(path);
        summaries.add({
          'path': project.path,
          'name': project.name,
          'scripts': project.scripts.map(_scriptJson).toList(),
          'fastlaneLanes': project.fastlaneLanes.map(_laneJson).toList(),
        });
      } catch (_) {
        // Skip projects that cannot be inspected during heartbeat.
      }
      if (summaries.length >= 8) break;
    }

    return summaries;
  }

  Map<String, Object?> _scriptJson(ReleaseScript script) {
    return {
      'path': script.path,
      'fileName': script.fileName,
      'label': script.label,
      'description': script.description,
    };
  }

  Map<String, Object?> _laneJson(ReleaseFastlaneLane lane) {
    return {
      'key': lane.key,
      'name': lane.name,
      'label': lane.label,
      'command': lane.command,
    };
  }

  String _allowedWorkingDirectory(String requested) {
    final roots = _allowedRoots();
    if (roots.isEmpty) {
      throw const RemoteControlException(
        'Chưa cấu hình thư mục dự án nào cho phép chạy shell từ xa.',
      );
    }

    final candidate = requested.trim().isEmpty
        ? roots.first
        : p.normalize(requested);
    if (roots.any((root) => _sameOrWithin(root, candidate))) {
      return candidate;
    }

    throw RemoteControlException(
      'Đường dẫn nằm ngoài các thư mục dự án được phép: $candidate.',
    );
  }

  List<String> _allowedRoots() {
    final roots = <String>[
      ...settings.value.allowedRoots,
      if (_store.lastProjectPath != null) _store.lastProjectPath!,
      ..._store.recentProjectPaths,
    ];
    final seen = <String>{};
    return roots
        .map((root) => p.normalize(root))
        .where((root) => Directory(root).existsSync())
        .where((root) => seen.add(root.toLowerCase()))
        .toList();
  }

  bool _sameOrWithin(String root, String child) {
    final normalizedRoot = p.normalize(root);
    final normalizedChild = p.normalize(child);
    if (Platform.isWindows) {
      final rootLower = normalizedRoot.toLowerCase();
      final childLower = normalizedChild.toLowerCase();
      return childLower == rootLower || p.isWithin(rootLower, childLower);
    }
    return normalizedChild == normalizedRoot ||
        p.isWithin(normalizedRoot, normalizedChild);
  }

  bool _samePath(String left, String right) {
    if (Platform.isWindows) {
      return p.normalize(left).toLowerCase() ==
          p.normalize(right).toLowerCase();
    }
    return p.normalize(left) == p.normalize(right);
  }

  String? get _desktopEndpoint {
    final endpoint = _store.notificationSettings.endpointBaseUrl.trim();
    return endpoint.isEmpty ? null : endpoint;
  }

  Future<Map<String, String>> _desktopHeaders() async {
    final token = (await _credentialStore.readApiToken())?.trim();
    return {
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  MobileControlSettings _requireMobileSettings() {
    final settings = mobileSettings.value;
    if (!settings.isLinked) {
      throw const RemoteControlException('Điện thoại này chưa được liên kết.');
    }
    return settings;
  }

  Map<String, String> _mobileHeaders(MobileControlSettings settings) {
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ${settings.deviceControlToken}',
    };
  }

  String _endpoint(String base, String path) {
    final normalizedBase = base.trim().replaceFirst(RegExp(r'/+$'), '');
    final normalizedPath = path.replaceFirst(RegExp(r'^/+'), '');
    return '$normalizedBase/$normalizedPath';
  }

  Map<String, Object?> _bodyMap(Object? body) {
    if (body is Map<String, Object?>) return body;
    if (body is Map) return Map<String, Object?>.from(body);
    throw const RemoteControlException('Relay phải trả về một object JSON.');
  }

  void _ensureResponseOk(int statusCode, Object? body, String action) {
    if (statusCode >= 200 && statusCode < 300) return;
    final message = body is Map && body['error'] != null
        ? body['error'].toString()
        : 'HTTP $statusCode';
    throw RemoteControlException('$action lỗi: $message');
  }

  List<String> _stringList(Object? value) {
    if (value is! List) return const [];
    return value.map((entry) => entry.toString()).toList();
  }

  int? _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  T? _firstOrNull<T>(Iterable<T> entries, bool Function(T entry) test) {
    for (final entry in entries) {
      if (test(entry)) return entry;
    }
    return null;
  }
}

/// An id for a Mac that builds for other desktops, from its host name.
String buildHostDesktopId([String? hostName]) {
  final name = (hostName ?? Platform.localHostname)
      .toLowerCase()
      .replaceAll(RegExp(r'\.local$'), '')
      .replaceAll(RegExp(r'[^a-z0-9-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return 'mac-${name.isEmpty ? 'build-host' : name}';
}

/// Why a power command must not run now, or null when it may.
///
/// Pulled out of the service so the rule that protects a running release can
/// be read and tested on its own, without a relay or a machine to shut down.
String? powerCommandRejection({
  required MachinePowerAction action,
  required bool allowPowerControl,
  required bool powerSupported,
  required bool runnerBusy,
  required bool force,
  required String runnerStatus,
}) {
  if (!allowPowerControl) {
    return 'Máy tính chưa bật quyền điều khiển nguồn.';
  }
  if (!powerSupported) {
    return 'Máy này không hỗ trợ điều khiển nguồn.';
  }
  if (interruptsRunningWork(action) && runnerBusy && !force) {
    return 'Đang chạy: $runnerStatus. Lệnh ${action.name} bị bỏ qua để không '
        'làm hỏng việc đang dở.';
  }
  return null;
}

/// Everything but locking the screen and aborting a countdown cuts a build off.
bool interruptsRunningWork(MachinePowerAction action) {
  return action != MachinePowerAction.lock &&
      action != MachinePowerAction.cancel;
}

/// Only `shutdown.exe /s` and `/g` take a timer, so only those can be aborted.
bool isDelayablePowerAction(MachinePowerAction action) {
  return action == MachinePowerAction.shutdown ||
      action == MachinePowerAction.restart;
}

/// A power command that has been handed to Windows but has not fired yet.
class PendingPowerCommand {
  const PendingPowerCommand({required this.action, required this.firesAt});

  final MachinePowerAction action;
  final DateTime firesAt;

  Duration remaining({DateTime? now}) {
    final left = firesAt.difference(now ?? DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }
}

class RemoteControlException implements Exception {
  const RemoteControlException(this.message);

  final String message;

  @override
  String toString() => message;
}

extension _IterableTail<T> on Iterable<T> {
  Iterable<T> takeLast(int count) {
    final list = toList();
    if (list.length <= count) return list;
    return list.sublist(list.length - count);
  }
}
