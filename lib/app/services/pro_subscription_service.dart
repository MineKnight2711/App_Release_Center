import 'dart:async';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'dart:convert';

import 'package:app_management_center/app/data/amc_api_client.dart';
import 'package:app_management_center/app/models/pro_entitlement.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/theme/battery_progress_style.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Server API contract for AMC Pro billing, license redemption & owner admin.
abstract class ProBillingDataSource {
  Future<ProBillingStatusPayload> fetchStatus();
  Future<ProEntitlement> redeemKey(String code);
  Future<List<ProLicenseKeyRecord>> listAdminKeys();
  Future<ProLicenseKeyRecord> createAdminKey({
    required String planId,
    String note = '',
  });
  Future<void> revokeAdminKey(String id);
  Future<ProEntitlement> adminGrantPro({
    required String email,
    required String planId,
    String note = '',
  });
  Future<VietQrPaymentConfig> savePaymentConfig(VietQrPaymentConfig config);
}

class ProBillingStatusPayload {
  const ProBillingStatusPayload({
    required this.entitlement,
    required this.paymentConfig,
    required this.isAdmin,
    this.transferCode = '',
  });

  final ProEntitlement entitlement;
  final VietQrPaymentConfig paymentConfig;
  final bool isAdmin;
  final String transferCode;
}

class AmcProBillingDataSource implements ProBillingDataSource {
  AmcProBillingDataSource(this._api);

  final AmcApiClient _api;

  @override
  Future<ProBillingStatusPayload> fetchStatus() async {
    final body = await _api.get('/billing/status');
    final rawEntitlement = body['entitlement'];
    final rawPayment = body['paymentConfig'];
    return ProBillingStatusPayload(
      entitlement: rawEntitlement is Map
          ? ProEntitlement.fromJson(Map<String, Object?>.from(rawEntitlement))
          : ProEntitlement.free,
      paymentConfig: rawPayment is Map
          ? VietQrPaymentConfig.fromJson(Map<String, Object?>.from(rawPayment))
          : const VietQrPaymentConfig(),
      isAdmin: body['isAdmin'] == true,
      transferCode: body['transferCode']?.toString() ?? '',
    );
  }

  @override
  Future<ProEntitlement> redeemKey(String code) async {
    final body = await _api.post(
      '/billing/redeem',
      body: {'code': code.trim().toUpperCase()},
    );
    final raw = body['entitlement'];
    if (raw is Map) {
      return ProEntitlement.fromJson(Map<String, Object?>.from(raw));
    }
    throw const AmcApiException(
      statusCode: 500,
      code: 'invalid-response',
      message: 'Server không trả về trạng thái Pro sau khi kích hoạt.',
    );
  }

