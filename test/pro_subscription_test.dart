import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/data/amc_api_client.dart';
import 'package:app_management_center/app/models/auth_models.dart';
import 'package:app_management_center/app/models/pro_entitlement.dart';
import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:app_management_center/app/services/pro_subscription_service.dart';
import 'package:app_management_center/app/services/project_store_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/services/viet_qr_builder.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/views/app_settings_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeProBillingDataSource implements ProBillingDataSource {
  ProEntitlement entitlement = ProEntitlement.free;
  VietQrPaymentConfig paymentConfig = const VietQrPaymentConfig(
    bankBin: '970422',
    bankShortName: 'MB',
    accountNumber: '0987654321',
    accountName: 'HUYNH PHUOC DAT',
    supportContact: 'Zalo 0900000000',
  );
  bool isAdmin = false;
  String transferCode = 'AMCPRO BUYER 0001';
  final List<ProLicenseKeyRecord> keys = [];
  final Map<String, ProEntitlement> validCodes = {
    'AMC-PRO-TEST-2026-0001': ProEntitlement(
      tier: ProTier.proYearly,
      source: 'license_key',
      expiresAt: DateTime.utc(2028, 1, 1),
    ),
  };
  final Map<String, ProEntitlement> grantedByUserId = {};

  @override
  Future<ProBillingStatusPayload> fetchStatus() async {
    return ProBillingStatusPayload(
      entitlement: entitlement,
      paymentConfig: paymentConfig,
      isAdmin: isAdmin,
      transferCode: transferCode,
    );
  }

  @override
  Future<ProEntitlement> redeemKey(String code) async {
    final normalized = code.trim().toUpperCase();
    final matched = validCodes.remove(normalized);
    if (matched == null) {
      throw const AmcApiException(
        statusCode: 404,
        code: 'key-not-found',
        message: 'Mã kích hoạt không hợp lệ hoặc đã dùng.',
      );
    }
    entitlement = matched;
    return matched;
  }

  @override
  Future<List<ProLicenseKeyRecord>> listAdminKeys() async => List.of(keys);

  @override
  Future<ProLicenseKeyRecord> createAdminKey({
    required String planId,
    String note = '',
  }) async {
    final seq = (keys.length + 1).toString().padLeft(4, '0');
    final rawCode = 'AMC-PRO-NEWK-2026-$seq';
    final record = ProLicenseKeyRecord(
      id: 'key-$seq',
      codePrefix: 'AMC-PRO-NEWK-...',
      planId: planId,
      note: note,
      status: 'active',
      createdAt: DateTime.utc(2026, 12, 24),
      rawCode: rawCode,
    );
    keys.insert(0, record);
    validCodes[rawCode] = ProEntitlement(
      tier: ProTierMeta.fromValue(planId),
      source: 'license_key',
      expiresAt: planId == 'pro_lifetime' ? null : DateTime.utc(2028, 1, 1),
    );
    return record;
  }

  @override
  Future<void> revokeAdminKey(String id) async {
    final idx = keys.indexWhere((k) => k.id == id);
    if (idx != -1) {
      final old = keys[idx];
      keys[idx] = ProLicenseKeyRecord(
        id: old.id,
        codePrefix: old.codePrefix,
        planId: old.planId,
        note: old.note,
        status: 'revoked',
        createdAt: old.createdAt,
      );
    }
  }

  @override
  Future<ProEntitlement> adminGrantPro({
    required String userId,
    required String planId,
    String note = '',
  }) async {
    final next = planId == 'free'
        ? ProEntitlement.free
        : ProEntitlement(
            tier: ProTierMeta.fromValue(planId),
            source: 'admin_grant',
            note: note,
          );
    grantedByUserId[userId] = next;
    return next;
  }

  @override
  Future<VietQrPaymentConfig> savePaymentConfig(
    VietQrPaymentConfig config,
  ) async {
    paymentConfig = config;
    return config;
  }
}

