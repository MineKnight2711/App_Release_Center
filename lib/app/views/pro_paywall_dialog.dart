import 'dart:async';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';

import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/models/pro_entitlement.dart';
import 'package:app_management_center/app/services/pro_subscription_service.dart';
import 'package:app_management_center/app/services/viet_qr_builder.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/views/pro_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Opens the luxury AMC Pro upgrade dialog with 3 plans, EMVCo VietQR bank
/// transfer, License Key redemption, and an optional 30-second live preview.
Future<void> showProPaywallDialog(
  BuildContext context, {
  AppThemeChoice? requestedTheme,
  bool startOnRedeemTab = false,
  bool previewBatteryProgress = false,
}) {
  if (isMacStoreBuild) return Future.value();
  return showDialog<void>(
    context: context,
    builder: (_) => ProPaywallDialog(
      requestedTheme: requestedTheme,
      startOnRedeemTab: startOnRedeemTab,
      previewBatteryProgress: previewBatteryProgress,
    ),
  );
}

class ProPaywallDialog extends StatefulWidget {
  const ProPaywallDialog({
    super.key,
    this.requestedTheme,
    this.startOnRedeemTab = false,
    this.previewBatteryProgress = false,
  });

  final AppThemeChoice? requestedTheme;
  final bool startOnRedeemTab;
  final bool previewBatteryProgress;

  @override
  State<ProPaywallDialog> createState() => _ProPaywallDialogState();
}