  @override
  Future<List<ProLicenseKeyRecord>> listAdminKeys() async {
    final body = await _api.get('/billing/admin/keys');
    final rawList = body['keys'] is List ? body['keys'] as List : const [];
    return [
      for (final item in rawList.whereType<Map>())
        ProLicenseKeyRecord.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<ProLicenseKeyRecord> createAdminKey({
    required String planId,
    String note = '',
  }) async {
    final body = await _api.post(
      '/billing/admin/keys',
      body: {'planId': planId, 'note': note.trim()},
    );
    final raw = body['key'];
    if (raw is Map) {
      return ProLicenseKeyRecord.fromJson(Map<String, Object?>.from(raw));
    }
    throw const AmcApiException(
      statusCode: 500,
      code: 'invalid-response',
      message: 'Server không trả về mã kích hoạt mới.',
    );
  }

  @override
  Future<void> revokeAdminKey(String id) async {
    await _api.delete('/billing/admin/keys/${Uri.encodeComponent(id)}');
  }

  @override
  Future<ProEntitlement> adminGrantPro({
    required String email,
    required String planId,
    String note = '',
  }) async {
    final body = await _api.post(
      '/billing/admin/grant',
      body: {
        'email': email.trim().toLowerCase(),
        'planId': planId,
        'note': note.trim(),
      },
    );
    final raw = body['entitlement'];
    if (raw is Map) {
      return ProEntitlement.fromJson(Map<String, Object?>.from(raw));
    }
    return ProEntitlement.free;
  }

  @override
  Future<VietQrPaymentConfig> savePaymentConfig(
    VietQrPaymentConfig config,
  ) async {
    final body = await _api.put(
      '/billing/admin/payment-config',
      body: config.toJson(),
    );
    final raw = body['paymentConfig'];
    if (raw is Map) {
      return VietQrPaymentConfig.fromJson(Map<String, Object?>.from(raw));
    }
    return config;
  }
}

/// Manages AMC Pro entitlement, pre-unlocked founder accounts, VietQR payment
/// config, license key redemption, owner admin tools, and 30-second live theme
/// previews for Free users.
class ProSubscriptionService extends GetxService {
  ProSubscriptionService({
    required this.auth,
    required this.theme,
    this.dataSource,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Permanent pre-unlocked Founder / Team Pro accounts (case-insensitive).
  static const Set<String> defaultProEmails = {
    'dattommy@vipmail.com',
    'hieupm@gmail.com',
    'nguyenbanha1997@gmail.com',
  };

  /// Owner accounts allowed to create license keys, grant/revoke Pro by email,
  /// and update VietQR bank receiving details from inside Settings.
  static const Set<String> billingAdminEmails = {'dattommy@vipmail.com'};

  static const _cacheKeyPrefix = 'amc_pro_entitlement_v1_';
  static const _paymentCacheKey = 'amc_pro_payment_config_v1';
  static const previewDurationSeconds = 30;

  final AuthService auth;
  final ThemeService theme;
  final ProBillingDataSource? dataSource;
  final DateTime Function() _now;

  final entitlement = ProEntitlement.free.obs;
  final paymentConfig = const VietQrPaymentConfig().obs;
  final serverIsAdmin = false.obs;
  final serverTransferCode = ''.obs;
  final isLoading = false.obs;
  final isRedeeming = false.obs;
  final statusMessage = ''.obs;
  final errorMessage = ''.obs;

  // Admin panel state
  final adminKeys = <ProLicenseKeyRecord>[].obs;
  final isAdminBusy = false.obs;

  // Live 30-second Pro theme preview state for Free users
  final previewTheme = Rxn<AppThemeChoice>();
  final previewSecondsLeft = 0.obs;
  final _previewBatteryStyle = Rxn<BatteryProgressStyle>();
  final _previewShowsBatterySample = false.obs;
  AppThemeChoice? _previewFallbackTheme;
  Timer? _previewTimer;

  SharedPreferences? _prefs;
  Worker? _profileWorker;

  String get currentEmail =>
      auth.profile.value?.email.trim().toLowerCase() ?? '';
  String get currentUid => auth.profile.value?.uid.trim() ?? '';

  bool get isDefaultFounderPro => defaultProEmails.contains(currentEmail);

  bool get isPro => isDefaultFounderPro || entitlement.value.isActive(_now());

  bool get isProAdmin =>
      billingAdminEmails.contains(currentEmail) || serverIsAdmin.value;

  bool get isPreviewing => previewTheme.value != null;

  bool get hasProVisualAccess => isPro || isPreviewing;

  BatteryProgressStyle? get previewBatteryStyle => _previewBatteryStyle.value;
  bool get previewShowsBatterySample => _previewShowsBatterySample.value;

  void setPreviewBatteryStyle(BatteryProgressStyle style) {
    if (isPreviewing && !isPro) _previewBatteryStyle.value = style;
  }

  bool canUseTheme(AppThemeChoice choice) {
    if (!choice.isPro) return true;
    if (isPro) return true;
    return previewTheme.value == choice;
  }

  /// Deterministic transfer memo code tied to the user's account so the owner
  /// can immediately identify who transferred via VietQR.
  String get transferMemo {
    final fromServer = serverTransferCode.value.trim();
    if (fromServer.isNotEmpty) return fromServer;
    final email = currentEmail;
    if (email.isEmpty) return 'AMCPRO';
    final local = email
        .split('@')
        .first
        .replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')
        .toUpperCase();
    final shortName = local.length > 12 ? local.substring(0, 12) : local;
    final uidPart = currentUid.replaceAll('-', '').toUpperCase();
    final suffix = uidPart.length >= 4 ? uidPart.substring(0, 4) : 'USER';
    return 'AMCPRO $shortName $suffix'.trim();
  }

  Future<ProSubscriptionService> init() async {
    _prefs = await SharedPreferences.getInstance();
    _loadCachedPaymentConfig();
    _applyForCurrentUser();
    _profileWorker = ever(auth.profile, (_) {
      stopPreview(restoreTheme: false);
      _applyForCurrentUser();
      if (auth.profile.value != null && dataSource != null) {
        unawaited(refreshFromServer(silent: true));
      }
    });
    if (auth.profile.value != null && dataSource != null) {
      unawaited(refreshFromServer(silent: true));
    }
    return this;
  }

  @override
  void onClose() {
    _previewTimer?.cancel();
    _profileWorker?.dispose();
    super.onClose();
  }

  void _applyForCurrentUser() {
    errorMessage.value = '';
    statusMessage.value = '';
    serverIsAdmin.value = false;
    serverTransferCode.value = '';

    final profile = auth.profile.value;
    if (profile == null) {
      entitlement.value = ProEntitlement.free;
      _enforceThemeAccess();
      return;
    }

    if (isDefaultFounderPro) {
      entitlement.value = const ProEntitlement(
        tier: ProTier.founderLifetime,
        source: 'founder',
        note: 'Mở khóa mặc định trọn đời',
      );
      return;
    }

    final cached = _readCachedEntitlement(profile.uid);
    entitlement.value = cached ?? ProEntitlement.free;
    _enforceThemeAccess();
  }

  void _enforceThemeAccess() {
    if (!isPro && theme.choice.value.isPro && !isPreviewing) {
      unawaited(theme.setChoice(AppThemeChoice.console));
    }
  }

  Future<void> refreshFromServer({bool silent = false}) async {
    final source = dataSource;
    final profile = auth.profile.value;
    if (source == null || profile == null) {
      _applyForCurrentUser();
      return;
    }

    isLoading.value = true;
    if (!silent) {
      errorMessage.value = '';
      statusMessage.value = '';
    }
    try {
      final payload = await source.fetchStatus();
      paymentConfig.value = payload.paymentConfig;
      _cachePaymentConfig(payload.paymentConfig);
      serverIsAdmin.value = payload.isAdmin;
      serverTransferCode.value = payload.transferCode;

      if (isDefaultFounderPro && !payload.entitlement.isActive(_now())) {
        entitlement.value = const ProEntitlement(
          tier: ProTier.founderLifetime,
          source: 'founder',
          note: 'Mở khóa mặc định trọn đời',
        );
      } else {
        entitlement.value = payload.entitlement;
        _cacheEntitlement(profile.uid, payload.entitlement);
      }
      if (isPro && isPreviewing) {
        stopPreview(restoreTheme: false);
      }
      _enforceThemeAccess();
      if (!silent) {
        statusMessage.value = isPro
            ? 'Đã xác nhận trạng thái ${entitlement.value.tier.label}.'
            : 'Tài khoản hiện đang ở gói Miễn phí. Nếu bạn vừa chuyển khoản, vui lòng chờ admin xác nhận hoặc nhập mã kích hoạt.';
      }
    } on AmcApiException catch (error) {
      if (!silent) {
        errorMessage.value = error.statusCode == 404
            ? 'Backend amc-api chưa deploy API thu phí (/v1/billing/status → 404). '
                  'Cần áp dụng migration 0007_pro_billing.sql và deploy cloudflare/amc-api.'
            : error.message;
      }
    } catch (error) {
      if (!silent) {
        errorMessage.value = 'Không kiểm tra được trạng thái Pro: $error';
      }
    } finally {
      isLoading.value = false;
    }
  }

  Future<bool> redeemLicenseKey(String code) async {
    final cleaned = code.trim().toUpperCase();
    if (cleaned.isEmpty) {
      errorMessage.value = 'Vui lòng nhập mã kích hoạt Pro.';
      return false;
    }
    final source = dataSource;
    final profile = auth.profile.value;
    if (source == null || profile == null) {
      errorMessage.value =
          'Cần đăng nhập tài khoản AMC kết nối server để kích hoạt mã Pro.';
      return false;
    }

    isRedeeming.value = true;
    errorMessage.value = '';
    statusMessage.value = '';
    try {
      final next = await source.redeemKey(cleaned);
      entitlement.value = next;
      _cacheEntitlement(profile.uid, next);
      if (isPreviewing) {
        stopPreview(restoreTheme: false);
      }
      statusMessage.value =
          'Kích hoạt ${next.tier.label} thành công! Toàn bộ theme Clay 3D & Glass đã mở khóa.';
      return true;
    } on AmcApiException catch (error) {
      errorMessage.value = error.statusCode == 404
          ? 'Backend amc-api chưa deploy API kích hoạt mã Pro (/v1/billing/redeem → 404).'
          : error.message;
      return false;
    } catch (error) {
      errorMessage.value = 'Không kích hoạt được mã Pro: $error';
      return false;
    } finally {
      isRedeeming.value = false;
    }
  }

  /// Starts a 30-second live preview of a Pro theme for Free users so they can
  /// experience Clay 3D / Glassmorphism on their own workspace before upgrading.
  Future<void> startPreview(
    AppThemeChoice choice, {
    bool showBatterySample = false,
  }) async {
    if (!choice.isPro) {
      await theme.setChoice(choice);
      return;
    }
    if (isPro) {
      await theme.setChoice(choice);
      return;
    }

    _previewTimer?.cancel();
    if (!isPreviewing) {
      _previewFallbackTheme = theme.choice.value.isPro
          ? AppThemeChoice.console
          : theme.choice.value;
    }
    previewTheme.value = choice;
    previewSecondsLeft.value = previewDurationSeconds;
    _previewShowsBatterySample.value = showBatterySample;
    final themeChange = theme.setChoice(choice);

    _previewTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final next = previewDurationSeconds - timer.tick;
      if (next <= 0) {
        stopPreview(restoreTheme: true);
      } else {
        previewSecondsLeft.value = next;
      }
    });
    await themeChange;
  }

  void stopPreview({bool restoreTheme = true}) {
    _previewTimer?.cancel();
    _previewTimer = null;
    final fallback = _previewFallbackTheme ?? AppThemeChoice.console;
    final wasPreviewing = previewTheme.value != null;
    previewTheme.value = null;
    previewSecondsLeft.value = 0;
    _previewBatteryStyle.value = null;
    _previewShowsBatterySample.value = false;
    _previewFallbackTheme = null;
    if (restoreTheme && wasPreviewing && !isPro) {
      unawaited(theme.setChoice(fallback));
    }
  }

  // ---- Owner / Admin actions ----

  Future<void> loadAdminKeys() async {
    if (!isProAdmin || dataSource == null) return;
    isAdminBusy.value = true;
    errorMessage.value = '';
    try {
      adminKeys.assignAll(await dataSource!.listAdminKeys());
    } on AmcApiException catch (error) {
      errorMessage.value = error.statusCode == 404
          ? 'Cần áp dụng migration 0007_pro_billing.sql và deploy cloudflare/amc-api để dùng quản trị Pro.'
          : error.message;
    } catch (error) {
      errorMessage.value = 'Không tải được danh sách mã kích hoạt: $error';
    } finally {
      isAdminBusy.value = false;
    }
  }

  Future<ProLicenseKeyRecord?> createAdminLicenseKey({
    required String planId,
    String note = '',
  }) async {
    if (!isProAdmin || dataSource == null) return null;
    isAdminBusy.value = true;
    errorMessage.value = '';
    statusMessage.value = '';
    try {
      final created = await dataSource!.createAdminKey(
        planId: planId,
        note: note,
      );
      adminKeys.insert(0, created);
      statusMessage.value = 'Đã tạo mã kích hoạt mới thành công.';
      return created;
    } on AmcApiException catch (error) {
      errorMessage.value = error.message;
      return null;
    } catch (error) {
      errorMessage.value = 'Không tạo được mã kích hoạt: $error';
      return null;
    } finally {
      isAdminBusy.value = false;
    }
  }

  Future<void> revokeAdminLicenseKey(String id) async {
    if (!isProAdmin || dataSource == null) return;
    isAdminBusy.value = true;
    errorMessage.value = '';
    try {
      await dataSource!.revokeAdminKey(id);
      await loadAdminKeys();
      statusMessage.value = 'Đã thu hồi mã kích hoạt.';
    } on AmcApiException catch (error) {
      errorMessage.value = error.message;
    } catch (error) {
      errorMessage.value = 'Không thu hồi được mã: $error';
    } finally {
      isAdminBusy.value = false;
    }
  }

  Future<bool> grantProToEmail({
    required String email,
    required String planId,
    String note = '',
  }) async {
    if (!isProAdmin || dataSource == null) return false;
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      errorMessage.value = 'Email người nhận không hợp lệ.';
      return false;
    }
    isAdminBusy.value = true;
    errorMessage.value = '';
    statusMessage.value = '';
    try {
      final granted = await dataSource!.adminGrantPro(
        email: cleanEmail,
        planId: planId,
        note: note,
      );
      if (cleanEmail == currentEmail && !isDefaultFounderPro) {
        entitlement.value = granted;
      }
      statusMessage.value = planId == 'free'
          ? 'Đã chuyển $cleanEmail về gói Miễn phí.'
          : 'Đã cấp ${granted.tier.label} cho $cleanEmail.';
      return true;
    } on AmcApiException catch (error) {
      errorMessage.value = error.message;
      return false;
    } catch (error) {
      errorMessage.value = 'Không cập nhật được quyền Pro: $error';
      return false;
    } finally {
      isAdminBusy.value = false;
    }
  }

  Future<bool> saveVietQrPaymentConfig(VietQrPaymentConfig config) async {
    if (!isProAdmin || dataSource == null) return false;
    isAdminBusy.value = true;
    errorMessage.value = '';
    statusMessage.value = '';
    try {
      final saved = await dataSource!.savePaymentConfig(config);
      paymentConfig.value = saved;
      _cachePaymentConfig(saved);
      statusMessage.value = 'Đã lưu cấu hình tài khoản nhận tiền VietQR.';
      return true;
    } on AmcApiException catch (error) {
      errorMessage.value = error.message;
      return false;
    } catch (error) {
      errorMessage.value = 'Không lưu được cấu hình VietQR: $error';
      return false;
    } finally {
      isAdminBusy.value = false;
    }
  }

  // ---- Local cache helpers ----

  ProEntitlement? _readCachedEntitlement(String uid) {
    final raw = _prefs?.getString('$_cacheKeyPrefix$uid');
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return ProEntitlement.fromJson(Map<String, Object?>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  void _cacheEntitlement(String uid, ProEntitlement value) {
    unawaited(
      _prefs?.setString('$_cacheKeyPrefix$uid', jsonEncode(value.toJson())),
    );
  }

  void _loadCachedPaymentConfig() {
    final raw = _prefs?.getString(_paymentCacheKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        paymentConfig.value = VietQrPaymentConfig.fromJson(
          Map<String, Object?>.from(decoded),
        );
      }
    } catch (_) {}
  }

  void _cachePaymentConfig(VietQrPaymentConfig config) {
    unawaited(_prefs?.setString(_paymentCacheKey, jsonEncode(config.toJson())));
  }
}

/// Safe helper for UI widgets to check whether a theme is currently unlocked
/// (returns true when [ProSubscriptionService] is not registered, preserving
/// standalone widget tests).
bool isThemeUnlockedForCurrentUser(AppThemeChoice choice) {
  if (!choice.isPro) return true;
  if (isMacStoreBuild) return false;
  if (!Get.isRegistered<ProSubscriptionService>()) return true;
  return Get.find<ProSubscriptionService>().canUseTheme(choice);
}

bool isCurrentUserPro() {
  if (isMacStoreBuild) return false;
  if (!Get.isRegistered<ProSubscriptionService>()) return true;
  return Get.find<ProSubscriptionService>().isPro;
}

bool hasProVisualAccessForCurrentUser() =>
    !isMacStoreBuild &&
    Get.isRegistered<ProSubscriptionService>() &&
    Get.find<ProSubscriptionService>().hasProVisualAccess;
