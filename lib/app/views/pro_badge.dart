import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/models/pro_entitlement.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

/// Luxury metallic gradient `PRO` pill used across the Account HUD, Theme
/// preview cards, Command Palette, and Settings billing view.
class ProBadge extends StatelessWidget {
  const ProBadge({
    super.key,
    this.label = 'PRO',
    this.compact = false,
    this.locked = false,
    this.showIcon = true,
  });

  final String label;
  final bool compact;
  final bool locked;
  final bool showIcon;

  static const _goldGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFF59E0B), Color(0xFFEC4899), Color(0xFF8B5CF6)],
  );

  static const _lockedGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF64748B), Color(0xFF475569)],
  );

  @override
  Widget build(BuildContext context) {
    final fontSize = compact ? 8.6 : 9.8;
    final iconSize = compact ? 10.0 : 11.5;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5.5 : 7,
        vertical: compact ? 1.8 : 2.6,
      ),
      decoration: BoxDecoration(
        gradient: locked ? _lockedGradient : _goldGradient,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: Colors.white.withValues(alpha: locked ? 0.18 : 0.36),
          width: 0.75,
        ),
        boxShadow: locked
            ? const []
            : const [
                BoxShadow(
                  color: Color(0x47F59E0B),
                  blurRadius: 8,
                  spreadRadius: -2,
                  offset: Offset(0, 2),
                ),
              ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showIcon) ...[
            Icon(
              locked ? Icons.lock_rounded : Icons.workspace_premium_rounded,
              size: iconSize,
              color: Colors.white,
            ),
            SizedBox(width: compact ? 2.5 : 3.5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.55,
              color: Colors.white,
              height: 1.05,
            ),
          ),
        ],
      ),
    );
  }
}

/// Executive membership card displayed in Settings → Gói Pro & Thanh toán.
class ProMemberCard extends StatelessWidget {
  const ProMemberCard({
    super.key,
    required this.email,
    required this.entitlement,
    required this.isPro,
    required this.isAdmin,
    this.onUpgradeTap,
    this.onRefreshTap,
    this.isRefreshing = false,
  });

  final String email;
  final ProEntitlement entitlement;
  final bool isPro;
  final bool isAdmin;
  final VoidCallback? onUpgradeTap;
  final VoidCallback? onRefreshTap;
  final bool isRefreshing;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final remaining = entitlement.remainingDays();
    final statusSubtitle = !isPro
        ? tr('pro.member_free_perks')
        : entitlement.tier == ProTier.founderLifetime
        ? 'Tài khoản Founder · Đã mở khóa vĩnh viễn toàn bộ đặc quyền AMC Pro.'
        : entitlement.tier.isLifetime
        ? 'Gói Trọn đời đang hoạt động · Mở khóa vĩnh viễn không cần gia hạn.'
        : remaining != null
        ? 'Đang hoạt động · Còn $remaining ngày sử dụng.'
        : 'Đang hoạt động · Đã mở khóa toàn bộ đặc quyền AMC Pro.';

    return Container(
      key: const Key('pro-member-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: isPro
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: palette.isDark
                    ? const [
                        Color(0xFF231942),
                        Color(0xFF1D2448),
                        Color(0xFF172B47),
                      ]
                    : const [
                        Color(0xFFFFF8EC),
                        Color(0xFFF6EEFF),
                        Color(0xFFEAF6FF),
                      ],
              )
            : null,
        color: isPro ? null : palette.panelStrong,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isPro
              ? const Color(0xFFF59E0B).withValues(alpha: 0.55)
              : palette.line,
          width: isPro ? 1.3 : 1,
        ),
        boxShadow: isPro
            ? [
                BoxShadow(
                  color: const Color(
                    0xFFF59E0B,
                  ).withValues(alpha: palette.isDark ? 0.16 : 0.14),
                  blurRadius: 22,
                  spreadRadius: -6,
                  offset: const Offset(0, 8),
                ),
              ]
            : const [],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: isPro
                          ? ProBadge._goldGradient
                          : LinearGradient(
                              colors: [
                                palette.surfaceHighest,
                                palette.panel,
                              ],
                            ),
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: isPro
                          ? const [
                              BoxShadow(
                                color: Color(0x52F59E0B),
                                blurRadius: 12,
                                offset: Offset(0, 4),
                              ),
                            ]
                          : const [],
                    ),
                    child: Icon(
                      isPro
                          ? Icons.workspace_premium_rounded
                          : Icons.diamond_outlined,
                      size: 22,
                      color: isPro ? Colors.white : AppCyberTheme.textMuted,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isPro ? entitlement.tier.label : 'AMC Miễn phí',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(width: 8),
                          ProBadge(
                            label: isPro
                                ? (entitlement.tier == ProTier.founderLifetime
                                      ? 'FOUNDER PRO'
                                      : 'PRO')
                                : 'FREE',
                            locked: !isPro,
                          ),
                          if (isAdmin) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: palette.accentSoft,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: palette.accentBorder),
                              ),
                              child: Text(
                                'OWNER',
                                style: AppCyberTheme.dataTextStyle(
                                  size: 9.2,
                                  color: palette.accent,
                                  weight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        email.isEmpty ? 'Chưa đăng nhập tài khoản' : email,
                        style: AppCyberTheme.dataTextStyle(
                          size: 11.4,
                          color: AppCyberTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (onRefreshTap != null)
                    OutlinedButton.icon(
                      key: const Key('pro-refresh-status'),
                      onPressed: isRefreshing ? null : onRefreshTap,
                      icon: isRefreshing
                          ? const SizedBox.square(
                              dimension: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Làm mới'),
                    ),
                  if (!isPro && onUpgradeTap != null)
                    FilledButton.icon(
                      key: const Key('pro-open-paywall'),
                      onPressed: onUpgradeTap,
                      icon: const Icon(
                        Icons.workspace_premium_rounded,
                        size: 17,
                      ),
                      label: const Text('Nâng cấp AMC Pro'),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            statusSubtitle,
            style: AppCyberTheme.uiTextStyle(
              size: 12.2,
              color: AppCyberTheme.textMuted,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              _PerkPill(
                label: 'Claymorphism 3D Sáng & Tối',
                unlocked: isPro,
              ),
              _PerkPill(
                label: 'Glassmorphism Aurora Sáng & Tối',
                unlocked: isPro,
              ),
              _PerkPill(
                label: 'Tuỳ chỉnh độ trong suốt & bóng kính',
                unlocked: isPro,
              ),
              _PerkPill(
                label: 'Hình nền sau khung làm việc',
                unlocked: isPro,
              ),
              _PerkPill(label: tr('battery.title'), unlocked: isPro),
            ],
          ),
        ],
      ),
    );
  }
}

class _PerkPill extends StatelessWidget {
  const _PerkPill({required this.label, required this.unlocked});

  final String label;
  final bool unlocked;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final tone = unlocked ? palette.success : AppCyberTheme.textMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: unlocked
            ? palette.successSoft
            : palette.surfaceHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: unlocked ? palette.successBorder : palette.line,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            unlocked ? Icons.check_circle_rounded : Icons.lock_outline_rounded,
            size: 13.5,
            color: tone,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: AppCyberTheme.uiTextStyle(
              size: 11.3,
              color: unlocked ? AppCyberTheme.textPrimary : tone,
              weight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