class _ProPaywallDialogState extends State<ProPaywallDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _keyController = TextEditingController();
  ProPlanOffer _selectedPlan = ProPlanOffer.defaults[1]; // Pro Năm default
  String? _copiedNotice;

  ProSubscriptionService? get _pro => Get.isRegistered<ProSubscriptionService>()
      ? Get.find<ProSubscriptionService>()
      : null;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.startOnRedeemTab ? 1 : 0,
    );
    final pro = _pro;
    if (pro != null && pro.dataSource != null) {
      unawaited(pro.refreshFromServer(silent: true));
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    setState(() => _copiedNotice = 'Đã sao chép $label');
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted && _copiedNotice == 'Đã sao chép $label') {
        setState(() => _copiedNotice = null);
      }
    });
  }

  Future<void> _redeem() async {
    final pro = _pro;
    if (pro == null) return;
    final ok = await pro.redeemLicenseKey(_keyController.text);
    if (!mounted) return;
    if (ok) {
      if (widget.requestedTheme != null) {
        await pro.theme.setChoice(widget.requestedTheme!);
      }
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final pro = _pro;

    return Dialog(
      key: const Key('pro-paywall-dialog'),
      insetPadding: const EdgeInsets.all(20),
      backgroundColor: palette.isDark
          ? const Color(0xFF141827)
          : const Color(0xFFFAFCFF),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(
          color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
          width: 1.25,
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880, maxHeight: 680),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Luxury gradient header bar
            Container(
              padding: const EdgeInsets.fromLTRB(22, 16, 12, 14),
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(21),
                ),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: palette.isDark
                      ? const [
                          Color(0xFF241942),
                          Color(0xFF1A2242),
                          Color(0xFF12233B),
                        ]
                      : const [
                          Color(0xFFFFF7E8),
                          Color(0xFFF5ECFF),
                          Color(0xFFEAF5FF),
                        ],
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFFF59E0B),
                          Color(0xFFEC4899),
                          Color(0xFF8B5CF6),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x52F59E0B),
                          blurRadius: 12,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.workspace_premium_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              widget.requestedTheme != null
                                  ? tr('pro.unlock_theme', {
                                      'theme': widget.requestedTheme!.label,
                                    })
                                  : tr('pro.upgrade_title'),
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w900),
                            ),
                            const SizedBox(width: 8),
                            const ProBadge(),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          tr('pro.paywall_sub'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppCyberTheme.uiTextStyle(
                            size: 11.8,
                            color: AppCyberTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('close-pro-paywall'),
                    tooltip: tr('common.close'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: palette.line),
            Flexible(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 680;
                  final leftPane = _buildPlansAndPerks(context, pro);
                  final rightPane = _buildCheckoutPane(context, pro);
                  if (!wide) {
                    return SingleChildScrollView(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          leftPane,
                          const SizedBox(height: 16),
                          Divider(height: 1, color: palette.line),
                          const SizedBox(height: 16),
                          rightPane,
                        ],
                      ),
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 11,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(18),
                          child: leftPane,
                        ),
                      ),
                      VerticalDivider(width: 1, color: palette.line),
                      Expanded(
                        flex: 12,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(18),
                          child: rightPane,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlansAndPerks(
    BuildContext context,
    ProSubscriptionService? pro,
  ) {
    final palette = AppCyberTheme.palette;
    final requested = widget.requestedTheme ??
        (widget.previewBatteryProgress ? AppThemeChoice.glassDark : null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (requested != null && requested.isPro && pro != null && !pro.isPro) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: palette.accentSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: palette.accentBorder),
            ),
            child: Row(
              children: [
                Icon(
                  widget.previewBatteryProgress
                      ? Icons.battery_charging_full_rounded
                      : requested.icon,
                  size: 18,
                  color: palette.accent,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.previewBatteryProgress
                        ? tr('pro.try_battery_preview_msg')
                        : tr('pro.try_preview_msg', {'theme': requested.label}),
                    style: AppCyberTheme.uiTextStyle(
                      size: 11.8,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  key: const Key('pro-try-preview-30s'),
                  onPressed: () {
                    unawaited(pro.startPreview(
                      requested, showBatterySample: widget.previewBatteryProgress,
                    ));
                    Navigator.of(context).pop();
                  },
                  child: Text(tr('pro.try_preview_btn')),
                ),
              ],
            ),
          ),
        ],
        Text(
          tr('pro.perks_heading'),
          style: AppCyberTheme.dataTextStyle(
            size: 10.6,
            color: AppCyberTheme.textMuted,
            weight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        _PaywallFeatureRow(
          icon: Icons.crop_square_rounded,
          title: trBi(
            'Pro Basic Ultra-Minimal (Sáng & Tối)',
            'Pro Basic Ultra-Minimal (Light & Dark)',
          ),
          subtitle: trBi(
            'Đơn sắc tối giản, tái cấu trúc layout thao tác 1 chạm.',
            'Monochrome minimal UI with streamlined 1-click layouts.',
          ),
        ),
        _PaywallFeatureRow(
          icon: Icons.layers_rounded,
          title: trBi(
            'Claymorphism 3D (Sáng & Tối)',
            'Claymorphism 3D (Light & Dark)',
          ),
          subtitle: trBi(
            'Bề mặt đất sét nổi khối tinh tế.',
            'Soft 3D sculpted clay surfaces.',
          ),
        ),
        _PaywallFeatureRow(
          icon: Icons.blur_on_rounded,
          title: trBi(
            'Glassmorphism Aurora (Sáng & Tối)',
            'Glassmorphism Aurora (Light & Dark)',
          ),
          subtitle: trBi(
            'Kính mờ xuyên sáng & viền pha lê.',
            'Frosted glass with crystal refraction rims.',
          ),
        ),
        _PaywallFeatureRow(
          icon: Icons.tune_rounded,
          title: trBi(
            'Chỉnh mặt kính & hình nền riêng',
            'Glass tuning & custom wallpapers',
          ),
          subtitle: trBi(
            'Tuỳ biến độ trong suốt, độ bóng & ảnh nền.',
            'Customize transparency, gloss & backdrop images.',
          ),
        ),
        _PaywallFeatureRow(
          icon: Icons.battery_charging_full_rounded,
          title: tr('battery.title'),
          subtitle: tr('battery.hint'),
        ),
        const SizedBox(height: 14),
        Text(
          tr('pro.plans_heading'),
          style: AppCyberTheme.dataTextStyle(
            size: 10.6,
            color: AppCyberTheme.textMuted,
            weight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        for (final plan in ProPlanOffer.defaults) ...[
          _PlanOptionTile(
            plan: plan,
            selected: _selectedPlan.id == plan.id,
            onTap: () => setState(() => _selectedPlan = plan),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _buildCheckoutPane(
    BuildContext context,
    ProSubscriptionService? pro,
  ) {
    final palette = AppCyberTheme.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: palette.surfaceHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: palette.line),
          ),
          child: TabBar(
            controller: _tabController,
            tabs: [
              Tab(
                key: const Key('paywall-tab-vietqr'),
                text: tr('pro.tab_vietqr'),
                height: 34,
              ),
              Tab(
                key: const Key('paywall-tab-redeem'),
                text: tr('pro.tab_redeem'),
                height: 34,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        AnimatedBuilder(
          animation: _tabController,
          builder: (context, _) {
            if (_tabController.index == 0) {
              return _buildVietQrTab(context, pro);
            }
            return _buildRedeemTab(context, pro);
          },
        ),
      ],
    );
  }

  Widget _buildVietQrTab(BuildContext context, ProSubscriptionService? pro) {
    final palette = AppCyberTheme.palette;
    final config = pro?.paymentConfig.value ?? const VietQrPaymentConfig();
    final memo = '${pro?.transferMemo ?? 'AMCPRO'} ${_selectedPlan.id.replaceFirst('pro_', '').toUpperCase()}';
    final qrPayload = config.isConfigured
        ? VietQrBuilder.buildPayload(
            bankBin: config.bankBin,
            accountNumber: config.accountNumber,
            amountVnd: _selectedPlan.priceVnd,
            transferMemo: memo,
          )
        : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (qrPayload.isNotEmpty) ...[
          Center(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x28000000),
                    blurRadius: 16,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: QrImageView(
                key: const Key('pro-vietqr-code'),
                data: qrPayload,
                version: QrVersions.auto,
                size: 168,
                backgroundColor: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 12),
          _TransferInfoRow(
            label: 'Ngân hàng',
            value: config.bankShortName.isNotEmpty
                ? '${config.bankShortName} (${config.bankBin})'
                : config.bankBin,
          ),
          _TransferInfoRow(
            label: 'Số tài khoản',
            value: config.accountNumber,
            onCopy: () => _copy(config.accountNumber, 'số tài khoản'),
          ),
          if (config.accountName.isNotEmpty)
            _TransferInfoRow(label: 'Chủ tài khoản', value: config.accountName),
          _TransferInfoRow(
            label: 'Số tiền',
            value: _selectedPlan.formattedPrice,
            highlight: true,
            onCopy: () => _copy('${_selectedPlan.priceVnd}', 'số tiền'),
          ),
          _TransferInfoRow(
            label: 'Nội dung CK',
            value: memo,
            highlight: true,
            onCopy: () => _copy(memo, 'nội dung chuyển khoản'),
          ),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: palette.warningSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: palette.warningBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.qr_code_2_rounded,
                      size: 18,
                      color: palette.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Chưa cấu hình tài khoản ngân hàng VietQR',
                        style: AppCyberTheme.uiTextStyle(
                          size: 12.2,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Liên hệ quản trị viên AMC để nhận thông tin chuyển khoản hoặc mã kích hoạt Pro. '
                  'Nội dung định danh tài khoản của bạn: $memo',
                  style: AppCyberTheme.uiTextStyle(
                    size: 11.5,
                    color: AppCyberTheme.textMuted,
                  ),
                ),
                if (pro != null && pro.isProAdmin) ...[
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      if (Get.isRegistered<AppShellController>()) {
                        Get.find<AppShellController>().openSettings(
                          section: ShellSettingsSection.billing,
                        );
                      }
                    },
                    icon: const Icon(Icons.settings_outlined, size: 16),
                    label: const Text('Cấu hình VietQR ngay (Owner)'),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (config.supportContact.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Hỗ trợ kích hoạt nhanh: ${config.supportContact}',
            style: AppCyberTheme.uiTextStyle(
              size: 11.4,
              color: AppCyberTheme.textMuted,
            ),
          ),
        ],
        if (_copiedNotice != null) ...[
          const SizedBox(height: 8),
          Text(
            _copiedNotice!,
            style: AppCyberTheme.uiTextStyle(
              size: 11.5,
              color: palette.success,
              weight: FontWeight.w700,
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (pro != null)
          Obx(() {
            final loading = pro.isLoading.value;
            final status = pro.statusMessage.value;
            final err = pro.errorMessage.value;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.icon(
                  key: const Key('pro-check-payment-status'),
                  onPressed: loading
                      ? null
                      : () async {
                          final navigator = Navigator.of(context);
                          await pro.refreshFromServer();
                          if (mounted && pro.isPro) {
                            if (widget.requestedTheme != null) {
                              await pro.theme.setChoice(widget.requestedTheme!);
                            }
                            if (mounted) navigator.pop();
                          }
                        },
                  icon: loading
                      ? const SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.verified_rounded, size: 17),
                  label: Text(
                    loading
                        ? 'Đang kiểm tra trạng thái…'
                        : 'Tôi đã chuyển khoản · Kiểm tra Pro',
                  ),
                ),
                if (status.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    status,
                    style: AppCyberTheme.uiTextStyle(
                      size: 11.4,
                      color: palette.success,
                    ),
                  ),
                ],
                if (err.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    err,
                    style: AppCyberTheme.uiTextStyle(
                      size: 11.4,
                      color: palette.danger,
                    ),
                  ),
                ],
              ],
            );
          }),
      ],
    );
  }

  Widget _buildRedeemTab(BuildContext context, ProSubscriptionService? pro) {
    final palette = AppCyberTheme.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Nhập mã kích hoạt Pro bạn nhận được sau khi thanh toán:',
          style: AppCyberTheme.uiTextStyle(
            size: 12,
            color: AppCyberTheme.textMuted,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('pro-license-key-input'),
          controller: _keyController,
          textCapitalization: TextCapitalization.characters,
          style: AppCyberTheme.dataTextStyle(
            size: 13.5,
            weight: FontWeight.w700,
          ),
          decoration: const InputDecoration(
            labelText: 'Mã kích hoạt AMC Pro',
            hintText: 'AMC-PRO-XXXX-XXXX-XXXX',
            prefixIcon: Icon(Icons.vpn_key_outlined, size: 18),
          ),
          onSubmitted: (_) => unawaited(_redeem()),
        ),
        const SizedBox(height: 12),
        if (pro != null)
          Obx(() {
            final busy = pro.isRedeeming.value;
            final err = pro.errorMessage.value;
            final status = pro.statusMessage.value;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.icon(
                  key: const Key('pro-redeem-submit'),
                  onPressed: busy ? null : () => unawaited(_redeem()),
                  icon: busy
                      ? const SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.workspace_premium_rounded, size: 17),
                  label: Text(
                    busy ? 'Đang kích hoạt…' : 'Kích hoạt AMC Pro ngay',
                  ),
                ),
                if (status.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    status,
                    style: AppCyberTheme.uiTextStyle(
                      size: 11.6,
                      color: palette.success,
                      weight: FontWeight.w600,
                    ),
                  ),
                ],
                if (err.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    err,
                    style: AppCyberTheme.uiTextStyle(
                      size: 11.6,
                      color: palette.danger,
                    ),
                  ),
                ],
              ],
            );
          }),
      ],
    );
  }
}