CurrentUserProfile _profile({required String uid, required String email}) {
  return CurrentUserProfile(
    uid: uid,
    email: email,
    displayName: email.split('@').first,
    teamId: 'team-1',
    teamName: 'ECO TEAM',
    role: TeamRole.admin,
    sessionExpiresAt: DateTime.utc(2030, 1, 1),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
  });

  tearDown(() {
    Get.reset();
  });

  group('VietQrBuilder', () {
    test('builds valid EMVCo QRIBFTTA payload with CRC-16/CCITT-FALSE', () {
      final payload = VietQrBuilder.buildPayload(
        bankBin: '970422',
        accountNumber: '0987654321',
        amountVnd: 399000,
        transferMemo: 'AMCPRO DATTOMMY 1234!',
      );

      expect(payload, startsWith('000201010212'));
      expect(payload, contains('A000000727'));
      expect(payload, contains('970422'));
      expect(payload, contains('0987654321'));
      expect(payload, contains('QRIBFTTA'));
      expect(payload, contains('5303704'));
      expect(payload, contains('5406399000'));
      expect(payload, contains('5802VN'));
      expect(payload, contains('AMCPRO DATTOMMY 1234'));
      expect(payload.contains('!'), isFalse);

      // Verify CRC-16/CCITT-FALSE independently on everything before the last 4 chars
      final body = payload.substring(0, payload.length - 4);
      final crcHex = payload.substring(payload.length - 4);
      expect(body.endsWith('6304'), isTrue);
      var crc = 0xFFFF;
      for (final unit in body.codeUnits) {
        crc ^= (unit & 0xFF) << 8;
        for (var bit = 0; bit < 8; bit++) {
          crc = (crc & 0x8000) != 0
              ? ((crc << 1) ^ 0x1021) & 0xFFFF
              : (crc << 1) & 0xFFFF;
        }
      }
      expect(crcHex, crc.toRadixString(16).toUpperCase().padLeft(4, '0'));
    });

    test('uses static mode 11 when amount omitted and rejects blank inputs', () {
      final staticQr = VietQrBuilder.buildPayload(
        bankBin: '970436',
        accountNumber: '12345678',
      );
      expect(staticQr, startsWith('000201010211'));
      expect(
        VietQrBuilder.buildPayload(bankBin: '', accountNumber: '1234'),
        isEmpty,
      );
      expect(
        VietQrBuilder.buildPayload(bankBin: '970422', accountNumber: '   '),
        isEmpty,
      );
    });
  });

  group('ProSubscriptionService', () {
    test('requires server confirmation for founder and admin access', () async {
      SharedPreferences.setMockInitialValues({
        'amc_pro_entitlement_v1_founder-id': '{"tier":"founder_lifetime"}',
      });
      final store = await ProjectStoreService().init();
      final theme = await ThemeService().init();
      final auth = AuthService(sessionStore: store);
      auth.profile.value = _profile(
        uid: 'founder-id',
        email: 'founder@test.invalid',
      );
      final api = _FakeProBillingDataSource();
      final pro = await ProSubscriptionService(
        auth: auth,
        theme: theme,
        dataSource: api,
      ).init();

      expect(pro.isPro, isFalse);
      await pro.refreshFromServer();
      expect(pro.isPro, isFalse);
      expect(pro.isProAdmin, isFalse);

      api.entitlement = const ProEntitlement(tier: ProTier.founderLifetime);
      api.isAdmin = true;
      await pro.refreshFromServer();
      expect(pro.isPro, isTrue);
      expect(pro.entitlement.value.tier, ProTier.founderLifetime);
      expect(pro.isProAdmin, isTrue);

      api.entitlement = ProEntitlement.free;
      api.isAdmin = false;
      auth.profile.value = _profile(
        uid: 'other-id',
        email: 'founder@test.invalid',
      );
      expect(pro.isPro, isFalse);
      expect(pro.isProAdmin, isFalse);
    });

    test(
      'gates Pro themes for Free accounts, auto-downgrades, previews 30s, and unlocks on redeem',
      () async {
        final store = await ProjectStoreService().init();
        final theme = await ThemeService().init();
        await theme.setChoice(AppThemeChoice.glassDark);

        final auth = AuthService(sessionStore: store);
        auth.profile.value = _profile(
          uid: 'free-uid-1',
          email: 'buyer@test.invalid',
        );
        final fakeApi = _FakeProBillingDataSource();
        final pro = await ProSubscriptionService(
          auth: auth,
          theme: theme,
          dataSource: fakeApi,
        ).init();

        // Auto-downgraded from Pro theme to Console
        expect(pro.isPro, isFalse);
        expect(pro.isProAdmin, isFalse);
        expect(theme.choice.value, AppThemeChoice.console);
        expect(pro.canUseTheme(AppThemeChoice.console), isTrue);
        expect(pro.canUseTheme(AppThemeChoice.cyber), isTrue);
        expect(pro.canUseTheme(AppThemeChoice.defaultTheme), isTrue);
        expect(pro.canUseTheme(AppThemeChoice.clayLight), isFalse);
        expect(pro.canUseTheme(AppThemeChoice.clayDark), isFalse);
        expect(pro.canUseTheme(AppThemeChoice.glassLight), isFalse);
        expect(pro.canUseTheme(AppThemeChoice.glassDark), isFalse);

        // 30-second live preview temporarily unlocks requested Pro theme
        await pro.startPreview(AppThemeChoice.glassDark);
        expect(pro.isPreviewing, isTrue);
        expect(pro.previewTheme.value, AppThemeChoice.glassDark);
        expect(pro.previewSecondsLeft.value, 30);
        expect(theme.choice.value, AppThemeChoice.glassDark);
        expect(pro.canUseTheme(AppThemeChoice.glassDark), isTrue);
        expect(pro.canUseTheme(AppThemeChoice.clayLight), isFalse);

        // Stopping preview restores previous Free theme
        pro.stopPreview();
        await Future<void>.delayed(Duration.zero);
        expect(pro.isPreviewing, isFalse);
        expect(theme.choice.value, AppThemeChoice.console);

        // Invalid key rejected
        expect(await pro.redeemLicenseKey('AMC-PRO-BAD0-0000-0000'), isFalse);
        expect(pro.isPro, isFalse);
        expect(pro.errorMessage.value, isNotEmpty);

        // Valid key unlocks Pro & persists to local cache
        expect(await pro.redeemLicenseKey('AMC-PRO-TEST-2026-0001'), isTrue);
        expect(pro.isPro, isTrue);
        expect(pro.entitlement.value.tier, ProTier.proYearly);
        expect(pro.canUseTheme(AppThemeChoice.glassDark), isTrue);

        // New service instance without dataSource restores cached Pro entitlement
        final offlinePro = await ProSubscriptionService(
          auth: auth,
          theme: theme,
        ).init();
        expect(offlinePro.isPro, isTrue);
        expect(offlinePro.entitlement.value.tier, ProTier.proYearly);
      },
    );

    test('supports owner admin key issuance, revoke, grant & VietQR config', () async {
      final store = await ProjectStoreService().init();
      final theme = await ThemeService().init();
      final auth = AuthService(sessionStore: store);
      auth.profile.value = _profile(
        uid: 'owner-uid',
        email: 'owner@test.invalid',
      );
      final fakeApi = _FakeProBillingDataSource()..isAdmin = true;
      final pro = await ProSubscriptionService(
        auth: auth,
        theme: theme,
        dataSource: fakeApi,
      ).init();

      await pro.refreshFromServer();
      final created = await pro.createAdminLicenseKey(
        planId: 'pro_yearly',
        note: 'Khach A',
      );
      expect(created, isNotNull);
      expect(created!.rawCode, startsWith('AMC-PRO-'));
      expect(pro.adminKeys, hasLength(1));

      await pro.revokeAdminLicenseKey(created.id);
      expect(pro.adminKeys.first.isRevoked, isTrue);

      final granted = await pro.grantProToUser(
        userId: 'vip-uid',
        planId: 'pro_lifetime',
        note: 'Direct transfer',
      );
      expect(granted, isTrue);
      expect(
        fakeApi.grantedByUserId['vip-uid']?.tier,
        ProTier.proLifetime,
      );

      final savedCfg = await pro.saveVietQrPaymentConfig(
        const VietQrPaymentConfig(
          bankBin: '970436',
          bankShortName: 'VCB',
          accountNumber: '1122334455',
          accountName: 'NGUYEN VAN A',
          supportContact: 'Telegram @amc',
        ),
      );
      expect(savedCfg, isTrue);
      expect(pro.paymentConfig.value.bankShortName, 'VCB');
      expect(pro.paymentConfig.value.accountNumber, '1122334455');
    });
  });

  group('AMC Pro UI & Paywall widget flows', () {
    Future<
      ({
        ThemeService theme,
        AppShellController shell,
        ProSubscriptionService pro,
        _FakeProBillingDataSource api,
      })
    >
    mountSettings(
      WidgetTester tester, {
      required String email,
      bool isAdmin = false,
      bool isFounder = false,
      ShellSettingsSection initialSection = ShellSettingsSection.appearance,
    }) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final store = Get.put(await ProjectStoreService().init());
      final theme = Get.put(await ThemeService().init());
      Get.put(await AppSettingsService().init());
      final auth = Get.put(AuthService(sessionStore: store));
      auth.profile.value = _profile(uid: 'u-$email', email: email);
      final api = _FakeProBillingDataSource()..isAdmin = isAdmin;
      if (isFounder) {
        api.entitlement = const ProEntitlement(tier: ProTier.founderLifetime);
      }
      final pro = Get.put(
        await ProSubscriptionService(
          auth: auth,
          theme: theme,
          dataSource: api,
        ).init(),
      );
      final shell = Get.put(AppShellController(store: store));
      shell.settingsSection.value = initialSection;

      await tester.pumpWidget(
        Obx(() {
          final choice = theme.choice.value;
          return MaterialApp(
            theme: AppCyberTheme.themeData(choice),
            home: Scaffold(
              body: AppSettingsView(onClose: () {}),
            ),
          );
        }),
      );
      await tester.pumpAndSettle();
      return (theme: theme, shell: shell, pro: pro, api: api);
    }

    testWidgets(
      'Free user sees locked Pro themes, opens VietQR paywall, previews 30s, and unlocks with license key',
      (tester) async {
        final ctx = await mountSettings(
          tester,
          email: 'free.buyer@test.invalid',
        );

        // Both style tags (3D/GLASS) and PRO badges render cleanly on preview cards
        expect(find.text('3D'), findsNWidgets(2));
        expect(find.text('GLASS'), findsNWidgets(2));
        expect(find.text('PRO'), findsWidgets);

        // Tapping Glass Tối opens ProPaywallDialog instead of switching theme
        await tester.tap(find.byKey(const Key('settings-theme-glassDark')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pro-paywall-dialog')), findsOneWidget);
        expect(find.byType(QrImageView), findsOneWidget);
        expect(ctx.theme.choice.value, AppThemeChoice.console);

        // Tapping "Xem thử 30s" closes paywall and activates live preview
        await tester.tap(find.byKey(const Key('pro-try-preview-30s')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pro-paywall-dialog')), findsNothing);
        expect(ctx.pro.isPreviewing, isTrue);
        expect(ctx.theme.choice.value, AppThemeChoice.glassDark);

        // Stop preview and open paywall again to redeem a valid license key
        ctx.pro.stopPreview();
        await tester.pumpAndSettle();
        expect(ctx.theme.choice.value, AppThemeChoice.console);

        await tester.tap(find.byKey(const Key('settings-theme-glassDark')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('paywall-tab-redeem')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('pro-license-key-input')),
          'AMC-PRO-TEST-2026-0001',
        );
        await tester.tap(find.byKey(const Key('pro-redeem-submit')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pro-paywall-dialog')), findsNothing);
        expect(ctx.pro.isPro, isTrue);
        expect(ctx.theme.choice.value, AppThemeChoice.glassDark);
      },
    );

    testWidgets(
      'Provisioned founder and admin can use Pro themes and billing controls',
      (tester) async {
        final ctx = await mountSettings(
          tester,
          email: 'owner@test.invalid',
          isAdmin: true,
          isFounder: true,
        );

        // Direct switch to Clay Sáng and Glass Tối without paywall
        await tester.tap(find.byKey(const Key('settings-theme-clayLight')));
        await tester.pumpAndSettle();
        expect(ctx.theme.choice.value, AppThemeChoice.clayLight);
        expect(find.byKey(const Key('pro-paywall-dialog')), findsNothing);

        await tester.tap(find.byKey(const Key('settings-theme-glassDark')));
        await tester.pumpAndSettle();
        expect(ctx.theme.choice.value, AppThemeChoice.glassDark);

        // Open Gói Pro & Thanh toán section and verify Owner Admin controls
        await tester.tap(find.byKey(const Key('settings-section-billing')));
        await tester.pumpAndSettle();

        expect(find.text('FOUNDER PRO'), findsOneWidget);
        expect(find.byKey(const Key('admin-create-pro-key')), findsOneWidget);
        expect(find.byKey(const Key('admin-grant-submit')), findsOneWidget);
        expect(
          find.byKey(const Key('admin-save-vietqr-config')),
          findsOneWidget,
        );

        // Issue a license key right from the Owner Admin card
        await tester.tap(find.byKey(const Key('admin-create-pro-key')));
        await tester.pumpAndSettle();
        expect(find.text('AMC-PRO-NEWK-2026-0001'), findsOneWidget);
      },
    );
  });
}