class _PaywallFeatureRow extends StatelessWidget {
  const _PaywallFeatureRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.accentSoft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 16, color: palette.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppCyberTheme.uiTextStyle(
                    size: 12.2,
                    weight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: AppCyberTheme.uiTextStyle(
                    size: 11.2,
                    color: AppCyberTheme.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanOptionTile extends StatelessWidget {
  const _PlanOptionTile({
    required this.plan,
    required this.selected,
    required this.onTap,
  });

  final ProPlanOffer plan;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('paywall-plan-${plan.id}'),
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? palette.accent.withValues(alpha: 0.14)
                : palette.panelStrong.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? palette.accent : palette.line,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 18,
                color: selected ? palette.accent : AppCyberTheme.textMuted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          plan.title,
                          style: AppCyberTheme.uiTextStyle(
                            size: 12.6,
                            weight: FontWeight.w800,
                          ),
                        ),
                        if (plan.badgeText != null)
                          ProBadge(
                            label: plan.badgeText!.toUpperCase(),
                            compact: true,
                            showIcon: false,
                          ),
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      plan.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 10.8,
                        color: AppCyberTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    plan.formattedPrice,
                    style: AppCyberTheme.dataTextStyle(
                      size: 13.5,
                      color: selected ? palette.accent : palette.textPrimary,
                      weight: FontWeight.w900,
                    ),
                  ),
                  Text(
                    plan.periodLabel,
                    style: AppCyberTheme.uiTextStyle(
                      size: 10.2,
                      color: AppCyberTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TransferInfoRow extends StatelessWidget {
  const _TransferInfoRow({
    required this.label,
    required this.value,
    this.highlight = false,
    this.onCopy,
  });

  final String label;
  final String value;
  final bool highlight;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: AppCyberTheme.uiTextStyle(
                size: 11.4,
                color: AppCyberTheme.textMuted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppCyberTheme.dataTextStyle(
                size: 12,
                color: highlight ? palette.accent : AppCyberTheme.textPrimary,
                weight: highlight ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ),
          if (onCopy != null)
            IconButton(
              tooltip: 'Sao chép $label',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              padding: EdgeInsets.zero,
              onPressed: onCopy,
              icon: const Icon(Icons.copy_rounded, size: 14),
            ),
        ],
      ),
    );
  }
}
